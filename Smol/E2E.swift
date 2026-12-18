#if DEBUG
import AppKit
import SmolCore

/// Drives one real compress window from the command line, the way Finder and the Compress button do:
/// `Smol -e2e <folder> [-preset fitUnder] [-fitUnder 10] [-videoFormat movHEVC] [-photoFormat png] [-closeAt 0.2 | -quitAt 0.2]
/// [-stopWhileEstimating close|quit]`.
/// Opens every file in the folder through `application(_:open:)`, waits for the sampled estimates, presses
/// Compress, prints one line per file and quits. `-closeAt` closes the window and `-quitAt` quits once a file
/// passes that progress, both from the run loop the way a click or Cmd-Q arrives. `-stopWhileEstimating` does
/// the same while the sampled video estimate is still encoding, before Compress.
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
            if let how = defaults.string(forKey: "stopWhileEstimating") {
                // Past the estimate's 0.5 s debounce, so its sample encodes are running.
                try? await Task.sleep(for: .seconds(1))
                let samples = try? FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory()).filter { $0.hasPrefix("smol-estimate-") }
                print("\(how == "close" ? "closing the window" : "quitting") while estimating, sample folders now:", samples ?? [])
                if how == "close" { window.perform(#selector(NSWindow.performClose(_:)), with: nil, afterDelay: 0) }
                else { quit() }
                return
            }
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
                return quit()
            }
            session.compress()
            print("compressing")
            let (closeAt, quitAt) = (defaults.double(forKey: "closeAt"), defaults.double(forKey: "quitAt"))
            let stopAt = max(closeAt, quitAt)
            while session.phase != .finished {
                if stopAt > 0, session.items.contains(where: { if case .running(let p) = $0.state { p >= stopAt } else { false } }) {
                    let partial = try? FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".") }
                    print("\(closeAt > 0 ? "closing the window" : "quitting") at \(stopAt) progress, partial files now:", partial ?? [])
                    if closeAt > 0 { window.perform(#selector(NSWindow.performClose(_:)), with: nil, afterDelay: 0) }
                    else { quit() }
                    return
                }
                await tick()
            }
            print("finished, quitting")
            quit()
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

    /// Quits from the run loop, the way Cmd-Q arrives. Called inside this task, `terminate` would hold the main
    /// actor while AppKit waits for the sessions' stop tasks, which need it.
    private static func quit() { NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0) }

    private static func tick() async { try? await Task.sleep(for: .milliseconds(50)) }
}
#endif
