import AVFoundation
import os
import VideoToolbox

func probeVideo(_ url: URL, fileSize: Int64) async throws(SmolError) -> VideoSource {
    let name = url.lastPathComponent
    do {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw SmolError.unsupportedFormat(fileName: name) }
        let duration = try await asset.load(.duration).seconds
        let (natural, transform, frameRate, dataRate, formats, decodable) = try await track.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate, .formatDescriptions, .isDecodable)
        guard decodable else { throw SmolError.unsupportedFormat(fileName: name) }
        let audioRate = try await asset.loadTracks(withMediaType: .audio).first?.load(.estimatedDataRate) ?? 0
        return try videoSource(url, fileSize: fileSize, duration: duration, natural: natural, transform: transform, frameRate: frameRate,
                               dataRate: dataRate, audioRate: audioRate, isTenBit: formats.contains(where: isTenBit))
    } catch let error as SmolError {
        throw error
    } catch {
        throw .unreadable(fileName: name)
    }
}

/// Checks what AVFoundation loaded from the file, which can be NaN, infinite or absurd. A duration or displayed size
/// that isn't a real one rejects the file; a bad frame rate becomes 30 and a bad data rate 0 (unknown).
func videoSource(_ url: URL, fileSize: Int64, duration: Double, natural: CGSize, transform: CGAffineTransform, frameRate: Float,
                 dataRate: Float, audioRate: Float, isTenBit: Bool) throws(SmolError) -> VideoSource {
    let shown = CGRect(origin: .zero, size: natural).applying(transform)
    guard duration > 0, duration <= 1e6, (2...100_000).contains(natural.width), (2...100_000).contains(natural.height),
          (2...100_000).contains(shown.width), (2...100_000).contains(shown.height) else {
        throw .unreadable(fileName: url.lastPathComponent)
    }
    func bitsPerSecond(_ rate: Float) -> Int { rate.isFinite && rate > 0 ? Int(min(rate, 1e12)) : 0 }
    return VideoSource(url: url, fileSize: fileSize, pixelSize: PixelSize(width: Int(shown.width.rounded()), height: Int(shown.height.rounded())),
                       duration: duration, frameRate: frameRate > 0 && frameRate <= 1000 ? Double(frameRate) : 30,
                       videoBitrate: bitsPerSecond(dataRate), audioBitrate: bitsPerSecond(audioRate), isTenBit: isTenBit)
}

/// HDR transfer functions only exist at 10 bits and more, so they count even when the bit depth isn't tagged.
private func isTenBit(_ format: CMFormatDescription) -> Bool {
    let extensions = CMFormatDescriptionGetExtensions(format) as? [CFString: Any] ?? [:]
    if let bits = extensions[kCMFormatDescriptionExtension_BitsPerComponent] as? Int, bits > 8 { return true }
    let transfer = extensions[kCMFormatDescriptionExtension_TransferFunction] as? String
    return transfer == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String
        || transfer == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String
}

/// Encodes one video to `destination`. Reports progress 0...1. On cancel or failure removes the partial file.
/// Cancelling the calling task throws `CancellationError`; every other failure is a `SmolError`.
public func compressVideo(_ source: VideoSource, _ plan: VideoPlan, to destination: URL, progress: @Sendable @escaping (Double) -> Void) async throws {
    try await failingAs(source.url) {
        try await writeThenMove(to: destination) { temp in
            try await encodeVideo(source, plan, to: temp, progress: progress)
            let bytes = (try FileManager.default.attributesOfItem(atPath: temp.path)[.size] as? NSNumber)?.int64Value ?? 0
            guard let retry = fitUnderRetry(plan, source: source, actualBytes: bytes) else { return }
            try FileManager.default.removeItem(at: temp)
            // shortcut: progress restarts from 0 on this rare second pass; scale both passes if users notice.
            try await encodeVideo(source, retry, to: temp, progress: progress)
        }
    }
}

/// Encodes short windows of the source in the background and extrapolates. Cancellable.
/// 16 windows of 0.25 s; keyframes are counted apart because each window starts with one while the full encode
/// has one every 4 s. Clips under 8 s are encoded whole. Bitrate plans need no sampling: they return `quickEstimate`.
public func sampledEstimate(_ source: VideoSource, _ plan: VideoPlan) async throws -> Estimate {
    let quick = quickEstimate(source, plan)
    guard case .quality = plan.rate else { return quick }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("smol-estimate-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    return try await failingAs(source.url) {
        if source.duration < 8 {
            let url = folder.appendingPathComponent("whole.\(plan.fileExtension)")
            let start = Date()
            try await encodeVideo(source, plan, to: url)
            let bytes = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            return Estimate(bytes: bytes, seconds: Date().timeIntervalSince(start))
        }
        var keyframes: [Int] = [], others: [Int] = []
        for i in 0..<16 {
            let url = folder.appendingPathComponent("\(i).\(plan.fileExtension)")
            let start = (Double(i) + 0.5) * source.duration / 16 - 0.125
            let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), duration: CMTime(seconds: 0.25, preferredTimescale: 600))
            try await encodeVideo(source, plan, range: range, audio: false, to: url)
            for frame in try await frameSizes(url) {
                if frame.isKeyframe { keyframes.append(frame.bytes) } else { others.append(frame.bytes) }
            }
        }
        func mean(_ sizes: [Int]) -> Double { sizes.isEmpty ? 0 : Double(sizes.reduce(0, +)) / Double(sizes.count) }
        let frames = (source.duration * source.frameRate).rounded()
        let keyframeCount = (source.duration / 4).rounded(.up)
        // Windows of keyframes only (a very low frame rate) say nothing about the frames between them.
        if keyframes.isEmpty || (others.isEmpty && frames > keyframeCount) { return quick }
        let video = mean(keyframes) * keyframeCount + mean(others) * max(0, frames - keyframeCount)
        let audio = Double(source.audioBitrate) * source.duration / 8
        return Estimate(bytes: Int64((video + audio) * 1.001), seconds: quick.seconds)  // 0.1% container overhead
    }
}

/// Compressed frame sizes and keyframe flags of a file's video track, read without decoding.
private func frameSizes(_ url: URL) async throws -> [(bytes: Int, isKeyframe: Bool)] {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { return [] }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
    var frames: [(Int, Bool)] = []
    while let buffer = output.copyNextSampleBuffer() {
        guard CMSampleBufferGetNumSamples(buffer) > 0 else { continue }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[CFString: Any]]
        let notSync = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
        frames.append((CMSampleBufferGetTotalSampleSize(buffer), !notSync))
    }
    return frames
}

private func videoSettings(_ plan: VideoPlan, width: Int, height: Int, scaled: Bool, frameRate: Double, tenBit: Bool) -> [String: Any] {
    // A 4 s keyframe interval instead of VideoToolbox's ~28 frames saves 25-77% of the bytes.
    var compression: [String: Any] = [AVVideoMaxKeyFrameIntervalDurationKey: 4.0, AVVideoExpectedSourceFrameRateKey: max(1, Int(frameRate.rounded()))]
    switch plan.rate {
    case .quality(let quality):
        compression[AVVideoQualityKey] = quality
    case .bitrate(let bps):
        compression[AVVideoAverageBitRateKey] = bps
        // HEVC honors a data-rate cap and H.264 ignores it; 1.5x the average never went over a Fit under target.
        if plan.codec == .hevc { compression[kVTCompressionPropertyKey_DataRateLimits as String] = [Double(bps) * 1.5 / 8, 1.0] }
    }
    var settings: [String: Any] = [AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoCompressionPropertiesKey: compression]
    switch plan.codec {
    case .h264:
        settings[AVVideoCodecKey] = AVVideoCodecType.h264
        compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        // Converts HDR and HLG sources to SDR instead of writing 8-bit video still tagged HLG.
        settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                               AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                               AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    case .hevc:
        settings[AVVideoCodecKey] = AVVideoCodecType.hevc
        compression[AVVideoProfileLevelKey] = (tenBit ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel) as String
    }
    settings[AVVideoCompressionPropertiesKey] = compression
    // Stretch, not letterbox: the size already has the displayed aspect, which a scaled transform can change.
    if scaled { settings[AVVideoScalingModeKey] = AVVideoScalingModeResize }
    return settings
}

/// Encodes `range` of the source (all of it when `nil`) to a new file at `url` with the plan's settings.
func encodeVideo(_ source: VideoSource, _ plan: VideoPlan, range: CMTimeRange? = nil, audio: Bool = true, to url: URL,
                 progress: (@Sendable (Double) -> Void)? = nil) async throws {
    let asset = AVURLAsset(url: source.url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw SmolError.unreadable(fileName: source.url.lastPathComponent) }
    let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
    let duration = try await asset.load(.duration)
    let timeRange = range ?? CMTimeRange(start: .zero, duration: duration)
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = timeRange
    let writer = try AVAssetWriter(outputURL: url, fileType: plan.container == .mov ? .mov : .mp4)
    writer.metadata = try await asset.load(.metadata)

    let tenBit = source.isTenBit && plan.codec == .hevc
    let videoOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
    videoOutput.alwaysCopiesSampleData = false
    // The plan's size is as displayed; the encoder works on stored frames, which a quarter turn swaps.
    let turned = abs(transform.b) > abs(transform.a)
    let (width, height) = turned ? (plan.outputSize.height, plan.outputSize.width) : (plan.outputSize.width, plan.outputSize.height)
    let scaled = width != Int(natural.width.rounded()) || height != Int(natural.height.rounded())
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings(plan, width: width, height: height, scaled: scaled,
                                                                                         frameRate: source.frameRate, tenBit: tenBit))
    // Keep only the turn or flip and recompute its translation for the new size: the plan's size already has any scale.
    func unit(_ value: CGFloat) -> CGFloat { value < 0 ? -1 : 1 }
    let rotation = turned ? CGAffineTransform(a: 0, b: unit(transform.b), c: unit(transform.c), d: 0, tx: 0, ty: 0)
        : CGAffineTransform(a: unit(transform.a), b: 0, c: 0, d: unit(transform.d), tx: 0, ty: 0)
    let box = CGRect(x: 0, y: 0, width: width, height: height).applying(rotation)
    videoInput.transform = rotation.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
    var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(videoOutput, videoInput)]

    if audio, let audioTrack = try await asset.loadTracks(withMediaType: .audio).first {
        let format = try await audioTrack.load(.formatDescriptions).first
        let description = format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        var output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
        var input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
        // MP4 can't carry everything a MOV can (LPCM, for one): anything but AAC is re-encoded to AAC there.
        if plan.container == .mp4 && description?.mFormatID != kAudioFormatMPEG4AAC || !writer.canAdd(input) {
            // shortcut: keeps the source rate and up to 2 channels; 5.1 sources and rates AAC rejects fail here.
            // A format that doesn't say (rate or channels 0) gets 48 kHz stereo; the writer input throws on 0.
            let rate = description?.mSampleRate ?? 0, channels = Int(description?.mChannelsPerFrame ?? 0)
            output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
            input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate > 0 && rate.isFinite ? rate : 48_000,
                AVNumberOfChannelsKey: channels > 0 ? min(2, channels) : 2, AVEncoderBitRateKey: 128_000])
        }
        pairs.append((output, input))
    }
    for (output, input) in pairs {
        input.expectsMediaDataInRealTime = false
        guard reader.canAdd(output), writer.canAdd(input) else {
            throw SmolError.encodingFailed(fileName: source.url.lastPathComponent, reason: "Its \(input.mediaType.rawValue) track can't be written as \(plan.fileExtension.uppercased()).")
        }
        reader.add(output)
        writer.add(input)
    }
    let pump = Pump(reader: reader, writer: writer, pairs: pairs)
    try await withTaskCancellationHandler {
        try await pump.run(range: timeRange, progress: progress)
    } onCancel: {
        pump.cancel()
    }
}

/// Moves samples from reader to writer. Everything but `cancelled` is touched only on `queue`, which runs one
/// `requestMediaDataWhenReady` block at a time. Cancelling, or the reader or writer failing, finishes every
/// input there, so `run` returns even when no input becomes ready again.
private final class Pump: @unchecked Sendable {
    private let reader: AVAssetReader
    private let writer: AVAssetWriter
    private let pairs: [(output: AVAssetReaderOutput, input: AVAssetWriterInput)]
    private let queue = DispatchQueue(label: "smol.video-pump")
    private let group = DispatchGroup()
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    /// True until pumping starts, so a cancel that arrives earlier finishes nothing twice.
    private var finished: [Bool]
    private var lastReport = 0.0

    init(reader: AVAssetReader, writer: AVAssetWriter, pairs: [(AVAssetReaderOutput, AVAssetWriterInput)]) {
        self.reader = reader
        self.writer = writer
        self.pairs = pairs.map { (output: $0.0, input: $0.1) }
        finished = pairs.map { _ in true }
    }

    func cancel() {
        cancelled.withLock { $0 = true }
        queue.async { self.pairs.indices.forEach(self.finish) }
    }

    func run(range: CMTimeRange, progress: (@Sendable (Double) -> Void)?) async throws {
        try Task.checkCancellation()
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: range.start)
        // AVFoundation promises no further ready callback once the writer fails, so check its status as well.
        let watch = DispatchSource.makeTimerSource(queue: queue)
        watch.setEventHandler {
            if self.reader.status == .failed || self.writer.status == .failed { self.pairs.indices.forEach(self.finish) }
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                for i in pairs.indices {
                    group.enter()
                    finished[i] = false
                    if cancelled.withLock({ $0 }) { finish(i) } else { pairs[i].input.requestMediaDataWhenReady(on: queue) { self.pump(i, range: range, progress: progress) } }
                }
                group.notify(queue: queue) { done.resume() }
                watch.schedule(deadline: .now() + 0.5, repeating: 0.5)
                watch.resume()
            }
        }
        watch.cancel()
        if cancelled.withLock({ $0 }) {
            reader.cancelReading()
            writer.cancelWriting()
            throw CancellationError()
        }
        guard reader.status != .failed, writer.status == .writing else {
            let error = reader.error ?? writer.error
            writer.cancelWriting()
            throw error ?? CocoaError(.fileWriteUnknown)
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        progress?(1)
    }

    private func pump(_ i: Int, range: CMTimeRange, progress: (@Sendable (Double) -> Void)?) {
        let (output, input) = pairs[i]
        while input.isReadyForMoreMediaData && !finished[i] {
            if cancelled.withLock({ $0 }) { return pairs.indices.forEach(finish) }
            guard let buffer = output.copyNextSampleBuffer() else { return finish(i) }
            if i == 0, let progress {
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastReport >= 0.05 {  // at most 20 updates a second
                    lastReport = now
                    let done = (CMSampleBufferGetPresentationTimeStamp(buffer) - range.start).seconds / range.duration.seconds
                    progress(min(max(done, 0), 1))
                }
            }
            if !input.append(buffer) { return pairs.indices.forEach(finish) }
        }
    }

    private func finish(_ i: Int) {
        guard !finished[i] else { return }
        finished[i] = true
        pairs[i].input.markAsFinished()
        group.leave()
    }
}
