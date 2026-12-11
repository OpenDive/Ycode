import Foundation
import Observation
import YcodeIDECore
import YcodeProfiler

/// Gauge's window on Linux (L-158, `specs/ide/profiler.md` §6), over the
/// shared `GaugeModel` the macOS window uses: the toolbar's Record/Stop,
/// target, elapsed time and sample rate; the timeline; the Call Tree /
/// Flame Graph / Source picker with its options, thread menu and search;
/// the inspector. Views read `revision` (bumped on every change of the
/// core model) and the derived values here. No toolkit types.
@MainActor
@Observable
public final class ShellGaugeModel {
    @ObservationIgnored public let core = GaugeModel()
    /// Bumped whenever the core model changes (views redraw).
    public private(set) var revision = 0
    /// The window's title: "Gauge", a trace's file name, or "Gauge — <target>".
    public private(set) var title = GaugeTexts.windowTitle
    /// The toolbar's elapsed time ("mm:ss.s" while recording, the
    /// recording's length once loaded).
    public private(set) var timeText = ""
    /// The open rows of the call tree (key paths).
    public var expanded: Set<[CallTreeNode.Key]> = []
    /// Record (start again) and Stop, set by whoever started the recording.
    @ObservationIgnored public var onRecord: (() -> Void)?
    @ObservationIgnored public var onStop: (() -> Void)?
    /// The window should be open (a trace or a recording waits for it).
    public var wantsWindow = false
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var lastTree: ObjectIdentifier?
    @ObservationIgnored private var sampleRate = GaugeSettings.sampleRate

    public init() {
        core.onChange = { [weak self] in self?.coreChanged() }
    }

    private func coreChanged() {
        if let tree = core.tree, ObjectIdentifier(tree.root) != lastTree {
            lastTree = ObjectIdentifier(tree.root)
            // The heaviest path open, as the macOS outline opens it.
            var n: CallTreeNode? = tree.root.children.first
            var depth = 0
            while let node = n, depth < GaugeLayout.openDepth {
                expanded.insert(node.path)
                n = node.children.first
                depth += 1
            }
        }
        if let p = core.selectedPath {
            // The selection's ancestors open.
            for i in 1..<max(1, p.count) { expanded.insert(Array(p.prefix(i))) }
        }
        revision &+= 1
    }

    // MARK: Opening

    /// Opens a trace file in the window: its file name as the title.
    @discardableResult
    public func open(traceAt path: String) -> Bool {
        stopClock()
        do {
            try core.load(url: URL(fileURLWithPath: path))
            title = (path as NSString).lastPathComponent
            updateTimeText()
            wantsWindow = true
            return true
        } catch {
            core.phase = .failed("\(error)")
            wantsWindow = true
            return false
        }
    }

    /// Recording has started (the trace arrives when it ends).
    public func beginRecording(target: String, rate: Int) {
        sampleRate = rate
        title = "\(GaugeTexts.windowTitle) — \(target)"
        core.phase = .recording(target: target, since: Date())
        wantsWindow = true
        stopClock()
        updateTimeText()   // "00:00.0" at once, then every clockInterval
        clock = Task { [weak self] in
            while !Task.isCancelled {
                self?.updateTimeText()
                try? await Task.sleep(nanoseconds: UInt64(GaugeLayout.clockInterval * 1e9))
            }
        }
    }

    /// The recorded trace arrived.
    public func load(_ trace: GaugeTrace, url: URL?) {
        stopClock()
        core.load(trace, url: url)
        if let url { title = url.lastPathComponent }
        updateTimeText()
    }

    public func fail(_ message: String) {
        stopClock()
        core.phase = .failed(message)
    }

    private func stopClock() {
        clock?.cancel()
        clock = nil
    }

    private func updateTimeText() {
        switch core.phase {
        case .recording(_, let since): timeText = GaugeTexts.elapsed(Date().timeIntervalSince(since))
        case .loaded: timeText = core.trace.map { GaugeTexts.duration($0.recording.durationNs) } ?? ""
        case .failed: break
        }
    }

    // MARK: Toolbar

    public var isRecording: Bool { if case .recording = core.phase { true } else { false } }
    public var isRecordEnabled: Bool { isRecording ? onStop != nil : onRecord != nil }
    public func recordOrStop() { if isRecording { onStop?() } else { onRecord?() } }

    /// "<App> on <device>" (the target while recording).
    public var targetText: String {
        _ = revision
        if case .recording(let target, _) = core.phase { return target }
        return core.trace.map(GaugeTexts.target) ?? ""
    }

    public var rateText: String {
        _ = revision
        guard let t = core.trace, !isRecording else { return isRecording ? "\(sampleRate) Hz" : "" }
        return GaugeTexts.rate(intervalNs: t.recording.sampleIntervalNs, samples: t.samples.count)
    }

    /// What the window shows instead of the trace (recording, a failure),
    /// nil with a trace.
    public var placeholder: String? {
        _ = revision
        switch core.phase {
        case .recording(let target, _): return GaugeTexts.recording(target)
        case .failed(let m): return GaugeTexts.failed(m)
        case .loaded: return core.trace == nil ? GaugeTexts.noTrace : nil
        }
    }

    // MARK: The bar

    public var content: GaugeModel.Content {
        get { _ = revision; return core.content }
        set { core.content = newValue }
    }

    public var searchText: String {
        get { _ = revision; return core.searchText }
        set {
            core.searchText = newValue
            if !newValue.isEmpty, let n = core.tree?.root.find(newValue) { core.selectedPath = n.path }
        }
    }

    public func isOn(option tag: Int) -> Bool {
        _ = revision
        switch tag {
        case 1: return core.options.separateByThread
        case 2: return core.options.invert
        case 3: return core.options.hideSystemLibraries
        case 4: return core.options.flattenRecursion
        case 5: return core.allStates
        default: return false
        }
    }

    /// An options menu item (`GaugeTexts.options`, `.charges`).
    public func choose(option tag: Int) {
        switch tag {
        case 1: core.options.separateByThread.toggle()
        case 2: core.options.invert.toggle()
        case 3: core.options.hideSystemLibraries.toggle()
        case 4: core.options.flattenRecursion.toggle()
        case 5: core.allStates.toggle()
        case 10: core.chargeSelectedToCallers(wholeImage: false)
        case 11: core.chargeSelectedToCallers(wholeImage: true)
        case 12: core.clearCharges()
        default: break
        }
    }

    public var threadChoices: [(id: UInt64, title: String)] { _ = revision; return core.threadChoices.map { ($0.id, $0.title) } }
    public var threadTitle: String {
        _ = revision
        guard let id = core.threads?.first else { return GaugeTexts.allThreads }
        return core.trace?.threadTitle(id) ?? GaugeTexts.allThreads
    }
    public func chooseThread(_ id: UInt64?) { core.threads = id.map { [$0] } }

    public var statusText: String {
        _ = revision
        let tree = core.tree
        return GaugeTexts.status(range: core.range, ms: tree.map { $0.milliseconds($0.sampleCount) } ?? 0, samples: tree?.sampleCount ?? 0)
    }

    // MARK: Call tree

    /// One visible row of the call tree.
    public struct TreeRow: Identifiable, Equatable {
        public var id: [CallTreeNode.Key]
        public var level: Int
        public var name: String
        public var imageName: String
        public var isApp: Bool
        public var weight: String
        public var selfWeight: String
        public var isExpandable: Bool
        public var isExpanded: Bool
        public var matchesSearch: Bool
    }

    /// The tree's open rows, depth first.
    public var treeRows: [TreeRow] {
        _ = revision
        guard let tree = core.tree else { return [] }
        let total = Double(max(1, tree.sampleCount))
        let search = core.searchText
        var out: [TreeRow] = []
        func visit(_ n: CallTreeNode, level: Int) {
            let path = n.path
            let open = expanded.contains(path)
            out.append(TreeRow(id: path, level: level, name: n.name, imageName: n.imageName,
                               isApp: n.imageKind == .app, weight: GaugeTexts.weight(ms: tree.milliseconds(n.total), percent: 100 * Double(n.total) / total),
                               selfWeight: GaugeTexts.selfWeight(ms: tree.milliseconds(n.selfCount), samples: n.selfCount),
                               isExpandable: !n.children.isEmpty, isExpanded: open,
                               matchesSearch: !search.isEmpty && n.name.localizedCaseInsensitiveContains(search)))
            if open { for c in n.children { visit(c, level: level + 1) } }
        }
        for c in tree.root.children { visit(c, level: 0) }
        return out
    }

    public var selectedPath: [CallTreeNode.Key]? { _ = revision; return core.selectedPath }
    public func select(_ path: [CallTreeNode.Key]?) { if core.selectedPath != path { core.selectedPath = path } }

    public func setExpanded(_ path: [CallTreeNode.Key], _ open: Bool) {
        if open { expanded.insert(path) } else { expanded.remove(path) }
    }

    /// A double-click on a row: its source.
    public func openSource(_ path: [CallTreeNode.Key]) {
        select(path)
        core.content = .source
    }

    // MARK: Timeline

    public var tracks: [GaugeLayout.Track] {
        _ = revision
        return GaugeLayout.tracks(signpostNames: core.trace.map { GaugeTimeline.signpostRows($0, limit: GaugeLayout.maxSignpostRows) } ?? [])
    }

    /// A drag over the plot selects a time range; a click clears it.
    public func selectRange(from a: Double, to b: Double, plotWidth: Double) {
        let lo = time(atFraction: min(a, b) / max(1, plotWidth)), hi = time(atFraction: max(a, b) / max(1, plotWidth))
        core.range = hi > lo ? lo..<hi : nil
    }

    public func clearRange() { core.range = nil }

    private func time(atFraction f: Double) -> UInt64 { UInt64(max(0, min(1, f)) * Double(core.duration)) }

    // MARK: Source

    /// The Source view: a message, or the function's file with self and
    /// total samples per line (hot lines tinted by `heat`, 0…1).
    public enum SourceContent: Equatable {
        case message(String)
        case lines(header: String, rows: [SourceRow])
    }

    public struct SourceRow: Equatable {
        public var counts: String
        public var text: String
        public var heat: Double?
    }

    public var sourceContent: SourceContent {
        _ = revision
        guard let node = core.selectedNode, node.function != nil else { return .message(GaugeTexts.selectFunction) }
        guard let a = core.annotation, let file = a.file else { return .message(GaugeTexts.noLines(node.name, image: node.imageName)) }
        let peak = Double(max(1, a.lines.map(\.total).max() ?? 1))
        let by = Dictionary(uniqueKeysWithValues: a.lines.map { ($0.line, $0) })
        func pad(_ s: String, _ w: Int) -> String { String(repeating: " ", count: max(0, w - s.count)) + s }
        var rows: [SourceRow] = []
        if let text = try? String(contentsOfFile: file, encoding: .utf8) {
            let lines = text.components(separatedBy: "\n")
            let first = max(1, (a.lines.first?.line ?? 1) - 6), last = min(lines.count, (a.lines.last?.line ?? 1) + 6)
            for n in first...max(first, last) {
                let c = by[n]
                let counts = pad(c.map { String($0.selfCount) } ?? "", 7) + pad(c.map { String($0.total) } ?? "", 8) + pad(String(n), 6) + "  "
                rows.append(SourceRow(counts: counts, text: n - 1 < lines.count ? lines[n - 1] : "",
                                      heat: c.flatMap { $0.total > 0 ? Double($0.total) / peak : nil }))
            }
        } else {
            rows = a.lines.map { SourceRow(counts: String(format: "%7d %7d  ", $0.selfCount, $0.total), text: "line \($0.line)", heat: nil) }
        }
        return .lines(header: "\(node.name) — \(file)", rows: rows)
    }

    // MARK: Inspector

    /// One inspector section: its header and lines.
    public struct InspectorSection: Equatable {
        public var header: String
        public var lines: [InspectorLine]
    }

    public struct InspectorLine: Equatable {
        public enum Style: Equatable, Sendable { case body, secondary, stack(percent: String, isApp: Bool, image: String) }
        public var text: String
        public var style: Style
    }

    public var inspector: [InspectorSection] {
        _ = revision
        guard let tree = core.tree, let t = core.trace else { return [] }
        var out: [InspectorSection] = []
        if let node = core.selectedNode ?? tree.root.children.first {
            out.append(InspectorSection(header: "HEAVIEST STACK", lines: node.heaviestPath.prefix(40).map { n in
                let pct = tree.sampleCount > 0 ? 100 * Double(n.total) / Double(tree.sampleCount) : 0
                return InspectorLine(text: n.name, style: .stack(percent: String(format: "%5.1f %%", pct), isApp: n.imageKind == .app, image: n.imageName))
            }))
            var selection = [InspectorLine(text: core.selectedNode != nil ? core.selectionSummary : GaugeTexts.nothingSelected, style: .body)]
            if let f = node.function, let img = t.image(f.image) {
                selection.append(InspectorLine(text: img.path, style: .secondary))
                selection.append(InspectorLine(text: "UUID \(img.uuid ?? "unknown")", style: .secondary))
            }
            out.append(InspectorSection(header: "SELECTION", lines: selection))
        }
        if !t.signposts.isEmpty {
            out.append(InspectorSection(header: "SIGNPOSTS", lines: GaugeTimeline.summarize(t.signposts).prefix(10).map {
                InspectorLine(text: String(format: "%@  %d×, mean %.1f ms, max %.1f ms", $0.name, $0.count, Double($0.meanNs) / 1e6, Double($0.maxNs) / 1e6),
                              style: .body)
            }))
        }
        let hangs = core.hangs.isEmpty ? [InspectorLine(text: GaugeTexts.none, style: .body)] : core.hangs.prefix(8).map {
            InspectorLine(text: String(format: "%@ %.0f ms at %.2f s", GaugeTimeline.severity($0, threshold: t.recording.hangThresholdNs),
                                       Double($0.duration) / 1e6, Double($0.begin) / 1e9), style: .body)
        }
        out.append(InspectorSection(header: "HANGS", lines: hangs))
        out.append(InspectorSection(header: "RECORDING", lines: ([t.recording.recorder, t.recording.host] + t.recording.notes).map {
            InspectorLine(text: $0, style: .secondary)
        }))
        return out
    }
}
