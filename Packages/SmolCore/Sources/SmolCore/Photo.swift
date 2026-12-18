import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Types whose extra frames are animation rather than pages.
private let animatedTypes: Set<String> = ["com.compuserve.gif", "public.png", "public.heics", "org.webmproject.webp", "public.avis"]

func probePhoto(_ url: URL, fileSize: Int64) throws(SmolError) -> PhotoSource {
    let name = url.lastPathComponent
    guard let image = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(image) as String? else {
        throw .unreadable(fileName: name)
    }
    let count = CGImageSourceGetCount(image)
    if count > 1 { throw animatedTypes.contains(type) ? .animatedImage(fileName: name) : .multiPageImage(fileName: name) }
    guard count == 1, let props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
          let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0 else { throw .unreadable(fileName: name) }
    let turned = (props[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
    return PhotoSource(url: url, fileSize: fileSize, pixelSize: turned ? PixelSize(width: height, height: width) : PixelSize(width: width, height: height),
                       typeIdentifier: type)
}

/// One in-memory encode. Without `maxLongEdge` ImageIO copies the source's pixels, orientation tag and metadata.
/// With it the orientation is baked into the pixels and the metadata is copied with orientation 1.
func encodePhoto(_ image: CGImageSource, type: String, quality: Double, maxLongEdge: Int?) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return nil }
    let lossy: [CFString: Any] = type == UTType.png.identifier ? [:] : [kCGImageDestinationLossyCompressionQuality: quality]
    if let maxLongEdge {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxLongEdge]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary),
              var props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any] else { return nil }
        props[kCGImagePropertyOrientation] = 1
        props[kCGImagePropertyPixelWidth] = nil
        props[kCGImagePropertyPixelHeight] = nil
        if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            props[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = thumbnail.width
            exif[kCGImagePropertyExifPixelYDimension] = thumbnail.height
            props[kCGImagePropertyExifDictionary] = exif
        }
        CGImageDestinationAddImage(destination, thumbnail, props.merging(lossy) { $1 } as CFDictionary)
    } else {
        CGImageDestinationAddImageFromSource(destination, image, 0, lossy as CFDictionary)
    }
    return CGImageDestinationFinalize(destination) ? data as Data : nil
}

/// Finds the largest encode at or under `target`: first by quality (`quality`, then a 0.5 floor, then a
/// 3-step bisection between them), then by size at the floor quality, scaled by bytes per pixel and shrunk
/// 10% a step. `nil` when nothing fits. Lossless output (PNG) skips straight to resizing.
func fitPhoto(under target: Int64, quality: Double, longEdge: Int, lossy: Bool, encode: (_ quality: Double, _ longEdge: Int) throws -> Data) throws -> Data? {
    guard target > 0 else { return nil }
    var best: Data?
    func size(_ q: Double, _ edge: Int) throws -> Int64 {
        let data = try encode(q, edge)
        if data.count <= target, data.count > best?.count ?? -1 { best = data }
        return Int64(data.count)
    }
    let floor = lossy ? min(0.5, quality) : quality
    if lossy, try size(quality, longEdge) <= target { return best }
    let atFloor = try size(floor, longEdge)
    if atFloor <= target {
        var (lo, hi) = (floor, quality)
        for _ in 0..<(lo < hi ? 3 : 0) {
            let mid = (lo + hi) / 2
            if try size(mid, longEdge) <= target { lo = mid } else { hi = mid }
        }
        return best
    }
    var edge = Int(Double(longEdge) * (0.95 * Double(target) / Double(atFloor)).squareRoot())
    for _ in 0..<12 where edge >= 16 {
        if try size(floor, edge) <= target { return best }
        edge = edge * 9 / 10
    }
    return nil
}

/// The plan's encode of one photo, in memory.
func encodedPhoto(_ source: PhotoSource, _ plan: PhotoPlan) throws -> Data {
    let name = source.url.lastPathComponent
    guard let image = CGImageSourceCreateWithURL(source.url as CFURL, nil) else { throw SmolError.unreadable(fileName: name) }
    let sourceEdge = source.pixelSize.longEdge
    func encode(_ quality: Double, _ edge: Int) throws -> Data {
        try Task.checkCancellation()
        guard let data = encodePhoto(image, type: plan.typeIdentifier, quality: quality, maxLongEdge: edge < sourceEdge ? edge : nil) else {
            throw SmolError.encodingFailed(fileName: name, reason: "ImageIO could not encode it.")
        }
        return data
    }
    let longEdge = plan.maxLongEdge ?? sourceEdge
    guard let target = plan.fitUnderBytes else { return try encode(plan.quality, longEdge) }
    guard let data = try fitPhoto(under: target, quality: plan.quality, longEdge: longEdge, lossy: plan.typeIdentifier != UTType.png.identifier, encode: encode) else {
        throw SmolError.encodingFailed(fileName: name, reason: "It doesn't fit in \(ByteCountFormatter.string(fromByteCount: target, countStyle: .file)) even at a small size.")
    }
    return data
}

/// Encodes one photo to `destination`, keeping metadata and dates. Returns the encoded size. With `skipIfNotSmaller`,
/// an encode at least as big as the source writes nothing.
public func compressPhoto(_ source: PhotoSource, _ plan: PhotoPlan, to destination: URL, skipIfNotSmaller: Bool = false) async throws -> Int64 {
    try await failingAs(source.url) {
        let data = try encodedPhoto(source, plan)
        if skipIfNotSmaller && Int64(data.count) >= source.fileSize { return Int64(data.count) }
        try await writeThenMove(to: destination) { try data.write(to: $0) }
        let dates = try? FileManager.default.attributesOfItem(atPath: source.url.path).filter { $0.key == .creationDate || $0.key == .modificationDate }
        try? FileManager.default.setAttributes(dates ?? [:], ofItemAtPath: destination.path)
        return Int64(data.count)
    }
}

/// Encodes in memory (sampling up to 10 photos for large batches) and returns the real total.
/// A sample is spread evenly over the batch and scaled up by total pixel count.
public func estimate(_ sources: [PhotoSource], _ options: PhotoOptions) async throws -> Estimate {
    guard !sources.isEmpty else { return Estimate(bytes: 0, seconds: 0) }
    let count = min(10, sources.count)
    let sample = (0..<count).map { sources[$0 * sources.count / count] }
    let start = Date()
    var bytes = 0
    for source in sample {
        bytes += try await failingAs(source.url) { try encodedPhoto(source, plan(source, options)).count }
    }
    let scale = Double(sources.reduce(0) { $0 + $1.pixelSize.pixels }) / Double(sample.reduce(0) { $0 + $1.pixelSize.pixels })
    return Estimate(bytes: Int64(Double(bytes) * scale), seconds: Date().timeIntervalSince(start) * scale)
}
