import AppKit
import os

private let log = Logger(subsystem: "io.github.rgurov.smol", category: "quick-action")

/// The Finder Quick Action. It has no UI: it hands the selected files to Smol.app and finishes.
final class ActionRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        // Only the task below touches the request after this point, and it finishes the request once.
        nonisolated(unsafe) let providers = (context.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        nonisolated(unsafe) let context = context
        Task {
            var urls: [URL] = []
            for provider in providers {
                // Finder doesn't always register public.file-url, so also try the file's own type, which yields its URL.
                let types = ["public.file-url"] + provider.registeredTypeIdentifiers
                log.notice("attachment types: \(provider.registeredTypeIdentifiers, privacy: .public)")
                for type in types where provider.hasItemConformingToTypeIdentifier(type) {
                    if let url = await fileURL(from: provider, type: type) {
                        urls.append(url)
                        break
                    }
                }
            }
            log.notice("loaded \(urls.count, privacy: .public) of \(providers.count, privacy: .public) attachments")
            guard !urls.isEmpty else {
                context.cancelRequest(withError: CocoaError(.fileReadUnknown))
                return
            }
            // Smol.app/Contents/PlugIns/QuickAction.appex -> Smol.app
            let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            do {
                _ = try await NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                context.completeRequest(returningItems: nil)
            } catch {
                log.error("handoff failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
                context.cancelRequest(withError: error)
            }
        }
    }
}

private func fileURL(from provider: NSItemProvider, type: String) async -> URL? {
    nonisolated(unsafe) let provider = provider
    return await withCheckedContinuation { continuation in
        // shortcut: loadItem is deprecated in the macOS 27 SDK but is what hands Finder's file URLs to action extensions.
        provider.loadItem(forTypeIdentifier: type) { item, _ in
            let url: URL? = switch item {
            case let url as URL: url
            case let data as Data: URL(dataRepresentation: data, relativeTo: nil)
            case let path as String: URL(fileURLWithPath: path)
            default: nil
            }
            continuation.resume(returning: url?.isFileURL == true ? url : nil)
        }
    }
}
