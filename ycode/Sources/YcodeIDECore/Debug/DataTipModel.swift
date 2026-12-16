import Foundation
import YcodeDebug
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Data tips (P-124, `specs/ide/parity-inventory.md`): while the debugger is
// paused, resting the pointer on a variable in the source editor shows its
// value in an anchored popover (`specs/ide/popovers.md` §11.1). The
// reference's first change comes ≈ 540 ms after the pointer stops and the
// tip is fully shown at +752 ms, a fade of about 200 ms on an "ease" curve
// (`specs/ide/workflows-observed.md` §8 "Data tips"). One model for both IDEs:
// the expression under the pointer, the timing, the value lookup through
// the paused session, the rows. The AppKit IDE (`YcodeUI/Debug/DataTip*`)
// and the Linux IDE (`ycode-ide/DataTipView.swift`) draw it.

/// The measured timing (`specs/ide/workflows-observed.md` §8, P-124),
/// seconds from the moment the pointer came to rest on the expression.
public enum DataTipTiming {
    /// When the value is asked for: early enough that it is in before the
    /// first change (OPEN: not observable; the adapter's answer must come
    /// within the 140 ms left before `fadeStart`).
    public static let dwell = 0.400
    /// The first change: the word's outline and the popover appear (the
    /// reference: +535 / +547 ms).
    public static let fadeStart = 0.540
    /// Fully shown (the reference: +753 / +752 ms).
    public static let fadeEnd = 0.752
    /// The fade's curve: CSS "ease", cubic Bézier (0.25, 0.1) (0.25, 1),
    /// the named curve closest to the capture (§8: "the best named curve is
    /// 'ease'"). OPEN: the capture's 10 % and 90 % points (+615–620,
    /// +730–740 ms) sit later than "ease" over 540 → 752 puts them.
    public static let curvePoints = (x1: 0.25, y1: 0.1, x2: 0.25, y2: 1.0)

    /// The curve's value at `t` (0…1 of the fade).
    public static func curve(_ t: Double) -> Double {
        let x = min(1, max(0, t))
        guard x > 0, x < 1 else { return x }
        let c = curvePoints
        func bezier(_ u: Double, _ p1: Double, _ p2: Double) -> Double {
            3 * (1 - u) * (1 - u) * u * p1 + 3 * (1 - u) * u * u * p2 + u * u * u
        }
        // The parameter whose x is `x` (x is monotonic in u), then its y.
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 {
            let m = (lo + hi) / 2
            if bezier(m, c.x1, c.x2) < x { lo = m } else { hi = m }
        }
        return bezier((lo + hi) / 2, c.y1, c.y2)
    }

    /// The tip's opacity `elapsed` seconds after the hover started, its
    /// value having arrived at `contentAt` (nil: not yet). A value that
    /// arrives after `fadeStart` fades in over the same 212 ms from its
    /// arrival.
    public static func opacity(elapsed: Double, contentAt: Double?) -> Double {
        guard let contentAt else { return 0 }
        let start = max(fadeStart, contentAt)
        return curve((elapsed - start) / (fadeEnd - fadeStart))
    }

    /// How long the pointer may be off the word and off the tip (crossing
    /// the gap between them, or passing from the editor to the popover's
    /// own window) before the tip closes.
    public static let leaveGrace = 0.05
    /// The frame step while the hover or the fade runs (120 Hz).
    public static let frame = 1.0 / 120
    /// While the tip is shown and still: how often the editor checks that
    /// it has not scrolled or changed under it.
    public static let poll = 0.1
}

/// The tip's look. Measured (`specs/ide/workflows-observed.md` §8): a
/// scalar's popover is 68 × 48 for a short value (taken as the frame with
/// its arrow); a struct's root row has a disclosure, the name, and Quick
/// Look (eye) and Print Description ("i") buttons; the hovered word gets a
/// grey #808080 dashed outline; the popover is glass, below the token, its
/// arrow pointing up. The rest is Ycode's (OPEN), modelled on the variables
/// view's rows (`ycode-ide/DebugViews.swift` `VariableRowView`). Points.
public enum DataTipLayout {
    /// A row: the variables view's 18 points (OPEN).
    public static let rowHeight = 18.0
    /// The row's text size (system font), as the variables view (OPEN).
    public static let fontSize = 11.0
    /// The disclosure triangle's column, and the indent per level (OPEN).
    /// The column is there only when a row can expand.
    public static let disclosureWidth = 12.0
    public static let indent = 14.0
    /// From the triangle to the text (OPEN).
    public static let disclosureGap = 4.0
    /// The body's padding around the rows: 10 at the sides (OPEN); 9.5
    /// above and below (one row and an arrow made the measured 48; B7-F14
    /// dropped the arrow and kept the body).
    public static let horizontalPadding = 10.0
    public static let verticalPadding = (48.0 - PopoverMetrics.arrowHeight - 18.0) / 2
    /// The body's width: the longest row, within these. 68 is the measured
    /// scalar's (a short value); the maximum is OPEN.
    public static let minWidth = 68.0
    public static let maxWidth = 560.0
    /// Rows shown before the body stops growing (OPEN); past them the rows
    /// scroll inside the body, with an overlay scroller at its right edge,
    /// as an anchored popover whose content is taller than its body
    /// (`specs/ide/popovers.md` §4.2, "Scroller"). B7-FIX-DEBUG: they were cut.
    public static let maxVisibleRows = 14
    /// Whether `count` rows scroll inside the body.
    public static func scrolls(rowCount count: Int) -> Bool { count > maxVisibleRows }
    /// The rows' full height with the body's padding (the scrolled content).
    public static func contentHeight(rowCount count: Int) -> Double {
        2 * verticalPadding + Double(max(count, 1)) * rowHeight
    }
    /// The body's corners (B7-F14: a small opaque tip, not the anchored
    /// popover's 17-point glass corners; Ycode's value, the HIG's
    /// tooltip-like panels).
    public static let cornerRadius = 6.0
    /// B7-F14 (observed): the tip is opaque, not glass. The fill is the
    /// glass's colour as it was seen over the editor (#434343 in dark,
    /// measured); light is Quick Help's body (OPEN). Both IDEs draw this.
    public static let isOpaque = true
    public static func bodyFill(dark: Bool) -> UInt32 { dark ? 0x434343 : PopoverMaterial.quickHelpBody(dark: false) }
    /// Its edge (a 1-point line, as a popover's) and shadow.
    public static func bodyEdge(dark: Bool) -> UInt32 { PopoverMaterial.popoverEdge(dark: dark) }
    /// B7-F14 (observed): anchored at the word itself, just below it (not
    /// two lines lower), not covering the line; no arrow. Above only when
    /// the editor has no room below.
    public static let edge = PopoverEdge.below
    public static let hasArrow = false
    /// From the word's line box to the tip (Ycode's value: "just below").
    public static let wordGap = 2.0
    /// The tip's left edge: its first row's text starts under the word
    /// (`textX`), within the editor's visible area less this margin.
    public static let visibleMargin = 4.0

    /// The tip's frame (y down) for the hovered word `word` and a body of
    /// `body`, inside the editor's `visible` area: just below the word,
    /// the first row's text under the word's first character; above the
    /// word when there is no room below; never over the word's line.
    public static func tipFrame(word: CGRect, body: CGSize, rows: [DataTipRow], visible: CGRect) -> (edge: PopoverEdge, frame: CGRect) {
        let e = placement(symbol: word, visible: visible, height: Double(body.height))
        let a = visible.insetBy(dx: CGFloat(visibleMargin), dy: 0)
        let x0 = Double(word.minX) - textX(level: 0, in: rows)
        let x = min(max(CGFloat(x0), a.minX), max(a.minX, a.maxX - body.width))
        let gap = CGFloat(wordGap)
        let y = e == .below ? word.maxY + gap : word.minY - gap - body.height
        return (e, CGRect(x: x, y: y, width: body.width, height: body.height))
    }
    /// Quick Look (eye) and Print Description ("i") at the end of a
    /// struct's root row (measured); their size and spacing (OPEN).
    public static let buttonSize = 16.0
    public static let buttonGap = 4.0
    public static func showsValueButtons(_ row: DataTipRow) -> Bool { row.level == 0 && row.isExpandable }
    /// The buttons' width at the end of a row that has them.
    public static var buttonsWidth: Double { buttonGap + 2 * buttonSize + buttonGap }
    /// A row's text: the name, the type summary and the value (B7-F14,
    /// observed: "name: Type = value"; an aggregate "name: Type" with its
    /// triangle, and its summary when it says more than the type).
    public static let showsType = true
    /// The type and " = " in the secondary colour, the name and value in
    /// the primary one, as the variables view.
    public static let typeIsSecondary = true
    /// The hovered word's outline: #808080, dashed, 1 point, 1 point outside
    /// the word (colour measured; dash, width and margin OPEN). It appears
    /// with the popover and does not fade (OPEN).
    public static let wordOutlineColor: UInt32 = 0x808080
    public static let wordOutlineWidth = 1.0
    public static let wordOutlineDash = [2.0, 2.0]
    public static let wordOutlineMargin = 1.0
    public static func wordOutline(_ word: CGRect) -> CGRect {
        word.insetBy(dx: -wordOutlineMargin, dy: -wordOutlineMargin)
    }

    /// The edge for a word at `symbol` in the editor's `visible` area
    /// (y down) and a body `height` tall: below when the body and its arrow
    /// fit there, else above when they fit there, else the side with more room.
    public static func placement(symbol: CGRect, visible: CGRect, height: Double) -> PopoverEdge {
        let arrow = hasArrow ? PopoverMetrics.arrowHeight + PopoverMetrics.textAnchorGap : wordGap
        let below = Double(visible.maxY - symbol.maxY) - arrow, above = Double(symbol.minY - visible.minY) - arrow
        if below >= height { return .below }
        if above >= height { return .above }
        return below >= above ? .below : .above
    }

    /// The body for `rows` rows whose widest text is `textWidth`.
    public static func bodySize(rows: [DataTipRow], textWidth: Double) -> CGSize {
        let deepest = Double(rows.map(\.level).max() ?? 0)
        let buttons = rows.contains(where: showsValueButtons) ? buttonsWidth : 0
        let w = 2 * horizontalPadding + disclosureColumn(rows) + deepest * indent + textWidth + buttons
        let visible = Double(min(max(rows.count, 1), maxVisibleRows))
        return CGSize(width: min(maxWidth, max(minWidth, w.rounded(.up))), height: 2 * verticalPadding + visible * rowHeight)
    }

    /// The disclosure column's width: none when no row can expand.
    public static func disclosureColumn(_ rows: [DataTipRow]) -> Double {
        rows.contains(where: \.isExpandable) || rows.count > 1 ? disclosureWidth + disclosureGap : 0
    }

    /// A row's text's left edge in the body of `rows`.
    public static func textX(level: Int, in rows: [DataTipRow]) -> Double {
        horizontalPadding + Double(level) * indent + disclosureColumn(rows)
    }

    /// The region (y down) in which the pointer keeps a shown tip open:
    /// the word, and the gap between it and the tip, as wide as an arrow
    /// would be (so the pointer can travel from the word into the tip).
    public static func keepRect(word: CGRect, edge: PopoverEdge = edge) -> CGRect {
        let reach = (hasArrow ? PopoverMetrics.textAnchorGap + PopoverMetrics.arrowHeight : wordGap) + 2
        let x = min(word.minX, word.midX - PopoverMetrics.arrowWidth / 2)
        let w = max(word.maxX, word.midX + PopoverMetrics.arrowWidth / 2) - x
        return edge == .above ? CGRect(x: x, y: word.minY - reach, width: w, height: word.height + reach)
            : CGRect(x: x, y: word.minY, width: w, height: word.height + reach)
    }
}

/// The expression a data tip shows: the identifier under the pointer with
/// the member chain before it (`stats.total`, `self.x`). Nothing on
/// keywords (except `self`), literals, comments, strings or whitespace.
public struct DataTipExpression: Equatable, Sendable {
    /// The expression's text ("stats.total"; optional chaining kept:
    /// "item?.name").
    public var text: String
    /// Its components ("stats", "total").
    public var path: [String]
    /// The hovered identifier (the popover's anchor), UTF-16.
    public var word: NSRange
    /// The whole chain.
    public var range: NSRange

    public init(text: String, path: [String], word: NSRange, range: NSRange) {
        self.text = text
        self.path = path
        self.word = word
        self.range = range
    }

    /// The candidate under the character at `offset` (UTF-16) from the
    /// text alone: an identifier there, extended back through `.`, `?.` and
    /// `!.` to its base. Cheap (one line's scan): call it on every pointer
    /// move; `isCode` checks comments, strings and keywords once, when the
    /// hover asks for the value.
    public static func candidate(at offset: Int, in text: String) -> DataTipExpression? {
        let ns = text as NSString
        guard offset >= 0, offset < ns.length, isWord(ns, offset) else { return nil }
        var a = offset, b = offset
        while isWord(ns, a - 1) { a -= 1 }
        while isWord(ns, b) { b += 1 }
        // "$0", "$x": the "$" belongs to the name.
        if a > 0, ns.character(at: a - 1) == 0x24 /* $ */ { a -= 1 }
        guard let word = identifier(ns, a, b) ?? dollar(ns, a, b) else { return nil }
        var path = [ns.substring(with: word)]
        var start = a
        var pieces = [ns.substring(with: word)]
        // Back through the chain: "." (optionally after "?" or "!").
        while start > 0, ns.character(at: start - 1) == 0x2E /* . */ {
            var end = start - 1
            var marker = ""
            if end > 0, [0x3F, 0x21].contains(ns.character(at: end - 1)) {   // ? !
                marker = ns.substring(with: NSRange(location: end - 1, length: 1))
                end -= 1
            }
            var s = end
            while isWord(ns, s - 1) { s -= 1 }
            if s > 0, ns.character(at: s - 1) == 0x24 { s -= 1 }
            // A call, a subscript or an implicit member (".red") before
            // the dot: no tip (a call is never evaluated).
            guard s < end, let base = identifier(ns, s, end) ?? dollar(ns, s, end) else { return nil }
            let name = ns.substring(with: base)
            path.insert(name, at: 0)
            pieces.insert(name + marker + ".", at: 0)
            start = s
        }
        return DataTipExpression(text: pieces.joined(), path: path, word: word, range: NSRange(location: start, length: b - start))
    }

    /// The expression at `offset` when it is code: the candidate, unless
    /// its word or base lies in a comment, a string, a number, a directive
    /// or an attribute, or is a keyword other than `self`.
    public static func at(_ offset: Int, in text: String, language: SourceTokenizer.Language) -> DataTipExpression? {
        guard language.isCode, let e = candidate(at: offset, in: text), e.isCode(in: text, language: language) else { return nil }
        return e
    }

    /// Whether the expression's hovered word and base are code (see `at`).
    public func isCode(in text: String, language: SourceTokenizer.Language) -> Bool {
        guard language.isCode else { return false }
        let ns = text as NSString
        let tokens = SourceTokenizer(language: language).tokens(in: text)
        let base = NSRange(location: range.location, length: ((path.first ?? "") as NSString).length)
        for r in [word, base] {
            for t in tokens where t.range.location < r.location + r.length && r.location < t.range.location + t.range.length {
                switch t.kind {
                case .string:
                    // Code inside an interpolation ("\(stats.total)") is code.
                    if !Self.isInInterpolation(r, string: t.range, in: ns) { return false }
                case .comment, .docComment, .number, .preprocessor, .attribute: return false
                case .keyword:
                    let w = ns.substring(with: r)
                    if !Self.allowedKeywords.contains(w) { return false }
                default: continue
                }
            }
        }
        return true
    }

    /// Whether `r` lies inside an interpolation, `\(…)` (or `\#(…)` in a
    /// raw string), of the string literal at `string`.
    static func isInInterpolation(_ r: NSRange, string: NSRange, in ns: NSString) -> Bool {
        var i = string.location
        let end = min(ns.length, string.location + string.length)
        while i < end - 1 {
            guard ns.character(at: i) == 0x5C /* \ */ else { i += 1; continue }
            var j = i + 1
            while j < end, ns.character(at: j) == 0x23 /* # */ { j += 1 }
            guard j < end, ns.character(at: j) == 0x28 /* ( */ else { i = j; continue }
            var depth = 1
            var k = j + 1
            while k < end, depth > 0 {
                let c = ns.character(at: k)
                if c == 0x28 { depth += 1 } else if c == 0x29 { depth -= 1 }
                k += 1
            }
            if r.location > j, r.location + r.length <= k - 1 { return true }
            i = k
        }
        return false
    }

    /// Keywords that name a value.
    public static let allowedKeywords: Set<String> = ["self"]

    static func isWord(_ ns: NSString, _ i: Int) -> Bool {
        guard i >= 0, i < ns.length, let u = UnicodeScalar(ns.character(at: i)) else { return false }
        return u == "_" || CharacterSet.alphanumerics.contains(u)
    }

    /// "$" and a name or a number (`$0`, a projected value `$text`).
    static func dollar(_ ns: NSString, _ a: Int, _ b: Int) -> NSRange? {
        guard b > a + 1, ns.character(at: a) == 0x24 else { return nil }
        return NSRange(location: a, length: b - a)
    }

    /// The identifier in `a..<b` (not starting with a digit).
    static func identifier(_ ns: NSString, _ a: Int, _ b: Int) -> NSRange? {
        guard b > a, let first = UnicodeScalar(ns.character(at: a)), !CharacterSet.decimalDigits.contains(first) else { return nil }
        return NSRange(location: a, length: b - a)
    }
}

/// One row of a data tip: "name: Type = value", with a disclosure triangle
/// for an aggregate (its `variablesReference`), as the variables view.
public struct DataTipRow: Identifiable, Equatable, Sendable {
    /// The names from the root down ("stats/round").
    public var id: String
    public var level: Int
    public var name: String
    public var type: String?
    public var value: String
    public var reference: Int
    public var isExpanded: Bool
    public var isExpandable: Bool { reference != 0 }
    /// An aggregate's members, once read (its summary, B7-F15).
    public var members: [Variable]?

    public init(id: String, level: Int, name: String, type: String?, value: String, reference: Int, isExpanded: Bool,
                members: [Variable]? = nil) {
        self.id = id
        self.level = level
        self.name = name
        self.type = type
        self.value = value
        self.reference = reference
        self.isExpanded = isExpanded
        self.members = members
    }

    /// The type as shown (none for lldb's "<no-type>").
    public static func typeText(_ t: String?) -> String? {
        guard let t, !t.isEmpty, t != "<no-type>" else { return nil }
        return t
    }

    /// What the row shows (`DataTipLayout.showsType`, B7-F14): "name:
    /// Type = value"; an aggregate "name: Type = summary" (B7-F15: the
    /// debugger's summary when it says more than the type, else one made
    /// from its members, `DataTipSummary`), next to its triangle.
    public var text: String { name + typePart + valuePart }
    public var typePart: String { DataTipLayout.showsType ? Self.typeText(type).map { ": \($0)" } ?? "" : "" }
    public var valuePart: String { valueText.map { " = " + $0 } ?? "" }
    /// The text after " = ": the value, an aggregate's summary, or nil
    /// when an aggregate has none (yet).
    public var valueText: String? {
        guard isExpandable else { return value }
        return DataTipSummary.aggregateText(value: value, type: type, children: members)
    }
}

/// Where a data tip's value came from.
public enum DataTipSource: Equatable, Sendable {
    /// The selected frame's variables (or their children, by path).
    case variables
    /// DAP `evaluate` with context `hover` in the selected frame.
    case evaluate
}

/// A looked-up value: the root variable (named after the expression).
public struct DataTipValue: Equatable, Sendable {
    public var variable: Variable
    public var source: DataTipSource
    public init(variable: Variable, source: DataTipSource) {
        self.variable = variable
        self.source = source
    }
}

/// One editor's data tip: the hover's state machine, the lookup, the rows.
/// The platforms report the pointer and call `frame()` on a timer while
/// `needsFrames`; they draw `rows` at `opacity` anchored to `wordRect`.
/// The clock and the lookups are injectable (tests).
@MainActor
public final class DataTipController {
    public enum Phase: Equatable, Sendable {
        /// Nothing under the pointer (or not paused).
        case idle
        /// The pointer rests on an expression; the dwell has not passed.
        case dwelling
        /// The dwell passed; the value is being looked up.
        case lookingUp
        /// The value is in: the tip fades in (opacity < 1) or is shown.
        case shown
    }

    public private(set) var phase = Phase.idle
    public private(set) var expression: DataTipExpression?
    /// The file the expression is in.
    public private(set) var file: String?
    /// The hovered word's rectangle in the editor (the platform's
    /// coordinates, y down), set with the pointer.
    public private(set) var wordRect: CGRect = .zero
    /// When the hover started, and when the value arrived (clock times).
    public private(set) var hoverStart = 0.0
    public private(set) var contentAt: Double?
    public private(set) var value: DataTipValue?
    /// Expanded rows by id, and their children.
    public private(set) var expanded: Set<String> = []
    public private(set) var children: [String: [Variable]] = [:]
    /// The pointer is over the popover (the platform says).
    public private(set) var pointerOverTip = false
    /// Off the word and the tip since this time (closes after the grace).
    public private(set) var leftAt: Double?
    /// Why the tip last closed (tests and the notes).
    public private(set) var lastCloseReason: CloseReason?

    public enum CloseReason: Equatable, Sendable { case pointerLeft, typing, scroll, resume, escape, click, noValue, replaced }

    /// The clock (seconds).
    public var now: () -> Double = { ProcessInfo.processInfo.systemUptime }
    /// Whether the debugger is paused.
    public var isPaused: () -> Bool
    /// The value of an expression; nil: no tip.
    public var lookup: (DataTipExpression) async -> DataTipValue?
    /// An aggregate's children.
    public var fetchChildren: (Int) async -> [Variable]
    /// Something visible changed (the platform redraws).
    public var onChange: (() -> Void)?
    /// Print Description: `po <expression>` in the console (the session's).
    public var printDescriptionOf: ((String) async -> Void)?

    private var lookupTask: Task<Void, Never>?
    private var generation = 0
    /// Checks the expression is code, once the dwell has passed.
    private var validate: ((DataTipExpression) -> Bool)?
    /// A word that failed the check (a keyword, a comment): resting on it
    /// again does not check it again.
    private var rejected: (word: NSRange, file: String?)?

    public init(isPaused: @escaping () -> Bool, lookup: @escaping (DataTipExpression) async -> DataTipValue?,
                fetchChildren: @escaping (Int) async -> [Variable]) {
        self.isPaused = isPaused
        self.lookup = lookup
        self.fetchChildren = fetchChildren
    }

    /// A controller over a workspace session: paused while it has a stopped
    /// thread; the lookup of `WorkspaceSession.dataTipValue`; closed when the
    /// program resumes or stops again elsewhere.
    public convenience init(session: WorkspaceSession) {
        self.init(isPaused: { [weak session] in session?.stoppedThread != nil },
                  lookup: { [weak session] e in await session?.dataTipValue(for: e) },
                  fetchChildren: { [weak session] r in await session?.children(of: r) ?? [] })
        printDescriptionOf = { [weak session] text in _ = await session?.printDescription(of: text) }
        var stop = session.stopCount, frame = session.selectedFrameID
        session.observe { [weak self, weak session] change in
            guard let self, let session, change == .debugState || change == .activity else { return }
            if session.stoppedThread == nil || session.stopCount != stop || session.selectedFrameID != frame {
                if self.phase != .idle { self.close(.resume) }
            }
            stop = session.stopCount
            frame = session.selectedFrameID
        }
    }

    // MARK: State

    /// The seconds since the hover started.
    /// Rounded to the microsecond, so a frame at +708 ms is at the fade's
    /// start whatever the clock's floating-point error.
    public var elapsed: Double { Self.micro(now() - hoverStart) }

    static func micro(_ t: Double) -> Double { (t * 1_000_000).rounded() / 1_000_000 }

    /// The tip's opacity now (0 until the fade starts).
    public var opacity: Double {
        guard phase == .shown else { return 0 }
        return DataTipTiming.opacity(elapsed: elapsed, contentAt: contentAt.map { Self.micro($0 - hoverStart) })
    }

    /// The popover is on screen (from the fade's start).
    public var isPresented: Bool { phase == .shown && elapsed >= DataTipTiming.fadeStart }

    /// The platform should call `frame()` again soon (the dwell, the
    /// lookup, the fade or a pending leave run).
    public var needsFrames: Bool {
        switch phase {
        case .idle: false
        case .dwelling, .lookingUp: true
        case .shown: opacity < 1 || leftAt != nil
        }
    }

    // MARK: Input

    /// The pointer moved: onto `expression` (whose word is at `wordRect`)
    /// in `file`, or off any (nil). `overTip`: the pointer is over the
    /// shown popover or in the keep region between it and the word.
    /// `validate` checks, once the dwell has passed, that the expression is
    /// code (`DataTipExpression.isCode`; it reads the whole text).
    public func pointer(over expression: DataTipExpression?, wordRect: CGRect = .zero, file: String?, overTip: Bool = false,
                        validate: ((DataTipExpression) -> Bool)? = nil) {
        let t = now()
        if let e = expression, let r = rejected, r.word == e.word, r.file == file { return }
        rejected = nil
        if let e = expression, let cur = self.expression, e.word == cur.word, file == self.file, phase != .idle {
            leftAt = nil
            return
        }
        if phase == .shown, overTip {
            leftAt = nil
            return
        }
        if phase == .shown {
            // Off the word: close after the grace unless the pointer
            // reaches the tip (or another expression replaces it).
            if expression == nil {
                if leftAt == nil { leftAt = t }
                return
            }
            close(.replaced)
        } else if phase != .idle {
            reset()
        }
        guard let e = expression, isPaused() else {
            if phase != .idle { reset() }
            return
        }
        self.expression = e
        self.file = file
        self.wordRect = wordRect
        self.validate = validate
        hoverStart = t
        phase = .dwelling
        onChange?()
    }

    /// The pointer entered (true) or left (false) the popover.
    public func pointerOverTip(_ over: Bool) {
        pointerOverTip = over
        if over { leftAt = nil } else if phase == .shown, leftAt == nil { leftAt = now() }
    }

    /// One step of the timing; true while more frames are needed.
    @discardableResult
    public func frame() -> Bool {
        let t = now()
        switch phase {
        case .idle:
            break
        case .dwelling:
            guard isPaused() else { reset(); break }
            guard elapsed >= DataTipTiming.dwell, let e = expression else { break }
            if let v = validate, !v(e) {
                let f = file
                reset()
                rejected = (e.word, f)
                break
            }
            startLookup()
        case .lookingUp:
            break
        case .shown:
            if let l = leftAt, !pointerOverTip, t - l >= DataTipTiming.leaveGrace { close(.pointerLeft) }
        }
        if phase == .shown { onChange?() }
        return needsFrames
    }

    private func startLookup() {
        guard let e = expression else { return }
        phase = .lookingUp
        generation += 1
        let g = generation
        lookupTask = Task { [weak self] in
            guard let self else { return }
            let v = await self.lookup(e)
            guard g == self.generation, self.phase == .lookingUp else { return }
            guard let v else {
                self.close(.noValue)
                return
            }
            // B7-F15: an aggregate's summary is made from its members when
            // the debugger's own says nothing; they are read before the
            // tip shows (and kept: expanding the row reads them no more).
            if DataTipSummary.needsChildren(v.variable) {
                let kids = await self.fetchChildren(v.variable.variablesReference)
                guard g == self.generation, self.phase == .lookingUp else { return }
                self.children[v.variable.name] = kids
            }
            self.value = v
            self.contentAt = self.now()
            self.phase = .shown
            self.onChange?()
        }
    }

    /// Waits for a pending lookup (tests).
    public func settle() async { await lookupTask?.value }

    /// Closes the tip (Escape, typing, a scroll, the program resuming, a
    /// click) or the hover before it. True when a tip was shown (Escape is
    /// then used up).
    @discardableResult
    public func close(_ reason: CloseReason) -> Bool {
        guard phase != .idle else { return false }
        let wasShown = phase == .shown
        lastCloseReason = reason
        reset()
        return wasShown
    }

    private func reset() {
        generation += 1
        lookupTask?.cancel()
        lookupTask = nil
        phase = .idle
        expression = nil
        file = nil
        value = nil
        contentAt = nil
        expanded = []
        children = [:]
        pointerOverTip = false
        leftAt = nil
        validate = nil
        onChange?()
    }

    // MARK: Rows

    /// The rows: the value, then expanded aggregates' children under them.
    public var rows: [DataTipRow] {
        guard phase == .shown, let v = value?.variable else { return [] }
        var out: [DataTipRow] = []
        func add(_ v: Variable, id: String, level: Int) {
            let open = expanded.contains(id) && v.variablesReference != 0
            out.append(DataTipRow(id: id, level: level, name: v.name, type: DataTipRow.typeText(v.type), value: v.value,
                                  reference: v.variablesReference, isExpanded: open, members: children[id]))
            guard open, let kids = children[id] else { return }
            for k in kids { add(k, id: id + "/" + k.name, level: level + 1) }
        }
        add(v, id: v.name, level: 0)
        return out
    }

    /// The "i" button: the shown expression's description in the console.
    /// The tip stays.
    public func printDescription() async {
        guard phase == .shown, let e = expression else { return }
        await printDescriptionOf?(e.text)
    }

    /// The Quick Look (eye) text: the root's name and value.
    public var quickLookText: String? {
        guard phase == .shown, let v = value?.variable else { return nil }
        return "\(v.name) = \(v.value)"
    }

    /// Expands or collapses a row (its children fetched once per tip).
    public func setExpanded(_ id: String, _ on: Bool) async {
        guard let row = rows.first(where: { $0.id == id }), row.isExpandable else { return }
        if !on {
            expanded.remove(id)
            onChange?()
            return
        }
        expanded.insert(id)
        onChange?()
        let g = generation
        let kids: [Variable]
        if let known = children[id] {
            kids = known
        } else {
            kids = await fetchChildren(row.reference)
            guard g == generation else { return }
            children[id] = kids
            onChange?()
        }
        // The members' own summaries (B7-F15), for the aggregates among them.
        for k in kids.prefix(Self.memberSummaryLimit) where DataTipSummary.needsChildren(k) && children[id + "/" + k.name] == nil {
            let grand = await fetchChildren(k.variablesReference)
            guard g == generation else { return }
            children[id + "/" + k.name] = grand
            onChange?()
        }
    }

    /// The members of an expanded row whose summaries are read (B7-F15).
    public static let memberSummaryLimit = 16
}
