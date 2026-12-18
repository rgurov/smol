import Foundation

// The public surface the app calls. Bodies are stubs until SmolCore is implemented; every signature
// here is the contract between SmolCore and the app.

/// Reads a file at the trust boundary and returns what it is, or a readable error.
public func probe(_ url: URL) async throws(SmolError) -> MediaSource {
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

/// Encodes one video to `destination`. Reports progress 0...1. On cancel or failure removes the partial file.
public func compressVideo(_ source: VideoSource, _ plan: VideoPlan, to destination: URL, progress: @Sendable @escaping (Double) -> Void) async throws {
    fatalError("Not implemented")
}

/// Encodes one photo to `destination`, keeping metadata and dates. Returns the bytes written.
public func compressPhoto(_ source: PhotoSource, _ plan: PhotoPlan, to destination: URL) async throws -> Int64 {
    fatalError("Not implemented")
}
