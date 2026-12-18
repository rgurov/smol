import AVFoundation
import ImageIO
import Testing
@testable import SmolCore

/// Real numbers on real files, for the README. Off by default; run it alone:
/// `SMOL_MEASURE_FIXTURES=/path/to/fixtures swift test --filter Measure`
/// The folder holds `cam_1080_iphoneT.mov`, `screen_2560x1600_60.mov`, `cam_hlg10_1080.mov`, `photo_12mp.jpg` and `screenshot.png`.
private let fixtures = ProcessInfo.processInfo.environment["SMOL_MEASURE_FIXTURES"].map { URL(fileURLWithPath: $0, isDirectory: true) }

@Suite(.serialized, .enabled(if: fixtures != nil)) struct Measure {
    private func megabytes(_ bytes: Int64) -> String { String(format: "%.2f MB", Double(bytes) / 1e6) }
    private func error(_ estimate: Int64, _ real: Int64) -> String { String(format: "%+.0f%%", (Double(estimate) / Double(real) - 1) * 100) }

    @Test func videoPresets() async throws {
        let folder = TempFolder()
        var rows = ["| Clip | Preset | Format | Input | Quick est. | Sampled est. (time) | Real | Quick err | Sampled err | Encode time |",
                    "|---|---|---|---|---|---|---|---|---|---|"]
        for (name, fitUnder) in [("cam_1080_iphoneT.mov", Int64(10_000_000)), ("screen_2560x1600_60.mov", Int64(2_000_000))] {
            let source = try await probeVideo(fixtures!.appendingPathComponent(name))
            for (label, preset) in [("Best", Preset.bestQuality), ("Balanced", .balanced), ("Small", .small), ("Tiny", .tiny),
                                    ("Fit under \(megabytes(fitUnder))", .fitUnder(bytes: fitUnder))] {
                let format = videoDefaults(for: preset).format
                let p = plan(source, VideoOptions(preset: preset, format: format))
                let quick = quickEstimate(source, p)
                var start = Date()
                let sampled = try await sampledEstimate(source, p)
                let sampleTime = Date().timeIntervalSince(start)
                let output = folder.file("\(name)-\(label).\(p.fileExtension)")
                start = Date()
                try await compressVideo(source, p, to: output) { _ in }
                let encodeTime = Date().timeIntervalSince(start)
                let real = fileSize(output)
                rows.append("| \(name) | \(label) | \(format.rawValue) \(p.outputSize.width)x\(p.outputSize.height) | \(megabytes(source.fileSize)) | \(megabytes(quick.bytes)) | "
                            + "\(megabytes(sampled.bytes)) (\(String(format: "%.1f s", sampleTime))) | \(megabytes(real)) | \(error(quick.bytes, real)) | "
                            + "\(error(sampled.bytes, real)) | \(String(format: "%.1f s", encodeTime)) |")
                if preset == .balanced { #expect(abs(Double(sampled.bytes) / Double(real) - 1) <= 0.30, "\(name) Balanced") }
                if case .fitUnder(let bytes) = preset { #expect(real <= bytes, "\(name) Fit under") }
            }
        }
        print(rows.joined(separator: "\n"))
    }

    @Test func tenBitDetection() async throws {
        #expect(try await probeVideo(fixtures!.appendingPathComponent("cam_hlg10_1080.mov")).isTenBit)
        #expect(try await !probeVideo(fixtures!.appendingPathComponent("cam_1080_iphoneT.mov")).isTenBit)
    }

    @Test func hdrBecomesMain10HEVCOrSDRH264() async throws {
        let folder = TempFolder()
        let source = try await probeVideo(fixtures!.appendingPathComponent("cam_hlg10_1080.mov"))
        for format in [VideoFormat.mp4HEVC, .mp4H264] {
            let output = folder.file("hlg-\(format.rawValue).mp4")
            try await compressVideo(source, plan(source, VideoOptions(preset: .small, format: format)), to: output) { _ in }
            let track = try #require(try await AVURLAsset(url: output).loadTracks(withMediaType: .video).first)
            let description = try #require(try await track.load(.formatDescriptions).first)
            let extensions = CMFormatDescriptionGetExtensions(description) as? [CFString: Any] ?? [:]
            let transfer = extensions[kCMFormatDescriptionExtension_TransferFunction] as? String
            if format == .mp4HEVC {
                #expect(try await probeVideo(output).isTenBit)
                #expect(transfer == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
            } else {
                #expect(transfer == kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String)
                #expect(extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String == kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String)
            }
        }
    }

    @Test func videoKeepsDateLocationAudioAndRotation() async throws {
        let folder = TempFolder()
        let input = fixtures!.appendingPathComponent("cam_1080_iphoneT.mov")
        let source = try await probeVideo(input)
        let sourceDate = try await AVURLAsset(url: input).load(.creationDate)?.load(.dateValue)
        #expect(sourceDate != nil)
        for format in [VideoFormat.mp4HEVC, .movHEVC] {
            let output = folder.file("cam.\(format == .movHEVC ? "mov" : "mp4")")
            let p = plan(source, VideoOptions(preset: .small, format: format))
            try await compressVideo(source, p, to: output) { _ in }
            let asset = AVURLAsset(url: output)
            #expect(try await asset.load(.creationDate)?.load(.dateValue) == sourceDate, "\(format)")
            let metadata = try await asset.load(.metadata)
            #expect(metadata.contains { $0.commonKey == .commonKeyLocation || $0.identifier == .quickTimeMetadataLocationISO6709 }, "\(format) location")
            let played = try await Played(output)
            #expect(played.displayed == CGSize(width: source.pixelSize.width, height: source.pixelSize.height))
            #expect(played.audioTracks == 1)
        }
    }

    @Test func photoKeepsGPSAndColorProfileThroughAResize() async throws {
        let folder = TempFolder()
        guard case .photo(let source) = try await probe(fixtures!.appendingPathComponent("photo_12mp.jpg")) else { Issue.record("not a photo"); return }
        let output = folder.file("small.jpg")
        _ = try await compressPhoto(source, plan(source, PhotoOptions(preset: .small, format: .jpeg)), to: output)
        let props = imageProperties(output)
        #expect(props[kCGImagePropertyGPSDictionary] != nil)
        #expect(props[kCGImagePropertyProfileName] as? String == "Display P3")
        #expect(props[kCGImagePropertyOrientation] as? Int == 1)
        #expect(props[kCGImagePropertyPixelWidth] as? Int == 1536 && props[kCGImagePropertyPixelHeight] as? Int == 2048)
    }

    @Test func photoPresets() async throws {
        let folder = TempFolder()
        var rows = ["| Image | Preset | Format | Input | Estimate (time) | Real | Error | Encode time |", "|---|---|---|---|---|---|---|---|"]
        for (name, fitUnder) in [("photo_12mp.jpg", Int64(500_000)), ("screenshot.png", Int64(200_000))] {
            guard case .photo(let source) = try await probe(fixtures!.appendingPathComponent(name)) else { Issue.record("not a photo"); return }
            for (label, preset) in [("Best", Preset.bestQuality), ("Balanced", .balanced), ("Small", .small), ("Tiny", .tiny),
                                    ("Fit under \(fitUnder / 1000) KB", .fitUnder(bytes: fitUnder))] {
                let options = PhotoOptions(preset: preset, format: photoDefaults(for: preset).format)
                let p = plan(source, options)
                var start = Date()
                let estimated = try await estimate([source], options)
                let estimateTime = Date().timeIntervalSince(start)
                start = Date()
                let real = try await compressPhoto(source, p, to: folder.file("\(name)-\(label).\(p.fileExtension)"))
                let encodeTime = Date().timeIntervalSince(start)
                rows.append("| \(name) | \(label) | \(p.fileExtension) | \(megabytes(source.fileSize)) | \(megabytes(estimated.bytes)) "
                            + "(\(String(format: "%.2f s", estimateTime))) | \(megabytes(real)) | \(error(estimated.bytes, real)) | \(String(format: "%.2f s", encodeTime)) |")
                #expect(abs(Double(estimated.bytes) / Double(real) - 1) <= 0.10)
                if case .fitUnder(let bytes) = preset { #expect(real <= bytes) }
            }
        }
        print(rows.joined(separator: "\n"))
    }
}
