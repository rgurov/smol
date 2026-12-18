import AppKit
import SwiftUI
import os

private let log = Logger(subsystem: "io.github.rgurov.smol", category: "app")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var windows: Set<NSWindow> = []
    private var receivedFiles = false

    func application(_ application: NSApplication, open urls: [URL]) {
        log.notice("open call with \(urls.count, privacy: .public) URLs: \(urls.map(\.path), privacy: .public)")
        receivedFiles = true
        show("Smol", List(urls, id: \.self) { Text($0.path) }.frame(minWidth: 480, minHeight: 200))
        log.notice("window opened with \(urls.count, privacy: .public) URLs")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        log.notice("did finish launching, received files: \(self.receivedFiles, privacy: .public)")
        if !receivedFiles {
            show("Welcome to Smol", Text("Select videos or photos in Finder, then choose Quick Actions > Compress with Smol.").padding(40))
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow { windows.remove(window) }
    }

    private func show(_ title: String, _ view: some View) {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows.insert(window)
        NSApp.activate()
    }
}
