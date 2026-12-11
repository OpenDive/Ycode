import AppKit
import YcodeBuild
import YcodeIDECore

// P-122: the build log's controls and rows on macOS, drawn from
// `BuildLogChrome` and `BuildLogPage.Row` as the Linux IDE draws them
// (`ycode-ide/BuildLogView.swift`; `workflows-observed.md` §7): the scope
// bar's toggles with their pills, Export…, the target row with its glyph and
// red badge, 18-point step, task and message rows with right-aligned
// counters and the transcript button, the 42-point summary row, and a
// transcript in a bordered box under its step.

/// A fill in a measured colour per appearance (the bar's separators).
final class BuildLogFillView: NSView {
    let hex: (Bool) -> UInt32
    init(_ hex: @escaping (Bool) -> UInt32) {
        self.hex = hex
        super.init(frame: .zero)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// An sRGB colour that follows the appearance it is drawn in.
    static func color(_ hex: @escaping (Bool) -> UInt32) -> NSColor {
        NSColor(name: nil) { a in
            let v = hex(a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            return NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Self.color(hex).setFill()
        bounds.fill()
    }
}

/// One scope-bar toggle: its title in 11 points; selected, a pill (#335273,
/// light #D1E7FF with blue text).
public final class BuildLogScopeButton: NSButton {
    public internal(set) var isOn = false { didSet { needsDisplay = true } }

    init(_ t: BuildLogChrome.Toggle) {
        super.init(frame: .zero)
        title = t.title
        toolTip = t.help
        isBordered = false
        setButtonType(.momentaryChange)
        font = .systemFont(ofSize: CGFloat(BuildLogChrome.toggleFontSize))
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(t.title)
        setAccessibilityHelp(t.help)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override var intrinsicContentSize: NSSize {
        let w = (title as NSString).size(withAttributes: [.font: font ?? .systemFont(ofSize: 11)]).width
        return NSSize(width: ceil(w) + 2 * CGFloat(BuildLogChrome.togglePadding), height: CGFloat(BuildLogChrome.toggleHeight))
    }

    public override func draw(_ dirtyRect: NSRect) {
        let r = CGFloat(BuildLogChrome.pillRadius)
        if isOn {
            BuildLogFillView.color(BuildLogChrome.selectedPill).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
        }
        let color = isOn ? BuildLogFillView.color(BuildLogChrome.selectedText) : NSColor.labelColor
        let text = NSAttributedString(string: title, attributes: [.font: font ?? .systemFont(ofSize: 11), .foregroundColor: color])
        let s = text.size()
        text.draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2))
    }
}

/// A group of exclusive scope-bar toggles ("All" | "Recent"; the message
/// filters). `selectedSegment` mirrors a segmented control's.
public final class BuildLogToggleGroup: NSView {
    public let buttons: [BuildLogScopeButton]
    /// Called after a click changes the selection.
    var onChange: () -> Void = {}

    init(_ toggles: [BuildLogChrome.Toggle]) {
        buttons = toggles.map(BuildLogScopeButton.init)
        super.init(frame: .zero)
        let stack = NSStackView(views: buttons)
        stack.spacing = CGFloat(BuildLogChrome.toggleSpacing)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        for (i, b) in buttons.enumerated() {
            b.tag = i
            b.target = self
            b.action = #selector(clicked(_:))
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The selected toggle (no action is sent when set from code).
    public var selectedSegment: Int {
        get { buttons.firstIndex { $0.isOn } ?? -1 }
        set { for (i, b) in buttons.enumerated() { b.isOn = i == newValue } }
    }
    public var segmentCount: Int { buttons.count }
    public func label(forSegment i: Int) -> String? { buttons.indices.contains(i) ? buttons[i].title : nil }

    @objc func clicked(_ b: NSButton) {
        guard selectedSegment != b.tag else { return }
        selectedSegment = b.tag
        onChange()
    }
}

/// "Export…" (66 × 22), with its help text.
public final class BuildLogExportButton: NSButton {
    init() {
        super.init(frame: .zero)
        title = BuildLogChrome.exportTitle
        toolTip = BuildLogChrome.exportHelp
        bezelStyle = .push
        controlSize = .small
        font = .systemFont(ofSize: CGFloat(BuildLogChrome.toggleFontSize))
        setAccessibilityHelp(BuildLogChrome.exportHelp)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: CGFloat(BuildLogChrome.exportSize.width)).isActive = true
        heightAnchor.constraint(equalToConstant: CGFloat(BuildLogChrome.exportSize.height)).isActive = true
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// Ycode's own status glyph (`BuildLogGlyph`): a disc with a knocked-out mark.
final class BuildLogGlyphView: NSView {
    let status: BuildLogStatus
    init(status: BuildLogStatus) {
        self.status = status
        super.init(frame: NSRect(x: 0, y: 0, width: BuildLogGlyph.size, height: BuildLogGlyph.size))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(BuildLogGlyph.label(status))
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    static func color(_ s: BuildLogStatus) -> NSColor {
        switch s {
        case .succeeded: .systemGreen
        case .error: Theme.errorColor
        case .warning: .systemYellow
        case .cancelled: .systemGray
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let k = bounds.width / BuildLogGlyph.size
        Self.color(status).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        NSColor.white.setStroke()
        for line in BuildLogGlyph.mark(status) {
            let p = NSBezierPath()
            p.lineWidth = BuildLogGlyph.markWidth * k
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            for (i, pt) in line.enumerated() {
                let q = NSPoint(x: pt.0 * k, y: pt.1 * k)
                if i == 0 { p.move(to: q) } else { p.line(to: q) }
            }
            p.stroke()
        }
    }
}

/// An issue-count badge: a red disc with the error count, on a target
/// row's glyph (and kept for callers that show a count).
public final class BuildLogBadgeView: NSView {
    public let badge: BuildLogPage.Badge
    init(badge: BuildLogPage.Badge) {
        self.badge = badge
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("\(badge.count) \(badge.isError ? "error" : "warning")\(badge.count == 1 ? "" : "s")")
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func draw(_ dirtyRect: NSRect) {
        (badge.isError ? Theme.errorColor : NSColor.systemYellow).setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
}

/// A target's glyph: Ycode's rounded square in the accent colour, with a
/// red badge at its lower right when the target has errors.
final class BuildLogTargetGlyphView: NSView {
    let badge: BuildLogPage.Badge?
    private(set) var badgeView: BuildLogBadgeView?
    init(badge: BuildLogPage.Badge?) {
        self.badge = badge
        super.init(frame: .zero)
        if let badge {
            let b = BuildLogBadgeView(badge: badge)
            badgeView = b
            addSubview(b)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Target")
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let b = CGFloat(BuildLogChrome.targetBadgeSize)
        badgeView?.frame = NSRect(x: bounds.maxX - b + 1, y: bounds.maxY - b + 1, width: b, height: b)
    }

    override func draw(_ dirtyRect: NSRect) {
        InspectorStyle.targetIcon(side: bounds.width).draw(in: bounds)
    }
}

/// A row's right-end counters: "⚠ 1  ✖ 1" (warnings, then errors).
final class BuildLogCountersView: NSStackView {
    init(errors: Int, warnings: Int) {
        super.init(frame: .zero)
        spacing = 6
        let side = CGFloat(BuildLogChrome.messageIconSize)
        for c in BuildLogChrome.counters(errors: errors, warnings: warnings) {
            let icon = BuildLogMessageIcon(isError: c.isError)
            icon.widthAnchor.constraint(equalToConstant: side).isActive = true
            icon.heightAnchor.constraint(equalToConstant: side).isActive = true
            let n = NSTextField(labelWithString: "\(c.count)")
            n.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            n.textColor = .secondaryLabelColor
            let pair = NSStackView(views: [icon, n])
            pair.spacing = 2
            addArrangedSubview(pair)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("\(warnings) warnings, \(errors) errors")
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A 10 × 10 warning (yellow triangle) or error (red octagon) icon.
final class BuildLogMessageIcon: NSImageView {
    let isError: Bool
    init(isError: Bool) {
        self.isError = isError
        super.init(frame: .zero)
        let side = CGFloat(BuildLogChrome.messageIconSize)
        image = NSImage(systemSymbolName: isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill", accessibilityDescription: isError ? "Error" : "Warning")
        symbolConfiguration = .init(pointSize: side, weight: .regular)
        contentTintColor = isError ? Theme.errorColor : .systemYellow
        imageScaling = .scaleProportionallyUpOrDown
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// The transcript button: 33 × 13, a "≡" on a rounded #323232 fill.
final class BuildLogTranscriptButton: NSButton {
    var shown = false { didSet { needsDisplay = true } }
    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = CGFloat(BuildLogChrome.transcriptButtonRadius)
        BuildLogFillView.color(BuildLogChrome.transcriptButtonFill).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
        let glyph = NSAttributedString(string: BuildLogChrome.transcriptButtonGlyph, attributes: [
            .font: NSFont.systemFont(ofSize: CGFloat(BuildLogChrome.transcriptButtonGlyphSize), weight: .semibold),
            .foregroundColor: shown ? NSColor.controlAccentColor : NSColor.secondaryLabelColor,
        ])
        let s = glyph.size()
        glyph.draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2))
    }
}

/// A section, step, issue or summary row.
final class BuildLogRowView: NSView {
    let row: BuildLogPage.Row
    var onDisclosure: () -> Void = {}
    var onTranscript: () -> Void = {}
    private(set) var disclosure: NSButton?
    /// The step's status glyph, a message's icon, the target's glyph, or
    /// the summary's check circle or octagon.
    private(set) var glyph: NSView?
    let title: NSTextField
    private(set) var detail: NSTextField?
    /// A target row's red badge (on its glyph).
    var badge: BuildLogBadgeView? { (glyph as? BuildLogTargetGlyphView)?.badgeView }
    private(set) var counters: BuildLogCountersView?
    /// The transcript button (steps with raw lines).
    private(set) var transcriptButton: NSButton?

    init(row r: BuildLogPage.Row) {
        row = r
        title = NSTextField(labelWithString: r.title)
        super.init(frame: .zero)
        let bold = r.kind == .section || r.kind == .summary
        title.font = bold ? .boldSystemFont(ofSize: 12) : .systemFont(ofSize: 11)
        title.lineBreakMode = .byTruncatingTail
        title.textColor = .labelColor
        addSubview(title)
        if let open = r.isOpen {
            let d = NSButton(title: "", target: self, action: #selector(disclose))
            d.bezelStyle = .disclosure
            d.setButtonType(.pushOnPushOff)
            d.controlSize = .small
            d.state = open ? .on : .off
            d.setAccessibilityLabel(open ? "Collapse" : "Expand")
            disclosure = d
            addSubview(d)
        }
        switch r.kind {
        case .summary:
            let ok = r.status == .succeeded
            let side = CGFloat(ok ? BuildLogChrome.successIconSize : BuildLogChrome.failureIconSize)
            let icon = NSImageView(image: NSImage(systemSymbolName: ok ? "checkmark.circle.fill" : "xmark.octagon.fill",
                                                  accessibilityDescription: ok ? "Succeeded" : "Failed") ?? NSImage())
            icon.symbolConfiguration = .init(pointSize: side, weight: .regular)
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.contentTintColor = ok ? BuildLogFillView.color { _ in BuildLogChrome.successColor } : Theme.errorColor
            glyph = icon
        case .section where r.isTarget:
            glyph = BuildLogTargetGlyphView(badge: r.badge)
        case .issue:
            glyph = BuildLogMessageIcon(isError: r.severity == .error)
        case .step:
            glyph = r.status.map { BuildLogGlyphView(status: $0) }
        default:
            break
        }
        if let g = glyph { addSubview(g) }
        if let text = r.detail {
            let d = NSTextField(labelWithString: text)
            d.font = .systemFont(ofSize: 11)
            d.textColor = .secondaryLabelColor
            d.lineBreakMode = .byTruncatingTail
            detail = d
            addSubview(d)
        }
        if r.kind == .step, r.errors + r.warnings > 0 {
            let c = BuildLogCountersView(errors: r.errors, warnings: r.warnings)
            counters = c
            addSubview(c)
        }
        if r.hasTranscript {
            let t = BuildLogTranscriptButton()
            t.shown = r.transcriptShown
            t.target = self
            t.action = #selector(transcript)
            t.toolTip = r.transcriptShown ? "Hide the transcript" : "Show the transcript"
            t.setAccessibilityLabel(t.toolTip)
            transcriptButton = t
            addSubview(t)
        }
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    @objc func disclose() { onDisclosure() }
    @objc func transcript() { onTranscript() }

    /// The title's left edge for a row at `depth`.
    static func leading(depth: Int) -> CGFloat { 8 + CGFloat(depth) * BuildLogMetrics.indent }

    override func layout() {
        super.layout()
        let h = bounds.height
        var x = Self.leading(depth: row.depth)
        if let d = disclosure { d.frame = NSRect(x: x, y: (h - 16) / 2, width: 13, height: 16) }
        x += 16
        var right = bounds.width - 10
        if let t = transcriptButton {
            let s = BuildLogChrome.transcriptButtonSize
            t.frame = NSRect(x: right - CGFloat(s.width), y: (h - CGFloat(s.height)) / 2, width: CGFloat(s.width), height: CGFloat(s.height))
            right -= CGFloat(s.width) + 8
        }
        if let c = counters {
            let w = c.fittingSize.width
            c.frame = NSRect(x: right - w, y: (h - 14) / 2, width: w, height: 14)
            right -= w + 8
        }
        switch row.kind {
        case .summary, .section where row.isTarget:
            // The icon, then the bold line over the grey one.
            let side: CGFloat = row.kind == .summary ? CGFloat(row.status == .succeeded ? BuildLogChrome.successIconSize : BuildLogChrome.failureIconSize)
                : CGFloat(BuildLogChrome.targetGlyphSize)
            glyph?.frame = NSRect(x: x, y: (h - side) / 2, width: side, height: side)
            x += side + 6
            let top = (h - 31) / 2
            title.frame = NSRect(x: x, y: top, width: max(0, right - x), height: 16)
            detail?.frame = NSRect(x: x, y: top + 16, width: max(0, right - x), height: 15)
        default:
            if let g = glyph {
                let side = g is BuildLogMessageIcon ? CGFloat(BuildLogChrome.messageIconSize) : CGFloat(BuildLogGlyph.size)
                g.frame = NSRect(x: x, y: (h - side) / 2, width: side, height: side)
                x += side + 5
            }
            let th = ceil(title.intrinsicContentSize.height)
            // The title's own width (its text plus the label's insets), at most to the counters.
            let tw = min(ceil(title.attributedStringValue.size().width) + 5, max(0, right - x))
            title.frame = NSRect(x: x, y: (h - th) / 2, width: tw, height: th)
            if let d = detail {
                let dx = x + tw + 6
                d.frame = NSRect(x: dx, y: (h - th) / 2, width: max(0, right - dx), height: th)
            }
        }
    }
}

/// A step's transcript: its raw lines, monospaced, in a bordered box under
/// the step, drawn in the same pass as the rows (no grey placeholder).
public final class BuildLogTranscriptBox: NSView {
    let row: BuildLogPage.Row
    public let text: NSTextField

    init(row r: BuildLogPage.Row) {
        row = r
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = BuildLogMetrics.transcriptLineHeight
        style.maximumLineHeight = BuildLogMetrics.transcriptLineHeight
        style.lineBreakMode = .byClipping
        text = NSTextField(labelWithAttributedString: NSAttributedString(string: r.lines.joined(separator: "\n"), attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: BuildLogMetrics.transcriptFontSize, weight: .regular),
            .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ]))
        text.maximumNumberOfLines = 0
        text.isSelectable = true
        super.init(frame: .zero)
        addSubview(text)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Transcript")
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    public override var isFlipped: Bool { true }

    /// The bordered box, inset under the step's title.
    public var boxRect: NSRect {
        let x = BuildLogRowView.leading(depth: row.depth) + 16
        return NSRect(x: x, y: 4, width: max(0, bounds.width - x - 12), height: max(0, bounds.height - 8))
    }

    public override func layout() {
        super.layout()
        let p = BuildLogMetrics.transcriptPadding
        text.frame = boxRect.insetBy(dx: p, dy: p)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let r = BuildLogMetrics.transcriptCornerRadius
        let w = BuildLogMetrics.transcriptBorderWidth
        let path = NSBezierPath(roundedRect: boxRect.insetBy(dx: w / 2, dy: w / 2), xRadius: r, yRadius: r)
        NSColor.textBackgroundColor.setFill()
        path.fill()
        path.lineWidth = w
        NSColor.separatorColor.setStroke()
        path.stroke()
    }
}
