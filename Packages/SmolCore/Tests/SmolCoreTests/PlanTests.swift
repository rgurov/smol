import Foundation
import Testing
@testable import SmolCore

func video(_ width: Int, _ height: Int, duration: Double = 60, fps: Double = 30, audio: Int = 128_000) -> VideoSource {
    VideoSource(url: URL(fileURLWithPath: "/tmp/clip.mov"), fileSize: 100_000_000, pixelSize: PixelSize(width: width, height: height),
                duration: duration, frameRate: fps, videoBitrate: 10_000_000, audioBitrate: audio, isTenBit: false)
}

func photo(_ width: Int, _ height: Int, type: String = "public.jpeg") -> PhotoSource {
    PhotoSource(url: URL(fileURLWithPath: "/tmp/photo.jpg"), fileSize: 3_000_000, pixelSize: PixelSize(width: width, height: height), typeIdentifier: type)
}

let presets: [Preset] = [.bestQuality, .balanced, .small, .tiny, .fitUnder(bytes: 25_000_000)]

@Suite struct VideoPlanTests {
    @Test(arguments: presets, VideoFormat.allCases)
    func formatPicksCodecAndContainer(preset: Preset, format: VideoFormat) {
        let p = plan(video(1920, 1080), VideoOptions(preset: preset, format: format))
        #expect(p.codec == (format == .mp4H264 ? .h264 : .hevc))
        #expect(p.container == (format == .movHEVC ? .mov : .mp4))
        #expect(p.fileExtension == (format == .movHEVC ? "mov" : "mp4"))
        #expect(p.outputSize.width <= 1920 && p.outputSize.height <= 1080)
    }

    @Test func qualityPresetsUseTheirQualityAndLimit() {
        let src = video(3840, 2160)
        #expect(plan(src, VideoOptions(preset: .bestQuality)).rate == .quality(0.80))
        #expect(plan(src, VideoOptions(preset: .bestQuality)).outputSize == PixelSize(width: 3840, height: 2160))
        #expect(plan(src, VideoOptions(preset: .balanced)).rate == .quality(0.65))
        #expect(plan(src, VideoOptions(preset: .balanced)).outputSize == PixelSize(width: 3840, height: 2160))
        #expect(plan(src, VideoOptions(preset: .small)).rate == .quality(0.50))
        #expect(plan(src, VideoOptions(preset: .small)).outputSize == PixelSize(width: 1920, height: 1080))
    }

    @Test func tinyIsOneMegabitAt720p() {
        let p = plan(video(1920, 1080), VideoOptions(preset: .tiny, format: .mp4H264))
        #expect(p.rate == .bitrate(1_000_000))
        #expect(p.outputSize == PixelSize(width: 1280, height: 720))
        #expect(p.fitUnderBytes == nil)
    }

    @Test func limitAppliesToTheShortSideOfAPortraitFrame() {
        #expect(plan(video(1080, 1920), VideoOptions(preset: .tiny)).outputSize == PixelSize(width: 720, height: 1280))
    }

    @Test(arguments: presets)
    func neverUpscales(preset: Preset) {
        let p = plan(video(320, 240), VideoOptions(preset: preset, resolution: .p1080))
        #expect(p.outputSize == PixelSize(width: 320, height: 240))
    }

    @Test func oddSizesRoundDownToEven() {
        #expect(plan(video(321, 241), VideoOptions(preset: .balanced)).outputSize == PixelSize(width: 320, height: 240))
        #expect(plan(video(1919, 1081), VideoOptions(preset: .small, resolution: .p720)).outputSize.width % 2 == 0)
    }

    @Test func overridesReplaceThePresetsOwn() {
        let src = video(3840, 2160)
        let p = plan(src, VideoOptions(preset: .bestQuality, quality: 0.3, resolution: .p480))
        #expect(p.rate == .quality(0.3))
        #expect(p.outputSize == PixelSize(width: 852, height: 480))
        #expect(plan(src, VideoOptions(preset: .small, resolution: .original)).outputSize == PixelSize(width: 3840, height: 2160))
    }

    @Test func qualityOverrideTurnsBitratePresetsIntoConstantQuality() {
        let tiny = plan(video(1920, 1080), VideoOptions(preset: .tiny, quality: 0.4))
        #expect(tiny.rate == .quality(0.4))
        let fit = plan(video(1920, 1080), VideoOptions(preset: .fitUnder(bytes: 10_000_000), quality: 0.4))
        #expect(fit.rate == .quality(0.4))
        #expect(fit.fitUnderBytes == nil)
    }

    @Test func fitUnderNeverAimsAboveTheSourceBitrate() {
        var src = video(1920, 1080)
        src.videoBitrate = 500_000
        let p = plan(src, VideoOptions(preset: .fitUnder(bytes: 25_000_000)))
        #expect(p.rate == .bitrate(500_000))
        #expect(p.fitUnderBytes == 25_000_000)
    }

    @Test func fitUnderKeepsTheSizeOfAScreenRecordingThatAlreadyFits() {
        var src = video(2560, 1600, duration: 20, fps: 60)
        src.videoBitrate = 1_500_000
        let p = plan(src, VideoOptions(preset: .fitUnder(bytes: 8_000_000), format: .mp4H264))
        #expect(p.outputSize == PixelSize(width: 2560, height: 1600))
    }

    @Test func fitUnderBitrateLeavesRoomForAudioAndMargin() {
        // 25 MB over 60 s with 128 kbps audio: 25e6 * 8 * 0.90 / 60 - 128k.
        #expect(fitUnderBitrate(bytes: 25_000_000, duration: 60, audioBitrate: 128_000) == 2_872_000)
        // Clips under 15 s keep a wider margin.
        #expect(fitUnderBitrate(bytes: 10_000_000, duration: 10, audioBitrate: 0) == 6_800_000)
    }

    @Test func hugeFitUnderTargetDoesNotOverflow() {
        var src = video(1920, 1080, duration: 0.5)
        src.videoBitrate = 0  // unknown, so nothing caps the target's bitrate
        let p = plan(src, VideoOptions(preset: .fitUnder(bytes: .max)))
        #expect(p.rate == .bitrate(Int(1e12 * 8 * 0.85 / 0.5) - 128_000))
        #expect(quickEstimate(src, p).bytes > 0)
    }

    @Test func fitUnderStepsDownUntilTheBitrateBuysEnoughBitsPerPixel() {
        let src = video(3840, 2160, duration: 60)
        // 25 MB / 60 s ≈ 2.87 Mbps: H.264 needs 0.05 bpp, which 1280x720@30 (2.76 Mbps) meets.
        let h264 = plan(src, VideoOptions(preset: .fitUnder(bytes: 25_000_000), format: .mp4H264))
        #expect(h264.rate == .bitrate(2_872_000))
        #expect(h264.outputSize == PixelSize(width: 1280, height: 720))
        #expect(h264.fitUnderBytes == 25_000_000)
        // HEVC needs only 0.02 bpp, which 1920x1080@30 (1.24 Mbps) meets.
        #expect(plan(src, VideoOptions(preset: .fitUnder(bytes: 25_000_000), format: .mp4HEVC)).outputSize == PixelSize(width: 1920, height: 1080))
        // A target too small for any size ends at the smallest step.
        #expect(plan(src, VideoOptions(preset: .fitUnder(bytes: 1_000_000), format: .mp4H264)).outputSize == PixelSize(width: 960, height: 540))
    }

    @Test func fitUnderRetriesOnceWithAScaledBitrate() throws {
        let src = video(1920, 1080, duration: 60)
        let first = plan(src, VideoOptions(preset: .fitUnder(bytes: 25_000_000), format: .mp4H264))
        #expect(fitUnderRetry(first, source: src, actualBytes: 24_000_000) == nil)
        let retry = try #require(fitUnderRetry(first, source: src, actualBytes: 30_000_000))
        #expect(retry.rate == .bitrate(Int(2_872_000.0 * 25 / 30 * 0.95)))
        #expect(retry.outputSize.height < first.outputSize.height)
        #expect(fitUnderRetry(retry, source: src, actualBytes: 30_000_000) == nil)
        let hevc = plan(src, VideoOptions(preset: .fitUnder(bytes: 25_000_000), format: .mp4HEVC))
        #expect(try #require(fitUnderRetry(hevc, source: src, actualBytes: 30_000_000)).outputSize == hevc.outputSize)
    }

    @Test func fitUnderRetryStopsAtTheFloorBitrate() throws {
        let src = video(1920, 1080, duration: 60)
        var first = plan(src, VideoOptions(preset: .fitUnder(bytes: 1_000_000), format: .mp4HEVC))
        first.rate = .bitrate(100_000)
        #expect(try #require(fitUnderRetry(first, source: src, actualBytes: 10_000_000)).rate == .bitrate(64_000))
        first.rate = .bitrate(64_000)
        #expect(fitUnderRetry(first, source: src, actualBytes: 10_000_000) == nil)
    }

    @Test func defaultsPickTheirFormat() {
        #expect(videoDefaults(for: .bestQuality).format == .mp4HEVC)
        #expect(videoDefaults(for: .balanced).format == .mp4HEVC)
        #expect(videoDefaults(for: .small).format == .mp4HEVC)
        #expect(videoDefaults(for: .tiny).format == .mp4H264)
        #expect(videoDefaults(for: .fitUnder(bytes: 1)).format == .mp4H264)
    }
}

@Suite struct EstimateTests {
    @Test func bitratePresetsAreExact() {
        let src = video(1920, 1080, duration: 60, audio: 128_000)
        let tiny = quickEstimate(src, plan(src, VideoOptions(preset: .tiny)))
        #expect(tiny.bytes == Int64((1_000_000 + 128_000) * 60 / 8))
        let fit = quickEstimate(src, plan(src, VideoOptions(preset: .fitUnder(bytes: 25_000_000))))
        #expect(fit.bytes == Int64((2_872_000 + 128_000) * 60 / 8))
        #expect(fit.bytes <= 25_000_000)
    }

    @Test(arguments: [video(1920, 1080), video(3840, 2160), video(1080, 1920, fps: 60)])
    func qualityPresetsShrinkInOrder(src: VideoSource) {
        let sizes = [Preset.bestQuality, .balanced, .small].map { quickEstimate(src, plan(src, VideoOptions(preset: $0))).bytes }
        #expect(sizes == sizes.sorted(by: >))
        #expect(Set(sizes).count == sizes.count)
    }

    @Test func timeScalesWithOutputPixelsAndHasAFloor() {
        let src = video(3840, 2160, duration: 60)
        let best = quickEstimate(src, plan(src, VideoOptions(preset: .bestQuality)))
        #expect(abs(best.seconds - 60 * 3840 * 2160 * 30 / 480e6) < 0.001)
        #expect(quickEstimate(video(320, 240, duration: 2), plan(video(320, 240, duration: 2), VideoOptions())).seconds == 1)
    }
}

@Suite struct PhotoPlanTests {
    @Test func presetsMapToFormatQualityAndEdge() {
        let src = photo(4032, 3024)
        #expect(plan(src, PhotoOptions(preset: .bestQuality, format: .original)) ==
                PhotoPlan(typeIdentifier: "public.jpeg", quality: 0.85, maxLongEdge: nil, fitUnderBytes: nil, fileExtension: "jpg"))
        #expect(plan(src, PhotoOptions(preset: .balanced, format: .heic)) ==
                PhotoPlan(typeIdentifier: "public.heic", quality: 0.70, maxLongEdge: nil, fitUnderBytes: nil, fileExtension: "heic"))
        #expect(plan(src, PhotoOptions(preset: .small, format: .jpeg)) ==
                PhotoPlan(typeIdentifier: "public.jpeg", quality: 0.70, maxLongEdge: 2048, fitUnderBytes: nil, fileExtension: "jpg"))
        #expect(plan(src, PhotoOptions(preset: .tiny, format: .jpeg)) ==
                PhotoPlan(typeIdentifier: "public.jpeg", quality: 0.60, maxLongEdge: 1280, fitUnderBytes: nil, fileExtension: "jpg"))
        #expect(plan(src, PhotoOptions(preset: .fitUnder(bytes: 500_000), format: .jpeg)) ==
                PhotoPlan(typeIdentifier: "public.jpeg", quality: 0.75, maxLongEdge: nil, fitUnderBytes: 500_000, fileExtension: "jpg"))
    }

    @Test(arguments: presets, PhotoFormat.allCases)
    func everyPresetAndFormatGivesAWritableType(preset: Preset, format: PhotoFormat) {
        let p = plan(photo(4032, 3024, type: "public.heic"), PhotoOptions(preset: preset, format: format))
        #expect(["public.jpeg", "public.heic", "public.png"].contains(p.typeIdentifier))
        #expect(p.fileExtension == ["public.jpeg": "jpg", "public.heic": "heic", "public.png": "png"][p.typeIdentifier])
        #expect(p.fitUnderBytes == (preset == .fitUnder(bytes: 25_000_000) ? 25_000_000 : nil))
    }

    @Test(arguments: [("public.jpeg", "public.jpeg"), ("public.heic", "public.heic"), ("public.png", "public.png"),
                      ("public.tiff", "public.jpeg"), ("com.compuserve.gif", "public.jpeg")])
    func originalFormatKeepsJPEGHEICAndPNG(source: String, output: String) {
        #expect(plan(photo(100, 100, type: source), PhotoOptions(format: .original)).typeIdentifier == output)
    }

    @Test func neverUpscalesAndOverridesWin() {
        #expect(plan(photo(1000, 800), PhotoOptions(preset: .small, format: .jpeg)).maxLongEdge == nil)
        #expect(plan(photo(800, 3000), PhotoOptions(preset: .small, format: .jpeg)).maxLongEdge == 2048)
        let p = plan(photo(4032, 3024), PhotoOptions(preset: .tiny, format: .jpeg, quality: 0.9, longEdge: .px4096))
        #expect(p.quality == 0.9)
        #expect(p.maxLongEdge == nil)
        #expect(plan(photo(4032, 3024), PhotoOptions(preset: .bestQuality, longEdge: .px2048)).maxLongEdge == 2048)
    }
}

@Suite struct OutputNamingTests {
    let source = URL(fileURLWithPath: "/Users/me/Movies/clip.mov")

    @Test func noCollision() {
        #expect(outputURL(for: source, fileExtension: "mov", exists: { _ in false }).path == "/Users/me/Movies/clip (smol).mov")
    }

    @Test func oneCollision() {
        let taken: Set<String> = ["/Users/me/Movies/clip (smol).mp4"]
        #expect(outputURL(for: source, fileExtension: "mp4", exists: { taken.contains($0.path) }).path == "/Users/me/Movies/clip (smol 2).mp4")
    }

    @Test func severalCollisions() {
        let taken: Set<String> = ["/Users/me/Movies/clip (smol).mp4", "/Users/me/Movies/clip (smol 2).mp4", "/Users/me/Movies/clip (smol 3).mp4"]
        #expect(outputURL(for: source, fileExtension: "mp4", exists: { taken.contains($0.path) }).path == "/Users/me/Movies/clip (smol 4).mp4")
    }

    @Test func extensionChangeIsItsOwnName() {
        let taken: Set<String> = ["/Users/me/Movies/clip (smol).mov"]
        #expect(outputURL(for: source, fileExtension: "mp4", exists: { taken.contains($0.path) }).path == "/Users/me/Movies/clip (smol).mp4")
    }

    @Test func folderOverride() {
        let folder = URL(fileURLWithPath: "/Users/me/Desktop", isDirectory: true)
        #expect(outputURL(for: source, fileExtension: "mp4", in: folder, exists: { _ in false }).path == "/Users/me/Desktop/clip (smol).mp4")
    }

    @Test func danglingSymlinkTakesTheName() throws {
        let folder = TempFolder()
        try FileManager.default.createSymbolicLink(atPath: folder.file("clip (smol).mp4").path, withDestinationPath: "/nonexistent/target")
        #expect(outputURL(for: folder.file("clip.mov"), fileExtension: "mp4").lastPathComponent == "clip (smol 2).mp4")
    }

    @Test func namesWithDotsAndSpaces() {
        let src = URL(fileURLWithPath: "/tmp/my trip.2025.mov")
        #expect(outputURL(for: src, fileExtension: "mp4", exists: { _ in false }).lastPathComponent == "my trip.2025 (smol).mp4")
    }
}
