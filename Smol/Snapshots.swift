#if DEBUG
import AppKit
import SmolCore
import SwiftUI

/// Renders every window state offscreen to PNG, light and dark: `Smol -snapshot <folder>`.
/// Builds sessions by hand, so it never calls into SmolCore.
@MainActor
enum Snapshots {
    static func render(to folder: URL) {
        selfCheck()
        print("App menu:", NSApp.mainMenu?.items.first?.submenu?.items.map(\.title) ?? [])
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, AnyView)] = [
            ("welcome", AnyView(WelcomeView {})),
            ("configure-video", compress(singleVideo)),
            ("configure-photos-warning", compress(photosWarning)),
            ("configure-mixed-advanced", compress(mixedAdvanced)),
            ("compressing-mixed", compress(compressing)),
            ("finished-one-failed", compress(finished)),
            ("unsupported-file", compress(unsupported)),
            ("compressing-long", compress(longBatch)),
        ]
        for (name, view) in states {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                write(view, appearance, to: folder.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }
        checkResize()
    }

    /// Opening Advanced must grow the window, the way `AppDelegate.show` builds it.
    private static func checkResize() {
        let session = singleVideo
        let window = NSWindow(contentViewController: NSHostingController(rootView: CompressView(session: session) {}))
        RunLoop.main.run(until: .now + 0.3)
        let before = window.frame.height
        session.expanded = [.video]
        RunLoop.main.run(until: .now + 0.5)
        print("Window height \(before) -> \(window.frame.height) after opening Advanced")
        assert(window.frame.height > before)
    }

    private static func write(_ view: AnyView, _ appearance: NSAppearance.Name, to url: URL) {
        let controller = NSHostingController(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentViewController: controller)
        window.appearance = NSAppearance(named: appearance)
        RunLoop.main.run(until: .now + 0.3)
        controller.view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: .now + 0.2)
        let view = controller.view
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: url)
        print(url.lastPathComponent, view.bounds.size)
    }

    private static func compress(_ session: CompressSession) -> AnyView {
        AnyView(CompressView(session: session) {})
    }

    // MARK: Hand-made state

    private static func video(_ name: String, _ megabytes: Int64, _ width: Int, _ height: Int, _ duration: Double) -> MediaSource {
        .video(VideoSource(
            URL(fileURLWithPath: "/Users/me/Movies/\(name)"), fileSize: megabytes * 1_000_000,
            pixelSize: PixelSize(width: width, height: height), duration: duration, frameRate: 30,
            videoBitrate: 20_000_000, audioBitrate: 128_000, isTenBit: false
        ))
    }

    private static func photo(_ name: String, _ kilobytes: Int64, _ width: Int, _ height: Int) -> MediaSource {
        .photo(PhotoSource(
            URL(fileURLWithPath: "/Users/me/Pictures/\(name)"), fileSize: kilobytes * 1_000,
            pixelSize: PixelSize(width: width, height: height), typeIdentifier: "public.jpeg"
        ))
    }

    private static func item(_ source: MediaSource, _ state: ItemState = .pending) -> Item {
        let url = switch source {
        case .video(let video): video.url
        case .photo(let photo): photo.url
        }
        return Item(url: url, source: source, state: state)
    }

    private static let videoSettings = VideoSettings(format: .mp4HEVC, presetQuality: 0.6, presetLimit: .p1080)
    private static let photoSettings = PhotoSettings(format: .heic, presetQuality: 0.7, presetLimit: .px4096)

    private static var singleVideo: CompressSession {
        CompressSession(
            items: [item(video("Beach day with the kids, July 2026.mov", 412, 3840, 2160, 92))],
            phase: .configuring, videos: videoSettings,
            videoEstimate: .ready(Totals(bytes: 42_000_000, seconds: 64))
        )
    }

    private static var photosWarning: CompressSession {
        CompressSession(
            items: [
                item(photo("IMG_2041.jpeg", 812, 4032, 3024)),
                item(photo("IMG_2042.jpeg", 790, 4032, 3024)),
                item(photo("IMG_2043.jpeg", 845, 3024, 4032)),
            ],
            phase: .configuring, photos: photoSettings,
            photoEstimate: .ready(Totals(bytes: 2_610_000, seconds: 2))
        )
    }

    private static var mixedAdvanced: CompressSession {
        var videos = videoSettings
        videos.choice = .fitUnder
        var photos = photoSettings
        photos.format = .jpeg
        photos.quality = 0.4
        return CompressSession(
            items: [
                item(video("Interview.mov", 1_240, 1920, 1080, 754)),
                item(video("Drone.mp4", 380, 3840, 2160, 41)),
                item(photo("Poster.png", 6_400, 3000, 4000)),
            ],
            phase: .configuring, videos: videos, photos: photos, expanded: [.video, .photo],
            videoEstimate: .ready(Totals(bytes: 50_000_000, seconds: 210)),
            photoEstimate: .ready(Totals(bytes: 1_100_000, seconds: 1))
        )
    }

    private static var compressing: CompressSession {
        CompressSession(
            items: [
                item(video("Interview.mov", 1_240, 1920, 1080, 754), .done(output: URL(fileURLWithPath: "/tmp/Interview (smol).mp4"), before: 1_240_000_000, after: 268_000_000)),
                item(video("Drone.mp4", 380, 3840, 2160, 41), .running(progress: 0.42)),
                item(photo("IMG_2041.jpeg", 812, 4032, 3024)),
                item(photo("IMG_2042.jpeg", 790, 4032, 3024)),
            ],
            phase: .compressing, remaining: 95
        )
    }

    private static var finished: CompressSession {
        CompressSession(
            items: [
                item(video("Interview.mov", 1_240, 1920, 1080, 754), .done(output: URL(fileURLWithPath: "/tmp/Interview (smol).mp4"), before: 1_240_000_000, after: 268_000_000)),
                item(video("Drone.mp4", 380, 3840, 2160, 41), .failed(SmolError.unreadable(fileName: "Drone.mp4").message)),
                item(video("Screen recording.mov", 4, 2560, 1600, 12), .done(output: URL(fileURLWithPath: "/tmp/Screen recording (smol).mp4"), before: 3_940_000, after: 4_940_000)),
                item(photo("IMG_2041.jpeg", 812, 4032, 3024), .done(output: URL(fileURLWithPath: "/tmp/IMG_2041 (smol).heic"), before: 812_000, after: 296_000)),
                item(photo("IMG_2042.jpeg", 790, 4032, 3024), .skipped),
            ],
            phase: .finished
        )
    }

    private static var longBatch: CompressSession {
        CompressSession(
            items: (1...25).map { item(photo("IMG_\(3000 + $0).jpeg", 800, 4032, 3024), $0 < 9 ? .done(output: URL(fileURLWithPath: "/tmp/x"), before: 800_000, after: 300_000) : $0 == 9 ? .running(progress: 0) : .pending) },
            phase: .compressing, remaining: 40
        )
    }

    private static var unsupported: CompressSession {
        CompressSession(
            items: [Item(url: URL(fileURLWithPath: "/Users/me/Documents/Quarterly report.pdf"), state: .failed(SmolError.unsupportedFormat(fileName: "Quarterly report.pdf").message))],
            phase: .configuring
        )
    }

    // MARK: Self-check of app-side arithmetic

    private static func selfCheck() {
        assert(Format.percent(100, 22) == "−78%")
        assert(Format.percent(100, 112) == "+12%")
        assert(CompressSession.smoothedRemaining(previous: nil, progress: 0.25, elapsed: 10) == 30)
        assert(CompressSession.smoothedRemaining(previous: 40, progress: 0.25, elapsed: 10) == 38)
        assert(CompressSession.smoothedRemaining(previous: nil, progress: 0.005, elapsed: 10) == nil)
        assert(compressing.overallProgress > 0.8 && compressing.overallProgress < 0.95)
        var settings = photoSettings
        settings.choice = .fitUnder
        settings.fitUnder = 300
        settings.unit = .kb
        assert(settings.preset == .fitUnder(bytes: 300_000))
        print("Self-check passed")
    }
}
#endif
