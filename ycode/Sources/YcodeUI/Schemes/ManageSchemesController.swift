import AppKit
import UniformTypeIdentifiers
import YcodeIDECore
import YcodeWorkspace

/// Manage Schemes (parity inventory P-116; `specs/ide/workflows-observed.md`
/// §2): "Autocreate schemes" and "Autocreate Schemes Now" at the top, the
/// Show / Scheme / Container / Shared table, and under it + / −, the action
/// menu (an ellipsis in a circle), the filter, Edit… and Close. Tab goes from
/// the filter to the table and back. The rows and actions are
/// `ManageSchemesModel`'s, shared with Linux.
@MainActor
public final class ManageSchemesController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    /// Sheet size (observed, 768 × 429).
    public static let size = NSSize(width: ManageSchemesModel.size.width, height: ManageSchemesModel.size.height)

    public let model: ManageSchemesModel
    public let table = NSTableView()
    public let filterField = NSSearchField()
    public let plusButton = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "New Scheme")!, target: nil, action: nil)
    public let minusButton = NSButton(image: NSImage(systemSymbolName: "minus", accessibilityDescription: "Delete Scheme")!, target: nil, action: nil)
    public let editButton = NSButton(title: "Edit…", target: nil, action: nil)
    public let actionButton = NSPopUpButton(frame: .zero, pullsDown: true)
    public let autocreateCheck = NSButton(checkboxWithTitle: ManageSchemesModel.autocreateTitle, target: nil, action: nil)
    public let autocreateNowButton = NSButton(title: ManageSchemesModel.autocreateNowTitle, target: nil, action: nil)
    public var onClose: (() -> Void)?
    /// Edit… (or a double click): the window opens the scheme editor.
    public var onEdit: ((Scheme) -> Void)?
    /// +: the window shows the New Scheme sheet.
    public var onNew: (() -> Void)?
    /// −: asks before deleting (the window shows an alert; tests answer).
    public var confirmRemove: ((Scheme, @escaping (Bool) -> Void) -> Void)?
    /// Import...: picks the file (tests answer; nil shows an open panel).
    public var chooseImport: ((@escaping (URL?) -> Void) -> Void)?

    public init(model: ManageSchemesModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    /// The schemes the table lists (after the filter).
    public var schemes: [Scheme] { model.shownSchemes }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func loadView() {
        let root = PanelBackgroundView(frame: NSRect(origin: .zero, size: Self.size))
        for title in ManageSchemesModel.columns {
            let c = NSTableColumn(identifier: .init(title == "Scheme" ? "name" : title.lowercased()))
            c.title = title
            c.width = ManageSchemesModel.columnWidths[title].map { CGFloat($0) } ?? 80
            table.addTableColumn(c)
        }
        table.dataSource = self
        table.delegate = self
        table.rowHeight = ManageSchemesModel.rowHeight
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        // No gaps between columns: the observed widths fill the table.
        table.intercellSpacing = NSSize(width: 0, height: table.intercellSpacing.height)
        table.doubleAction = #selector(editClicked)
        table.target = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        plusButton.target = self
        plusButton.action = #selector(plusClicked)
        plusButton.toolTip = "New Scheme"
        minusButton.target = self
        minusButton.action = #selector(minusClicked)
        minusButton.toolTip = "Delete Scheme"
        editButton.target = self
        editButton.action = #selector(editClicked)
        for b in [plusButton, minusButton] { b.bezelStyle = .smallSquare; b.isBordered = false }
        actionButton.isBordered = false
        actionButton.addItem(withTitle: "")
        actionButton.item(at: 0)?.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "Actions")
        actionButton.menu?.autoenablesItems = false
        actionButton.setAccessibilityIdentifier("manageSchemes.actions")
        for (g, group) in ManageSchemesModel.actionGroups.enumerated() {
            if g > 0 { actionButton.menu?.addItem(.separator()) }
            for a in group {
                let item = NSMenuItem(title: a.rawValue, action: #selector(actionPicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = a.rawValue
                actionButton.menu?.addItem(item)
            }
        }
        filterField.placeholderString = "Filter"
        filterField.controlSize = .small
        filterField.sendsSearchStringImmediately = true
        filterField.target = self
        filterField.action = #selector(filterChanged)
        filterField.delegate = self
        autocreateCheck.state = model.autocreates ? .on : .off
        autocreateCheck.target = self
        autocreateCheck.action = #selector(autocreateToggled)
        autocreateNowButton.target = self
        autocreateNowButton.action = #selector(autocreateNowClicked)
        autocreateNowButton.isEnabled = autocreateCheck.state == .off
        let close = NSButton(title: "Close", target: self, action: #selector(closeSheet))
        close.keyEquivalent = "\r"
        let views: [NSView] = [autocreateCheck, autocreateNowButton, scroll, plusButton, minusButton, actionButton, filterField, editButton, close]
        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            autocreateCheck.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            autocreateCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            autocreateNowButton.centerYAnchor.constraint(equalTo: autocreateCheck.centerYAnchor),
            autocreateNowButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            autocreateNowButton.widthAnchor.constraint(equalToConstant: 182),
            scroll.topAnchor.constraint(equalTo: autocreateNowButton.bottomAnchor, constant: 10),
            // 10-pt margins: the observed columns (748 pt) fill the table.
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            plusButton.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 4),
            plusButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            plusButton.widthAnchor.constraint(equalToConstant: 26),
            minusButton.centerYAnchor.constraint(equalTo: plusButton.centerYAnchor),
            minusButton.leadingAnchor.constraint(equalTo: plusButton.trailingAnchor),
            minusButton.widthAnchor.constraint(equalToConstant: 26),
            actionButton.centerYAnchor.constraint(equalTo: plusButton.centerYAnchor),
            actionButton.leadingAnchor.constraint(equalTo: minusButton.trailingAnchor),
            actionButton.widthAnchor.constraint(equalToConstant: 30),
            filterField.centerYAnchor.constraint(equalTo: plusButton.centerYAnchor),
            filterField.leadingAnchor.constraint(equalTo: actionButton.trailingAnchor, constant: 4),
            filterField.widthAnchor.constraint(equalToConstant: 182),
            close.centerYAnchor.constraint(equalTo: plusButton.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            close.widthAnchor.constraint(equalToConstant: 98),
            close.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            editButton.centerYAnchor.constraint(equalTo: plusButton.centerYAnchor),
            editButton.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -8),
            editButton.widthAnchor.constraint(equalToConstant: 98),
        ])
        // Tab alternates filter ↔ table (P-116).
        filterField.nextKeyView = table
        table.nextKeyView = filterField
        view = root
        updateButtons()
    }

    func reloadTable() {
        if isViewLoaded { table.reloadData() }
        updateButtons()
    }

    func updateButtons() {
        let has = model.selectedScheme != nil
        minusButton.isEnabled = has
        editButton.isEnabled = has
        for item in actionButton.menu?.items ?? [] {
            guard let raw = item.representedObject as? String, let a = ManageSchemesModel.Action(rawValue: raw) else { continue }
            item.isEnabled = model.isEnabled(a)
        }
    }

    // MARK: Actions

    @objc func filterChanged() {
        model.filter = filterField.stringValue
        model.selection = nil
        reloadTable()
    }

    /// Tab in the filter moves to the table (the search field's own Tab
    /// handling would leave it in the field editor).
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(NSResponder.insertTab(_:)) || sel == #selector(NSResponder.insertBacktab(_:)) else { return false }
        view.window?.makeFirstResponder(table)
        return true
    }

    @objc func plusClicked() { onNew?() }

    @objc func minusClicked() {
        guard let s = model.selectedScheme else { return }
        let remove = { [weak self] (ok: Bool) in
            guard ok, let self else { return }
            do { try self.model.removeSelected() } catch { NSSound.beep() }
            self.reloadTable()
        }
        if let confirmRemove { confirmRemove(s, remove); return }
        guard let w = view.window, w.isVisible else { return }
        let alert = NSAlert()
        alert.messageText = "Are you sure you want to delete the scheme \u{201C}\(s.name)\u{201D}?"
        alert.informativeText = "The scheme file is deleted. This cannot be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: w) { remove($0 == .alertFirstButtonReturn) }
    }

    @objc func editClicked() {
        if table.clickedRow >= 0 { model.selection = table.clickedRow }
        guard let s = model.selectedScheme else { return }
        onEdit?(s)
    }

    @objc func actionPicked(_ i: NSMenuItem) {
        guard let raw = i.representedObject as? String, let a = ManageSchemesModel.Action(rawValue: raw) else { return }
        pickAction(a)
    }

    /// An action menu item (`ManageSchemesModel.Action`).
    public func pickAction(_ a: ManageSchemesModel.Action) {
        guard model.isEnabled(a) else { NSSound.beep(); return }
        guard a == .importScheme else {
            do { try model.perform(a) } catch { _ = presentError(error) }
            reloadTable()
            return
        }
        let finish = { [weak self] (url: URL?) in
            guard let self, let url else { return }
            do { try self.model.importScheme(from: url) } catch { _ = self.presentError(error) }
            self.reloadTable()
        }
        if let chooseImport { chooseImport(finish); return }
        guard let w = view.window, w.isVisible else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "xcscheme") ?? .xml]
        panel.prompt = "Import"
        panel.beginSheetModal(for: w) { finish($0 == .OK ? panel.url : nil) }
    }

    @objc func autocreateToggled() {
        try? model.setAutocreates(autocreateCheck.state == .on)
        autocreateNowButton.isEnabled = autocreateCheck.state == .off
        model.reload()
        reloadTable()
    }

    @objc func autocreateNowClicked() {
        model.autocreateNow()
        reloadTable()
    }

    /// The Shared checkbox (by row).
    public func setShared(_ shared: Bool, at index: Int, user: String? = nil) throws {
        try model.setShared(shared, name: schemes[index].name, user: user)
        reloadTable()
    }

    /// The Show checkbox (by row).
    public func setShown(_ shown: Bool, at index: Int) throws {
        try model.setShown(shown, name: schemes[index].name)
        reloadTable()
    }

    @objc private func sharedToggled(_ b: NSButton) {
        do { try setShared(b.state == .on, at: b.tag) } catch { _ = presentError(error) }
    }

    @objc private func shownToggled(_ b: NSButton) {
        do { try setShown(b.state == .on, at: b.tag) } catch { _ = presentError(error) }
    }

    @objc func closeSheet() {
        onClose?()
        if presentingViewController != nil { dismiss(nil) }
    }

    public override func cancelOperation(_ sender: Any?) { closeSheet() }

    // MARK: Table

    public func numberOfRows(in tableView: NSTableView) -> Int { model.rows.count }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        model.selection = table.selectedRow >= 0 ? table.selectedRow : nil
        updateButtons()
    }

    public func tableView(_ tableView: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        let rows = model.rows
        guard rows.indices.contains(row) else { return nil }
        let r = rows[row]
        switch c?.identifier.rawValue {
        case "shared":
            let b = NSButton(checkboxWithTitle: "", target: self, action: #selector(sharedToggled(_:)))
            b.state = r.isShared ? .on : .off
            b.tag = row
            return b
        case "show":
            let b = NSButton(checkboxWithTitle: "", target: self, action: #selector(shownToggled(_:)))
            b.state = r.isShown ? .on : .off
            b.tag = row
            return b
        case "container":
            let p = NSPopUpButton(frame: .zero, pullsDown: false)
            p.addItem(withTitle: ManageSchemesModel.containerTitle(r.container))
            p.item(at: 0)?.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
            p.controlSize = .small
            p.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            p.isBordered = false
            return p
        default:
            // The name, centred in the 24-pt row.
            let cell = NSTableCellView()
            let t = NSTextField(labelWithString: r.name)
            t.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(t)
            cell.textField = t
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                t.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                t.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
    }
}
