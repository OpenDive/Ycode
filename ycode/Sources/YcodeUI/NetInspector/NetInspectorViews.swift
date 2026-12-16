import AppKit
import YcodeSimFeatures

// The Network inspector's small views (docs/beta7/b7-netinspect.md §UI):
// the empty states, the status colours, the Headers tab's key/value lists
// and the Timing tab's waterfall. Ycode-only UI (Xcode has no network
// inspector): HIG, OS 26 Liquid Glass; sizes and texts come from
// `NetInspectorLayout` and `NetInspectorTexts` so the Linux window matches.

/// The colours of the inspector (both IDEs use the same system colours).
@MainActor
public enum NetInspectorColors {
    /// The Status column's text colour.
    public static func status(_ c: NetRecord.StatusClass) -> NSColor {
        switch c {
        case .success: return .systemGreen
        case .redirect: return .systemTeal
        case .clientError: return .systemOrange
        case .serverError, .failed: return .systemRed
        case .pending: return .secondaryLabelColor
        case .neutral: return .labelColor
        }
    }

    /// The Timing tab's bar colours, by phase title (`NetTiming.phases`).
    public static func phase(_ title: String) -> NSColor {
        switch title {
        case "Queued": return .systemGray
        case "DNS Lookup": return .systemTeal
        case "Connecting": return .systemOrange
        case "TLS Handshake": return .systemPurple
        case "Sending": return .systemGreen
        case "Waiting": return .systemBlue
        case "Receiving": return .systemIndigo
        default: return .systemGray
        }
    }
}

/// A centered title and detail (No Selection, No Requests, No Mock Rules),
/// as the system's content-unavailable views look.
@MainActor
public final class NetEmptyStateView: NSView {
    public let titleLabel = NSTextField(labelWithString: "")
    public let detailLabel = NSTextField(wrappingLabelWithString: "")

    public init() {
        super.init(frame: .zero)
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.alignment = .center
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.alignment = .center
        detailLabel.isSelectable = false
        let stack = NSStackView(views: [titleLabel, detailLabel])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public func set(_ title: String, _ detail: String = "") {
        titleLabel.stringValue = title
        detailLabel.stringValue = detail
        detailLabel.isHidden = detail.isEmpty
    }

    override public func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A flipped document view: its content starts at the top of a scroll view.
final class NetFlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A scroll view whose document view is as wide as the scroll view and as
/// tall as its content (top-aligned).
@MainActor
func netVerticalScroll(_ content: NSView, inset: CGFloat = 12) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.autohidesScrollers = true
    let doc = NetFlippedView()
    doc.translatesAutoresizingMaskIntoConstraints = false
    content.translatesAutoresizingMaskIntoConstraints = false
    doc.addSubview(content)
    scroll.documentView = doc
    NSLayoutConstraint.activate([
        doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
        doc.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
        doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
        content.topAnchor.constraint(equalTo: doc.topAnchor, constant: inset),
        content.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: inset),
        content.trailingAnchor.constraint(lessThanOrEqualTo: doc.trailingAnchor, constant: -inset),
        doc.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: inset),
    ])
    // The content fills the width, below the window's own size priority
    // (a content width never resizes the window).
    let fill = content.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -inset)
    fill.priority = .init(490)
    fill.isActive = true
    return scroll
}

/// The Headers tab: sections (General, Request Headers, Response Headers),
/// each a two-column key/value list, keys `keyColumnWidth` wide.
@MainActor
public final class NetHeadersView: NSView {
    public private(set) var sections: [(String, [(String, String)])] = []
    let stack = NSStackView()

    public init() {
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public func show(_ sections: [(String, [(String, String)])]) {
        self.sections = sections
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        for (title, pairs) in sections {
            let head = NSTextField(labelWithString: title)
            head.font = .systemFont(ofSize: 12, weight: .semibold)
            stack.addArrangedSubview(head)
            let rows: [[NSView]] = pairs.isEmpty ? [[Self.key(""), Self.value("None", secondary: true)]]
                : pairs.map { [Self.key($0.0), Self.value($0.1)] }
            let grid = NSGridView(views: rows)
            grid.rowSpacing = 3
            grid.columnSpacing = 12
            grid.column(at: 0).width = CGFloat(NetInspectorLayout.keyColumnWidth)
            grid.column(at: 1).xPlacement = .fill
            grid.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(grid)
            grid.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    static func key(_ s: String) -> NSTextField {
        let f = NSTextField(labelWithString: s)
        f.font = .systemFont(ofSize: 12)
        f.textColor = .secondaryLabelColor
        f.lineBreakMode = .byTruncatingMiddle
        f.toolTip = s.isEmpty ? nil : s
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return f
    }

    static func value(_ s: String, secondary: Bool = false) -> NSTextField {
        let f = NSTextField(wrappingLabelWithString: s)
        f.font = .systemFont(ofSize: 12)
        f.textColor = secondary ? .tertiaryLabelColor : .labelColor
        f.isSelectable = true
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return f
    }
}

/// The Timing tab's waterfall: per phase its title, a bar placed by
/// `NetPresentation.timingRows` (start and length as fractions of the
/// total) and its milliseconds; a Total row under them.
@MainActor
public final class NetTimingView: NSView {
    public private(set) var rows: [(title: String, ms: Double, start: Double, length: Double)] = []
    public private(set) var total: Double = 0
    static let rowHeight: CGFloat = 24
    static let inset: CGFloat = 12
    static let msWidth: CGFloat = 76

    override public var isFlipped: Bool { true }

    public func show(_ record: NetRecord?) {
        rows = record.map(NetPresentation.timingRows) ?? []
        total = record.map { $0.duration() * 1000 } ?? 0
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: Self.inset * 2 + Self.rowHeight * CGFloat(max(1, rows.count + 1)))
    }

    /// Where the bars go in the current width (one per row).
    public func barFrames() -> [NSRect] {
        let x0 = Self.inset + CGFloat(NetInspectorLayout.timingTitleWidth) + 8
        let width = max(10, bounds.width - x0 - Self.msWidth - Self.inset)
        let h = CGFloat(NetInspectorLayout.timingBarHeight)
        return rows.enumerated().map { i, r in
            NSRect(x: x0 + width * CGFloat(r.start), y: Self.inset + Self.rowHeight * CGFloat(i) + (Self.rowHeight - h) / 2,
                   width: max(2, width * CGFloat(r.length)), height: h)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let font = NSFont.systemFont(ofSize: 12)
        let digits = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        guard !rows.isEmpty else {
            let s = NSAttributedString(string: NetInspectorTexts.noTiming, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
            s.draw(at: NSPoint(x: Self.inset, y: Self.inset + 4))
            return
        }
        let bars = barFrames()
        let right = NSMutableParagraphStyle()
        right.alignment = .right
        func text(_ s: String, row: Int, x: CGFloat, width: CGFloat, attrs: [NSAttributedString.Key: Any]) {
            let y = Self.inset + Self.rowHeight * CGFloat(row) + (Self.rowHeight - 16) / 2
            NSAttributedString(string: s, attributes: attrs).draw(in: NSRect(x: x, y: y, width: width, height: 16))
        }
        let msX = bounds.width - Self.inset - Self.msWidth
        for (i, r) in rows.enumerated() {
            text(r.title, row: i, x: Self.inset, width: CGFloat(NetInspectorLayout.timingTitleWidth),
                 attrs: [.font: font, .foregroundColor: NSColor.labelColor])
            // The track, then the phase's bar on it.
            var track = bars[i]
            track.origin.x = Self.inset + CGFloat(NetInspectorLayout.timingTitleWidth) + 8
            track.size.width = max(10, msX - track.origin.x)
            NSColor.quaternaryLabelColor.withAlphaComponent(0.25).setFill()
            NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
            NetInspectorColors.phase(r.title).setFill()
            NSBezierPath(roundedRect: bars[i], xRadius: bars[i].height / 2, yRadius: bars[i].height / 2).fill()
            text(NetPresentation.milliseconds(r.ms), row: i, x: msX, width: Self.msWidth,
                 attrs: [.font: digits, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: right])
        }
        let last = rows.count
        let sep = Self.inset + Self.rowHeight * CGFloat(last) + 1
        NSColor.separatorColor.setFill()
        NSRect(x: Self.inset, y: sep, width: bounds.width - 2 * Self.inset, height: 1).fill()
        text("Total", row: last, x: Self.inset, width: CGFloat(NetInspectorLayout.timingTitleWidth),
             attrs: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor])
        text(NetPresentation.milliseconds(total), row: last, x: msX, width: Self.msWidth,
             attrs: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: right])
    }
}

/// A read-only, selectable text view in a scroll view (bodies).
@MainActor
func netBodyTextView() -> (NSScrollView, NSTextView) {
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.autohidesScrollers = true
    let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    tv.minSize = .zero
    tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    tv.isVerticallyResizable = true
    tv.isHorizontallyResizable = false
    tv.autoresizingMask = [.width]
    tv.textContainer?.widthTracksTextView = true
    scroll.documentView = tv
    tv.isEditable = false
    tv.isSelectable = true
    tv.isRichText = false
    tv.drawsBackground = false
    tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
    tv.textColor = .labelColor
    tv.textContainerInset = NSSize(width: 8, height: 10)
    return (scroll, tv)
}
