import AppKit
import SwiftUI
import UniformTypeIdentifiers
import os

private let log = Logger(subsystem: "io.github.rgurov.smol", category: "app")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var windows: Set<NSWindow> = []
    private var sessions: [NSWindow: CompressSession] = [:]
    private var receivedFiles = false

    func application(_ application: NSApplication, open urls: [URL]) {
        log.notice("open call with \(urls.count, privacy: .public) URLs: \(urls.map(\.path), privacy: .public)")
        receivedFiles = true
        openCompressWindow(urls)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let folder = UserDefaults.standard.string(forKey: "snapshot") {
            Snapshots.render(to: URL(fileURLWithPath: folder))
            exit(0)
        }
        #endif
        log.notice("did finish launching, received files: \(self.receivedFiles, privacy: .public)")
        if !receivedFiles {
            var welcome: NSWindow?
            welcome = show("Smol", WelcomeView { [weak self] in
                guard let urls = Self.chooseFiles() else { return }
                self?.openCompressWindow(urls)
                welcome?.close()
            })
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows.remove(window)
        // Closing the window mid-encode stops the encode, since the app quits after its last window.
        sessions.removeValue(forKey: window)?.cancel()
    }

    private func openCompressWindow(_ urls: [URL]) {
        let session = CompressSession(urls: urls)
        var window: NSWindow?
        window = show("Smol", CompressView(session: session) { window?.close() })
        session.window = window
        sessions[window!] = session
        Task { await session.start() }
    }

    private static func chooseFiles() -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .image]
        panel.allowsMultipleSelection = true
        panel.prompt = "Compress"
        return panel.runModal() == .OK ? panel.urls : nil
    }

    private func show(_ title: String, _ view: some View) -> NSWindow {
        // The default sizing options already fit the window to the view. With `.preferredContentSize`,
        // the configure and welcome Forms looped on layout until AppKit threw.
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: controller)
        // Size it before centering; the hosting controller only resizes it after the first layout.
        window.setContentSize(controller.view.fittingSize)
        window.title = title
        window.styleMask.remove(.resizable)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows.insert(window)
        NSApp.activate()
        return window
    }
}
