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
    /// Encodes stopped by a closed window or a quit, still removing their partial files. Quitting waits for them.
    private var stopping: [Task<Void, Never>] = []
    private var receivedFiles = false
    private weak var welcome: NSWindow?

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
            welcome = show("Smol", WelcomeView { [weak self] in
                guard let urls = Self.chooseFiles() else { return }
                self?.openCompressWindow(urls)
            })
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitting cancels every encode and exits once each has removed its partial file.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        sessions.values.forEach(stop)
        sessions.removeAll()
        guard !stopping.isEmpty else { return .terminateNow }
        let tasks = stopping
        Task {
            for task in tasks { await task.value }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Probing, estimating and encoding all leave files or tasks behind, so every session is stopped and waited for.
    private func stop(_ session: CompressSession) {
        stopping.append(Task { await session.stop() })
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
        // Weak, because the window holds this view: a strong capture would keep every closed window alive.
        let window = show("Smol", CompressView(session: session) { [weak session] in session?.window?.close() })
        session.window = window
        sessions[window] = session
        session.start()
        // Files that arrive while the welcome window is open replace it, so quitting after the last window still works.
        // Closed only now, so the app never has zero windows and quits.
        welcome?.close()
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
