import AppKit
import YcodeIDECore
import YcodeProject
import YcodeWorkspace

/// An editable list with an enable checkbox per row and one or two text
/// columns (arguments; environment variable name and value). "+" commits
/// the row being edited, then adds a row (the first at the top), selected,
/// checked and already in editing; rows are 19 pt; "−" is off while the
/// list is empty (`specs/ide/workflows-observed.md` §1).
@MainActor
final class EditableListView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    struct Row: Equatable { var enabled: Bool; var fields: [String] }
    var rows: [Row] = [] {
        didSet {
            table.reloadData()
            emptyLabel.isHidden = !rows.isEmpty || emptyLabel.stringValue.isEmpty
            removeButton.isEnabled = !rows.isEmpty
        }
    }
    var onChange: (([Row]) -> Void)?
    let columns: [String]
    let table = NSTableView()
    /// Centered placeholder shown while the list is empty, e.g.
    /// "No Environment Variables" (reference-ui-2.md §7).
    let emptyLabel = NSTextField(labelWithString: "")
    let addButton = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "Add items")!, target: nil, action: nil)
    let removeButton = NSButton(image: NSImage(systemSymbolName: "minus", accessibilityDescription: "Remove items")!, target: nil, action: nil)
    /// A row's height (observed).
    static let rowHeight: CGFloat = 19

    init(title: String, columns: [String], emptyText: String? = nil, buttonLabels: (add: String, remove: String)? = nil) {
        self.columns = columns
        super.init(frame: .zero)
        // VoiceOver names what "+" and "−" add and remove (B7-F15-SCHEME item 4).
        if let buttonLabels {
            addButton.setAccessibilityLabel(buttonLabels.add)
            removeButton.setAccessibilityLabel(buttonLabels.remove)
        }
        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: 11)
        let check = NSTableColumn(identifier: .init("on"))
        check.width = 22
        check.title = ""
        table.addTableColumn(check)
        for (i, c) in columns.enumerated() {
            let col = NSTableColumn(identifier: .init("f\(i)"))
            col.title = c
            col.width = columns.count == 1 ? 380 : 180
            table.addTableColumn(col)
        }
        if columns.count == 1 { table.headerView = nil }
        table.rowSizeStyle = .custom
        table.rowHeight = Self.rowHeight
        table.dataSource = self
        table.delegate = self
        // P-114: the reference's list has no box and no zebra rows.
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        emptyLabel.stringValue = emptyText ?? ""
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.isHidden = emptyText == nil
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(emptyLabel)
        addButton.target = self
        addButton.action = #selector(addRow)
        removeButton.target = self
        removeButton.action = #selector(removeRow)
        removeButton.isEnabled = false
        for b in [addButton, removeButton] { b.bezelStyle = .smallSquare }
        let buttons = NSStackView(views: [addButton, removeButton])
        buttons.spacing = 0
        let stack = NSStackView(views: [label, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 90),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc func addRow() {
        commitEditing()
        rows.append(Row(enabled: true, fields: columns.map { _ in "" }))
        onChange?(rows)
        let r = rows.count - 1
        table.selectRowIndexes([r], byExtendingSelection: false)
        table.scrollRowToVisible(r)
        beginEditing(row: r)
    }

    /// Puts the caret in a row's first text field (B7-F14-SCHEME item 6:
    /// "+" adds the row already in editing). The field is made first
    /// responder itself: `editColumn` does not reach a view-based row's
    /// plain text field.
    func beginEditing(row r: Int) {
        guard let window = table.window, rows.indices.contains(r) else { return }
        table.layoutSubtreeIfNeeded()
        guard let field = table.view(atColumn: 1, row: r, makeIfNecessary: true) as? NSTextField else { return }
        field.isEditable = true
        if window.makeFirstResponder(field) { field.currentEditor()?.selectAll(nil) }
    }

    /// The row in editing, if any (its field holds the caret).
    var editingField: NSTextField? {
        guard let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor,
              let f = editor.delegate as? NSTextField, f.isDescendant(of: table) else { return nil }
        return f
    }

    /// Ends the editing in progress, keeping the typed text (a second "+",
    /// Close).
    func commitEditing() {
        guard let f = editingField else { return }
        let value = f.stringValue
        let (row, field) = (f.tag / 10, f.tag % 10)
        window?.makeFirstResponder(table)
        if rows.indices.contains(row), rows[row].fields[field] != value {
            rows[row].fields[field] = value
            onChange?(rows)
        }
    }

    /// Escape in a row's field: discards the typed text; a row left with
    /// every field empty (a "+" not typed into) is removed, not saved as an
    /// empty value (B7-F15-SCHEME item 3). False when no row is in editing.
    @discardableResult
    func abortEditing() -> Bool {
        guard let f = editingField else { return false }
        let row = f.tag / 10
        f.abortEditing()
        window?.makeFirstResponder(table)
        if rows.indices.contains(row), rows[row].fields.allSatisfy(\.isEmpty) {
            rows.remove(at: row)
            onChange?(rows)
        }
        return true
    }

    @objc func removeRow() {
        guard table.selectedRow >= 0 else { return }
        rows.remove(at: table.selectedRow)
        onChange?(rows)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        guard let id = col?.identifier.rawValue else { return nil }
        if id == "on" {
            let b = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggled(_:)))
            b.state = rows[row].enabled ? .on : .off
            b.tag = row
            return b
        }
        let i = Int(id.dropFirst())!
        let f = NSTextField(string: rows[row].fields[i])
        f.isBordered = false
        f.drawsBackground = false
        f.font = .systemFont(ofSize: 11)
        f.tag = row * 10 + i
        f.target = self
        f.action = #selector(edited(_:))
        return f
    }

    @objc func toggled(_ b: NSButton) {
        rows[b.tag].enabled = b.state == .on
        onChange?(rows)
    }

    @objc func edited(_ f: NSTextField) {
        rows[f.tag / 10].fields[f.tag % 10] = f.stringValue
        onChange?(rows)
    }
}

/// The scheme editor sheet (⌘<). See `specs/ide/schemes.md`.
@MainActor
public final class SchemeEditorController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    /// The actions, their glyphs and glyph colours (`SchemeEditorSpec`).
    public static let actions: [(title: String, element: String, symbol: String)] = SchemeEditorSpec.actions.map { ($0.title, $0.element, $0.symbol) }
    public static let runTabs = SchemeEditorSpec.tabs(forAction: 1)

    /// An action's subtitle in the list: its configuration, or for Build
    /// "N targets".
    public func subtitle(forAction a: Int) -> String { SchemeEditorSpec.subtitle(scheme, action: a) }

    /// One row of the left column. Each action has a disclosure; expanded
    /// it shows Pre-actions, the action itself, then Post-actions.
    public enum ListRow: Equatable {
        case action(Int), preActions(Int), main(Int), postActions(Int)
        public var action: Int {
            switch self { case .action(let a), .preActions(let a), .main(let a), .postActions(let a): return a }
        }
    }
    public private(set) var expandedActions: Set<Int> = []
    public var listRows: [ListRow] {
        Self.actions.indices.flatMap { a -> [ListRow] in
            expandedActions.contains(a) ? [.action(a), .preActions(a), .main(a), .postActions(a)] : [.action(a)]
        }
    }
    public func title(of r: ListRow) -> String {
        switch r {
        case .action(let a), .main(let a): return Self.actions[a].title
        case .preActions: return "Pre-actions"
        case .postActions: return "Post-actions"
        }
    }
    public func setExpanded(_ expanded: Bool, action a: Int) {
        _ = view
        if expanded { expandedActions.insert(a) } else { expandedActions.remove(a) }
        actionList.reloadData()
        selectListRow()
    }
    private func listRowIndex(_ r: ListRow) -> Int? { listRows.firstIndex(of: r) }
    private func selectListRow() {
        let target = expandedActions.contains(selectedAction) ? ListRow.main(selectedAction) : .action(selectedAction)
        if let i = listRowIndex(target), actionList.selectedRow != i { actionList.selectRowIndexes([i], byExtendingSelection: false) }
    }
    @objc private func disclosureToggled(_ b: NSButton) { setExpanded(b.state == .on, action: b.tag) }

    public internal(set) var scheme: Scheme
    let configurations: [String]
    /// Targets the Build table's "+" offers (set by the window).
    public var availableTargets: [Scheme.BuildableReference] = []
    /// Opens a file (a test plan's go-to arrow).
    public var onOpenFile: ((URL) -> Void)?
    /// The folder `container:` paths start from, when the scheme has no file.
    public var containerDirectoryOverride: URL?
    var buildTargetsFilter = ""
    var testPlansFilter = ""
    weak var buildTargetsTable: SchemeTable?
    weak var testPlansTable: SchemeTable?
    public var onClose: ((Scheme) -> Void)?
    public var onManage: (() -> Void)?
    public private(set) var selectedAction = 1
    public private(set) var selectedRunTab = 0

    let actionList = NSTableView()
    let pane = NSStackView()
    let tabs = NSSegmentedControl(labels: SchemeEditorController.runTabs, trackingMode: .selectOne, target: nil, action: nil)
    let arguments = EditableListView(title: "Arguments Passed On Launch", columns: ["Argument"], emptyText: "No Arguments",
                                     buttonLabels: SchemeEditorSpec.listButtonLabels("arguments"))
    let environment = EditableListView(title: "Environment Variables", columns: ["Name", "Value"], emptyText: "No Environment Variables",
                                       buttonLabels: SchemeEditorSpec.listButtonLabels("environment"))

    // MARK: Beta 7 (P-114, P-115)

    /// The sheet's scheme pop-up (top left) and the schemes it lists.
    public let schemePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    public var schemeNames: [String] = []
    /// The scheme pop-up chose another scheme: this one has been written
    /// (as Close does); the window shows the other one's editor.
    public var onSwitchScheme: ((String) -> Void)?
    /// The action list's darker column.
    let listColumn = FilledView()
    /// Build ▸ Override Architectures' More Info text is shown.
    var showsArchitecturesHelp = false
    /// The action whose Arguments tab the two lists edit.
    var argumentsElement = "LaunchAction"
    /// Test ▸ Info: the workspace's discovered tests and their targets.
    public var discoveredTests: [DiscoveredTest] = []
    public var testTargetOf: ((DiscoveredTest) -> String)?
    var testsExpanded: Set<String> = []
    var testsFilter = ""
    weak var testablesTable: SchemeTable?
    /// Test ▸ Options ▸ Code Coverage's target list.
    weak var coverageTargetsTable: SchemeTable?

    public init(scheme: Scheme, configurations: [String]) {
        self.scheme = scheme
        self.configurations = configurations
        openedText = scheme.serialized()
        isAutocreated = scheme.url.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false
        super.init(nibName: nil, bundle: nil)
    }

    /// The scheme as opened; an autocreated scheme is written only once it
    /// differs from this (P-108).
    let openedText: String
    /// The scheme has no file yet (autocreated for a target, P-108).
    public let isAutocreated: Bool
    /// An autocreated scheme was written for the first time (the window
    /// writes its siblings and reloads the scheme list).
    public var onAutocreatedSaved: ((Scheme) -> Void)?
    /// Duplicate Scheme wrote a copy (the window reloads the schemes).
    public var onDuplicate: ((Scheme) -> Void)?

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func loadView() {
        let L = SchemeEditorLayout.self
        let root = PanelBackgroundView(frame: NSRect(x: 0, y: 0, width: L.width, height: L.height))
        // P-110: Escape ends editing first, then closes the sheet.
        let escape = SchemeEditorEscapeView { [weak self] in self?.escapePressed() ?? false }
        root.addSubview(escape)
        // P-114: the scheme pop-up (switches the scheme being edited).
        let title = schemePopUp
        title.removeAllItems()
        title.addItems(withTitles: schemeNames.contains(scheme.name) ? schemeNames : [scheme.name] + schemeNames)
        title.selectItem(withTitle: scheme.name)
        title.controlSize = .small
        title.font = .systemFont(ofSize: CGFloat(L.fontSize))
        title.target = self
        title.action = #selector(schemeChosen(_:))
        title.setAccessibilityIdentifier("SchemeEditor.scheme")
        listColumn.fill = { dark in SchemeEditorColors.listFill(dark: dark) }

        let col = NSTableColumn(identifier: .init("a"))
        actionList.addTableColumn(col)
        actionList.headerView = nil
        // Plain style: source-list selection uses a material that does not
        // draw in offscreen captures (it showed as a black bar).
        actionList.style = .plain
        actionList.backgroundColor = .clear
        actionList.selectionHighlightStyle = .regular
        actionList.dataSource = self
        actionList.delegate = self
        let listScroll = NSScrollView()
        listScroll.documentView = actionList
        listScroll.drawsBackground = false

        tabs.target = self
        tabs.action = #selector(tabChosen)
        // The selected tab has the standard neutral segment, not the accent
        // fill (B7-F14-SCHEME item 7; as Build Settings' controls, P-101;
        // Linux's segmented picker is grey already).
        tabs.selectedSegmentBezelColor = .systemGray
        tabs.setAccessibilityIdentifier("SchemeEditor.tabs")
        pane.orientation = .vertical
        pane.alignment = .leading
        pane.spacing = 10
        pane.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)

        let duplicate = NSButton(title: "Duplicate Scheme", target: self, action: #selector(duplicateClicked))
        let manage = NSButton(title: "Manage Schemes…", target: self, action: #selector(manage))
        sharedCheck.title = "Shared"
        sharedCheck.state = scheme.isShared ? .on : .off
        sharedCheck.target = self
        sharedCheck.action = #selector(sharedToggled(_:))
        sharedCheck.isEnabled = scheme.url != nil
        let close = NSButton(title: "Close", target: self, action: #selector(closeSheet))
        close.keyEquivalent = "\r"
        let sep = NSBox(); sep.boxType = .separator
        tabs.controlSize = .small
        for c in [duplicate, manage, sharedCheck, close] { c.controlSize = .small; c.font = .systemFont(ofSize: CGFloat(L.fontSize)) }
        for v in [listColumn, title, listScroll, sep, tabs, pane, duplicate, manage, sharedCheck, close] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            listColumn.topAnchor.constraint(equalTo: root.topAnchor),
            listColumn.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            listColumn.widthAnchor.constraint(equalToConstant: CGFloat(L.listWidth)),
            listColumn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -CGFloat(L.bottomBarHeight)),
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            title.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(L.listWidth) - 20),
            listScroll.topAnchor.constraint(equalTo: root.topAnchor, constant: CGFloat(L.topBarHeight)),
            listScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            listScroll.widthAnchor.constraint(equalToConstant: CGFloat(L.listWidth)),
            listScroll.bottomAnchor.constraint(equalTo: listColumn.bottomAnchor),
            sep.topAnchor.constraint(equalTo: listColumn.topAnchor),
            sep.bottomAnchor.constraint(equalTo: listColumn.bottomAnchor),
            sep.leadingAnchor.constraint(equalTo: listColumn.trailingAnchor),
            sep.widthAnchor.constraint(equalToConstant: 1),
            tabs.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            tabs.centerXAnchor.constraint(equalTo: pane.centerXAnchor),
            pane.topAnchor.constraint(equalTo: root.topAnchor, constant: CGFloat(L.topBarHeight)),
            pane.leadingAnchor.constraint(equalTo: sep.trailingAnchor),
            pane.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            pane.bottomAnchor.constraint(lessThanOrEqualTo: close.topAnchor, constant: -12),
            duplicate.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            duplicate.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            manage.leadingAnchor.constraint(equalTo: duplicate.trailingAnchor, constant: 8),
            manage.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            sharedCheck.leadingAnchor.constraint(equalTo: manage.trailingAnchor, constant: 12),
            sharedCheck.centerYAnchor.constraint(equalTo: manage.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            close.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
        ])
        arguments.onChange = { [weak self] rows in
            guard let self else { return }
            self.scheme.setArguments(rows.map { .init($0.fields[0], enabled: $0.enabled) }, of: self.argumentsElement)
        }
        environment.onChange = { [weak self] rows in
            guard let self else { return }
            self.scheme.setEnvironment(rows.map { .init($0.fields[0], $0.fields[1], enabled: $0.enabled) }, of: self.argumentsElement)
        }
        view = root
        actionList.reloadData()
        select(action: startSelection.action, tab: startSelection.tab)
    }

    // MARK: Selection

    /// The tabs of an action's detail (reference-ui-2.md §7): Run has
    /// Info, Arguments, Options, Diagnostics; Profile Info, Arguments,
    /// Options; the others none.
    public static func tabs(forAction a: Int) -> [String] { SchemeEditorSpec.tabs(forAction: a) }

    /// Where the sheet opens (the window passes the last action and tab
    /// used, so the sheet reopens there); `onSelect` reports changes.
    public var startSelection: (action: Int, tab: Int) = (1, 0)
    public var onSelect: ((Int, Int) -> Void)?

    public func select(action: Int, tab: Int = 0) {
        _ = view
        selectedAction = action
        selectedRunTab = tab
        onSelect?(action, tab)
        selectListRow()
        let names = Self.tabs(forAction: action)
        tabs.segmentCount = names.count
        for (i, n) in names.enumerated() { tabs.setLabel(n, forSegment: i); tabs.setWidth(0, forSegment: i) }
        tabs.isHidden = names.isEmpty
        tabs.selectedSegment = names.isEmpty ? -1 : min(tab, names.count - 1)
        pane.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let element = Self.actions[action].element
        switch (action, names.isEmpty ? "" : names[min(tab, names.count - 1)]) {
        case (0, _): buildPane()
        case (1, "Info"): runInfoPane(element)
        case (1, "Arguments"): argumentsPane()
        case (_, "Arguments"): actionArgumentsPane(element)   // Test, Profile (P-115)
        case (1, "Options"): runOptionsPane()
        case (1, "Diagnostics"): diagnosticsPane()
        case (2, "Info"): testPane(element)
        case (2, "Options"): testOptionsPane()
        case (2, "Diagnostics"): testDiagnosticsPane()
        case (3, "Info"): profileInfoPane()
        case (3, "Options"): profileOptionsPane()
        case (5, _):
            pane.addArrangedSubview(configurationRow(element))
            let name = SchemeOptionField(scheme.attribute("customArchiveName", of: element) ?? scheme.name, placeholder: scheme.name) { [weak self] v in
                guard let self else { return }
                self.scheme.setAttribute("customArchiveName", v.isEmpty || v == self.scheme.name ? nil : v, of: element)
            }
            name.widthAnchor.constraint(equalToConstant: 260).isActive = true
            pane.addArrangedSubview(fixedEnabled("Archive Name", name))
            pane.addArrangedSubview(fixedEnabled("Options", boundCheck("Reveal Archive in Organizer", .revealArchive, element: element)))
            pane.addArrangedSubview(fixed("", check("Allow Archiving for Simulator", false)))
        default:
            pane.addArrangedSubview(configurationRow(element))
        }
    }

    // MARK: Panes (reference-ui-2.md §7)

    /// A row whose control Ycode shows with its default but cannot change
    /// (no scheme attribute for it in Ycode's specs): disabled.
    func fixed(_ label: String, _ control: NSView) -> NSView {
        if let c = control as? NSControl, !((control as? NSTextField).map { $0.isEditable == false && $0.isBezeled == false } ?? false) {
            c.isEnabled = false
        }
        return labeled(label, control)
    }

    /// A row: the right-aligned 11-pt label, then the control (P-114).
    func labeled(_ label: String, _ control: NSView) -> NSView {
        let l = NSTextField(labelWithString: label)
        l.alignment = .right
        l.font = .systemFont(ofSize: CGFloat(SchemeEditorLayout.fontSize))
        l.widthAnchor.constraint(equalToConstant: CGFloat(SchemeEditorLayout.labelWidth)).isActive = true
        Self.smallControls(control)
        let r = NSStackView(views: [l, control])
        r.alignment = .firstBaseline
        return r
    }

    /// The pane's controls at the small size (11-pt text, P-114).
    static func smallControls(_ v: NSView) {
        if let c = v as? NSControl, !(v is NSTextField && (v as? NSTextField)?.isEditable == true) {
            c.controlSize = .small
            if !(c is NSSegmentedControl) { c.font = .systemFont(ofSize: CGFloat(SchemeEditorLayout.fontSize)) }
        }
        for s in v.subviews { smallControls(s) }
    }

    func check(_ title: String, _ on: Bool) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = on ? .on : .off
        b.isEnabled = false
        return b
    }

    func popUp(_ items: [String]) -> NSPopUpButton {
        let p = NSPopUpButton(frame: .zero, pullsDown: false)
        p.addItems(withTitles: items)
        p.isEnabled = false
        return p
    }

    private func radios(_ titles: [String], selected: Int) -> NSView {
        let views = titles.enumerated().map { i, t -> NSView in
            let r = NSButton(radioButtonWithTitle: t, target: nil, action: nil)
            r.state = i == selected ? .on : .off
            r.isEnabled = false
            return r
        }
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        return s
    }

    private func buildPane() {
        pane.addArrangedSubview(fixedEnabled("Build Order", boundRadios(.buildOrder, element: "BuildAction")))
        let implicit = NSButton(checkboxWithTitle: "Find Implicit Dependencies", target: self, action: #selector(implicitToggled(_:)))
        implicit.state = scheme.buildImplicitDependencies ? .on : .off
        pane.addArrangedSubview(fixedEnabled("Build Options", implicit))
        let more = NSButton(title: SchemeEditorSpec.moreInfo, target: self, action: #selector(moreInfoClicked(_:)))
        more.bezelStyle = .inline
        more.toolTip = SchemeEditorSpec.overrideArchitecturesHelp
        more.setAccessibilityIdentifier("BuildAction.moreInfo")
        pane.addArrangedSubview(fixedEnabled("Override Architectures", NSStackView(views: [boundPopUp(.overrideArchitectures, element: "BuildAction"), more])))
        if showsArchitecturesHelp {
            let help = NSTextField(wrappingLabelWithString: SchemeEditorSpec.overrideArchitecturesHelp)
            help.textColor = .secondaryLabelColor
            help.preferredMaxLayoutWidth = 520
            pane.addArrangedSubview(fixed("", help))
        }
        pane.addArrangedSubview(fixed("Build Debugging", check("Task Backtraces", false)))
        pane.addArrangedSubview(fixed("", check("Modules Report", false)))
        // Targets | Analyze | Test | Run | Profile | Archive, with +/−
        // and a filter (reference-ui-5.md §11.3, P11).
        let order = SchemeEditorSpec.buildColumnActions
        // Every target of the build action, and the Test action's test
        // targets it does not list (B7-F14-SCHEME item 4).
        let entries = SchemeEditorSpec.buildRows(scheme)
            .filter { buildTargetsFilter.isEmpty || $0.reference.blueprintName.localizedCaseInsensitiveContains(buildTargetsFilter) }
        let rows = entries.map { e -> [NSView] in
            var r: [NSView] = [NSTextField(labelWithString: e.reference.blueprintName)]
            for a in order {
                let c = BuildFlagBox(checkboxWithTitle: "", target: self, action: #selector(buildFlagToggled(_:)))
                c.state = e.actions.contains(a) ? .on : .off
                c.action2 = a
                c.row = e
                c.isEnabled = !(e.isImplicit && a == .testing)
                c.setAccessibilityIdentifier("BuildAction.\(e.reference.blueprintName).\(a.rawValue)")
                r.append(c)
            }
            return r
        }
        let t = SchemeTable(columns: SchemeEditorSpec.buildColumns, rows: rows, ids: entries.map(\.reference.blueprintIdentifier),
                            filter: buildTargetsFilter, empty: "No Targets", rowHeight: SchemeEditorSpec.buildRowHeight)
        t.onPlus = { [weak self] b in self?.buildTargetsPlus(b) }
        t.onMinus = { [weak self] id in self?.removeBuildTarget(id) }
        t.onFilter = { [weak self] f in self?.buildTargetsFilter = f; self?.reloadPane() }
        t.plusButton.isEnabled = !addableBuildTargets.isEmpty
        buildTargetsTable = t
        pane.addArrangedSubview(t)
        t.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -32).isActive = true
    }

    final class BuildFlagBox: NSButton {
        var action2: Scheme.Action = .running
        var row: SchemeEditorSpec.BuildRow?
    }

    @objc private func implicitToggled(_ b: NSButton) { scheme.setBuildImplicitDependencies(b.state == .on) }
    @objc private func buildFlagToggled(_ b: BuildFlagBox) {
        guard let row = b.row else { return }
        SchemeEditorSpec.setBuild(b.action2, b.state == .on, row: row, in: &scheme)
        // An implicit test target that gained an entry is an entry now.
        if row.isImplicit { reloadPane() }
    }

    private func runInfoPane(_ element: String) {
        pane.addArrangedSubview(configurationRow(element))
        pane.addArrangedSubview(fixedEnabled("Executable", executablePopUp()))
        debuggerRows(element)
        pane.addArrangedSubview(fixedEnabled("Launch", boundRadios(.launchStyle, element: element)))
    }

    /// Debug executable, Debug Process As and LLDB Init File of the Run
    /// and Test actions (P-109).
    func debuggerRows(_ element: String, label: String = "") {
        let debug = SchemeOptionButton.checkbox("Debug executable", on: scheme.debugsExecutable(element)) { [weak self] on in
            self?.scheme.setDebugsExecutable(on, action: element)
        }
        debug.setAccessibilityIdentifier("\(element).debugExecutable")
        pane.addArrangedSubview(fixedEnabled(label, debug))
        // Test ▸ Info shows Debug Process As disabled (workflows-observed.md §1).
        let processAs = boundRadios(.debugProcessAs(user: NSUserName()), element: element)
        if element == "TestAction" {
            pane.addArrangedSubview(fixed("Debug Process As", processAs))
        } else {
            pane.addArrangedSubview(fixedEnabled("Debug Process As", processAs))
        }
        let lldb = SchemeOptionField(scheme.attribute("customLLDBInitFile", of: element) ?? "", placeholder: "$(SRCROOT)/LLDBInitFile") { [weak self] v in
            self?.scheme.setAttribute("customLLDBInitFile", v.isEmpty ? nil : v, of: element)
        }
        lldb.setAccessibilityIdentifier("\(element).customLLDBInitFile")
        lldb.widthAnchor.constraint(equalToConstant: 260).isActive = true
        pane.addArrangedSubview(fixedEnabled("LLDB Init File", lldb))
    }

    /// Run ▸ Info ▸ Executable: None, the scheme's buildable targets, Ask
    /// on Launch (`askForAppToLaunch`).
    private func executablePopUp() -> NSPopUpButton {
        var refs: [Scheme.BuildableReference] = []
        for r in scheme.buildEntries.map(\.reference) + availableTargets where !refs.contains(where: { $0.blueprintIdentifier == r.blueprintIdentifier }) {
            refs.append(r)
        }
        let titles = ["None"] + refs.map(\.buildableName) + ["Ask on Launch"]
        let current = scheme.attribute("askForAppToLaunch", of: "LaunchAction").map { $0 == "YES" || $0 == "Yes" } == true ? titles.count - 1
            : scheme.launchTarget.flatMap { t in refs.firstIndex { $0.blueprintIdentifier == t.blueprintIdentifier }.map { $0 + 1 } } ?? 0
        let p = SchemeOptionPopUp(titles, selected: current) { [weak self] i in
            guard let self else { return }
            if i == titles.count - 1 {
                self.scheme.setAttribute("askForAppToLaunch", "YES", of: "LaunchAction")
            } else {
                self.scheme.setAttribute("askForAppToLaunch", nil, of: "LaunchAction")
                self.scheme.setRunnable(i == 0 ? nil : refs[i - 1])
            }
        }
        p.setAccessibilityIdentifier("LaunchAction.executable")
        return p
    }

    /// A checkbox bound to an attribute.
    func boundCheck(_ title: String, _ b: SchemeOptionBinding, element: String) -> NSButton {
        let c = SchemeOptionButton.checkbox(title, on: b.isOn(in: scheme, element: element)) { [weak self] on in
            guard let self else { return }
            b.set(on, in: &self.scheme, element: element)
        }
        c.setAccessibilityIdentifier("\(element).\(b.attribute)")
        return c
    }

    /// A pop-up bound to an attribute.
    func boundPopUp(_ b: SchemeOptionBinding, element: String) -> NSPopUpButton {
        guard case .choice(let items) = b.kind else { return NSPopUpButton() }
        let p = SchemeOptionPopUp(items.map(\.title), selected: b.selectedIndex(in: scheme, element: element)) { [weak self] i in
            guard let self else { return }
            b.choose(i, in: &self.scheme, element: element)
        }
        p.setAccessibilityIdentifier("\(element).\(b.attribute)")
        return p
    }

    /// A radio group bound to an attribute.
    func boundRadios(_ b: SchemeOptionBinding, element: String) -> NSView {
        guard case .choice(let items) = b.kind else { return NSView() }
        let selected = b.selectedIndex(in: scheme, element: element)
        var buttons: [NSButton] = []
        for (i, item) in items.enumerated() {
            let r = SchemeOptionButton.radio(item.title, on: i == selected) { [weak self] in
                guard let self else { return }
                b.choose(i, in: &self.scheme, element: element)
                for (j, other) in buttons.enumerated() { other.state = j == i ? .on : .off }
            }
            r.setAccessibilityIdentifier("\(element).\(b.attribute).\(i)")
            buttons.append(r)
        }
        let s = NSStackView(views: buttons)
        s.orientation = .vertical
        s.alignment = .leading
        return s
    }

    private func argumentsPane() {
        argumentsElement = "LaunchAction"
        arguments.rows = scheme.launchArguments.map { .init(enabled: $0.isEnabled, fields: [$0.value]) }
        environment.rows = scheme.launchEnvironment.map { .init(enabled: $0.isEnabled, fields: [$0.key, $0.value]) }
        for v in [arguments, environment] {
            pane.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -32).isActive = true
        }
        pane.addArrangedSubview(fixedEnabled("Expand Variables Based On", expandVariablesPopUp()))
    }

    /// Run ▸ Arguments ▸ Expand Variables Based On: the `MacroExpansion`
    /// target (none: the runnable).
    func expandVariablesPopUp() -> NSPopUpButton {
        var refs: [Scheme.BuildableReference] = []
        for r in scheme.buildEntries.map(\.reference) + availableTargets where !refs.contains(where: { $0.blueprintIdentifier == r.blueprintIdentifier }) {
            refs.append(r)
        }
        let shown = scheme.macroExpansion() ?? scheme.launchTarget
        let current = shown.flatMap { t in refs.firstIndex { $0.blueprintIdentifier == t.blueprintIdentifier }.map { $0 + 1 } } ?? 0
        let p = SchemeOptionPopUp(["None"] + refs.map(\.blueprintName), selected: current) { [weak self] i in
            self?.scheme.setMacroExpansion(i == 0 ? nil : refs[i - 1])
        }
        p.setAccessibilityIdentifier("LaunchAction.MacroExpansion")
        return p
    }

    /// Run ▸ Options rows with their defaults; rows with a binding
    /// (`SchemeOptionBinding`) and the working directory edit the scheme.
    public static let runOptionRows: [(String, String)] = SchemeEditorSpec.runOptionRows.map { ($0.label, $0.value) }
    /// The platforms of the scheme's run target (set by the window): a
    /// macOS app's Options have no iOS-only rows (B7-F14-SCHEME item 7).
    public var runPlatforms: Set<String> = []
    static let checkedByDefault = SchemeEditorSpec.checkedByDefault
    static let checkboxRows = SchemeEditorSpec.checkboxRows

    private func runOptionsPane() {
        let scroll = NSScrollView()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        let saved = pane
        for (label, value) in SchemeEditorSpec.runOptions(platforms: runPlatforms) {
            if label == "Working Directory" {
                let (c, f) = workingDirectoryControls()
                stack.addArrangedSubview(fixedEnabled(label, NSStackView(views: [c, f])))
            } else if let b = SchemeOptionBinding.checkboxes[value] {
                stack.addArrangedSubview(fixedEnabled(label, boundCheck(value, b, element: "LaunchAction")))
                if label == "Core Location" { stack.addArrangedSubview(fixed("Default Location", popUp(["None"]))) }
            } else if Self.checkboxRows.contains(label) {
                stack.addArrangedSubview(fixed(label, check(value, Self.checkedByDefault.contains(value))))
            } else if let b = SchemeOptionBinding.popUps[label] {
                stack.addArrangedSubview(fixedEnabled(label, boundPopUp(b, element: "LaunchAction")))
            } else {
                stack.addArrangedSubview(fixed(label, popUp([value])))
            }
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.heightAnchor.constraint(equalToConstant: 360).isActive = true
        saved.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: saved.widthAnchor, constant: -32).isActive = true
        stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    }

    func fixedEnabled(_ label: String, _ control: NSView) -> NSView { labeled(label, control) }

    func workingDirectoryControls() -> (NSButton, NSTextField) {
        let check = NSButton(checkboxWithTitle: "Use custom working directory:", target: self, action: #selector(workingDirToggled(_:)))
        check.state = scheme.customWorkingDirectory != nil ? .on : .off
        let field = NSTextField(string: scheme.customWorkingDirectory ?? "")
        field.placeholderString = "$(BUILT_PRODUCTS_DIR)"
        field.isEnabled = check.state == .on
        field.target = self
        field.action = #selector(workingDirEdited(_:))
        field.widthAnchor.constraint(equalToConstant: 260).isActive = true
        return (check, field)
    }

    private func workingDirectoryRows() {
        let (c, f) = workingDirectoryControls()
        pane.addArrangedSubview(fixedEnabled("Working Directory", NSStackView(views: [c, f])))
    }

    /// Run ▸ Diagnostics (reference-ui-2.md §7.3), with defaults. The
    /// sanitizer rows edit the action's attributes (`SchemeDiagnostics`,
    /// schemes.md §Diagnostics); the other rows have no scheme attribute in
    /// Ycode's specs and are shown disabled.
    public static let diagnosticRows = SchemeEditorSpec.diagnosticRows

    /// The editable sanitizer rows and the attribute each one sets.
    public static let sanitizerRows: [String: WritableKeyPath<SchemeDiagnostics, Bool>] = [
        "Address Sanitizer": \.addressSanitizer, "Detect use of stack after return": \.stackUseAfterReturn,
        "Thread Sanitizer": \.threadSanitizer, "Undefined Behavior Sanitizer": \.undefinedBehaviorSanitizer,
    ]

    /// A sanitizer checkbox of `element`'s Diagnostics.
    func sanitizerCheck(_ title: String, indent: Bool, element: String) -> NSButton {
        let key = Self.sanitizerRows[title]!
        let d = scheme.diagnostics(for: element)
        let b = SanitizerBox(checkboxWithTitle: (indent ? "    " : "") + title, target: self, action: #selector(sanitizerToggled(_:)))
        b.key = key
        b.element = element
        b.state = d[keyPath: key] ? .on : .off
        b.isEnabled = key != \.stackUseAfterReturn || d.addressSanitizer
        b.setAccessibilityIdentifier("\(element).\(title)")
        return b
    }

    @objc private func sanitizerToggled(_ b: NSButton) {
        guard let b = b as? SanitizerBox, let key = b.key else { return }
        setSanitizer(key, b.state == .on, for: b.element)
    }

    /// Turns a sanitizer of `element` on or off (ASan and TSan exclude each
    /// other) and redraws the pane.
    public func setSanitizer(_ key: WritableKeyPath<SchemeDiagnostics, Bool>, _ on: Bool, for element: String = "LaunchAction") {
        var d = scheme.diagnostics(for: element)
        d.set(key, on)
        scheme.setDiagnostics(d, for: element)
        select(action: selectedAction, tab: selectedRunTab)
    }

    private func diagnosticsPane() { diagnosticsRows(element: "LaunchAction") }

    /// The Diagnostics rows of the Run or Test action. The Test action has
    /// the sanitizers and Main Thread Checker of its own (the attributes
    /// XcodeProj lists on `TestAction`); its other rows show their defaults.
    func diagnosticsRows(element: String) {
        let testOwn: Set<String> = ["Main Thread Checker"]
        for r in SchemeEditorSpec.diagnosticRows(for: element) {
            if r.title == SchemeEditorSpec.metalValidationRow {
                pane.addArrangedSubview(metalValidationGroup(element: element))
                continue
            }
            let bound = SchemeOptionBinding.checkboxes[r.title].flatMap { element == "LaunchAction" || testOwn.contains(r.title) ? $0 : nil }
            let c = Self.sanitizerRows[r.title] != nil ? sanitizerCheck(r.title, indent: r.indent, element: element)
                : bound.map { boundCheck((r.indent ? "    " : "") + r.title, $0, element: element) } ?? check((r.indent ? "    " : "") + r.title, r.on)
            if r.section == "Runtime Sanitization" {
                let sub = NSTextField(labelWithString: "Requires recompilation")
                sub.font = .systemFont(ofSize: 10)
                sub.textColor = .secondaryLabelColor
                pane.addArrangedSubview(fixed(r.section, NSStackView(views: [c, sub])))
            } else if Self.sanitizerRows[r.title] != nil || bound != nil {
                pane.addArrangedSubview(fixedEnabled(r.section, c))
            } else {
                pane.addArrangedSubview(fixed(r.section, c))
            }
            if r.title == "Fall back to Guard Malloc" {
                pane.addArrangedSubview(fixed("", NSTextField(labelWithString: "Not checking allocations.")))
            }
        }
    }

    /// Test ▸ Info (P-115): configuration and debugger, then the test
    /// plans when the scheme uses them, else its test targets and tests
    /// with Included (`SchemeEditorController+Test.swift`). The sanitizers
    /// are on the Diagnostics tab.
    private func testPane(_ element: String) {
        pane.addArrangedSubview(configurationRow(element))
        debuggerRows(element, label: "Debugger")
        if scheme.testPlans.isEmpty {
            testablesRows()
            return
        }
        // Test Plans | Default, rows with a subtitle and a go-to arrow,
        // +/− and a filter (§11.3).
        var rows: [[NSView]] = []
        var ids: [String] = []
        for p in scheme.testPlans {
            let name = Self.testPlanName(p.reference)
            guard testPlansFilter.isEmpty || name.localizedCaseInsensitiveContains(testPlansFilter) else { continue }
            let r = NSButton(radioButtonWithTitle: "", target: self, action: #selector(defaultPlanChosen(_:)))
            r.state = p.isDefault ? .on : .off
            r.identifier = .init(p.reference)
            rows.append([testPlanCell(name, subtitle: Self.testPlanSubtitle(p.reference), reference: p.reference), r])
            ids.append(p.reference)
        }
        let t = SchemeTable(columns: ["Test Plans", "Default"], rows: rows, ids: ids, filter: testPlansFilter, empty: "No Test Plans", rowHeight: 34)
        t.onPlus = { [weak self] _ in self?.testPlanPlus() }
        t.onMinus = { [weak self] ref in if !ref.isEmpty { self?.removeTestPlan(ref) } }
        t.onFilter = { [weak self] f in self?.testPlansFilter = f; self?.reloadPane() }
        testPlansTable = t
        pane.addArrangedSubview(t)
        t.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -32).isActive = true
    }

    func configurationRow(_ element: String) -> NSView {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: configurations)
        let current = scheme.configuration(for: element)
        if !configurations.contains(current) { popup.addItem(withTitle: current) }
        popup.selectItem(withTitle: current)
        popup.identifier = .init(element)
        popup.target = self
        popup.action = #selector(configurationChosen(_:))
        return labeled("Build Configuration", popup)
    }

    /// Sets an action's build configuration (the pop-up's action).
    public func setConfiguration(_ name: String, for element: String) {
        scheme.setConfiguration(name, for: element)
    }

    @objc private func configurationChosen(_ p: NSPopUpButton) {
        guard let e = p.identifier?.rawValue, let t = p.titleOfSelectedItem else { return }
        setConfiguration(t, for: e)
        if let a = Self.actions.firstIndex(where: { $0.element == e }) {
            let rows = IndexSet(listRows.indices.filter { [.action(a), .main(a)].contains(listRows[$0]) })
            actionList.reloadData(forRowIndexes: rows, columnIndexes: [0])
        }
    }

    @objc private func workingDirToggled(_ b: NSButton) {
        scheme.setCustomWorkingDirectory(b.state == .on ? (scheme.customWorkingDirectory ?? "") : nil)
        select(action: selectedAction, tab: selectedRunTab)
    }

    @objc private func workingDirEdited(_ f: NSTextField) { scheme.setCustomWorkingDirectory(f.stringValue) }

    @objc private func tabChosen() { select(action: selectedAction, tab: tabs.selectedSegment) }

    /// The bottom bar's Shared checkbox (moves the file; see Manage Schemes).
    public let sharedCheck = NSButton(checkboxWithTitle: "Shared", target: nil, action: nil)
    @objc private func sharedToggled(_ b: NSButton) {
        do {
            // An autocreated scheme gets its file first, then moves.
            if let url = scheme.url, !FileManager.default.fileExists(atPath: url.path) { writeScheme(force: true) }
            try scheme.setShared(b.state == .on)
        } catch { b.state = scheme.isShared ? .on : .off; NSSound.beep() }
    }
    @objc private func manage() { onManage?() }

    /// The scheme pop-up: writes this scheme, then asks for the other one.
    @objc func schemeChosen(_ p: NSPopUpButton) {
        guard let name = p.titleOfSelectedItem, name != scheme.name else { return }
        switchScheme(to: name)
    }

    public func switchScheme(to name: String) {
        writeScheme(force: false)
        onClose?(scheme)
        onSwitchScheme?(name)
    }

    @objc func moreInfoClicked(_ b: NSButton) {
        showsArchitecturesHelp.toggle()
        reloadPane()
    }

    /// Close writes the scheme if it changed, then dismisses. An
    /// autocreated scheme is written only when it was changed.
    @objc public func closeSheet() {
        // Close keeps the rows, the empty ones and the one in editing too.
        arguments.commitEditing()
        environment.commitEditing()
        writeScheme(force: false)
        onClose?(scheme)
        if presentingViewController != nil { dismiss(nil) }
    }

    private var autocreatedWritten = false

    private func writeScheme(force: Bool) {
        let firstWrite = isAutocreated && !autocreatedWritten
        if firstWrite && !force && scheme.serialized() == openedText { return }
        guard (try? scheme.save()) == true || !firstWrite else { return }
        if firstWrite {
            autocreatedWritten = true
            onAutocreatedSaved?(scheme)
        }
    }

    /// Duplicate Scheme: a copy named "<name> Copy" (then " Copy 2" …)
    /// next to the scheme's file, shared like it.
    @discardableResult
    public func duplicateScheme() -> Scheme? {
        guard let url = scheme.url else { NSSound.beep(); return nil }
        // An autocreated scheme is written first, so it stays listed.
        if isAutocreated { writeScheme(force: true) }
        let dir = url.deletingLastPathComponent()
        var name = "\(scheme.name) Copy"
        var n = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(name).xcscheme").path) {
            name = "\(scheme.name) Copy \(n)"
            n += 1
        }
        var copy = scheme
        copy.name = name
        copy.url = dir.appendingPathComponent("\(name).xcscheme")
        guard (try? copy.save()) == true else { NSSound.beep(); return nil }
        onDuplicate?(copy)
        return copy
    }

    @objc private func duplicateClicked() { duplicateScheme() }

    /// Escape (and ⌘.): ends the text editing in progress, discarding the
    /// typed value; with nothing being edited, closes the sheet (P-110).
    @discardableResult
    public func escapePressed() -> Bool {
        guard isViewLoaded, let w = view.window else { closeSheet(); return true }
        if arguments.abortEditing() || environment.abortEditing() {
            w.makeFirstResponder(actionList)
            return true
        }
        if let editor = w.firstResponder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSTextField {
            field.abortEditing()
            w.makeFirstResponder(actionList)
            return true
        }
        closeSheet()
        return true
    }

    public override func cancelOperation(_ sender: Any?) { escapePressed() }

    /// Replaces the arguments (as the table would) — for tests and scripting.
    public func setArguments(_ args: [Scheme.Argument]) {
        arguments.rows = args.map { .init(enabled: $0.isEnabled, fields: [$0.value]) }
        arguments.onChange?(arguments.rows)
    }

    private func heading(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .boldSystemFont(ofSize: 11)
        return l
    }

    private func row(_ k: String, _ v: String) -> NSView {
        let a = NSTextField(labelWithString: k)
        a.alignment = .right
        a.widthAnchor.constraint(equalToConstant: 140).isActive = true
        let b = NSTextField(labelWithString: v)
        b.textColor = .secondaryLabelColor
        return NSStackView(views: [a, b])
    }

    // MARK: Action list

    public func numberOfRows(in tableView: NSTableView) -> Int { listRows.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let r = listRows[row]
        let a = Self.actions[r.action]
        switch r {
        case .action:
            let cell = SchemeActionCell(symbol: a.symbol, title: a.title, detail: subtitle(forAction: r.action), tint: SchemeEditorColors.tint(r.action))
            cell.disclosure.state = expandedActions.contains(r.action) ? .on : .off
            cell.disclosure.tag = r.action
            cell.disclosure.target = self
            cell.disclosure.action = #selector(disclosureToggled(_:))
            return cell
        case .main:
            return SchemeActionCell(symbol: a.symbol, title: a.title, detail: subtitle(forAction: r.action), indent: true,
                                    tint: SchemeEditorColors.tint(r.action))
        case .preActions, .postActions:
            return SchemeActionCell(symbol: "doc.text", title: title(of: r), detail: "", indent: true)
        }
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SchemeActionRowView() }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { CGFloat(SchemeEditorLayout.actionRowHeight) }

    public func tableViewSelectionDidChange(_ n: Notification) {
        let i = actionList.selectedRow
        guard i >= 0, i < listRows.count else { return }
        let a = listRows[i].action
        if a != selectedAction { select(action: a, tab: 0) }
    }
}

/// A row of the scheme editor's action list. The selected row is filled
/// #007AFF over its full height with white text (workflows-observed.md §1),
/// drawn here so it never falls back to a dark bar offscreen.
@MainActor
final class SchemeActionRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let c = SchemeEditorLayout.selectionFill
        NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1).setFill()
        bounds.fill()
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { isSelected ? .emphasized : .normal }
}

/// Icon, bold title and configuration subtitle; colors follow the row's
/// background style.
@MainActor
final class SchemeActionCell: NSTableCellView {
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")
    let disclosure = NSButton(title: "", target: nil, action: nil)
    /// The glyph's colour (P-114: coloured glyphs).
    var tint: NSColor = .secondaryLabelColor

    init(symbol: String, title t: String, detail d: String, indent: Bool = false, tint: NSColor = .secondaryLabelColor) {
        self.tint = tint
        super.init(frame: .zero)
        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.pushOnPushOff)
        disclosure.title = ""
        disclosure.isHidden = indent
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        title.stringValue = t
        title.font = .boldSystemFont(ofSize: CGFloat(SchemeEditorLayout.fontSize))
        detail.stringValue = d
        detail.font = .systemFont(ofSize: CGFloat(SchemeEditorLayout.fontSize) - 1)
        detail.isHidden = d.isEmpty
        let text = NSStackView(views: [title, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 0
        let row = NSStackView(views: indent ? [icon, text] : [disclosure, icon, text])
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: indent ? 34 : 4),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        textField = title
        imageView = icon
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    func applyColors() {
        let selected = backgroundStyle == .emphasized
        title.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
        detail.textColor = selected ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.8) : .secondaryLabelColor
        icon.contentTintColor = selected ? .alternateSelectedControlTextColor : tint
    }
}

/// A Diagnostics checkbox that knows its attribute and action element.
final class SanitizerBox: NSButton {
    var key: WritableKeyPath<SchemeDiagnostics, Bool>?
    var element = "LaunchAction"
}

/// A zero-size view in the scheme editor that takes Escape and ⌘. as key
/// equivalents, before the field editor or the window see them (P-110).
@MainActor
final class SchemeEditorEscapeView: NSView {
    let onEscape: () -> Bool

    init(_ onEscape: @escaping () -> Bool) {
        self.onEscape = onEscape
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func isEscape(_ e: NSEvent) -> Bool {
        guard e.type == .keyDown else { return false }
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if e.keyCode == 53 && mods.subtracting([.function, .numericPad]).isEmpty { return true }
        return mods == .command && e.charactersIgnoringModifiers == "."
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        Self.isEscape(event) ? onEscape() : false
    }
}
