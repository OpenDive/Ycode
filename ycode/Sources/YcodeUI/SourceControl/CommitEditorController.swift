import AppKit
import YcodeIDECore

/// The commit editor in the editor area (`reference-ui-4.md` §2.3):
/// author header, Amend switch, Commit, the message, the scope bar with
/// Stage All, and one collapsible diff card per changed file.
@MainActor
public final class CommitEditorController: NSViewController, NSTextViewDelegate {
    public static let scopeTitles = CommitMode.scopes   // P-133
    public static let placeholder = CommitMode.placeholder

    public let repository: GitRepository
    public private(set) var changes: [GitRepository.Change] = []
    public let messageView = NSTextView()
    public let placeholderLabel = NSTextField(labelWithString: CommitEditorController.placeholder)
    public let amendSwitch = NSSwitch()
    public let amendLabel = NSTextField(labelWithString: "Amend")
    public let commitButton = NSButton(title: "Commit", target: nil, action: nil)
    public let commitMenuButton = NSButton()
    public let authorLabel = NSTextField(labelWithString: "")
    public let avatar = NSTextField(labelWithString: "")
    public let scope = NSSegmentedControl(labels: CommitEditorController.scopeTitles, trackingMode: .selectOne, target: nil, action: nil)
    public let stageAllButton = NSButton(title: "Stage All", target: nil, action: nil)
    private let cardStack = NSStackView()
    /// The cards' scroll view (hidden until the entrance's card step).
    public let cardScroll = NSScrollView()
    public private(set) var cards: [DiffCardView] = []
    public private(set) var lastError: String?
    /// After a commit, stage or discard: refresh the navigators.
    public var onChanged: (() -> Void)?
    /// The path to show first (selected in the navigator).
    public var focusPath: String?
    /// The background read of the changes and diffs, while it runs.
    public private(set) var loading: Task<Void, Never>?
    private var loadGeneration = 0
    /// A commit, stage or discard running in the background.
    public private(set) var working: Task<Void, Never>?
    private var hasRemote = false

    public init(repository: GitRepository) {
        self.repository = repository
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public var diffScope: GitRepository.DiffScope { GitRepository.DiffScope(rawValue: scope.selectedSegment) ?? .all }

    public override func loadView() {
        let root = PanelBackgroundView(frame: NSRect(x: 0, y: 0, width: 760, height: 560))
        avatar.stringValue = ""
        avatar.alignment = .center
        avatar.font = .boldSystemFont(ofSize: 13)
        avatar.textColor = .white
        avatar.wantsLayer = true
        avatar.drawsBackground = true
        avatar.backgroundColor = .systemGray
        avatar.layer?.cornerRadius = 14
        authorLabel.maximumNumberOfLines = 2
        amendSwitch.controlSize = .small
        amendSwitch.target = self
        amendSwitch.action = #selector(amendChanged)
        amendSwitch.isEnabled = false   // until HEAD is read (reload)
        commitButton.bezelStyle = .push
        commitButton.target = self
        commitButton.action = #selector(commitClicked)
        commitButton.keyEquivalent = "\r"
        commitButton.keyEquivalentModifierMask = .command
        commitMenuButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Commit options")
        commitMenuButton.bezelStyle = .push
        commitMenuButton.target = self
        commitMenuButton.action = #selector(commitMenuClicked(_:))
        messageView.font = .systemFont(ofSize: 13)
        messageView.isRichText = false
        messageView.delegate = self
        messageView.autoresizingMask = [.width]
        messageView.textContainerInset = NSSize(width: 4, height: 6)
        let messageScroll = NSScrollView()
        messageScroll.documentView = messageView
        messageScroll.hasVerticalScroller = true
        messageScroll.borderType = .bezelBorder
        placeholderLabel.textColor = .placeholderTextColor
        scope.selectedSegment = 0
        scope.controlSize = .small
        scope.target = self
        scope.action = #selector(scopeChanged)
        stageAllButton.controlSize = .small
        stageAllButton.target = self
        stageAllButton.action = #selector(stageAllClicked)
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 8
        cardStack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        let flipped = SCFlippedView()
        flipped.addSubview(cardStack)
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        cardScroll.documentView = flipped
        cardScroll.hasVerticalScroller = true
        cardScroll.drawsBackground = false
        flipped.translatesAutoresizingMaskIntoConstraints = false
        for v in [avatar, authorLabel, amendSwitch, amendLabel, commitButton, commitMenuButton, messageScroll, placeholderLabel, scope, stageAllButton, cardScroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        root.addSubview(placeholderLabel, positioned: .above, relativeTo: messageScroll)
        NSLayoutConstraint.activate([
            avatar.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            avatar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            avatar.widthAnchor.constraint(equalToConstant: 28),
            avatar.heightAnchor.constraint(equalToConstant: 28),
            authorLabel.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 8),
            authorLabel.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            commitMenuButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            commitMenuButton.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            commitButton.trailingAnchor.constraint(equalTo: commitMenuButton.leadingAnchor, constant: -2),
            commitButton.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            amendLabel.trailingAnchor.constraint(equalTo: commitButton.leadingAnchor, constant: -12),
            amendLabel.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            amendSwitch.trailingAnchor.constraint(equalTo: amendLabel.leadingAnchor, constant: -4),
            amendSwitch.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            authorLabel.trailingAnchor.constraint(lessThanOrEqualTo: amendSwitch.leadingAnchor, constant: -8),
            messageScroll.topAnchor.constraint(equalTo: avatar.bottomAnchor, constant: 10),
            messageScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            messageScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            messageScroll.heightAnchor.constraint(equalToConstant: 72),
            placeholderLabel.topAnchor.constraint(equalTo: messageScroll.topAnchor, constant: 7),
            placeholderLabel.leadingAnchor.constraint(equalTo: messageScroll.leadingAnchor, constant: 10),
            scope.topAnchor.constraint(equalTo: messageScroll.bottomAnchor, constant: 10),
            scope.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            stageAllButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            stageAllButton.centerYAnchor.constraint(equalTo: scope.centerYAnchor),
            cardScroll.topAnchor.constraint(equalTo: scope.bottomAnchor, constant: 6),
            cardScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            cardScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            cardScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            flipped.leadingAnchor.constraint(equalTo: cardScroll.contentView.leadingAnchor),
            flipped.trailingAnchor.constraint(equalTo: cardScroll.contentView.trailingAnchor),
            flipped.topAnchor.constraint(equalTo: cardScroll.contentView.topAnchor),
            cardStack.leadingAnchor.constraint(equalTo: flipped.leadingAnchor),
            cardStack.trailingAnchor.constraint(equalTo: flipped.trailingAnchor),
            cardStack.topAnchor.constraint(equalTo: flipped.topAnchor),
            cardStack.bottomAnchor.constraint(equalTo: flipped.bottomAnchor),
        ])
        view = root
        reload()
    }

    static func initials(_ name: String) -> String {
        String(name.split(separator: " ").prefix(2).compactMap(\.first)).uppercased()
    }

    /// What `reload()` reads from git, off the main thread.
    /// The commit view's first read, started with the command that enters
    /// commit mode (B7-F14: it settles within about 800 ms).
    var prefetched: Task<Loaded, Never>?
    /// Whether the first read was the command's (`prefetched`).
    public private(set) var loadedFromCommand = false

    /// Reads the changes, every shown file's diff in one pass
    /// (`GitRepository.diffs(of:scope:)`), the committer, HEAD and whether
    /// there is a remote, off the main thread.
    nonisolated static func load(_ repo: GitRepository, scope: GitRepository.DiffScope) async -> Loaded {
        await Task.detached { () -> Loaded in
            let changes = (try? repo.changes()) ?? []
            let diffs = repo.diffs(of: Self.shown(changes, scope: scope).map(\.path), scope: scope)
            return Loaded(changes: changes, diffs: diffs, author: CommitMode.committer(repo), head: repo.headHash(),
                          hasRemote: !((try? repo.remotes()) ?? []).isEmpty)
        }.value
    }

    public struct Loaded: Sendable {
        var changes: [GitRepository.Change]
        var diffs: [String: String]
        var author: GitRepository.Author
        var head: String?
        var hasRemote: Bool
    }

    /// Re-reads the changes in the background, then rebuilds the cards for
    /// the current scope (and the author header and Amend label). A later
    /// reload replaces one still reading.
    public func reload() {
        let repo = repository, scope = diffScope
        loadGeneration += 1
        let generation = loadGeneration
        loading = Task { [weak self] in
            // B7-F14: the first read may have started with the command
            // (`prefetched`), before this view was shown.
            let first = self?.prefetched
            self?.prefetched = nil
            if first != nil, scope == .all { self?.loadedFromCommand = true }
            let loaded = if let first, scope == .all { await first.value } else { await Self.load(repo, scope: scope) }
            guard let self, generation == self.loadGeneration else { return }
            self.show(loaded, scope: scope)
            self.loading = nil
        }
    }

    nonisolated static func shown(_ changes: [GitRepository.Change], scope: GitRepository.DiffScope) -> [GitRepository.Change] {
        changes.filter { c in
            switch scope {
            case .all: true
            case .unstaged: c.isUnstaged
            case .staged: c.isStaged
            }
        }
    }

    private func show(_ loaded: Loaded, scope: GitRepository.DiffScope) {
        let author = loaded.author
        avatar.stringValue = Self.initials(author.name)
        authorLabel.attributedStringValue = NSAttributedString(string: author.name, attributes: [.font: NSFont.boldSystemFont(ofSize: 12)])
            + NSAttributedString(string: "\n" + author.email, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        amendLabel.stringValue = CommitMode.amendLabel(head: loaded.head)
        amendSwitch.isEnabled = loaded.head != nil
        hasRemote = loaded.hasRemote
        changes = loaded.changes
        cards.forEach { $0.removeFromSuperview() }
        cards = Self.shown(changes, scope: scope).map { c in
            let card = DiffCardView(change: c, root: repository.root, diff: loaded.diffs[c.path] ?? "", sideBySide: true)   // B7-F14
            card.onDiscard = { [weak self] path in self?.discard(path) }
            return card
        }
        if let f = focusPath, let i = cards.firstIndex(where: { $0.change.path == f }) { cards.insert(cards.remove(at: i), at: 0) }
        for c in cards {
            cardStack.addArrangedSubview(c)
            c.widthAnchor.constraint(equalTo: cardStack.widthAnchor, constant: -16).isActive = true
        }
        // P-133: Stage All, or Unstage All once everything is staged.
        let unstaged = changes.contains(where: \.isUnstaged), staged = changes.contains(where: \.isStaged)
        stageAllButton.title = CommitMode.stageButtonTitle(unstaged: unstaged, staged: staged)
        stageAllButton.isEnabled = unstaged || staged
        updateCommitEnabled()
    }

    /// Waits for the background read and any command (tests).
    public func idle() async {
        while true {
            if let t = working { await t.value; continue }
            if let t = loading { await t.value; continue }
            return
        }
    }

    /// Runs a git command in the background, then reloads and reports.
    private func run(_ body: @escaping @Sendable (GitRepository) throws -> Void) {
        let repo = repository, previous = working
        working = Task { [weak self] in
            await previous?.value
            let failure = await Task.detached { () -> String? in
                do { try body(repo); return nil } catch { return "\(error)" }
            }.value
            guard let self else { return }
            self.lastError = failure
            self.reload()
            self.onChanged?()
            self.working = nil
        }
    }

    /// Commit applies once there is a message and something is staged (or
    /// Amend is on): P-133, `CommitMode.commitEnabled`.
    public var canCommit: Bool {
        CommitMode.commitEnabled(message: messageView.string, hasStagedChanges: changes.contains(where: \.isStaged), amend: amendSwitch.state == .on)
    }

    func updateCommitEnabled() {
        commitButton.isEnabled = canCommit
        commitButton.title = CommitMode.commitTitle(amend: amendSwitch.state == .on)
        commitMenuButton.isEnabled = CommitMode.splitArrowEnabled && canCommit   // P-133: disabled in every state seen
        placeholderLabel.isHidden = !messageView.string.isEmpty
    }

    public func textDidChange(_ notification: Notification) { updateCommitEnabled() }

    /// Tab and Shift-Tab leave the message field for the next or previous
    /// control instead of typing a tab (P-133).
    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard textView === messageView else { return false }
        switch commandSelector {
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            guard let w = textView.window else { focusLeftMessage = true; return true }
            // The window's loop is not recalculated by itself: build it
            // first; with no other key view (Full Keyboard Access off), the
            // field still gives up the focus.
            if textView.nextValidKeyView == nil { w.recalculateKeyViewLoop() }
            if commandSelector == #selector(NSResponder.insertTab(_:)) { w.selectKeyView(following: textView) } else { w.selectKeyView(preceding: textView) }
            if w.firstResponder === textView { w.makeFirstResponder(nil) }
            return true
        default: return false
        }
    }

    /// Whether Tab left the message field while the view had no window (tests).
    public private(set) var focusLeftMessage = false

    /// Commit mode's entrance (P-133, `CommitMode.entranceSteps`): before
    /// the header step the view stays hidden (the editor keeps what it
    /// showed); the header step shows the header and scope bar; the card
    /// step the cards. Each change is one frame: nothing slides or fades.
    public func showEntrance(upTo step: CommitMode.EntranceStep) {
        _ = view
        view.isHidden = step < .header
        cardScroll.isHidden = step < .cards
    }

    /// Commit mode (P-133): the message field takes the keyboard focus.
    public func focusMessage() {
        _ = view
        view.window?.makeFirstResponder(messageView)
    }

    @objc private func amendChanged() {
        // Amending starts from HEAD's message when the field is empty.
        guard amendSwitch.state == .on, messageView.string.isEmpty else { updateCommitEnabled(); return }
        let repo = repository
        Task { [weak self] in
            let message = await Task.detached { repo.headHash().flatMap { repo.commit($0) }?.message }.value
            guard let self else { return }
            if let message, self.amendSwitch.state == .on, self.messageView.string.isEmpty { self.messageView.string = message }
            self.updateCommitEnabled()
        }
    }

    @objc private func scopeChanged() { reload() }
    @objc private func stageAllClicked() {
        if stageAllButton.title == "Unstage All" { unstageAll() } else { stageAll() }
    }

    public func stageAll() { run { try $0.stageAll() } }
    public func unstageAll() { run { try $0.unstageAll() } }

    public func setScope(_ s: GitRepository.DiffScope) {
        scope.selectedSegment = s.rawValue
        reload()
    }

    public func discard(_ path: String) { run { try $0.discard(path) } }

    /// Commits the staged changes (nothing is staged on the user's behalf:
    /// P-133). Git runs in the background. Returns the hash.
    @discardableResult
    public func commit() async -> String? {
        guard canCommit else { return nil }
        await idle()
        guard canCommit else { return nil }
        let repo = repository
        let message = messageView.string, amend = amendSwitch.state == .on
        let result = await Task.detached { () -> Result<String, GitRepository.GitError> in
            do {
                return .success(try repo.commitStaged(message: message, amend: amend))
            } catch { return .failure(GitRepository.GitError(description: "\(error)")) }
        }.value
        switch result {
        case .success(let hash):
            lastError = nil
            messageView.string = ""
            amendSwitch.state = .off
            reload()
            onChanged?()
            return hash
        case .failure(let error):
            lastError = error.description
            return nil
        }
    }

    @objc private func commitClicked() { Task { await commit() } }

    @objc private func commitMenuClicked(_ sender: NSButton) {
        let m = NSMenu()
        m.addItem(withTitle: "Commit", action: #selector(commitClicked), keyEquivalent: "").target = self
        let push = m.addItem(withTitle: "Commit and Push", action: #selector(commitAndPush), keyEquivalent: "")
        push.target = self
        push.isEnabled = hasRemote
        m.autoenablesItems = false
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func commitAndPush() {
        // swiftlint:disable:next unhandled_throwing_task - run(_:) handles the push error
        Task {
            guard await commit() != nil else { return }
            run { try $0.push() }
        }
    }
}

/// One file's card: disclosure, icon and name, discard, status letter,
/// and the diff with line numbers and change bars.
@MainActor
public final class DiffCardView: NSView {
    public let change: GitRepository.Change
    public let lines: [UnifiedDiffLines.Line]
    public let disclosure = NSButton()
    public let titleLabel: NSTextField
    public let statusLabel: NSTextField
    public let discardButton = NSButton()
    /// The diff: the unified lines, or (the commit view, B7-F14) the new
    /// side, with `oldBody` and `bands` beside it.
    public let body: NSTextView
    /// The commit view's side-by-side diff: the old side and the bands
    /// (nil for a unified card).
    public private(set) var oldBody: NSTextView?
    public private(set) var bands: SideBySideBandsView?
    public let sideBySide: SideBySideDiff?
    private var bodyHeight: NSLayoutConstraint!
    public var onDiscard: ((String) -> Void)?
    public var isCollapsed: Bool { body.isHidden }

    public init(change: GitRepository.Change, root: URL, diff: String, sideBySide: Bool = false) {
        self.change = change
        lines = UnifiedDiffLines.parse(diff)
        self.sideBySide = sideBySide ? SideBySideDiff(lines) : nil
        body = sideBySide ? SideBySideDiffText.sideView() : NSTextView()
        let rel = SourceControlNavigatorModel.relative(change.path, root: root)
        // A workspace inside a project reads "<project> / project.xcworkspace".
        let comps = rel.split(separator: "/")
        let title: String
        if let i = comps.firstIndex(where: { $0.hasSuffix(".xcodeproj") }), i + 1 < comps.count, comps[i + 1] == "project.xcworkspace" {
            title = "\(comps[i].dropLast(".xcodeproj".count)) / project.xcworkspace"
        } else {
            title = URL(fileURLWithPath: change.path).lastPathComponent
        }
        titleLabel = NSTextField(labelWithString: title)
        statusLabel = NSTextField(labelWithString: " \(change.status.rawValue) ")
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 100))
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.pushOnPushOff)
        disclosure.title = ""
        disclosure.state = .on
        disclosure.target = self
        disclosure.action = #selector(toggle)
        let icon = NSImageView(image: NSImage(systemSymbolName: SourceControlNavigatorModel.symbol(for: change.path), accessibilityDescription: nil) ?? NSImage())
        titleLabel.font = .boldSystemFont(ofSize: 12)
        titleLabel.toolTip = rel
        statusLabel.font = .boldSystemFont(ofSize: 10)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.wantsLayer = true
        statusLabel.layer?.borderWidth = 1
        statusLabel.layer?.cornerRadius = 3
        statusLabel.layer?.borderColor = NSColor.tertiaryLabelColor.cgColor
        discardButton.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: "Discard changes")
        discardButton.isBordered = false
        discardButton.toolTip = "Discard Changes"
        discardButton.target = self
        discardButton.action = #selector(discardClicked)
        body.isEditable = false
        body.drawsBackground = false
        body.textContainerInset = NSSize(width: 0, height: 4)
        var views: [NSView] = [disclosure, icon, titleLabel, discardButton, statusLabel, body]
        if let d = self.sideBySide {
            body.textStorage?.setAttributedString(SideBySideDiffText.render(d.right, removed: false, lines: lines, fileName: change.path))
            (body as? SideBySideTextView)?.rows = d.right
            let old = SideBySideDiffText.sideView()
            old.textStorage?.setAttributedString(SideBySideDiffText.render(d.left, removed: true, lines: lines, fileName: change.path))
            old.rows = d.left
            old.removed = true
            old.setAccessibilityLabel("Old")
            body.setAccessibilityLabel("New")
            let b = SideBySideBandsView()
            b.bands = d.bands
            oldBody = old
            bands = b
            views += [old, b]
        } else {
            body.textStorage?.setAttributedString(Self.render(lines, fileName: change.path))
        }
        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        bodyHeight = body.heightAnchor.constraint(equalToConstant: Self.bodyHeight(lines: lines, sideBySide: self.sideBySide))
        NSLayoutConstraint.activate([
            disclosure.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            disclosure.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            icon.leadingAnchor.constraint(equalTo: disclosure.trailingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: disclosure.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 4),
            titleLabel.centerYAnchor.constraint(equalTo: disclosure.centerYAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            statusLabel.centerYAnchor.constraint(equalTo: disclosure.centerYAnchor),
            discardButton.trailingAnchor.constraint(equalTo: statusLabel.leadingAnchor, constant: -8),
            discardButton.centerYAnchor.constraint(equalTo: disclosure.centerYAnchor),
            body.topAnchor.constraint(equalTo: disclosure.bottomAnchor, constant: 6),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            body.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            bodyHeight,
        ])
        if let old = oldBody, let b = bands {
            // Old | bands | new, the two sides as wide.
            NSLayoutConstraint.activate([
                old.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
                old.topAnchor.constraint(equalTo: body.topAnchor),
                old.heightAnchor.constraint(equalTo: body.heightAnchor),
                b.leadingAnchor.constraint(equalTo: old.trailingAnchor),
                b.widthAnchor.constraint(equalToConstant: CGFloat(SideBySideDiff.bandWidth)),
                b.topAnchor.constraint(equalTo: body.topAnchor),
                b.heightAnchor.constraint(equalTo: body.heightAnchor),
                body.leadingAnchor.constraint(equalTo: b.trailingAnchor),
                old.widthAnchor.constraint(equalTo: body.widthAnchor),
            ])
        } else {
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1).isActive = true
        }
    }

    /// The diff's height: its rows and the text's inset.
    static func bodyHeight(lines: [UnifiedDiffLines.Line], sideBySide: SideBySideDiff?) -> CGFloat {
        if let d = sideBySide { return CGFloat(max(1, d.rowCount)) * CGFloat(SideBySideDiff.rowHeight) + 8 }
        return CGFloat(max(1, lines.count)) * 15 + 8
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Diff text: old and new line numbers, a bar for added and removed
    /// lines on a red or green tint, the code in the editor's syntax
    /// colours (P-133: both sides coloured as whole files, `DiffSyntaxSides`).
    /// A row colour for both appearances.
    static func row(_ hex: @escaping @Sendable (Bool) -> UInt32) -> NSColor {
        NSColor(name: nil) { a in NSColor(editorHex: hex(a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)) }
    }

    static func render(_ lines: [UnifiedDiffLines.Line], fileName: String = "") -> NSAttributedString {
        let out = NSMutableAttributedString()
        let font = NSFont.monospacedSystemFont(ofSize: CGFloat(CommitMode.cardFontSize), weight: .regular)
        let sides = DiffSyntaxSides(lines)
        let newThemed = MergeCanvasView.themed(sides.newLines, fileName: fileName)
        let oldThemed = MergeCanvasView.themed(sides.oldLines, fileName: fileName)
        func num(_ n: Int?) -> String { n.map { String($0).leftPadded(5) } ?? "     " }
        for (i, l) in lines.enumerated() {
            if l.kind == .hunk {
                out.append(NSAttributedString(string: "           ┄ " + l.text + "\n",
                                              attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
                continue
            }
            // P-133: inserted #254231 and deleted #4E2825 rows (light #D7FAE3, #FDF1F0).
            let tint: NSColor? = switch l.kind {
            case .added: Self.row(CommitMode.insertedRow)
            case .removed: Self.row(CommitMode.deletedRow)
            default: nil
            }
            let nums = NSAttributedString(string: num(l.old) + " " + num(l.new), attributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor])
            out.append(nums)
            let barColor: NSColor = l.kind == .context ? .clear : NSColor(editorHex: CommitMode.barFill)
            out.append(NSAttributedString(string: l.kind == .context ? " " : "▌", attributes: [.font: font, .foregroundColor: barColor]))
            let code: NSMutableAttributedString
            if let p = sides.places[i], (p.isNew ? newThemed : oldThemed).indices.contains(p.index) {
                code = NSMutableAttributedString(attributedString: (p.isNew ? newThemed : oldThemed)[p.index])
            } else {
                code = NSMutableAttributedString(string: MergeSheetLayout.expandTabs(l.text), attributes: [.foregroundColor: NSColor.textColor])
            }
            code.append(NSAttributedString(string: "\n"))
            code.addAttribute(.font, value: font, range: NSRange(location: 0, length: code.length))
            if let tint { code.addAttribute(.backgroundColor, value: tint, range: NSRange(location: 0, length: code.length)) }
            out.append(code)
        }
        return out
    }

    @objc func toggle() {
        body.isHidden = disclosure.state == .off
        oldBody?.isHidden = body.isHidden
        bands?.isHidden = body.isHidden
        bodyHeight.constant = body.isHidden ? 0 : Self.bodyHeight(lines: lines, sideBySide: sideBySide)
    }

    public func setCollapsed(_ c: Bool) { disclosure.state = c ? .off : .on; toggle() }

    @objc private func discardClicked() { onDiscard?(change.path) }
}

final class SCFlippedView: NSView { override var isFlipped: Bool { true } }

extension String {
    func leftPadded(_ n: Int) -> String { count >= n ? self : String(repeating: " ", count: n - count) + self }
}
