import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import os

private let log = Logger(subsystem: "io.github.rgurov.smol", category: "app")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private var windows: Set<NSWindow> = []
    private(set) var sessions: [NSWindow: CompressSession] = [:]
    /// Sessions whose window closed and that are still removing their partial files. Quitting waits for them.
    private var stopping = 0
    private var quitWhenStopped = false
    private var receivedFiles = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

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
        if let folder = UserDefaults.standard.string(forKey: "e2e") {
            return E2E.run(URL(fileURLWithPath: folder), app: self)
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

    /// Quitting cancels every encode and quits again once each has removed its partial file.
    /// Not `.terminateLater`: the main actor doesn't run while AppKit waits for that reply.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        sessions.values.forEach(stop)
        sessions.removeAll()
        guard stopping > 0 else { return .terminateNow }
        quitWhenStopped = true
        return .terminateCancel
    }

    private func stop(_ session: CompressSession) {
        stopping += 1
        Task {
            await session.stop()
            stopping -= 1
            if stopping == 0, quitWhenStopped { NSApp.terminate(nil) }
        }
    }

    #if DEBUG
    func applicationWillTerminate(_ notification: Notification) { E2E.report() }
    #endif

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows.remove(window)
        // Closing the window mid-encode stops the encode, since the app quits after its last window.
        if let session = sessions.removeValue(forKey: window) { stop(session) }
    }

    /// Smol only posts a notification when its window isn't key, so show it even while Smol is frontmost.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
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
