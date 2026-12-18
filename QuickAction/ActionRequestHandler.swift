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
                let url: URL? = await withCheckedContinuation { continuation in
                    // shortcut: loadItem is deprecated in the macOS 27 SDK but is the path the prototype proved, switch to loadObject after a Finder check.
                    provider.loadItem(forTypeIdentifier: "public.file-url") { item, _ in
                        let data = item as? Data
                        continuation.resume(returning: item as? URL ?? data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
                    }
                }
                if let url { urls.append(url) }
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
