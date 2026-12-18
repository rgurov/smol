#if DEBUG
import AppKit
import SmolCore

/// Drives one real compress window from the command line, the way Finder and the Compress button do:
/// `Smol -e2e <folder> [-preset fitUnder] [-fitUnder 10] [-videoFormat movHEVC] [-photoFormat png] [-cancelAt 0.2]`.
/// Opens every file in the folder through `application(_:open:)`, waits for the sampled estimates, presses
/// Compress, prints one line per file and quits. With `-cancelAt` it closes the window once a file passes that progress.
@MainActor
enum E2E {
    private static var session: CompressSession?
    private static var estimates: [URL: Int64] = [:]

    static func run(_ folder: URL, app: AppDelegate) {
        setlinebuf(stdout)
        let defaults = UserDefaults.standard
        let urls = try! FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter { !$0.lastPathComponent.contains("(smol") }  // a rerun in the same folder skips the last outputs
            .sorted { $0.path < $1.path }
        app.application(NSApp, open: urls)
        let (window, session) = app.sessions.first!
        self.session = session
        Task {
            while session.phase == .loading { await tick() }
            if let preset = defaults.string(forKey: "preset").flatMap(PresetChoice.init) {
                session.choosePreset(preset, for: .video)
                session.choosePreset(preset, for: .photo)
            }
            if defaults.double(forKey: "fitUnder") > 0 {
                session.videos.fitUnder = defaults.double(forKey: "fitUnder")
                session.photos.fitUnder = defaults.double(forKey: "fitUnder")
            }
            if let format = defaults.string(forKey: "videoFormat").flatMap(VideoFormat.init) { session.videos.format = format }
            if let format = defaults.string(forKey: "photoFormat").flatMap(PhotoFormat.init) { session.photos.format = format }
            await session.waitForEstimates()
            if !session.videoSources.isEmpty { print("videos:", session.videos.choice, session.videos.format, "input", Format.bytes(session.videoInput), "estimate", describe(session.videoEstimate, session.videoInput)) }
            if !session.photoSources.isEmpty { print("photos:", session.photos.choice, session.photos.format, "input", Format.bytes(session.photoInput), "estimate", describe(session.photoEstimate, session.photoInput)) }
            for item in session.items {
                switch item.source {
                case .video(let video): estimates[item.url] = try? await sampledEstimate(video, plan(video, session.videos.options)).bytes
                case .photo(let photo): estimates[item.url] = try? await estimate([photo], session.photos.options).bytes
                case nil: break
                }
            }
            let unwritable = session.unwritableFolders
            guard unwritable.isEmpty else {
                print("not writable, Compress would ask for a folder:", unwritable.map(\.path).sorted())
                return NSApp.terminate(nil)
            }
            session.compress()
            print("compressing")
            let cancelAt = defaults.double(forKey: "cancelAt")
            while session.phase != .finished {
                if cancelAt > 0, session.items.contains(where: { if case .running(let p) = $0.state { p >= cancelAt } else { false } }) {
                    let partial = try? FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".") }
                    print("closing the window at \(cancelAt) progress, partial files now:", partial ?? [])
                    return window.close()
                }
                await tick()
            }
            print("finished, quitting")
            NSApp.terminate(nil)
        }
    }

    /// Called from `applicationWillTerminate`, after every session has stopped.
    static func report() {
        guard let session else { return }
        print("phase:", session.phase)
        for item in session.items {
            let estimate = estimates[item.url].map { "≈ \(Format.bytes($0))" } ?? "-"
            switch item.state {
            case .done(let output, let before, let after):
                print("\(item.name) | \(output.path) | \(Format.change(before, after)) | est \(estimate) | \(item.status)")
            default:
                print("\(item.name) | - | \(Format.bytes(item.fileSize)) | est \(estimate) | \(item.state)")
            }
        }
    }

    private static func describe(_ state: EstimateState, _ input: Int64) -> String {
        guard case .ready(let totals) = state else { return "\(state)" }
        return "≈ \(Format.bytes(totals.bytes)) (\(Format.percent(input, totals.bytes)))\(totals.bytes >= input ? " · warns not smaller" : "")"
    }

    private static func tick() async { try? await Task.sleep(for: .milliseconds(50)) }
}
#endif
