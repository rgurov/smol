import AVFoundation
import os
import Testing
@testable import SmolCore

func probeVideo(_ url: URL) async throws -> VideoSource {
    guard case .video(let source) = try await probe(url) else { throw SmolError.unsupportedFormat(fileName: url.lastPathComponent) }
    return source
}

/// What a player sees: duration, displayed size, codec and track counts.
struct Played {
    var duration: Double
    var displayed: CGSize
    var codec: FourCharCode
    var videoTracks: Int
    var audioTracks: Int

    init(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let (size, transform, formats) = try await videos[0].load(.naturalSize, .preferredTransform, .formatDescriptions)
        let shown = CGRect(origin: .zero, size: size).applying(transform)
        duration = try await asset.load(.duration).seconds
        displayed = CGSize(width: abs(shown.width), height: abs(shown.height))
        codec = CMFormatDescriptionGetMediaSubType(formats[0])
        videoTracks = videos.count
        audioTracks = try await asset.loadTracks(withMediaType: .audio).count
    }
}

@Suite(.serialized) struct VideoEncodeTests {
    @Test func probeReadsTheClip() async throws {
        let folder = TempFolder()
        try await makeClip(at: folder.file("clip.mov"))
        let source = try await probeVideo(folder.file("clip.mov"))
        #expect(source.pixelSize == PixelSize(width: 320, height: 240))
        #expect(abs(source.duration - 2) < 0.05)
        #expect(source.frameRate == 30)
        #expect(source.audioBitrate > 0)
        #expect(!source.isTenBit)
    }

    @Test(arguments: [(Preset.balanced, VideoFormat.mp4H264), (.balanced, .mp4HEVC), (.balanced, .movHEVC),
                      (.tiny, .mp4H264), (.fitUnder(bytes: 200_000), .mp4HEVC), (.fitUnder(bytes: 200_000), .mp4H264)])
    func everyFormatPlays(preset: Preset, format: VideoFormat) async throws {
        let folder = TempFolder()
        let input = folder.file("clip.mov")
        try await makeClip(at: input)
        let source = try await probeVideo(input)
        let p = plan(source, VideoOptions(preset: preset, format: format))
        let output = outputURL(for: input, fileExtension: p.fileExtension)
        let updates = OSAllocatedUnfairLock(initialState: [Double]())
        try await compressVideo(source, p, to: output) { value in updates.withLock { $0.append(value) } }

        let played = try await Played(output)
        #expect(abs(played.duration - 2) < 0.1)
        #expect(played.displayed == CGSize(width: 320, height: 240))
        #expect(played.codec == (format == .mp4H264 ? kCMVideoCodecType_H264 : kCMVideoCodecType_HEVC))
        #expect(played.videoTracks == 1 && played.audioTracks == 1)
        #expect(output.lastPathComponent == "clip (smol).\(format == .movHEVC ? "mov" : "mp4")")
        if case .fitUnder(let bytes) = preset { #expect(fileSize(output) <= bytes) }
        let progress = updates.withLock { $0 }
        #expect(progress.last == 1)
        #expect(progress == progress.sorted())
        #expect(Set(folder.contents) == ["clip.mov", output.lastPathComponent])
    }

    @Test func uncompressedAudioBecomesAACInMP4() async throws {
        let folder = TempFolder()
        let input = folder.file("pcm.mov")
        try await makeClip(at: input, pcmAudio: true)
        let source = try await probeVideo(input)
        for format in [VideoFormat.mp4H264, .movHEVC] {
            let output = folder.file("out-\(format.rawValue).\(format == .movHEVC ? "mov" : "mp4")")
            try await compressVideo(source, plan(source, VideoOptions(format: format)), to: output) { _ in }
            let track = try #require(try await AVURLAsset(url: output).loadTracks(withMediaType: .audio).first)
            let codec = CMFormatDescriptionGetMediaSubType(try #require(try await track.load(.formatDescriptions).first))
            #expect(codec == (format == .movHEVC ? kAudioFormatLinearPCM : kAudioFormatMPEG4AAC), "\(format)")
            #expect(abs(try await AVURLAsset(url: output).load(.duration).seconds - 2) < 0.1)
        }
    }

    @Test func rotationSurvivesAResize() async throws {
        let folder = TempFolder()
        let input = folder.file("portrait.mov")
        try await makeClip(at: input, seconds: 1, width: 1280, height: 720, rotated: true, audio: false)
        let source = try await probeVideo(input)
        #expect(source.pixelSize == PixelSize(width: 720, height: 1280))
        let p = plan(source, VideoOptions(preset: .balanced, resolution: .p480))
        #expect(p.outputSize == PixelSize(width: 480, height: 852))
        let output = folder.file("out.mp4")
        try await compressVideo(source, p, to: output) { _ in }
        let played = try await Played(output)
        #expect(played.displayed == CGSize(width: 480, height: 852))
        #expect(played.audioTracks == 0)
        for (x, y) in [(0.5, 0.02), (0.02, 0.5), (0.98, 0.5), (0.5, 0.98)] {
            let (before, after) = (try await firstFrameGray(input, x: x, y: y), try await firstFrameGray(output, x: x, y: y))
            #expect(abs(before - after) < 40, "gray at (\(x), \(y)): \(before) before, \(after) after")
        }
    }

    @Test func clipUnderOneFrameASecondCompresses() async throws {
        let folder = TempFolder()
        let input = folder.file("slow.mov")
        try await makeClip(at: input, seconds: 10, fps: 0.4, audio: false)
        let source = try await probeVideo(input)
        #expect(source.frameRate < 0.5)
        let output = folder.file("out.mp4")
        try await compressVideo(source, plan(source, VideoOptions()), to: output) { _ in }
        #expect(try await Played(output).displayed == CGSize(width: 320, height: 240))
    }

    /// A stored transform can scale as well as turn. The encoder already scales to the displayed size, so the
    /// output must keep only the turn, and stretch rather than letterbox a frame whose aspect the scale changed.
    @Test(arguments: [CGAffineTransform(a: 0, b: 0.5, c: -0.5, d: 0, tx: 240, ty: 0),  // quarter turn at half size
                      CGAffineTransform(a: 0.5, b: 0, c: 0, d: 1, tx: 0, ty: 0)])       // anamorphic squeeze
    func scaledTransformIsAppliedOnce(transform: CGAffineTransform) async throws {
        let folder = TempFolder()
        let input = folder.file("scaled.mov")
        try await makeClip(at: input, seconds: 1, width: 640, height: 480, transform: transform, audio: false)
        let source = try await probeVideo(input)
        let shown = CGRect(x: 0, y: 0, width: 640, height: 480).applying(transform).size
        #expect(source.pixelSize == PixelSize(width: Int(shown.width), height: Int(shown.height)))
        let output = folder.file("out.mp4")
        try await compressVideo(source, plan(source, VideoOptions()), to: output) { _ in }
        #expect(try await Played(output).displayed == shown)
        for (x, y) in [(0.5, 0.02), (0.02, 0.5), (0.98, 0.5), (0.5, 0.98)] {
            let (before, after) = (try await firstFrameGray(input, x: x, y: y), try await firstFrameGray(output, x: x, y: y))
            #expect(abs(before - after) < 40, "gray at (\(x), \(y)): \(before) before, \(after) after")
        }
    }

    @Test func cancelRemovesThePartialFile() async throws {
        let folder = TempFolder()
        let input = folder.file("long.mov")
        try await makeClip(at: input, seconds: 20, width: 640, height: 480, audio: false)
        let source = try await probeVideo(input)
        let handle = OSAllocatedUnfairLock<Task<Void, Error>?>(initialState: nil)
        let output = folder.file("long (smol).mp4")
        let task = Task {
            try await compressVideo(source, plan(source, VideoOptions(preset: .bestQuality)), to: output) { value in
                if value > 0 { handle.withLock { $0?.cancel() } }
            }
        }
        handle.withLock { $0 = task }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(folder.contents == ["long.mov"])
    }

    @Test func cancelBeforeStartWritesNothing() async throws {
        let folder = TempFolder()
        let input = folder.file("clip.mov")
        try await makeClip(at: input)
        let source = try await probeVideo(input)
        let output = folder.file("clip (smol).mp4")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await compressVideo(source, plan(source, VideoOptions()), to: output) { _ in }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(folder.contents == ["clip.mov"])
    }

    /// A full disk fails the writer mid-encode: the encode must end with an error, not hang, and leave no file.
    @Test(.timeLimit(.minutes(1))) func fullDiskFailsWithoutHanging() async throws {
        let folder = TempFolder()
        let input = folder.file("long.mov")
        try await makeClip(at: input, seconds: 20, width: 1280, height: 720)
        let source = try await probeVideo(input)
        let volume = try SmallVolume(in: folder)
        defer { volume.detach() }
        let free = try volume.url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
        try Data(count: max(0, free - 100_000)).write(to: volume.url.appendingPathComponent("filler"))
        let p = plan(source, VideoOptions(preset: .bestQuality, format: .movHEVC))
        let output = volume.url.appendingPathComponent("out.mov")
        await #expect(throws: SmolError.self) { try await compressVideo(source, p, to: output) { _ in } }
        // HFS+ keeps its own hidden files (.fseventsd, .Trashes) at the root.
        #expect(try FileManager.default.contentsOfDirectory(atPath: volume.url.path).filter { !$0.hasPrefix(".") || $0.hasPrefix(".smol") } == ["filler"])
    }

    @Test func shortClipEstimateIsTheRealSize() async throws {
        let folder = TempFolder()
        let input = folder.file("clip.mov")
        try await makeClip(at: input)
        let source = try await probeVideo(input)
        let p = plan(source, VideoOptions(preset: .balanced))
        let estimate = try await sampledEstimate(source, p)
        let output = folder.file("out.mp4")
        try await compressVideo(source, p, to: output) { _ in }
        #expect(abs(Double(estimate.bytes) / Double(fileSize(output)) - 1) < 0.02)
    }

    @Test func sampledEstimateIsCloseAndCancellable() async throws {
        let folder = TempFolder()
        let input = folder.file("clip.mov")
        try await makeClip(at: input, seconds: 12)
        let source = try await probeVideo(input)
        let p = plan(source, VideoOptions(preset: .balanced))
        let estimate = try await sampledEstimate(source, p)
        let output = folder.file("out.mp4")
        try await compressVideo(source, p, to: output) { _ in }
        #expect(abs(Double(estimate.bytes) / Double(fileSize(output)) - 1) < 0.5, "estimate \(estimate.bytes), real \(fileSize(output))")

        let start = Date()
        let task = Task { try await sampledEstimate(source, p) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Date().timeIntervalSince(start) < 3)  // a full sample takes longer; loose for slow CI runners
    }

    /// At 2 fps every 0.25 s window holds one keyframe and nothing else, so the samples say nothing about the rest.
    @Test func keyframeOnlySamplesFallBackToTheQuickEstimate() async throws {
        let folder = TempFolder()
        let input = folder.file("slow.mov")
        try await makeClip(at: input, seconds: 12, fps: 2, audio: false)
        let source = try await probeVideo(input)
        let p = plan(source, VideoOptions(preset: .balanced))
        #expect(try await sampledEstimate(source, p) == quickEstimate(source, p))
    }

    @Test func bitratePlansEstimateWithoutEncoding() async throws {
        let source = video(1920, 1080)
        let p = plan(source, VideoOptions(preset: .tiny))
        #expect(try await sampledEstimate(source, p) == quickEstimate(source, p))
    }
}
