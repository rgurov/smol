import AppKit
import SmolCore
import UserNotifications

enum Phase {
    case loading, configuring, compressing, finished
}

enum ItemState: Equatable {
    case pending
    case running(progress: Double)
    case done(output: URL, before: Int64, after: Int64)
    case failed(String)
    case skipped
    case cancelled
}

struct Item: Identifiable {
    let url: URL
    /// `nil` while probing, and for files the probe rejected (their state is `.failed`).
    var source: MediaSource?
    var state = ItemState.pending

    var id: URL { url }
    var name: String { url.lastPathComponent }
    var fileSize: Int64 {
        switch source {
        case .video(let video): video.fileSize
        case .photo(let photo): photo.fileSize
        case nil: 0
        }
    }
}

/// The preset picker's tags. `Preset.fitUnder` carries a value, so it cannot tag a picker row itself.
enum PresetChoice: String, CaseIterable {
    case bestQuality, balanced, small, tiny, fitUnder
}

enum SizeUnit: Int64, CaseIterable {
    case kb = 1_000, mb = 1_000_000
}

/// One section's picks. `quality` and `limit` are the user's Advanced overrides; `nil` means the preset's own.
struct SectionSettings<Format: Hashable, Limit: Hashable>: Equatable {
    var choice = PresetChoice.balanced
    var fitUnder: Double = 25
    var unit = SizeUnit.mb
    var format: Format
    var presetQuality: Double
    var presetLimit: Limit
    var quality: Double?
    var limit: Limit?

    /// The Fit under limit in bytes, or `nil` when it is outside 1 KB to 1 TB (or not a number).
    private var limitBytes: Int64? {
        let bytes = fitUnder * Double(unit.rawValue)
        return (1e3...1e12).contains(bytes) ? Int64(bytes) : nil
    }

    /// A Fit under limit must be a sane size before anything is planned with it.
    var isValid: Bool { choice != .fitUnder || limitBytes != nil }

    var preset: Preset {
        switch choice {
        case .bestQuality: .bestQuality
        case .balanced: .balanced
        case .small: .small
        case .tiny: .tiny
        // An invalid limit is never planned with (see `isValid`); 0 only keeps this from trapping.
        case .fitUnder: .fitUnder(bytes: limitBytes ?? 0)
        }
    }

    mutating func applyPreset(format: Format, quality: Double, limit: Limit) {
        self.format = format
        presetQuality = quality
        presetLimit = limit
        self.quality = nil
        self.limit = nil
    }

    func remember(as key: String) {
        let defaults = UserDefaults.standard
        defaults.set(choice.rawValue, forKey: "\(key).preset")
        defaults.set(fitUnder, forKey: "\(key).fitUnder")
        defaults.set(unit.rawValue, forKey: "\(key).fitUnderUnit")
    }

    mutating func recall(_ key: String) {
        let defaults = UserDefaults.standard
        if let choice = defaults.string(forKey: "\(key).preset").flatMap(PresetChoice.init) { self.choice = choice }
        if defaults.double(forKey: "\(key).fitUnder") > 0 { fitUnder = defaults.double(forKey: "\(key).fitUnder") }
        if let unit = SizeUnit(rawValue: Int64(defaults.integer(forKey: "\(key).fitUnderUnit"))) { self.unit = unit }
    }
}

typealias VideoSettings = SectionSettings<VideoFormat, VideoResolution>
typealias PhotoSettings = SectionSettings<PhotoFormat, PhotoLongEdge>

extension SectionSettings where Format == VideoFormat, Limit == VideoResolution {
    var options: VideoOptions { VideoOptions(preset: preset, format: format, quality: quality, resolution: limit) }
}

extension SectionSettings where Format == PhotoFormat, Limit == PhotoLongEdge {
    var options: PhotoOptions { PhotoOptions(preset: preset, format: format, quality: quality, longEdge: limit) }
}

struct Totals: Equatable {
    var bytes: Int64 = 0
    var seconds: Double = 0

    static func + (lhs: Totals, rhs: Totals) -> Totals { Totals(bytes: lhs.bytes + rhs.bytes, seconds: lhs.seconds + rhs.seconds) }
    static func + (lhs: Totals, rhs: Estimate) -> Totals { lhs + Totals(bytes: rhs.bytes, seconds: rhs.seconds) }
}

enum EstimateState: Equatable {
    case estimating
    case ready(Totals)
    /// The photo estimate failed; the files can still be compressed.
    case unavailable
}

/// The state of one compress window, from probing the files to the result.
@Observable @MainActor
final class CompressSession {
    private(set) var phase: Phase
    private(set) var items: [Item]
    var videos: VideoSettings { didSet { if videos != oldValue { refreshVideoEstimate() } } }
    var photos: PhotoSettings { didSet { if photos != oldValue { refreshPhotoEstimate() } } }
    var expanded: Set<MediaKind>
    var skipLargerPhotos = false
    private(set) var videoEstimate: EstimateState
    private(set) var photoEstimate: EstimateState
    /// Smoothed seconds left in the whole batch, once there is enough progress to tell.
    private(set) var remaining: Double?

    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var estimateTasks: [MediaKind: Task<Void, Never>] = [:]
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var started = Date.now

    init(
        items: [Item],
        phase: Phase = .loading,
        videos: VideoSettings = VideoSettings(format: .mp4HEVC, presetQuality: 0.5, presetLimit: .original),
        photos: PhotoSettings = PhotoSettings(format: .heic, presetQuality: 0.5, presetLimit: .original),
        expanded: Set<MediaKind> = [],
        videoEstimate: EstimateState = .estimating,
        photoEstimate: EstimateState = .estimating,
        remaining: Double? = nil
    ) {
        self.items = items
        self.phase = phase
        self.videos = videos
        self.photos = photos
        self.expanded = expanded
        self.videoEstimate = videoEstimate
        self.photoEstimate = photoEstimate
        self.remaining = remaining
    }

    convenience init(urls: [URL]) {
        self.init(items: urls.map { Item(url: $0) })
    }

    var videoSources: [VideoSource] { items.compactMap { if case .video(let video) = $0.source { video } else { nil } } }
    var photoSources: [PhotoSource] { items.compactMap { if case .photo(let photo) = $0.source { photo } else { nil } } }
    var videoInput: Int64 { videoSources.reduce(0) { $0 + $1.fileSize } }
    var photoInput: Int64 { photoSources.reduce(0) { $0 + $1.fileSize } }
    var canCompress: Bool {
        phase == .configuring && items.contains { $0.source != nil }
            && (videoSources.isEmpty || videos.isValid) && (photoSources.isEmpty || photos.isValid)
    }

    /// Both sections' estimate together.
    var totalEstimate: EstimateState {
        switch (videoEstimate, photoEstimate) {
        case (.ready(let video), .ready(let photo)): .ready(video + photo)
        case (.unavailable, _), (_, .unavailable): .unavailable
        default: .estimating
        }
    }

    /// The photo estimate isn't smaller than the photos: the window warns and offers to skip them.
    var photosMayNotShrink: Bool {
        if case .ready(let estimate) = photoEstimate { estimate.bytes >= photoInput } else { false }
    }

    var outputs: [URL] { items.compactMap { if case .done(let output, _, _) = $0.state { output } else { nil } } }

    /// Before and after bytes over the files that were compressed.
    var result: (before: Int64, after: Int64) {
        items.reduce((0, 0)) { sum, item in
            if case .done(_, let before, let after) = item.state { (sum.0 + before, sum.1 + after) } else { sum }
        }
    }

    /// Batch progress weighted by input size, so a long video counts for more than a photo.
    var overallProgress: Double {
        let queued = items.filter { $0.source != nil }
        let total = queued.reduce(0) { $0 + Double($1.fileSize) }
        guard total > 0 else { return 0 }
        let done = queued.reduce(0.0) { sum, item in
            switch item.state {
            case .pending: sum
            case .running(let progress): sum + progress * Double(item.fileSize)
            case .done, .failed, .skipped, .cancelled: sum + Double(item.fileSize)
            }
        }
        return done / total
    }

    // MARK: Loading

    /// Probes the files in `work`, so closing the window or quitting stops it like an encode.
    func start() {
        work = Task {
            for index in items.indices {
                if Task.isCancelled { return }
                do throws(SmolError) {
                    items[index].source = try await probe(items[index].url)
                } catch {
                    items[index].state = .failed(error.message)
                }
            }
            // A closed window starts no estimates.
            if Task.isCancelled { return }
            if !videoSources.isEmpty {
                var settings = videos
                settings.recall("video")
                videos = Self.withPreset(settings)
            }
            if !photoSources.isEmpty {
                var settings = photos
                settings.recall("photo")
                photos = Self.withPreset(settings)
            }
            // didSet skips the refresh when the recalled settings equal the placeholders.
            refreshVideoEstimate()
            refreshPhotoEstimate()
            phase = .configuring
        }
    }

    // MARK: Configuring

    /// Choosing a preset resets the format and the Advanced values to the preset's own.
    func choosePreset(_ choice: PresetChoice, for kind: MediaKind) {
        switch kind {
        case .video:
            var settings = videos
            settings.choice = choice
            videos = Self.withPreset(settings)
        case .photo:
            var settings = photos
            settings.choice = choice
            photos = Self.withPreset(settings)
        }
    }

    private static func withPreset(_ settings: VideoSettings) -> VideoSettings {
        var settings = settings
        let defaults = videoDefaults(for: settings.preset)
        settings.applyPreset(format: defaults.format, quality: defaults.quality, limit: defaults.resolution)
        return settings
    }

    private static func withPreset(_ settings: PhotoSettings) -> PhotoSettings {
        var settings = settings
        let defaults = photoDefaults(for: settings.preset)
        settings.applyPreset(format: defaults.format, quality: defaults.quality, limit: defaults.longEdge)
        return settings
    }

    /// Shows the instant estimate now, then replaces it with a sampled one once the picks stop changing.
    private func refreshVideoEstimate() {
        // Keep the superseded task reachable, so stop() also waits for its temp folder cleanup.
        let previous = estimateTasks[.video]
        previous?.cancel()
        let sources = videoSources
        guard !sources.isEmpty else { return }
        guard videos.isValid else { return videoEstimate = .unavailable }
        let options = videos.options
        let jobs = sources.map { ($0, plan($0, options)) }
        videoEstimate = .ready(jobs.reduce(Totals()) { $0 + quickEstimate($1.0, $1.1) })
        estimateTasks[.video] = Task {
            await previous?.value
            do {
                try await Task.sleep(for: .milliseconds(500))
                var total = Totals()
                for (source, plan) in jobs { total = total + (try await sampledEstimate(source, plan)) }
                try Task.checkCancellation()
                videoEstimate = .ready(total)
            } catch {
                // The quick estimate stays when sampling fails or is cancelled.
            }
        }
    }

    private func refreshPhotoEstimate() {
        estimateTasks[.photo]?.cancel()
        let sources = photoSources
        guard !sources.isEmpty else { return }
        guard photos.isValid else { return photoEstimate = .unavailable }
        let options = photos.options
        photoEstimate = .estimating
        estimateTasks[.photo] = Task {
            do {
                try await Task.sleep(for: .milliseconds(300))
                let estimate = try await estimate(sources, options)
                try Task.checkCancellation()
                photoEstimate = .ready(Totals() + estimate)
            } catch where !(error is CancellationError) && !Task.isCancelled {
                // A newer estimate has replaced a cancelled one, so only a current failure shows.
                photoEstimate = .unavailable
            } catch {}
        }
    }

    // MARK: Compressing

    /// Source folders Smol can't write the compressed files into.
    var unwritableFolders: Set<URL> {
        Set(items.compactMap { $0.source == nil ? nil : $0.url.deletingLastPathComponent() })
            .filter { !FileManager.default.isWritableFile(atPath: $0.path) }
    }

    func compress() {
        // Ends editing, so a Fit under value typed without Return counts.
        window?.makeFirstResponder(nil)
        guard canCompress else { return }
        let unwritable = unwritableFolders
        guard !unwritable.isEmpty else { return begin(saving: [:]) }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        panel.message = "Smol can't save next to the originals. Choose a folder for the compressed files."
        let handler = { [self] (response: NSApplication.ModalResponse) in
            guard response == .OK, let folder = panel.url else { return }
            begin(saving: Dictionary(uniqueKeysWithValues: unwritable.map { ($0, folder) }))
        }
        if let window {
            panel.beginSheetModal(for: window, completionHandler: handler)
        } else {
            handler(panel.runModal())
        }
    }

    /// `folders` maps an unwritable source folder to the folder the user chose instead.
    private func begin(saving folders: [URL: URL]) {
        guard canCompress else { return }
        estimateTasks.values.forEach { $0.cancel() }
        if !videoSources.isEmpty { videos.remember(as: "video") }
        if !photoSources.isEmpty { photos.remember(as: "photo") }
        Self.requestNotificationPermission()

        let queue = items.indices.filter { items[$0].source != nil }
        let videoOptions = videos.options
        let photoOptions = photos.options
        // The toggle only counts while it is on screen, which it is only next to the warning.
        let skipLarger = skipLargerPhotos && photosMayNotShrink
        phase = .compressing
        started = .now
        work = Task {
            for index in queue {
                if Task.isCancelled { break }
                let folder = folders[items[index].url.deletingLastPathComponent()]
                items[index].state = await run(index, in: folder, videoOptions, photoOptions, skipLarger: skipLarger)
                updateRemaining()
            }
            for index in queue where items[index].state == .pending { items[index].state = .cancelled }
            phase = .finished
            notifyIfInBackground()
        }
    }

    private func run(_ index: Int, in folder: URL?, _ videoOptions: VideoOptions, _ photoOptions: PhotoOptions, skipLarger: Bool) async -> ItemState {
        guard let source = items[index].source else { return .skipped }
        items[index].state = .running(progress: 0)
        let before = items[index].fileSize
        do {
            switch source {
            case .video(let video):
                let plan = plan(video, videoOptions)
                let output = outputURL(for: video.url, fileExtension: plan.fileExtension, in: folder)
                try await compressVideo(video, plan, to: output) { progress in
                    Task { @MainActor in self.setProgress(progress, of: index) }
                }
                let after = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                return .done(output: output, before: before, after: Int64(after))
            case .photo(let photo):
                let plan = plan(photo, photoOptions)
                let output = outputURL(for: photo.url, fileExtension: plan.fileExtension, in: folder)
                let after = try await compressPhoto(photo, plan, to: output, skipIfNotSmaller: skipLarger)
                if skipLarger && after >= before { return .skipped }
                return .done(output: output, before: before, after: after)
            }
        } catch is CancellationError {
            return .cancelled
        } catch {
            return Task.isCancelled ? .cancelled : .failed((error as? SmolError)?.message ?? error.localizedDescription)
        }
    }

    private func setProgress(_ progress: Double, of index: Int) {
        // A late callback must not overwrite the finished state.
        guard case .running = items[index].state else { return }
        items[index].state = .running(progress: progress)
        updateRemaining()
    }

    private func updateRemaining() {
        remaining = Self.smoothedRemaining(previous: remaining, progress: overallProgress, elapsed: Date.now.timeIntervalSince(started))
    }

    /// Seconds left from the average rate so far, smoothed so the label does not jump on every callback.
    static func smoothedRemaining(previous: Double?, progress: Double, elapsed: Double) -> Double? {
        guard progress > 0.01, progress < 1, elapsed > 1 else { return progress >= 1 ? 0 : previous }
        let raw = elapsed * (1 - progress) / progress
        guard let previous else { return raw }
        return previous * 0.8 + raw * 0.2
    }

    /// Cancels the encode, or any estimate still running. Files not yet started become `.cancelled`.
    func cancel() {
        estimateTasks.values.forEach { $0.cancel() }
        work?.cancel()
    }

    /// Cancels and waits until every task has removed its partial and temporary files.
    func stop() async {
        cancel()
        await work?.value
        await waitForEstimates()
    }

    /// Waits for the estimates in flight, the sampled video estimate included.
    func waitForEstimates() async {
        for task in Array(estimateTasks.values) { await task.value }
    }

    func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting(outputs)
    }

    // MARK: Notification

    private static var askedForNotifications = false

    private static func requestNotificationPermission() {
        guard !askedForNotifications else { return }
        askedForNotifications = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notifyIfInBackground() {
        guard window?.isKeyWindow != true, !outputs.isEmpty, !Task.isCancelled else { return }
        let content = UNMutableNotificationContent()
        content.title = outputs.count == 1 ? "\(outputs[0].lastPathComponent) is ready" : "\(outputs.count) files are ready"
        content.body = "\(result.before.formatted(.byteCount(style: .file))) → \(result.after.formatted(.byteCount(style: .file)))"
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
