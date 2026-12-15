import Foundation
import YcodeDebug

/// The breakpoint edit popover on both IDEs (P-126,
/// `specs/ide/workflows-observed.md` §8; `debug.md` §Breakpoint editing;
/// `popovers.md` §11.1). Every value is one constant here; the mapping to
/// the spec is in `docs/beta7/b7-debug-align.md`.
public enum BreakpointEditorLayout {
    /// The keyboard's stops in the popover. The header checkbox, the
    /// stepper and the Options checkbox are not stops.
    public enum Field: String, CaseIterable, Sendable {
        case name, condition, ignore, action
    }

    /// The rows top to bottom (after the header): Name, Condition, Ignore
    /// with its stepper, Action, Options.
    public static let rowLabels = ["Name", "Condition", "Ignore", "Action", "Options"]
    /// The Name field's small-print hint, under the field (§8).
    public static let nameHint = "A breakpoint name cannot start with numbers or contain any white space."
    public static let ignoreSuffix = "times before stopping"
    public static let addActionTitle = "Add Action"
    public static let autoContinueTitle = "Automatically continue after evaluating actions"
    /// The kinds an action's pop-up offers.
    public static let actionKinds = ["Log Message", "Debugger Command", "Sound"]

    /// Tab's loop (§8): Condition → Ignore (its text selected) → Action →
    /// Name → Condition.
    public static let tabOrder: [Field] = [.condition, .ignore, .action, .name]
    /// Where the keyboard is when the popover opens (§8: Condition).
    public static let initialFocus: Field = .condition
    /// The fields whose whole text is selected when Tab enters them (§8).
    public static let selectsTextOnTabIn: Set<Field> = [.ignore]
    /// Escape closes the popover (§8).
    public static let closesOnEscape = true

    /// The field after `f` in Tab's loop (Shift-Tab: before it).
    public static func next(after f: Field, reverse: Bool = false) -> Field {
        let i = tabOrder.firstIndex(of: f) ?? 0
        let n = tabOrder.count
        return tabOrder[(i + (reverse ? n - 1 : 1)) % n]
    }

    /// The header checkbox: "Enable Breakpoint in File:12" (the file's
    /// name and the line).
    public static func headerTitle(file: String, line: Int) -> String {
        "Enable Breakpoint in \(URL(fileURLWithPath: file).lastPathComponent):\(line)"
    }

    /// The popover opens below the line, centred horizontally on the
    /// gutter's breakpoint marker, its arrow up (§8).
    public static let edge = PopoverEdge.below
    /// The anchor: a 2-point-wide box at the marker's centre, the line's
    /// height.
    public static func anchor(markerMidX: Double, lineTop: Double, lineHeight: Double) -> CGRect {
        CGRect(x: markerMidX - 1, y: lineTop, width: 2, height: lineHeight)
    }

    /// The popover's size with no action rows (§8: 476 × 220).
    public static let popoverWidth = 476.0
    public static let popoverHeight = 220.0
    /// Kept for the views that size the body by its width.
    public static var bodyWidth: Double { popoverWidth }
    /// The Name field (§8: 345 × 21) and the Ignore field (31 × 24).
    public static let nameFieldSize = CGSize(width: 345, height: 21)
    public static let ignoreFieldSize = CGSize(width: 31, height: 24)
    /// Labels are right-aligned to a column; controls start this far to
    /// its right (§8).
    public static let labelToControl = 5.0
    /// "Add Action" (§8: 92 × 22, #58595A).
    public static let addActionSize = CGSize(width: 92, height: 22)
    public static let addActionFill = ThemeColor(hex: "#58595A")!
    /// The fields' fill in dark (§8: #525252). The light fill was not
    /// observed (best evidence): a light grey, so a borderless field shows
    /// on the light popover.
    public static let fieldFillDark = ThemeColor(hex: "#525252")!
    public static let fieldFillLight = ThemeColor(hex: "#E6E6E6")!
    public static func fieldFill(dark: Bool) -> ThemeColor { dark ? fieldFillDark : fieldFillLight }
    /// The header checkbox's fill when on (§8: #0983FF, the accent).
    public static let headerCheckFill = ThemeColor(hex: "#0983FF")!
    /// Opening: the system popover's own animation on macOS (it matches,
    /// P-126); on Linux a fade of this length (not measured).
    public static let openFadeSeconds = 0.15
    /// Closing: in one frame (P-126, P-196), on both IDEs.
    public static let closesInOneFrame = true

    /// Ignore's stepper.
    public static let ignoreRange = 0...999_999
}

/// The Debug navigator's header, gauges and frames (P-128,
/// `workflows-observed.md` §8; `reference-ui-4.md` §5.3).
public enum DebugNavigatorLayout {
    /// The header's process-view pop-up: its title names the view.
    public enum ProcessView: String, CaseIterable, Sendable {
        case byThread = "View Process by Thread"
        case byQueue = "View Process by Queue"
    }
    /// The pop-up's help (§8) and size (27 × 26).
    public static let processViewHelp = "View process in different ways"
    public static let processViewSize = CGSize(width: 27, height: 26)
    /// The gauge toggle (§8: "Hide Debug Gauges", 18 × 11). The title
    /// while the gauges are hidden was not observed.
    public static func gaugeToggleTitle(shown: Bool) -> String { shown ? "Hide Debug Gauges" : "Show Debug Gauges" }
    public static func gaugeToggleToolTip(shown: Bool) -> String { gaugeToggleTitle(shown: shown) }
    public static let gaugeToggleSize = CGSize(width: 18, height: 11)
    /// The header row's height (Ycode's, as the Test navigator's header).
    public static let headerHeight = 20.0

    /// Gauge rows are 33 points (§8) with a sparkline; Energy Impact as text.
    public static let gaugeRowHeight = 33.0
    public static let sparklineWidth = 44.0
    public static let sparklineHeight = 14.0
    /// The sparkline's right edge from the row's (it ends before the value;
    /// Ycode's, as before).
    public static let sparklineTrailing = 70.0
    /// The least room between a gauge's title and its sparkline; nearer
    /// (a narrow navigator), the sparkline hides (B7-FIX-DEBUG: it overlapped
    /// the titles; Ycode's value, the narrow case was not observed).
    public static let sparklineTitleGap = 8.0
    /// Whether a gauge row `rowWidth` wide whose title ends at `titleEnd`
    /// (both from the row's left edge) has room for its sparkline.
    public static func showsSparkline(rowWidth: Double, titleEnd: Double) -> Bool {
        rowWidth - sparklineTrailing - sparklineWidth >= titleEnd + sparklineTitleGap
    }
    /// Samples a sparkline shows (one a second).
    public static let sparklineSamples = 30
    /// Frame rows are 22 points (§8).
    public static let frameRowHeight = 22.0

    /// The compressed stack has a row where frames are left out (§8:
    /// frames 0, 1, the row, then the last frame). B7-F14 (observed): a
    /// run of system frames between user frames shows as one "…" row, a
    /// frame row's height, not a 2-point dotted line.
    public static let compressedSeparators = true
    public static let separatorRowHeight = frameRowHeight
    /// The left-out run's row title.
    public static let elidedFramesTitle = "…"
    /// The last frame ("start") is dimmed (§8).
    public static let dimsLastFrame = true
    /// Frames fetched per stop: enough to reach the outermost frame of an
    /// app's stack (247 in the measurement).
    public static let stackTraceLevels = 1000
    /// The top frame's row is selected at a stop.
    public static let selectsTopFrameOnStop = true
    /// B7-F14 (observed): every thread of the paused process is listed with
    /// its frames, not only the stopped thread (§8 had the others
    /// collapsed). The other threads' stacks are those read at the stop
    /// (`WorkspaceSession.threadStacks`).
    public static let expandsOnlyStoppedThread = false
    /// After the session ends the navigator shows this, centred (§8).
    public static let noSession = "No Debug Session"

    /// Whether a frame row is dimmed: frames without debug symbols, and
    /// the last frame (§8).
    public static func isDimmed(index: Int, count: Int, user: Bool) -> Bool {
        !user || (dimsLastFrame && index == count - 1)
    }
}

extension DebugPresentation {
    /// "Show compressed stack frames" (P-128): the frames with debug
    /// symbols (user frames) and the outermost frame; without a user frame
    /// every frame is listed. Separators only when
    /// `DebugNavigatorLayout.compressedSeparators`.
    public static func compressedFrames(_ frames: [StackFrame], isUser: (StackFrame) -> Bool = isUserFrame) -> [FrameRow] {
        let user = frames.map(isUser)
        guard user.contains(true) else { return frames.enumerated().map { .frame(index: $0.offset, $0.element, user: false) } }
        var out: [FrameRow] = []
        var last = -1
        for (i, f) in frames.enumerated() where user[i] || i == frames.count - 1 {
            if DebugNavigatorLayout.compressedSeparators, i > last + 1, last >= 0 { out.append(.separator) }
            out.append(.frame(index: i, f, user: user[i]))
            last = i
        }
        return out
    }
}

/// The last samples of the debugged process's gauges (the Debug
/// navigator's sparklines).
public struct GaugeHistory: Equatable, Sendable {
    public private(set) var samples: [ProcessGauges] = []
    public init() {}

    public mutating func append(_ g: ProcessGauges) {
        samples.append(g)
        if samples.count > DebugNavigatorLayout.sparklineSamples { samples.removeFirst(samples.count - DebugNavigatorLayout.sparklineSamples) }
    }

    /// A gauge's samples scaled to 0…1 (CPU against 100 %, the others
    /// against their largest sample), oldest first.
    public func series(_ title: String) -> [Double] {
        let raw: [Double] = samples.map {
            switch title {
            case "CPU": $0.cpuPercent
            case "Memory": Double($0.memoryBytes)
            case "Energy Impact": $0.energyLevel
            case "Disk": $0.diskBytesPerSecond
            default: $0.networkBytesPerSecond
            }
        }
        let top = title == "CPU" ? max(100, raw.max() ?? 0) : (title == "Energy Impact" ? 1 : (raw.max() ?? 0))
        guard top > 0 else { return raw.map { _ in 0 } }
        return raw.map { min(1, max(0, $0 / top)) }
    }
}
