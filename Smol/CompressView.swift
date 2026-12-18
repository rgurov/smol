import SmolCore
import SwiftUI

struct CompressView: View {
    @Bindable var session: CompressSession
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                switch session.phase {
                case .loading:
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Reading files…").foregroundStyle(.secondary)
                        }
                    }
                case .configuring:
                    files
                    if !session.videoSources.isEmpty { videoSection }
                    if !session.photoSources.isEmpty { photoSection }
                case .compressing:
                    progressSections
                case .finished:
                    resultSections
                }
            }
            .formStyle(.grouped)
            // Long batches scroll instead of growing the window past the screen.
            .frame(maxHeight: (NSScreen.main?.visibleFrame.height ?? 800) - 160)
            footer
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .animation(.default, value: session.phase)
    }

    // MARK: Configuring

    private static let visibleFiles = 5

    private var files: some View {
        // Failures first, so a rejected file is never hidden behind "and N more".
        let items = session.items.filter { $0.source == nil } + session.items.filter { $0.source != nil }
        return Section {
            ForEach(items.prefix(Self.visibleFiles)) { FileRow(item: $0) }
            if items.count > Self.visibleFiles {
                Text("and \(items.count - Self.visibleFiles) more").foregroundStyle(.secondary)
            }
        }
    }

    private var videoSection: some View {
        MediaSection(
            title: "Videos",
            settings: $session.videos,
            expanded: expandedBinding(.video),
            choosePreset: { session.choosePreset($0, for: .video) },
            units: [.mb],
            limitTitle: "Max resolution",
            qualityApplies: true,
            input: session.videoInput,
            estimate: session.videoEstimate
        )
    }

    private var photoSection: some View {
        MediaSection(
            title: "Photos",
            settings: $session.photos,
            expanded: expandedBinding(.photo),
            choosePreset: { session.choosePreset($0, for: .photo) },
            units: [.kb, .mb],
            limitTitle: "Max size",
            qualityApplies: session.photos.format != .png,
            input: session.photoInput,
            estimate: session.photoEstimate,
            skipLarger: $session.skipLargerPhotos,
            help: "JPEG works everywhere; HEIC is smaller but less compatible outside Apple devices."
        )
    }

    private func expandedBinding(_ kind: MediaKind) -> Binding<Bool> {
        Binding(
            get: { session.expanded.contains(kind) },
            set: { if $0 { session.expanded.insert(kind) } else { session.expanded.remove(kind) } }
        )
    }

    // MARK: Compressing

    private var progressSections: some View {
        // Overall first, so a long batch scrolls its files, not the summary.
        Group {
            Section {
                ProgressView(value: session.overallProgress) {
                    Text("Overall")
                } currentValueLabel: {
                    Text(session.remaining.map { "About \(Format.duration($0)) left" } ?? "Estimating time left…")
                        .monospacedDigit()
                }
                .accessibilityLabel("Overall progress")
                .accessibilityValue("\(Int(session.overallProgress * 100)) percent. \(session.remaining.map { "About \(Format.duration($0)) left" } ?? "")")
            }
            Section {
                ForEach(session.items.filter { $0.source != nil }) { ProgressRow(item: $0) }
            }
        }
    }

    // MARK: Finished

    private var resultSections: some View {
        Group {
            if !session.outputs.isEmpty {
                Section {
                    LabeledContent("Total") {
                        Text(Format.change(session.result.before, session.result.after)).monospacedDigit()
                    }
                }
            }
            Section {
                ForEach(session.items) { ResultRow(item: $0) }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            // Outside the Form, so a long Form scrolls without hiding the total.
            if session.phase == .configuring, !session.videoSources.isEmpty, !session.photoSources.isEmpty {
                EstimateText(input: session.videoInput + session.photoInput, estimate: session.totalEstimate, prefix: "Total ")
            }
            Spacer()
            switch session.phase {
            case .loading:
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
            case .configuring:
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Compress", action: session.compress)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!session.canCompress)
            case .compressing:
                Button("Cancel", action: session.cancel).keyboardShortcut(.cancelAction)
            case .finished:
                Button("Done", action: close).keyboardShortcut(.cancelAction)
                if !session.outputs.isEmpty {
                    Button("Show in Finder", action: session.showInFinder).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding([.horizontal, .bottom], 20)
        .padding(.top, 8)
    }
}

// MARK: - Sections and rows

/// One media kind's preset, format, Advanced values and estimate.
private struct MediaSection<Format: Labeled, Limit: Labeled>: View {
    let title: String
    @Binding var settings: SectionSettings<Format, Limit>
    @Binding var expanded: Bool
    let choosePreset: @MainActor (PresetChoice) -> Void
    let units: [SizeUnit]
    let limitTitle: String
    let qualityApplies: Bool
    let input: Int64
    let estimate: EstimateState
    var skipLarger: Binding<Bool>? = nil
    var help: String? = nil

    var body: some View {
        Section {
            Picker("Preset", selection: Binding(get: { settings.choice }, set: { choosePreset($0) })) {
                ForEach(PresetChoice.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if settings.choice == .fitUnder {
                LabeledContent("Size limit") {
                    HStack(spacing: 6) {
                        TextField("Size limit", value: $settings.fitUnder, format: .number)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 64)
                        if units.count > 1 {
                            Picker("Unit", selection: $settings.unit) {
                                ForEach(units, id: \.self) { Text($0.label).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                        } else {
                            Text(settings.unit.label)
                        }
                    }
                }
            }
            Picker("Format", selection: $settings.format) {
                ForEach(Array(Format.allCases), id: \.self) { Text($0.label).tag($0) }
            }
            DisclosureGroup("Advanced", isExpanded: $expanded) {
                VStack(spacing: 12) {
                    // Fit under picks the quality itself; a quality of the user's own would drop the size target.
                    if settings.choice != .fitUnder {
                        Slider(value: Binding(get: { settings.quality ?? settings.presetQuality }, set: { settings.quality = $0 }), in: 0...1) {
                            Text("Quality")
                        } minimumValueLabel: {
                            Text("Smaller")
                        } maximumValueLabel: {
                            Text("Better")
                        }
                        .disabled(!qualityApplies)
                    }
                    Picker(limitTitle, selection: Binding(get: { settings.limit ?? settings.presetLimit }, set: { settings.limit = $0 })) {
                        ForEach(Array(Limit.allCases), id: \.self) { Text($0.label).tag($0) }
                    }
                }
                .padding(.top, 8)
                .padding(.leading, 20)
            }
            LabeledContent("Estimate") {
                EstimateText(input: input, estimate: estimate)
            }
            if case .ready(let estimate) = estimate, estimate.bytes >= input {
                Label {
                    Text("Already well compressed — the result may not be smaller")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                if let skipLarger {
                    Toggle("Skip photos that don't get smaller", isOn: skipLarger)
                }
            }
        } header: {
            Text(title)
        } footer: {
            if let help {
                Text(help).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

private struct EstimateText: View {
    let input: Int64
    let estimate: EstimateState
    var prefix = ""

    var body: some View {
        switch estimate {
        case .ready(let estimate):
            let text = "\(prefix)≈ \(Format.bytes(estimate.bytes)) (\(Format.percent(input, estimate.bytes))) · ≈ \(Format.duration(estimate.seconds))"
            Text(text)
                .monospacedDigit()
                .accessibilityLabel("Estimated result")
                .accessibilityValue("About \(Format.bytes(estimate.bytes)), \(Format.percent(input, estimate.bytes)), takes about \(Format.duration(estimate.seconds))")
        case .estimating:
            Text("\(prefix)Estimating…").foregroundStyle(.secondary)
        case .unavailable:
            Text("\(prefix)No estimate").foregroundStyle(.secondary)
        }
    }
}

private struct FileRow: View {
    let item: Item

    var body: some View {
        HStack(spacing: 10) {
            ItemIcon(item: item)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if case .failed(let message) = item.state {
                    Text(message).font(.callout).foregroundStyle(.red)
                } else {
                    Text(item.details).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The media kind, or a red mark once the file failed.
private struct ItemIcon: View {
    let item: Item

    var body: some View {
        Image(systemName: item.symbol)
            .foregroundStyle(item.isFailure ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            .frame(width: 20)
    }
}

private struct ProgressRow: View {
    let item: Item

    var body: some View {
        HStack(spacing: 10) {
            ItemIcon(item: item)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(item.status).foregroundStyle(.secondary).monospacedDigit()
                }
                switch item.state {
                case .running(let progress):
                    if case .photo = item.source {
                        ProgressView()
                    } else {
                        ProgressView(value: progress)
                    }
                case .pending, .cancelled:
                    ProgressView(value: 0)
                case .done, .failed, .skipped:
                    ProgressView(value: 1)
                }
            }
        }
        .progressViewStyle(.linear)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityValue(item.status)
    }
}

private struct ResultRow: View {
    let item: Item

    var body: some View {
        HStack(spacing: 10) {
            ItemIcon(item: item)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if case .failed(let message) = item.state {
                    Text(message).font(.callout).foregroundStyle(.red)
                }
            }
            Spacer()
            if !item.isFailure {
                Text(item.status).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Text

protocol Labeled: Hashable, CaseIterable {
    var label: String { get }
}

extension PresetChoice: Labeled {
    var label: String {
        switch self {
        case .bestQuality: "Best quality"
        case .balanced: "Balanced"
        case .small: "Small"
        case .tiny: "Tiny"
        case .fitUnder: "Fit under…"
        }
    }
}

extension SizeUnit: Labeled {
    var label: String { self == .kb ? "KB" : "MB" }
}

extension VideoFormat: Labeled {
    var label: String {
        switch self {
        case .mp4H264: "MP4 (H.264)"
        case .mp4HEVC: "MP4 (HEVC)"
        case .movHEVC: "MOV (HEVC)"
        }
    }
}

extension PhotoFormat: Labeled {
    var label: String {
        switch self {
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        case .png: "PNG"
        case .original: "Keep original format"
        }
    }
}

extension VideoResolution: Labeled {
    var label: String { self == .original ? "Original" : "\(rawValue)p" }
}

extension PhotoLongEdge: Labeled {
    var label: String { self == .original ? "Original" : "\(rawValue) px" }
}

extension Item {
    var symbol: String {
        if isFailure { return "exclamationmark.circle.fill" }
        return switch source {
        case .video: "film"
        case .photo: "photo"
        case nil: "doc"
        }
    }

    var isFailure: Bool {
        if case .failed = state { true } else { false }
    }

    var details: String {
        switch source {
        case .video(let video):
            "\(Format.bytes(video.fileSize)) · \(Format.pixels(video.pixelSize)) · \(Format.clock(video.duration))"
        case .photo(let photo):
            "\(Format.bytes(photo.fileSize)) · \(Format.pixels(photo.pixelSize))"
        case nil:
            ""
        }
    }

    var status: String {
        switch state {
        case .pending: "Waiting"
        case .running(let progress): if case .photo = source { "Compressing…" } else { progress.formatted(.percent.precision(.fractionLength(0))) }
        case .done(_, let before, let after): Format.change(before, after) + (after >= before ? " · not smaller" : "")
        case .failed: "Failed"
        case .skipped: "Skipped, not smaller"
        case .cancelled: "Cancelled"
        }
    }
}

enum Format {
    static func bytes(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    static func pixels(_ size: PixelSize) -> String { "\(size.width) × \(size.height)" }

    static func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded()).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    static func duration(_ seconds: Double) -> String {
        Duration.seconds(max(1, seconds.rounded())).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 1))
    }

    /// `−78%` with a real minus sign, or `+12%` when the result grows.
    static func percent(_ before: Int64, _ after: Int64) -> String {
        guard before > 0 else { return "0%" }
        let change = Int((Double(after - before) / Double(before) * 100).rounded())
        return change < 0 ? "−\(-change)%" : "+\(change)%"
    }

    static func change(_ before: Int64, _ after: Int64) -> String { "\(bytes(before)) → \(bytes(after))" }
}
