import AppKit
import YcodeSimFeatures

/// The Network inspector's Mocks pane: the rule list at the left
/// (`ruleListWidth`; each row an Enabled checkbox and the rule's summary;
/// + and − under it) and the selected rule's form at the right
/// (`core.draft`), with Apply and Revert and a line for the problem
/// `applyDraft` returns.
@MainActor
public final class NetMocksPane: NSView, NSTableViewDataSource, NSTableViewDelegate, NSComboBoxDelegate, NSTextViewDelegate {
    weak var inspector: NetInspectorWindowController?
    public let ruleTable = NSTableView()
    public let addButton = NSButton()
    public let removeButton = NSButton()
    public let listEmpty = NetEmptyStateView()
    public let formEmpty = NetEmptyStateView()

    public let enabledBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    public let appField = NSComboBox()
    public let methodButton = NSPopUpButton(frame: .zero, pullsDown: false)
    public let urlField = NSTextField()
    public let kindControl = NSSegmentedControl(labels: NetInspectorTexts.respondKinds, trackingMode: .selectOne, target: nil, action: nil)
    public let statusField = NSTextField()
    public let headersText: NSTextView
    public let bodyText: NSTextView
    public let errorButton = NSPopUpButton(frame: .zero, pullsDown: false)
    public let delayField = NSTextField()
    public let applyButton = NSButton(title: NetInspectorTexts.applyRule, target: nil, action: nil)
    public let revertButton = NSButton(title: NetInspectorTexts.revertRule, target: nil, action: nil)
    public let messageLabel = NSTextField(wrappingLabelWithString: "")

    let listScroll = NSScrollView()
    let headersScroll: NSScrollView
    let bodyScroll: NSScrollView
    private(set) var grid = NSGridView()
    var formScroll: NSScrollView?
    /// The rules listed, and the unsaved new rule at the end when there is one.
    public private(set) var listed: [NetMockRule] = []
    /// What the form shows (it follows `core.draft` when that changes from elsewhere).
    private var formDraft: NetRuleDraft?
    private var updating = false

    public init() {
        let h = netBodyTextView(), b = netBodyTextView()
        headersScroll = h.0
        headersText = h.1
        bodyScroll = b.0
        bodyText = b.1
        super.init(frame: NSRect(x: 0, y: 0, width: NetInspectorLayout.windowWidth, height: 600))
        buildList()
        grid = Self.makeGrid(self)
        buildForm()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Layout

    /// The form's rows (label, control).
    static func makeGrid(_ p: NetMocksPane) -> NSGridView {
        func label(_ s: String) -> NSTextField {
            let f = NSTextField(labelWithString: s)
            f.alignment = .right
            f.font = .systemFont(ofSize: 13)
            return f
        }
        func hint(_ s: String) -> NSTextField {
            let f = NSTextField(wrappingLabelWithString: s)
            f.font = .systemFont(ofSize: 11)
            f.textColor = .secondaryLabelColor
            return f
        }
        let delayRow = NSStackView(views: [p.delayField, NSTextField(labelWithString: NetInspectorTexts.delayUnit)])
        delayRow.spacing = 6
        let buttons = NSStackView(views: [p.revertButton, p.applyButton])
        buttons.spacing = 8
        return NSGridView(views: [
            [label(NetInspectorTexts.enabled), p.enabledBox],
            [label(NetInspectorTexts.app), p.appField],
            [label(NetInspectorTexts.method), p.methodButton],
            [label(NetInspectorTexts.urlPattern), p.urlField],
            [NSGridCell.emptyContentView, hint(NetInspectorTexts.urlPatternHelp)],
            [label(NetInspectorTexts.response), p.kindControl],
            [label(NetInspectorTexts.status), p.statusField],
            [label(NetInspectorTexts.headers), p.headersScroll],
            [NSGridCell.emptyContentView, hint(NetInspectorTexts.headersPlaceholder)],
            [label(NetInspectorTexts.body), p.bodyScroll],
            [label(NetInspectorTexts.error), p.errorButton],
            [label(NetInspectorTexts.delay), delayRow],
            [NSGridCell.emptyContentView, buttons],
            [NSGridCell.emptyContentView, p.messageLabel],
        ])
    }

    private func buildList() {
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("rule"))
        col.title = NetInspectorTexts.mocks
        ruleTable.addTableColumn(col)
        ruleTable.headerView = nil
        ruleTable.rowHeight = 28
        ruleTable.style = .inset
        ruleTable.dataSource = self
        ruleTable.delegate = self
        ruleTable.setAccessibilityLabel(NetInspectorTexts.mocks)
        listScroll.documentView = ruleTable
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.drawsBackground = false
        ruleTable.backgroundColor = .clear

        for (b, symbol, text, action) in [(addButton, "plus", NetInspectorTexts.addRule, #selector(addRule(_:))),
                                          (removeButton, "minus", NetInspectorTexts.removeRule, #selector(removeRule(_:)))] {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
            b.bezelStyle = .accessoryBarAction
            b.isBordered = false
            b.toolTip = text
            b.setAccessibilityLabel(text)
            b.target = self
            b.action = action
        }
        listEmpty.set(NetInspectorTexts.noRules, NetInspectorTexts.noRulesDetail)
        let bottom = NSStackView(views: [addButton, removeButton])
        bottom.spacing = 2
        bottom.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        let line = NSBox()
        line.boxType = .separator
        let divider = NSBox()
        divider.boxType = .separator
        for v in [listScroll, listEmpty, bottom, line, divider] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let w = CGFloat(NetInspectorLayout.ruleListWidth)
        NSLayoutConstraint.activate([
            listScroll.topAnchor.constraint(equalTo: topAnchor), listScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            listScroll.widthAnchor.constraint(equalToConstant: w), listScroll.bottomAnchor.constraint(equalTo: line.topAnchor),
            listEmpty.topAnchor.constraint(equalTo: listScroll.topAnchor), listEmpty.leadingAnchor.constraint(equalTo: listScroll.leadingAnchor),
            listEmpty.trailingAnchor.constraint(equalTo: listScroll.trailingAnchor), listEmpty.bottomAnchor.constraint(equalTo: listScroll.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor), line.widthAnchor.constraint(equalToConstant: w),
            line.bottomAnchor.constraint(equalTo: bottom.topAnchor),
            bottom.leadingAnchor.constraint(equalTo: leadingAnchor), bottom.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottom.heightAnchor.constraint(equalToConstant: 28),
            divider.topAnchor.constraint(equalTo: topAnchor), divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: w), divider.widthAnchor.constraint(equalToConstant: 1),
        ])
    }

    private func buildForm() {
        enabledBox.target = self
        enabledBox.action = #selector(formChanged(_:))
        appField.placeholderString = NetInspectorTexts.appPlaceholder
        appField.completes = true
        appField.delegate = self
        appField.target = self
        appField.action = #selector(formChanged(_:))
        methodButton.removeAllItems()
        for m in NetInspectorTexts.methods {
            methodButton.addItem(withTitle: NetInspectorTexts.methodTitle(m))
            methodButton.lastItem?.representedObject = m
        }
        methodButton.target = self
        methodButton.action = #selector(formChanged(_:))
        urlField.placeholderString = NetInspectorTexts.urlPatternPlaceholder
        urlField.delegate = self
        kindControl.target = self
        kindControl.action = #selector(formChanged(_:))
        statusField.placeholderString = "200"
        statusField.delegate = self
        delayField.placeholderString = "0"
        delayField.delegate = self
        errorButton.removeAllItems()
        for e in NetMockRule.errorNames {
            errorButton.addItem(withTitle: e.title)
            errorButton.lastItem?.representedObject = e.name
        }
        errorButton.target = self
        errorButton.action = #selector(formChanged(_:))
        for tv in [headersText, bodyText] {
            tv.isEditable = true
            tv.delegate = self
            tv.isAutomaticQuoteSubstitutionEnabled = false
            tv.isAutomaticDashSubstitutionEnabled = false
            tv.isAutomaticTextReplacementEnabled = false
            tv.isAutomaticSpellingCorrectionEnabled = false
            tv.drawsBackground = true
            tv.backgroundColor = .textBackgroundColor
        }
        for s in [headersScroll, bodyScroll] {
            s.borderType = .bezelBorder
            s.drawsBackground = true
        }
        headersText.setAccessibilityLabel(NetInspectorTexts.headers)
        bodyText.setAccessibilityLabel(NetInspectorTexts.body)
        applyButton.target = self
        applyButton.action = #selector(apply(_:))
        applyButton.keyEquivalent = "\r"
        revertButton.target = self
        revertButton.action = #selector(revert(_:))
        GlassBars.style(applyButton, primary: true)
        GlassBars.style(revertButton)
        messageLabel.font = .systemFont(ofSize: 12)
        messageLabel.textColor = .systemRed

        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.column(at: 0).width = CGFloat(NetInspectorLayout.editorLabelWidth)
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .fill
        grid.rowAlignment = .firstBaseline
        for i in [4, 8] { grid.row(at: i).topPadding = -4 }
        for i in [7, 9] { grid.row(at: i).yPlacement = .top; grid.cell(atColumnIndex: 0, rowIndex: i).yPlacement = .top }
        for f in [statusField, delayField] { f.widthAnchor.constraint(equalToConstant: 80).isActive = true }
        headersScroll.heightAnchor.constraint(equalToConstant: 76).isActive = true
        bodyScroll.heightAnchor.constraint(equalToConstant: 150).isActive = true
        for c in [enabledBox, methodButton, kindControl, errorButton, statusField] as [NSView] {
            grid.cell(for: c)?.xPlacement = .leading
        }
        if let buttons = applyButton.superview { grid.cell(for: buttons)?.xPlacement = .trailing }
        if let delay = delayField.superview { grid.cell(for: delay)?.xPlacement = .leading }

        let scroll = netVerticalScroll(grid, inset: 20)
        formScroll = scroll
        for v in [scroll, formEmpty] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: topAnchor), v.bottomAnchor.constraint(equalTo: bottomAnchor),
                v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(NetInspectorLayout.ruleListWidth) + 1),
                v.trailingAnchor.constraint(equalTo: trailingAnchor),
            ])
        }
        grid.widthAnchor.constraint(lessThanOrEqualToConstant: 640).isActive = true
    }

    // MARK: Updating

    func update(_ core: NetInspectorCore, message: String?) {
        var list = core.mocks.rules
        if let d = core.draft, d.isNew { list.append(d.rule) }
        if list != listed {
            listed = list
            updating = true
            ruleTable.reloadData()
            updating = false
        }
        let want = core.selectedRuleID.flatMap { id in listed.firstIndex { $0.id == id } }
        if ruleTable.selectedRow != (want ?? -1) {
            updating = true
            if let want { ruleTable.selectRowIndexes([want], byExtendingSelection: false) } else { ruleTable.deselectAll(nil) }
            updating = false
        }
        listEmpty.isHidden = !listed.isEmpty
        listScroll.isHidden = listed.isEmpty
        removeButton.isEnabled = core.selectedRuleID != nil
        let apps = core.apps
        if appField.objectValues as? [String] != apps {
            appField.removeAllItems()
            appField.addItems(withObjectValues: apps)
        }
        if core.draft != formDraft { fill(core.draft) }
        formScroll?.isHidden = core.draft == nil
        formEmpty.isHidden = core.draft != nil
        formEmpty.set(NetInspectorTexts.noSelection)
        messageLabel.stringValue = message ?? ""
        messageLabel.isHidden = (message ?? "").isEmpty
    }

    /// Shows a draft in the form.
    private func fill(_ d: NetRuleDraft?) {
        formDraft = d
        guard let d else { return }
        enabledBox.state = d.rule.enabled ? .on : .off
        appField.stringValue = d.rule.app ?? ""
        let m = d.rule.method.uppercased()
        if let i = NetInspectorTexts.methods.firstIndex(of: m.isEmpty ? "*" : m) { methodButton.selectItem(at: i) } else {
            methodButton.addItem(withTitle: m)
            methodButton.lastItem?.representedObject = m
            methodButton.select(methodButton.lastItem)
        }
        urlField.stringValue = d.rule.url
        kindControl.selectedSegment = d.fails ? 1 : 0
        statusField.stringValue = d.statusText
        headersText.string = d.headersText
        bodyText.string = d.bodyIsFile ? (d.rule.bodyFile ?? "") : d.bodyText
        bodyText.isEditable = !d.bodyIsFile
        bodyText.textColor = d.bodyIsFile ? .secondaryLabelColor : .labelColor
        let fail = d.rule.fail ?? NetMockRule.errorNames[0].name
        errorButton.selectItem(at: NetMockRule.errorNames.firstIndex { $0.name == fail || String($0.code) == fail } ?? 0)
        delayField.stringValue = d.delayText
        showKind(fails: d.fails)
    }

    /// Respond shows Status, Headers and Body; Fail shows Error.
    private func showKind(fails: Bool) {
        for i in [6, 7, 8, 9] { grid.row(at: i).isHidden = fails }
        grid.row(at: 10).isHidden = !fails
    }

    /// Changes the draft (and what the form shows) without refilling the form.
    func edit(_ change: (inout NetRuleDraft) -> Void) {
        guard let core = inspector?.core, var d = core.draft else { return }
        change(&d)
        core.draft = d
        formDraft = d
    }

    /// Reads every control into the draft.
    func readForm() {
        edit { d in
            d.rule.enabled = enabledBox.state == .on
            let app = appField.stringValue.trimmingCharacters(in: .whitespaces)
            d.rule.app = app.isEmpty ? nil : app
            d.rule.method = (methodButton.selectedItem?.representedObject as? String) ?? "*"
            d.rule.url = urlField.stringValue
            d.fails = kindControl.selectedSegment == 1
            d.statusText = statusField.stringValue
            d.headersText = headersText.string
            if !d.bodyIsFile { d.bodyText = bodyText.string }
            d.rule.fail = d.fails ? (errorButton.selectedItem?.representedObject as? String) : nil
            d.delayText = delayField.stringValue
        }
        showKind(fails: kindControl.selectedSegment == 1)
    }

    @objc func formChanged(_ sender: Any?) { readForm() }
    public func controlTextDidChange(_ obj: Notification) { readForm() }
    public func textDidChange(_ notification: Notification) { readForm() }
    public func comboBoxSelectionDidChange(_ notification: Notification) {
        if let s = appField.objectValueOfSelectedItem as? String { appField.stringValue = s }
        readForm()
    }

    @objc func apply(_ sender: Any?) {
        readForm()
        Task { await inspector?.applyDraft() }
    }

    @objc func revert(_ sender: Any?) { inspector?.revertDraft() }
    @objc func addRule(_ sender: Any?) { inspector?.addRule() }
    @objc func removeRule(_ sender: Any?) { Task { await inspector?.removeSelectedRule() } }

    // MARK: Rule list

    public func numberOfRows(in tableView: NSTableView) -> Int { listed.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < listed.count else { return nil }
        let rule = listed[row]
        let saved = inspector?.core?.mocks.rules.contains { $0.id == rule.id } == true
        let cell = NSTableCellView()
        let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(ruleEnabledClicked(_:)))
        box.state = rule.enabled ? .on : .off
        box.isEnabled = saved
        box.tag = row
        box.toolTip = NetInspectorTexts.enabled
        box.setAccessibilityLabel(NetInspectorTexts.enabled)
        let text = NSTextField(labelWithString: rule.summary)
        text.font = .systemFont(ofSize: 12)
        text.lineBreakMode = .byTruncatingMiddle
        text.textColor = rule.enabled && saved ? .labelColor : .secondaryLabelColor
        text.toolTip = rule.summary
        for v in [box, text] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(v)
        }
        cell.textField = text
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), box.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            text.leadingAnchor.constraint(equalTo: box.trailingAnchor, constant: 4), text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
        ])
        return cell
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updating, let core = inspector?.core else { return }
        let r = ruleTable.selectedRow
        let id = r >= 0 && r < listed.count ? listed[r].id : nil
        // The unsaved new rule stays as it is.
        if let id, core.draft?.isNew == true, core.draft?.rule.id == id { return }
        inspector?.selectRule(id)
    }

    @objc func ruleEnabledClicked(_ b: NSButton) {
        guard b.tag < listed.count else { return }
        let id = listed[b.tag].id, on = b.state == .on
        Task { await inspector?.setRule(id, enabled: on) }
    }

    /// The Enabled checkbox of a listed rule's row (tests).
    public func enabledBox(row: Int) -> NSButton? {
        ruleTable.view(atColumn: 0, row: row, makeIfNecessary: true)?.subviews.compactMap { $0 as? NSButton }.first
    }

    /// Whether the form shows the Respond rows (Status, Headers, Body) or the Error row.
    public var showsFailRow: Bool { !grid.row(at: 10).isHidden }
}
