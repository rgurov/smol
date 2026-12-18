import Foundation

// The public surface the app calls. Bodies are stubs until SmolCore is implemented; every signature
// here is the contract between SmolCore and the app.

/// Reads a file at the trust boundary and returns what it is, or a readable error.
public func probe(_ url: URL) async throws(SmolError) -> MediaSource {
    fatalError("Not implemented")
}

/// Maps a source and the user's options to encoder settings. Pure.
public func plan(_ source: VideoSource, _ options: VideoOptions) -> VideoPlan {
    fatalError("Not implemented")
}

/// Maps a source and the user's options to encoder settings. Pure.
public func plan(_ source: PhotoSource, _ options: PhotoOptions) -> PhotoPlan {
    fatalError("Not implemented")
}

/// The preset's own quality and size limit, for the Advanced controls to show before the user overrides them.
/// Choosing a preset sets the format picker to `format`; the user may change it afterwards.
public func videoDefaults(for preset: Preset) -> (format: VideoFormat, quality: Double, resolution: VideoResolution) {
    fatalError("Not implemented")
}

/// The preset's own quality and size limit, for the Advanced controls to show before the user overrides them.
/// Choosing a preset sets the format picker to `format`; the user may change it afterwards.
public func photoDefaults(for preset: Preset) -> (format: PhotoFormat, quality: Double, longEdge: PhotoLongEdge) {
    fatalError("Not implemented")
}

/// Instant estimate from a bits-per-pixel table. Pure. Shown until `sampledEstimate` returns.
public func quickEstimate(_ source: VideoSource, _ plan: VideoPlan) -> Estimate {
    fatalError("Not implemented")
}

/// Encodes short windows of the source in the background and extrapolates. Cancellable.
public func sampledEstimate(_ source: VideoSource, _ plan: VideoPlan) async throws -> Estimate {
    fatalError("Not implemented")
}

/// Encodes in memory (sampling up to 10 photos for large batches) and returns the real total.
public func estimate(_ sources: [PhotoSource], _ options: PhotoOptions) async throws -> Estimate {
    fatalError("Not implemented")
}

/// `clip.mov` -> `clip (smol).mp4`, then `clip (smol 2).mp4` and so on. Pure apart from `exists`.
public func outputURL(for source: URL, fileExtension: String, in folder: URL? = nil, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
    fatalError("Not implemented")
}

/// Encodes one video to `destination`. Reports progress 0...1. On cancel or failure removes the partial file.
public func compressVideo(_ source: VideoSource, _ plan: VideoPlan, to destination: URL, progress: @Sendable @escaping (Double) -> Void) async throws {
    fatalError("Not implemented")
}

/// Encodes one photo to `destination`, keeping metadata and dates. Returns the bytes written.
public func compressPhoto(_ source: PhotoSource, _ plan: PhotoPlan, to destination: URL) async throws -> Int64 {
    fatalError("Not implemented")
}
