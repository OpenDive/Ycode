import AppKit
import YcodeDebug
import YcodeIDECore

/// Builds the Debug and Breakpoint navigator trees
/// (specs/ide/reference-ui-4.md §5.3, §6).
@MainActor
public enum DebugNavigatorRows {
    // MARK: Debug navigator

    /// The process row ("<product>  PID <pid>") with the gauge rows and the
    /// threads (or queue groups) under it.
    /// `compressed`: fold runs of system frames (the bottom bar's "Show
    /// compressed stack frames"); `interestingOnly`: while stopped, only
    /// the stopped thread (the one whose frames, with debug symbols, are
    /// known) — reference-ui-5.md §5.2.
    /// `runningBlocksOnly` (the third toggle, on by default): in the queue
    /// view, only queues with a thread running one of their blocks; the
    /// threads not running a queue's block ("Threads") are left out.
    /// DAP reports no pending blocks, so there are none to list when off.
    /// `threadStacks`: the other threads' stacks read at the stop; every
    /// thread lists its frames (B7-F14, `expandsOnlyStoppedThread`).
    public static func debugTree(process: DebugProcessInfo?, gauges showGauges: Bool = true, threads: [DebugThread], stoppedThread: Int?, frames: [StackFrame],
                                 threadStacks: [Int: [StackFrame]] = [:],
                                 byQueue: Bool, compressed: Bool = true, interestingOnly: Bool = false, runningBlocksOnly: Bool = false) -> [OutlineItem] {
        func threadItem(_ t: DebugThread) -> OutlineItem {
            let stack = t.id == stoppedThread ? frames : (DebugNavigatorLayout.expandsOnlyStoppedThread ? [] : threadStacks[t.id] ?? [])
            let item = OutlineItem(title: DebugPresentation.threadRow(t), symbol: t.id == stoppedThread ? "pause.circle" : "circle.dashed",
                                   children: compressed ? frameItems(stack) : allFrameItems(stack))
            item.middleTruncation = true
            return item
        }
        let threads = interestingOnly && stoppedThread != nil
            ? threads.filter { $0.id == stoppedThread }
            : threads
        var body: [OutlineItem]
        if byQueue {
            var groups: [(String, [DebugThread])] = []
            for t in threads {
                let q = t.queue ?? "Threads"
                if let i = groups.firstIndex(where: { $0.0 == q }) { groups[i].1.append(t) } else { groups.append((q, [t])) }
            }
            if runningBlocksOnly { groups.removeAll { g in g.1.allSatisfy { $0.queue == nil } } }
            body = groups.map { OutlineItem(title: $0.0, symbol: "list.bullet.rectangle", children: $0.1.map(threadItem)) }
        } else {
            body = threads.map(threadItem)
        }
        guard let process else { return body }
        let gauges = !showGauges ? [] : process.gauges.rows.map { title, value -> OutlineItem in
            let symbol = ["CPU": "cpu", "Memory": "memorychip", "Energy Impact": "bolt", "Disk": "internaldrive", "Network": "network"][title] ?? "gauge"
            let g = OutlineItem(title: title, symbol: symbol, tint: .secondaryLabelColor)
            // P-128: 33-point rows (§8) with a sparkline; Energy Impact as text.
            g.badge = value
            g.rowHeight = CGFloat(DebugNavigatorLayout.gaugeRowHeight)
            g.sparkline = process.history.series(title)
            return g
        }
        let root = OutlineItem(title: process.product + (process.pid.map { "  PID \($0)" } ?? ""), symbol: "app.dashed", children: gauges + body)
        root.rowButtons = processRowButtons(gaugesShown: showGauges)
        return [root]
    }

    /// The process row's two controls at its right (P-128, §8): the gauge
    /// toggle "Hide Debug Gauges" and the "View Process by Thread" pop-up
    /// (help "View process in different ways") (symbol, help, the
    /// navigator's action; the names are `processRowButtonNames`).
    public static func processRowButtons(gaugesShown: Bool) -> [(symbol: String, toolTip: String, action: String)] {
        [("gauge.with.dots.needle.33percent", DebugNavigatorLayout.gaugeToggleToolTip(shown: gaugesShown), "toggleDebugGauges:"),
         ("list.bullet.indent", DebugNavigatorLayout.processViewHelp, "showDebugProcessViewMenu:")]
    }
    public static let processRowButtons = processRowButtons(gaugesShown: true)
    /// The pop-up's name (accessibility title); the toggle's is its help.
    public static let processRowButtonNames: [String: String] = [
        "showDebugProcessViewMenu:": DebugNavigatorLayout.ProcessView.byThread.rawValue,
    ]

    /// Frame rows, compressed (P-128, §8): 22-point rows, user frames
    /// (person icon), one "…" row where a run of frames is left out
    /// (B7-F14), then the outermost frame dimmed
    /// (`DebugPresentation.compressedFrames`).
    public static func frameItems(_ frames: [StackFrame]) -> [OutlineItem] {
        DebugPresentation.compressedFrames(frames).map { row in
            switch row {
            case .separator:
                let s = OutlineItem(title: DebugNavigatorLayout.elidedFramesTitle, symbol: "", tint: .tertiaryLabelColor)
                s.dimmed = true
                s.rowHeight = CGFloat(DebugNavigatorLayout.separatorRowHeight)
                return s
            case .frame(let i, let f, let user):
                let item = OutlineItem(title: "\(i) \(f.name)", symbol: user ? "person.fill" : "cpu",
                                       tint: user ? .controlAccentColor : .secondaryLabelColor, path: f.file, line: f.line, frameID: f.id)
                item.dimmed = DebugNavigatorLayout.isDimmed(index: i, count: frames.count, user: user)
                item.rowHeight = CGFloat(DebugNavigatorLayout.frameRowHeight)
                return item
            }
        }
    }

    /// Every frame, user frames marked, nothing folded.
    public static func allFrameItems(_ frames: [StackFrame]) -> [OutlineItem] {
        frames.enumerated().map { i, f in
            let user = DebugPresentation.isUserFrame(f)
            let item = OutlineItem(title: "\(i) \(f.name)", symbol: user ? "person.fill" : "cpu",
                                   tint: user ? .controlAccentColor : .secondaryLabelColor, path: f.file, line: f.line, frameID: f.id)
            item.dimmed = DebugNavigatorLayout.isDimmed(index: i, count: frames.count, user: user)
            item.rowHeight = CGFloat(DebugNavigatorLayout.frameRowHeight)
            return item
        }
    }

    // MARK: Breakpoint navigator

    /// Filters of the Breakpoint navigator's bottom bar.
    public struct BreakpointFilter: Equatable {
        public var enabledOnly = false
        public var customizedOnly = false
        public init() {}
    }

    /// The "+" menu's kinds, in order.
    /// One table for both IDEs: `BreakpointAddKind` (L-168).
    public static let addKinds: [(String, NavigatorAreaController.NewBreakpointKind)] = BreakpointAddKind.allCases.map { k in
        let kind: NavigatorAreaController.NewBreakpointKind = switch k {
        case .swiftError: .swiftError
        case .exception: .exception
        case .symbolic: .symbolic
        case .runtimeIssue: .runtimeIssue
        case .constraintError: .constraintError
        case .testFailure: .testFailure
        }
        return (k.title, kind)
    }

    /// Root "<project>  n Breakpoint(s)", the exception, symbolic and
    /// watchpoint groups, then one group per file with rows "symbol  line",
    /// "ID n.m" and the enabled marker.
    public static func breakpointTree(project: String, store: BreakpointStore, watchpoints: [OutlineItem], ids: [String: String],
                                      filter: BreakpointFilter = BreakpointFilter(),
                                      symbolAt: @MainActor (String, Int) -> (name: String, method: Bool)? = SourceSymbolLocator.symbol) -> [OutlineItem] {
        let exceptionNames = ["objc_throw": "Objective-C exceptions", "cpp_throw": "C++ exceptions", "swift_throw": "Swift errors"]
        var groups: [OutlineItem] = []
        if !store.exceptionFilters.isEmpty && !filter.customizedOnly {
            groups.append(OutlineItem(title: "Exception Breakpoints", symbol: "exclamationmark.octagon", children: store.exceptionFilters.map {
                let item = OutlineItem(title: exceptionNames[$0] ?? $0, symbol: "tag.fill",
                                       tint: Theme.breakpointColor.withAlphaComponent(store.isEnabled(.exception(filter: $0)) == true && store.isActive ? 1 : 0.35))
                item.breakpointRef = .exception(filter: $0)
                return item
            }))
        }
        let symbolic = store.symbolic.filter { (!filter.enabledOnly || $0.isEnabled) && (!filter.customizedOnly || !$0.condition.isEmpty) }
        if !symbolic.isEmpty {
            groups.append(OutlineItem(title: "Symbolic Breakpoints", symbol: "function", children: symbolic.map { s in
                let item = OutlineItem(title: s.condition.isEmpty ? s.name : "\(s.name) [\(s.condition)]", symbol: "tag.fill",
                                       tint: Theme.breakpointColor.withAlphaComponent(s.isEnabled && store.isActive ? 1 : 0.35))
                item.breakpointRef = store.symbolic.firstIndex(of: s).map { .symbolic(index: $0) }
                return item
            }))
        }
        if !filter.customizedOnly { groups += watchpoints }
        let shown = store.all.filter { (!filter.enabledOnly || $0.isEnabled) && (!filter.customizedOnly || $0.isCustomized) }
        let byFile = Dictionary(grouping: shown, by: \.file)
        var ordinal = 0
        let ordinals = Dictionary(store.all.map { b -> (String, Int) in ordinal += 1; return ("\(b.file):\(b.line)", ordinal) }, uniquingKeysWith: { a, _ in a })
        for file in byFile.keys.sorted() {
            let rows = byFile[file]!.sorted { $0.line < $1.line }.map { b -> OutlineItem in
                let sym = symbolAt(b.file, b.line)
                let item = OutlineItem(title: BreakpointRowText.title(b, symbol: sym),
                                       symbol: sym?.method == true ? "m.square.fill" : (sym == nil ? "tag.fill" : "f.square.fill"),
                                       tint: Theme.breakpointColor.withAlphaComponent(b.isEnabled && store.isActive ? 1 : 0.35),
                                       path: b.file, line: b.line)
                let key = "\(b.file):\(b.line)"
                item.detail = "ID " + (ids[key] ?? "\(ordinals[key] ?? 0).1")
                item.enabledMarker = b.isEnabled
                item.breakpointRef = .line(file: b.file, line: b.line)
                return item
            }
            groups.append(OutlineItem(title: URL(fileURLWithPath: file).lastPathComponent, symbol: "doc.text", children: rows))
        }
        guard !groups.isEmpty else { return [] }
        let n = store.all.count + store.symbolic.count + store.exceptionFilters.count
        return [OutlineItem(title: "\(project)  \(n) Breakpoint\(n == 1 ? "" : "s")", symbol: "folder.badge.gearshape", children: groups)]
    }
}
