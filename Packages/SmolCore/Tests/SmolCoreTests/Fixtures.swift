import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// A fresh empty folder, removed when the test's scope ends.
final class TempFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("smol-tests-\(UUID().uuidString)", isDirectory: true)
    init() { try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ name: String) -> URL { url.appendingPathComponent(name) }
    var contents: [String] { (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [] }
}

/// A stored image whose top-left quadrant is red and the rest blue, plus a gradient and grain so quality matters.
func makeImage(width: Int, height: Int, grain: Int = 24) -> CGImage {
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    var seed: UInt32 = 12345
    for y in 0..<height {
        for x in 0..<width {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Int(seed >> 24) % (grain + 1) - grain / 2
            let shade = 40 + 120 * (x + y) / (width + height) + noise
            let red = x < width / 2 && y < height / 2
            let i = (y * width + x) * 4
            pixels[i] = UInt8(clamping: red ? 200 + noise : shade / 3)
            pixels[i + 1] = UInt8(clamping: shade / 2)
            pixels[i + 2] = UInt8(clamping: red ? shade / 3 : 200 + noise)
        }
    }
    let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    return context.makeImage()!
}

let fixtureDate = "2021:05:04 12:34:56"

/// Writes `image` as `type` with an EXIF date and an orientation tag.
func writeImage(_ image: CGImage, to url: URL, type: String = "public.jpeg", orientation: Int = 1) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
    let props: [CFString: Any] = [kCGImagePropertyOrientation: orientation,
                                  kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: fixtureDate],
                                  kCGImageDestinationLossyCompressionQuality: 0.9]
    CGImageDestinationAddImage(destination, image, props as CFDictionary)
    precondition(CGImageDestinationFinalize(destination))
}

/// Writes several frames into one file: an animated GIF or a multi-page TIFF.
func writeFrames(to url: URL, type: String, count: Int = 3) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, count, nil)!
    for _ in 0..<count { CGImageDestinationAddImage(destination, makeImage(width: 64, height: 48), nil) }
    precondition(CGImageDestinationFinalize(destination))
}

/// The RGB of the pixel at a relative position of an image file, as displayed after its orientation tag.
func displayedColor(_ url: URL, x: Double, y: Double) -> (r: Int, g: Int, b: Int) {
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceThumbnailMaxPixelSize: 256]
    let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)!
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // Draw so that the requested point (top-left origin) lands on the single pixel.
    let (w, h) = (Double(image.width), Double(image.height))
    context.draw(image, in: CGRect(x: -x * w, y: -(1 - y) * h + 1, width: w, height: h))
    return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
}

/// The gray level of a video's first frame at a relative position, as displayed.
func firstFrameGray(_ url: URL, x: Double, y: Double) async throws -> Int {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.appliesPreferredTrackTransform = true
    let image = try await generator.image(at: .zero).image
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let (w, h) = (Double(image.width), Double(image.height))
    context.draw(image, in: CGRect(x: -x * w, y: -(1 - y) * h + 1, width: w, height: h))
    return Int(pixel[1])
}

func imageProperties(_ url: URL) -> [CFString: Any] {
    CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil) as! [CFString: Any]
}

func fileSize(_ url: URL) -> Int64 {
    (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? -1
}

/// Writes an H.264 .mov with moving stripes and, optionally, a mono AAC sine. `rotated` stores it with a
/// quarter-turn transform, the way phones store portrait video; `transform` stores any other.
func makeClip(at url: URL, seconds: Double = 2, width: Int = 320, height: Int = 240, fps: Double = 30, rotated: Bool = false,
              transform: CGAffineTransform? = nil, audio: Bool = true, pcmAudio: Bool = false) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
    video.expectsMediaDataInRealTime = false
    if rotated { video.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0) }
    if let transform { video.transform = transform }
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
    writer.add(video)
    var description = AudioStreamBasicDescription(mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
                                                  mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                                  mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    // `pcmAudio` stores the samples as they are, the way some cameras write MOV.
    let sound = pcmAudio ? AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
        : AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                                                                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000])
    sound.expectsMediaDataInRealTime = false
    if audio { writer.add(sound) }
    precondition(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    let frames = Int(seconds * Double(fps)), audioSamples = audio ? Int(seconds * 44_100) : 0
    var frame = 0, audioSample = 0
    // Feed whichever input is ready: the writer interleaves, so either may wait for the other.
    while frame < frames || audioSample < audioSamples {
        if frame < frames && video.isReadyForMoreMediaData {
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            let base = CVPixelBufferGetBaseAddress(buffer!)!, stride = CVPixelBufferGetBytesPerRow(buffer!)
            for y in 0..<height { memset(base + y * stride, Int32((y * 3 + frame * 5) & 0xFF), width * 4) }
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            precondition(adaptor.append(buffer!, withPresentationTime: CMTime(seconds: Double(frame) / fps, preferredTimescale: 600)))
            frame += 1
            if frame == frames { video.markAsFinished() }
        } else if audioSample < audioSamples && sound.isReadyForMoreMediaData {
            let count = min(1024, audioSamples - audioSample)
            let samples = (0..<count).map { Int16(sin(Double(audioSample + $0) * 2 * .pi * 440 / 44_100) * 8000) }
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil, customBlockSource: nil,
                                               offsetToData: 0, dataLength: count * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
            samples.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: count * 2) }
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: count,
                                                                 presentationTimeStamp: CMTime(value: CMTimeValue(audioSample), timescale: 44_100),
                                                                 packetDescriptions: nil, sampleBufferOut: &sample)
            precondition(sound.append(sample!))
            audioSample += count
            if audioSample == audioSamples { sound.markAsFinished() }  // the writer holds video back until audio ends
        } else {
            try await Task.sleep(for: .milliseconds(1))
        }
    }
    await writer.finishWriting()
    precondition(writer.status == .completed, "\(String(describing: writer.error))")
}

/// A 1 MB HFS+ disk image mounted inside `folder`, for filling up.
struct SmallVolume {
    let url: URL

    init(in folder: TempFolder) throws {
        url = folder.file("volume")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let image = folder.file("small.dmg")
        try Self.hdiutil("create", "-quiet", "-size", "1m", "-fs", "HFS+", "-volname", "smol-test", image.path)
        try Self.hdiutil("attach", "-quiet", "-nobrowse", "-mountpoint", url.path, image.path)
    }

    func detach() { try? Self.hdiutil("detach", "-quiet", "-force", url.path) }

    private static func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
