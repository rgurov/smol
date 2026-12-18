import Foundation

// Presets, plans and the instant estimate: pure functions, no I/O.

/// The preset's own quality and size limit, for the Advanced controls to show before the user overrides them.
/// Choosing a preset sets the format picker to `format`; the user may change it afterwards.
/// Tiny and Fit under encode to a bitrate, so their `quality` is only the slider's starting point; moving the
/// slider switches them to constant quality (see `plan`).
public func videoDefaults(for preset: Preset) -> (format: VideoFormat, quality: Double, resolution: VideoResolution) {
    switch preset {
    case .bestQuality: (.mp4HEVC, 0.80, .original)
    case .balanced: (.mp4HEVC, 0.65, .original)
    case .small: (.mp4HEVC, 0.50, .p1080)
    case .tiny: (.mp4H264, 0.50, .p720)
    case .fitUnder: (.mp4H264, 0.50, .original)
    }
}

/// The preset's own quality and size limit, for the Advanced controls to show before the user overrides them.
/// Choosing a preset sets the format picker to `format`; the user may change it afterwards.
public func photoDefaults(for preset: Preset) -> (format: PhotoFormat, quality: Double, longEdge: PhotoLongEdge) {
    switch preset {
    case .bestQuality: (.original, 0.85, .original)
    case .balanced: (.heic, 0.70, .original)
    case .small: (.jpeg, 0.70, .px2048)
    case .tiny: (.jpeg, 0.60, .px1280)
    case .fitUnder: (.jpeg, 0.75, .original)
    }
}

let tinyVideoBitrate = 1_000_000
/// Short-side sizes Fit under steps down through until the bitrate buys enough bits per pixel.
let fitUnderSteps = [1080, 720, 540]

/// Maps a source and the user's options to encoder settings. Pure.
/// A quality override always means constant quality, also for Tiny and Fit under, which then drop their bitrate
/// and their size target. A resolution override replaces the preset's limit; Fit under may still step below it.
public func plan(_ source: VideoSource, _ options: VideoOptions) -> VideoPlan {
    let defaults = videoDefaults(for: options.preset)
    let codec: VideoCodec = options.format == .mp4H264 ? .h264 : .hevc
    let container: VideoContainer = options.format == .movHEVC ? .mov : .mp4
    let limit = (options.resolution ?? defaults.resolution).rawValue
    var result = VideoPlan(codec: codec, container: container, outputSize: fit(source.pixelSize, shortSide: limit),
                           rate: .quality(options.quality ?? defaults.quality), fileExtension: container == .mov ? "mov" : "mp4")
    guard options.quality == nil else { return result }
    switch options.preset {
    case .tiny:
        result.rate = .bitrate(tinyVideoBitrate)
    case .fitUnder(let bytes):
        // Never above the source's own bitrate, or a file already under the limit grows up to it.
        let bps = min(fitUnderBitrate(bytes: bytes, duration: source.duration, audioBitrate: source.audioBitrate),
                      source.videoBitrate > 0 ? source.videoBitrate : .max)
        let minBitsPerPixel = codec == .h264 ? 0.05 : 0.02
        let candidates = [result.outputSize] + fitUnderSteps.map { fit(source.pixelSize, shortSide: limit == 0 ? $0 : min(limit, $0)) }
        // A source already under its share keeps its size; frame rates above 30 don't force a smaller frame.
        let fitsAlready = source.videoBitrate > 0 && bps == source.videoBitrate
        let fps = min(source.frameRate, 30)
        result.outputSize = fitsAlready ? candidates[0]
            : candidates.first { Double(bps) / (Double($0.width * $0.height) * fps) >= minBitsPerPixel } ?? candidates.last!
        result.rate = .bitrate(bps)
        result.fitUnderBytes = bytes
    default:
        break
    }
    return result
}

/// Video bits per second that land a file of `duration` seconds under `bytes`, after the audio's share.
func fitUnderBitrate(bytes: Int64, duration: Double, audioBitrate: Int) -> Int {
    let margin = duration >= 15 ? 0.90 : 0.85
    // shortcut: audio is passed through, so a target smaller than the audio alone overshoots; re-encode audio if that bites.
    // Clamped to 1 TB first, so an absurd target can't overflow Int.
    return max(64_000, Int(min(max(Double(bytes), 0), 1e12) * 8 * margin / max(duration, 0.1)) - audioBitrate)
}

/// The single Fit under retry: scale the bitrate by how far the first pass overshot; H.264 also drops one size
/// because it ignores data-rate caps. The bitrate never drops below 64 kbps. `nil` when the file fits, the plan
/// has no target, or the retry would change nothing.
func fitUnderRetry(_ plan: VideoPlan, source: VideoSource, actualBytes: Int64) -> VideoPlan? {
    guard let target = plan.fitUnderBytes, actualBytes > target, case .bitrate(let bps) = plan.rate else { return nil }
    var retry = plan
    retry.rate = .bitrate(max(64_000, Int(Double(bps) * Double(target) / Double(actualBytes) * 0.95)))
    if plan.codec == .h264, let step = fitUnderSteps.first(where: { $0 < min(plan.outputSize.width, plan.outputSize.height) }) {
        retry.outputSize = fit(source.pixelSize, shortSide: step)
    }
    retry.fitUnderBytes = nil
    guard retry.rate != plan.rate || retry.outputSize != plan.outputSize else { return nil }
    return retry
}

/// Scales `size` so its short side is at most `shortSide` (0 = no limit), never up, to even dimensions.
func fit(_ size: PixelSize, shortSide: Int) -> PixelSize {
    let short = min(size.width, size.height)
    let scale = shortSide > 0 && short > shortSide ? Double(shortSide) / Double(short) : 1
    func even(_ side: Int) -> Int { max(2, Int((Double(side) * scale).rounded()) & ~1) }
    return PixelSize(width: even(size.width), height: even(size.height))
}

/// Maps a source and the user's options to encoder settings. Pure.
public func plan(_ source: PhotoSource, _ options: PhotoOptions) -> PhotoPlan {
    let defaults = photoDefaults(for: options.preset)
    let format: PhotoFormat = switch options.format {
    case .original: [PhotoFormat.jpeg, .heic, .png].first { photoType($0) == source.typeIdentifier } ?? .jpeg
    default: options.format
    }
    let limit = (options.longEdge ?? defaults.longEdge).rawValue
    let fitUnderBytes: Int64? = if case .fitUnder(let bytes) = options.preset { bytes } else { nil }
    return PhotoPlan(typeIdentifier: photoType(format), quality: options.quality ?? defaults.quality,
                     maxLongEdge: limit > 0 && limit < source.pixelSize.longEdge ? limit : nil,
                     fitUnderBytes: fitUnderBytes, fileExtension: format == .jpeg ? "jpg" : format.rawValue)
}

private func photoType(_ format: PhotoFormat) -> String {
    switch format {
    case .jpeg, .original: "public.jpeg"
    case .heic: "public.heic"
    case .png: "public.png"
    }
}

extension PixelSize {
    var longEdge: Int { max(width, height) }
    var pixels: Int { width * height }
}

/// HEVC bits per pixel at a constant quality: the geometric mean of a camera-like clip and a screen recording,
/// measured at the presets' qualities with a 4 s keyframe interval (MeasureTests). Content moves real values
/// about 3x either way, which is why `sampledEstimate` replaces this. Interpolated log-linearly between rows.
private let hevcBitsPerPixel: [(quality: Double, bpp: Double)] = [(0.50, 0.0058), (0.65, 0.0084), (0.80, 0.026)]

func bitsPerPixel(quality: Double, codec: VideoCodec) -> Double {
    let rows = hevcBitsPerPixel
    let upper = rows.firstIndex { $0.quality >= quality } ?? rows.count - 1
    let (a, b) = (rows[max(upper - 1, 0)], rows[max(upper, 1)])
    let bpp = a.bpp * pow(b.bpp / a.bpp, (quality - a.quality) / (b.quality - a.quality))
    // shortcut: H.264 needs 1.2-2.7x HEVC's bits at the same quality in the prototype; one factor until measured per content.
    return codec == .h264 ? bpp * 2 : bpp
}

/// Instant estimate from a bits-per-pixel table. Pure. Shown until `sampledEstimate` returns.
/// Bitrate plans (Tiny, Fit under) are exact: bitrate times duration.
public func quickEstimate(_ source: VideoSource, _ plan: VideoPlan) -> Estimate {
    let pixelRate = Double(plan.outputSize.pixels) * source.frameRate
    let videoBitrate: Double = switch plan.rate {
    case .bitrate(let bps): Double(bps)
    case .quality(let q): bitsPerPixel(quality: q, codec: plan.codec) * pixelRate
    }
    return Estimate(bytes: Int64((videoBitrate + Double(source.audioBitrate)) * source.duration / 8),
                    seconds: max(1, source.duration * pixelRate / 480e6))
}

/// `clip.mov` -> `clip (smol).mp4`, then `clip (smol 2).mp4` and so on. Pure apart from `exists`, which by default
/// counts a symlink as taken even when it points nowhere, because the move into place can't replace it.
public func outputURL(for source: URL, fileExtension: String, in folder: URL? = nil,
                      exists: (URL) -> Bool = { (try? FileManager.default.attributesOfItem(atPath: $0.path)) != nil }) -> URL {
    let directory = folder ?? source.deletingLastPathComponent()
    let base = source.deletingPathExtension().lastPathComponent
    for n in 1... {
        let url = directory.appendingPathComponent(n == 1 ? "\(base) (smol)" : "\(base) (smol \(n))").appendingPathExtension(fileExtension)
        if !exists(url) { return url }
    }
    fatalError("unreachable")
}
