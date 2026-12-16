import AppKit
import YcodeIDECore

/// The commit details popover's content (P-093, P-073; `CommitDetailsPopover`):
/// the "Actions" field with the caret in it, the commit card, and the
/// action rows with the first selected. Typing narrows the rows; ↑ ↓ move
/// the selection; Return or a click performs it and closes the popover.
@MainActor
public final class CommitDetailsViewController: NSViewController, NSSearchFieldDelegate {
    public let commit: GitRepository.Commit
    public let searchField = NSSearchField()
    public let avatar = AvatarImageView()
    public let authorLabel = NSTextField(labelWithString: "")
    public let hashLabel = AccessibilityValueLabel(labelWithString: "")
    public let dateLabel = NSTextField(labelWithString: "")
    public let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let rowsStack = NSStackView()
    /// The rows shown (after the field's filter), and the selected one.
    public private(set) var shownActions: [CommitDetailsPopover.Action] = CommitDetailsPopover.Action.allCases
    public private(set) var selectedRow = 0
    public private(set) var rowViews: [CommitDetailsActionRow] = []
    /// Runs an action (the window performs it); the popover closes after.
    public var onAction: ((CommitDetailsPopover.Action) -> Void)?
    public var onClose: (() -> Void)?

    public init(commit: GitRepository.Commit) {
        self.commit = commit
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func loadView() {
        let w = CGFloat(CommitDetailsPopover.width), h = CGFloat(CommitDetailsPopover.height)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        preferredContentSize = NSSize(width: w, height: h)
        searchField.placeholderString = CommitDetailsPopover.searchPlaceholder
        searchField.delegate = self
        searchField.focusRingType = .none
        searchField.setAccessibilityIdentifier("commit details actions")
        avatar.image = NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil)
        avatar.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: CGFloat(CommitDetailsPopover.avatarSize) - 4, weight: .regular)
        avatar.contentTintColor = .secondaryLabelColor
        authorLabel.font = .boldSystemFont(ofSize: 13)
        authorLabel.stringValue = commit.authorName
        authorLabel.lineBreakMode = .byTruncatingTail
        hashLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        hashLabel.textColor = .secondaryLabelColor
        hashLabel.stringValue = commit.shortHash
        hashLabel.axValue = CommitDetailsPopover.hashAccessibilityValue(hash: commit.hash, signature: commit.signature)
        dateLabel.font = .systemFont(ofSize: 11)
        dateLabel.textColor = .secondaryLabelColor
        dateLabel.stringValue = CommitDetailsPopover.date(commit.date)
        messageLabel.font = .systemFont(ofSize: 12)
        messageLabel.stringValue = commit.subject
        messageLabel.maximumNumberOfLines = 2
        messageLabel.lineBreakMode = .byTruncatingTail
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 0
        for v in [searchField, avatar, authorLabel, hashLabel, dateLabel, messageLabel, rowsStack] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        let inset = CGFloat(CommitDetailsPopover.inset), side = CGFloat(CommitDetailsPopover.avatarSize)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: inset),
            searchField.widthAnchor.constraint(equalToConstant: CGFloat(CommitDetailsPopover.searchWidth)),
            searchField.heightAnchor.constraint(equalToConstant: CGFloat(CommitDetailsPopover.searchHeight)),
            avatar.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 12),
            avatar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: inset),
            avatar.widthAnchor.constraint(equalToConstant: side),
            avatar.heightAnchor.constraint(equalToConstant: side),
            authorLabel.topAnchor.constraint(equalTo: avatar.topAnchor),
            authorLabel.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            authorLabel.trailingAnchor.constraint(lessThanOrEqualTo: hashLabel.leadingAnchor, constant: -6),
            hashLabel.firstBaselineAnchor.constraint(equalTo: authorLabel.firstBaselineAnchor),
            hashLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
            dateLabel.topAnchor.constraint(equalTo: authorLabel.bottomAnchor, constant: 1),
            dateLabel.leadingAnchor.constraint(equalTo: authorLabel.leadingAnchor),
            messageLabel.topAnchor.constraint(equalTo: dateLabel.bottomAnchor, constant: 2),
            messageLabel.leadingAnchor.constraint(equalTo: authorLabel.leadingAnchor),
            messageLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
            rowsStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            rowsStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            rowsStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
        hashLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        avatar.imageScaling = .scaleProportionallyUpOrDown
        avatar.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        avatar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view = root
        rebuildRows()
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(searchField)   // the caret in "Actions"
    }

    func rebuildRows() {
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rowViews = shownActions.enumerated().map { i, a in
            let row = CommitDetailsActionRow(title: CommitDetailsPopover.title(a, author: commit.authorName), action: a)
            row.isEnabledAction = CommitDetailsPopover.isEnabled(a, email: commit.authorEmail)
            row.isSelected = i == selectedRow
            row.onClick = { [weak self] in self?.perform(a) }
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
            return row
        }
    }

    /// The field's text narrows the rows (the first stays selected).
    public func filter(_ text: String) {
        searchField.stringValue = text
        shownActions = CommitDetailsPopover.actions(matching: text, author: commit.authorName)
        selectedRow = 0
        rebuildRows()
    }

    public func controlTextDidChange(_ obj: Notification) { filter(searchField.stringValue) }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): moveSelection(1); return true
        case #selector(NSResponder.moveUp(_:)): moveSelection(-1); return true
        case #selector(NSResponder.insertNewline(_:)): performSelected(); return true
        case #selector(NSResponder.cancelOperation(_:)): onClose?(); return true
        default: return false
        }
    }

    public func moveSelection(_ delta: Int) {
        selectedRow = CommitDetailsPopover.move(selectedRow, by: delta, count: shownActions.count)
        for (i, r) in rowViews.enumerated() { r.isSelected = i == selectedRow }
    }

    public func performSelected() {
        guard shownActions.indices.contains(selectedRow) else { return }
        perform(shownActions[selectedRow])
    }

    public func perform(_ a: CommitDetailsPopover.Action) {
        guard CommitDetailsPopover.isEnabled(a, email: commit.authorEmail) else { NSSound.beep(); return }
        onClose?()
        onAction?(a)
    }
}

/// One 24-point action row: the title, white on #007AFF while selected.
@MainActor
public final class CommitDetailsActionRow: NSView {
    public let action: CommitDetailsPopover.Action
    public let titleLabel: NSTextField
    var onClick: (() -> Void)?
    var isEnabledAction = true { didSet { titleLabel.textColor = color } }
    public var isSelected = false { didSet { needsDisplay = true; titleLabel.textColor = color } }

    init(title: String, action: CommitDetailsPopover.Action) {
        self.action = action
        titleLabel = NSTextField(labelWithString: title)
        super.init(frame: NSRect(x: 0, y: 0, width: 310, height: CGFloat(CommitDetailsPopover.actionRowHeight)))
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: CGFloat(CommitDetailsPopover.actionRowHeight)),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        titleLabel.textColor = color
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var color: NSColor { !isEnabledAction ? .tertiaryLabelColor : (isSelected ? .white : .labelColor) }

    public override func draw(_ dirtyRect: NSRect) {
        guard isSelected else { return }
        NSColor(editorHex: CommitDetailsPopover.selectedRow).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
    }

    public override func mouseDown(with event: NSEvent) { onClick?() }
    public override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}

/// A label whose accessibility value is not its text (the short hash reads
/// the full hash and the verification).
public final class AccessibilityValueLabel: NSTextField {
    var axValue: String?
    public override func accessibilityValue() -> String? { axValue ?? super.accessibilityValue() }
}

/// The card's avatar: its frame is the 44 × 44 box (a symbol image's
/// alignment insets would otherwise grow the frame past it).
public final class AvatarImageView: NSImageView {
    public override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
}
