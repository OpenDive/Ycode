import AppKit
import YcodeIDECore

/// One History inspector row (P-093, `HistoryInspectorLook`): about 41
/// points with a 1-point separator under it; the author badge (a filled
/// circle with the initials, B7-F14), the author in bold, then the message,
/// which wraps (the row grows); at the right the short id in a badge, then
/// the short date
/// ("1/5/26"). No hover highlight; selected: #203955 with #007AFF lines at
/// its top and bottom. A click shows the commit in Code Review.
@MainActor
final class HistoryInspectorRow: NSView {
    let left: NSStackView
    let right: NSStackView
    let button: NSButton
    let accessibilityText: String
    private let hashBadge: NSTextField
    /// The author badge: a filled circle with the initials (B7-F14).
    let avatar: HistoryAvatarView
    /// The message label (it wraps).
    let messageLabel: NSTextField
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true; updateBadge() } } }

    init(commit c: GitRepository.Commit, target: AnyObject, action: Selector, tag: Int) {
        let author = NSTextField(labelWithString: c.authorName)
        author.font = .boldSystemFont(ofSize: 11)
        author.lineBreakMode = .byTruncatingTail
        let subject = NSTextField(wrappingLabelWithString: c.subject)
        subject.font = .systemFont(ofSize: 11)
        subject.textColor = .labelColor
        subject.maximumNumberOfLines = HistoryInspectorLook.messageLineLimit
        subject.lineBreakMode = .byWordWrapping
        subject.cell?.truncatesLastVisibleLine = true
        subject.preferredMaxLayoutWidth = 160
        messageLabel = subject
        avatar = HistoryAvatarView(initials: HistoryInspectorLook.initials(c.authorName))
        let date = NSTextField(labelWithString: HistoryInspectorLook.date(c.date))
        date.font = .systemFont(ofSize: 10)
        date.textColor = Self.dynamic(HistoryInspectorLook.dateColor, light: .secondaryLabelColor)
        date.alignment = .right
        hashBadge = NSTextField(labelWithString: " \(c.shortHash) ")
        hashBadge.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        hashBadge.textColor = .secondaryLabelColor
        hashBadge.alignment = .center
        hashBadge.drawsBackground = false
        hashBadge.wantsLayer = true
        hashBadge.layer?.cornerRadius = CGFloat(HistoryInspectorLook.capsuleRadius)
        left = NSStackView(views: [author, subject])
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 2
        left.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for l in [author, subject] { l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        right = NSStackView(views: [hashBadge, date])
        right.orientation = .vertical
        right.alignment = .trailing
        right.spacing = 2
        for v in [right, hashBadge, date] as [NSView] {
            v.setContentHuggingPriority(.required, for: .horizontal)
            v.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        button = NSButton(title: "", target: target, action: action)
        button.isBordered = false
        button.isTransparent = true
        button.tag = tag
        accessibilityText = "\(c.authorName), \(c.subject)"
        button.setAccessibilityLabel(accessibilityText)
        super.init(frame: .zero)
        for v in [avatar, left, right, button] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let L = HistoryInspectorLook.self
        NSLayoutConstraint.activate([
            // About 41 points; taller when the message wraps (B7-F14).
            heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(L.rowHeight)),
            avatar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            avatar.centerYAnchor.constraint(equalTo: centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: CGFloat(L.avatarSize)),
            avatar.heightAnchor.constraint(equalToConstant: CGFloat(L.avatarSize)),
            left.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: CGFloat(L.avatarGap)),
            left.centerYAnchor.constraint(equalTo: centerYAnchor),
            left.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 5),
            left.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -5),
            right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            right.centerYAnchor.constraint(equalTo: centerYAnchor),
            left.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -8),
            button.leadingAnchor.constraint(equalTo: leadingAnchor), button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor), button.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        updateBadge()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    private static func dynamic(_ dark: UInt32, light: NSColor) -> NSColor {
        NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(editorHex: dark) : light }
    }

    /// The badge's fill (#2E2F30; #263E5A while selected).
    var badgeColor: NSColor {
        isDark ? NSColor(editorHex: isSelected ? HistoryInspectorLook.selectedBadge : HistoryInspectorLook.badgeFill)
            : (isSelected ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.25) : NSColor.quaternaryLabelColor)
    }

    private func updateBadge() { hashBadge.layer?.backgroundColor = badgeColor.cgColor }

    /// The message wraps at the column's width: from the column's leading
    /// edge to 8 before the id and date. B7-F15: it followed the label's
    /// own frame, which follows the text's width at the previous guess, so
    /// a message wider than the column but narrower than the first guess
    /// (160) stayed on one line, cut, and long ones narrowed pass by pass.
    /// The height that width needs is applied in the same pass.
    override func layout() {
        super.layout()
        let column = right.frame.minX - 8 - left.frame.minX
        guard column > 0 else { return }
        let w = max(40, column)
        if abs(messageLabel.preferredMaxLayoutWidth - w) > 0.5 {
            messageLabel.preferredMaxLayoutWidth = w
            messageLabel.invalidateIntrinsicContentSize()
            super.layout()
            superview?.needsLayout = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBadge()
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = isDark
        if isSelected {
            (dark ? NSColor(editorHex: HistoryInspectorLook.selectedFill) : NSColor.selectedContentBackgroundColor.withAlphaComponent(0.2)).setFill()
            bounds.fill()
            (dark ? NSColor(editorHex: HistoryInspectorLook.selectedEdge) : NSColor.controlAccentColor).setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
            NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
        } else {
            (dark ? NSColor(editorHex: HistoryInspectorLook.separator) : NSColor.separatorColor).setFill()
            NSRect(x: 0, y: isFlipped ? bounds.height - 1 : 0, width: bounds.width, height: 1).fill()
        }
    }
}

/// The History inspector's author badge (B7-F14): a filled circle with the
/// author's initials in white (`HistoryInspectorLook`).
@MainActor
final class HistoryAvatarView: NSView {
    let initials: String

    init(initials: String) {
        self.initials = initials
        super.init(frame: NSRect(x: 0, y: 0, width: HistoryInspectorLook.avatarSize, height: HistoryInspectorLook.avatarSize))
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: HistoryInspectorLook.avatarSize, height: HistoryInspectorLook.avatarSize) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(editorHex: HistoryInspectorLook.avatarFill).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        let a = NSAttributedString(string: initials, attributes: [
            .font: NSFont.systemFont(ofSize: CGFloat(HistoryInspectorLook.avatarFontSize), weight: .semibold), .foregroundColor: NSColor.white,
        ])
        let sz = a.size()
        a.draw(at: NSPoint(x: bounds.midX - sz.width / 2, y: bounds.midY - sz.height / 2))
    }
}
