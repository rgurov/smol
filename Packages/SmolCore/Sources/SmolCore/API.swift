import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Reads a file at the trust boundary and returns what it is, or a readable error.
/// A type Smol has no reader for is `.unsupportedFormat`; a file of a readable type that fails to open is `.unreadable`.
public func probe(_ url: URL) async throws(SmolError) -> MediaSource {
    let name = url.lastPathComponent
    guard let values = try? url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey, .isReadableKey]), values.isReadable == true else {
        throw .unreadable(fileName: name)
    }
    let type = values.contentType ?? .data
    let size = Int64(values.fileSize ?? 0)
    if type.conforms(to: .image) {
        let readable = (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).compactMap { UTType($0) }
        guard readable.contains(where: type.conforms) else { throw .unsupportedFormat(fileName: name) }
        return .photo(try probePhoto(url, fileSize: size))
    }
    if type.conforms(to: .audiovisualContent) {
        guard AVURLAsset.audiovisualTypes().compactMap({ UTType($0.rawValue) }).contains(where: type.conforms) else {
            throw .unsupportedFormat(fileName: name)
        }
        return .video(try await probeVideo(url, fileSize: size))
    }
    throw .unsupportedFormat(fileName: name)
}

/// Runs `body` and maps any failure other than cancellation to a `SmolError` naming `source`.
func failingAs<T>(_ source: URL, _ body: () async throws -> T) async throws -> T {
    do {
        return try await body()
    } catch let error as SmolError {
        throw error
    } catch is CancellationError {
        throw CancellationError()
    } catch {
        throw SmolError.encodingFailed(fileName: source.lastPathComponent, reason: error.localizedDescription)
    }
}

/// Writes through a hidden temp file beside `destination`, then moves it into place, so a crash never leaves a
/// half file under the final name. Never overwrites, and removes the temp file when anything fails.
func writeThenMove(to destination: URL, _ write: (URL) async throws -> Void) async throws {
    let folder = destination.deletingLastPathComponent()
    guard FileManager.default.isWritableFile(atPath: folder.path) else { throw SmolError.destinationNotWritable(folder: folder.lastPathComponent) }
    // A fixed-length name: one built from a long source name can pass the 255-byte file name limit.
    let temp = folder.appendingPathComponent(".smol-\(UUID().uuidString).\(destination.pathExtension)")
    do {
        try await write(temp)
        // A cancel that lands during the last write step must not leave an output behind.
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: temp, to: destination)
    } catch CocoaError.fileWriteFileExists {
        try? FileManager.default.removeItem(at: temp)
        throw SmolError.encodingFailed(fileName: destination.lastPathComponent, reason: "A file with that name already exists.")
    } catch {
        try? FileManager.default.removeItem(at: temp)
        throw error
    }
}
