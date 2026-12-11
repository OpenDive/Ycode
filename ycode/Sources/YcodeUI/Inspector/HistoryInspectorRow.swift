import AppKit
import YcodeIDECore

/// One History inspector row (P-093, `HistoryInspectorLook`): 41 points
/// with a 1-point separator under it; the author in bold, then the
/// message; at the right the short id in a badge, then the short date
/// ("1/5/26"). No hover highlight; selected: #203955 with #007AFF lines at
/// its top and bottom. A click shows the commit in Code Review.
@MainActor
final class HistoryInspectorRow: NSView {
    let left: NSStackView
    let right: NSStackView
    let button: NSButton
    let accessibilityText: String
    private let hashBadge: NSTextField
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true; updateBadge() } } }

    init(commit c: GitRepository.Commit, target: AnyObject, action: Selector, tag: Int) {
        let author = NSTextField(labelWithString: c.authorName)
        author.font = .boldSystemFont(ofSize: 11)
        author.lineBreakMode = .byTruncatingTail
        let subject = NSTextField(labelWithString: c.subject)
        subject.font = .systemFont(ofSize: 11)
        subject.textColor = .labelColor
        subject.lineBreakMode = .byTruncatingTail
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
        for v in [left, right, button] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: CGFloat(HistoryInspectorLook.rowHeight)),
            left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            left.centerYAnchor.constraint(equalTo: centerYAnchor),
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
