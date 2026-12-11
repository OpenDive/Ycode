import AppKit
import UniformTypeIdentifiers
import YcodeIDECore
import YcodeProvisioning

// B7-SIGNBUILD: the Manage Certificates sheet and Import Profiles… of
// Settings ▸ Accounts (signing.md §10.4). Both buttons sit in the teams
// card (`AccountsProvisioningCard`). The data and texts are
// `SigningIdentitiesPage` / `SigningIdentitiesSheet` (YcodeIDECore), shared
// with the Linux IDE.

extension AccountsSettingsPane {
    /// Opens the sheet on the Settings window (never in tests: no window is
    /// shown). `account`: the selected account, whose create kinds + offers.
    public func manageCertificates(account: AccountsProvisioningState = .shared) {
        guard let w = view.window, w.isVisible else { return }
        let c = SigningCertificatesSheetController(library: SigningIdentitiesSheet.platformLibrary(), account: account)
        SigningCertificatesSheetController.current = c
        let sheet = NSWindow(contentViewController: c)
        sheet.styleMask = [.titled]
        w.beginSheet(sheet) { _ in SigningCertificatesSheetController.current = nil }
    }

    /// Chooses profiles and installs them where the resolver finds them;
    /// the result goes to the teams card's status line.
    public func importProfiles(account: AccountsProvisioningState = .shared) {
        guard let w = view.window, w.isVisible else { return }
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = ["mobileprovision", "provisionprofile"].compactMap { UTType(filenameExtension: $0) }
        p.beginSheetModal(for: w) { r in
            guard r == .OK else { return }
            let result = ProfileImporter.importProfiles(p.urls)
            account.report(ProfileImporter.summary(result), isError: result.installed.isEmpty)
        }
    }
}

/// The Manage Certificates sheet: a table of signing identities (Name,
/// Team, Expires, Location), + (a menu: Import from File…, and with an
/// account that has a team, Apple Development and Apple Distribution) and
/// − under it with the account's status, the storage note, and Done.
@MainActor
public final class SigningCertificatesSheetController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    /// The sheet on screen, if any.
    static var current: SigningCertificatesSheetController?

    public private(set) var model: SigningIdentitiesSheet
    public private(set) var table: NSTableView?
    public private(set) var emptyLabel: NSTextField?
    public private(set) var removeButton: NSButton?
    public private(set) var noteLabel: NSTextField?
    public private(set) var statusLabel: NSTextField?
    /// The account + creates certificates through (nil: import only).
    public let account: AccountsProvisioningState?

    public static let size = NSSize(width: 600, height: 340)
    public static let columnWidths: [CGFloat] = [226, 96, 100, 72]

    public init(library: any SigningIdentityLibrary, account: AccountsProvisioningState? = nil) {
        self.account = account
        model = SigningIdentitiesSheet(library: SigningIdentitiesSheet.library(library, account: account?.store))
        super.init(nibName: nil, bundle: nil)
        title = SigningIdentitiesPage.sheetTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: Self.size))
        let heading = NSTextField(labelWithString: SigningIdentitiesPage.sheetTitle)
        heading.font = .boldSystemFont(ofSize: 13)
        let table = NSTableView()
        for (i, name) in SigningIdentitiesPage.columns.enumerated() {
            let col = NSTableColumn(identifier: .init(name))
            col.title = name
            col.width = Self.columnWidths[i]
            table.addTableColumn(col)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.style = .inset
        table.setAccessibilityLabel(SigningIdentitiesPage.sheetTitle)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let empty = NSTextField(labelWithString: SigningIdentitiesPage.emptyText)
        empty.textColor = .secondaryLabelColor
        func barButton(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
            let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: self, action: action)
            b.isBordered = false
            b.toolTip = label
            return b
        }
        let add = barButton("plus", SigningIdentitiesPage.addLabel, #selector(addClicked))
        let remove = barButton("minus", SigningIdentitiesPage.removeLabel, #selector(removeClicked))
        let status = NSTextField(labelWithString: "")
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.lineBreakMode = .byTruncatingTail
        let note = NSTextField(wrappingLabelWithString: model.library.storageNote)
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        let done = NSButton(title: SigningIdentitiesPage.doneTitle, target: self, action: #selector(doneClicked))
        done.keyEquivalent = "\r"
        for v in [heading, scroll, empty, add, remove, status, note, done] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            heading.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scroll.heightAnchor.constraint(equalToConstant: 190),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor), empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            add.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 4), add.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            add.widthAnchor.constraint(equalToConstant: 20), add.heightAnchor.constraint(equalToConstant: 20),
            remove.leadingAnchor.constraint(equalTo: add.trailingAnchor, constant: 4), remove.centerYAnchor.constraint(equalTo: add.centerYAnchor),
            remove.widthAnchor.constraint(equalToConstant: 20), remove.heightAnchor.constraint(equalToConstant: 20),
            status.leadingAnchor.constraint(equalTo: remove.trailingAnchor, constant: 10), status.centerYAnchor.constraint(equalTo: add.centerYAnchor),
            status.trailingAnchor.constraint(lessThanOrEqualTo: scroll.trailingAnchor),
            note.topAnchor.constraint(equalTo: add.bottomAnchor, constant: 8),
            note.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), note.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            done.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            done.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
        ])
        self.table = table
        emptyLabel = empty
        removeButton = remove
        noteLabel = note
        statusLabel = status
        view = root
        refresh()
    }

    func refresh() {
        table?.reloadData()
        emptyLabel?.isHidden = !model.rows.isEmpty
        if let s = model.selected, let i = model.rows.firstIndex(where: { $0.hash == s }) {
            table?.selectRowIndexes([i], byExtendingSelection: false)
        }
        removeButton?.isEnabled = model.canRemove
        statusLabel?.stringValue = account?.status ?? ""
        statusLabel?.textColor = account?.statusIsError == true ? .systemRed : .secondaryLabelColor
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { model.rows.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let r = model.rows[row]
        let text: String = switch tableColumn?.identifier.rawValue {
        case "Team": r.team
        case "Expires": r.expires
        case "Location": r.location
        default: r.name
        }
        let f = NSTextField(labelWithString: text)
        f.lineBreakMode = .byTruncatingMiddle
        if r.expired && tableColumn?.identifier.rawValue == "Expires" { f.textColor = .systemRed }
        return f
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard let t = table else { return }
        model.selected = t.selectedRow >= 0 && t.selectedRow < model.rows.count ? model.rows[t.selectedRow].hash : nil
        removeButton?.isEnabled = model.canRemove
    }

    // MARK: Import

    /// What + offers now.
    public var addChoices: [(title: String, choice: SigningIdentitiesPage.AddChoice)] { SigningIdentitiesPage.addChoices(account: account) }

    /// + : the menu of `addChoices` under the button.
    @objc public func addClicked(_ sender: NSButton) {
        guard let w = view.window, w.isVisible else { return }
        let menu = NSMenu()
        for (i, c) in addChoices.enumerated() {
            if i == 1 { menu.addItem(.separator()) }
            let item = NSMenuItem(title: c.title, action: #selector(addChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    @objc func addChosen(_ item: NSMenuItem) {
        let choices = addChoices
        guard item.tag >= 0, item.tag < choices.count else { return }
        perform(choices[item.tag].choice)
    }

    /// Runs one of + 's choices: the file chooser, or a certificate through the account.
    public func perform(_ choice: SigningIdentitiesPage.AddChoice) {
        switch choice {
        case .importFile: importFromFile()
        case .create(let kind): Task { await create(kind) }
        }
    }

    /// + ▸ Apple Development / Apple Distribution: the account creates the
    /// certificate (its key goes into Ycode's identity store); the list shows it.
    public func create(_ kind: ProvisioningCertificateKind) async {
        guard let account else { return }
        await account.createCertificate(kind)
        model.reload()
        refresh()
    }

    /// Import from File…: choose a `.p12`, then ask its password.
    public func importFromFile() {
        guard let w = view.window, w.isVisible else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = ["p12", "pfx"].compactMap { UTType(filenameExtension: $0) }
        p.beginSheetModal(for: w) { [weak self] r in
            guard r == .OK, let url = p.url, let self else { return }
            self.model.choose(url)
            self.askPassword()
        }
    }

    /// The password prompt: a secure field; the text is handed to the
    /// import and cleared, never kept on the controller.
    public func makePasswordAlert() -> (NSAlert, NSSecureTextField) {
        let a = NSAlert()
        a.messageText = SigningIdentitiesPage.passwordPrompt(file: model.pendingFile?.lastPathComponent ?? "")
        a.informativeText = model.problem.map { $0 + "\n\n" } ?? ""
        a.informativeText += SigningIdentitiesPage.passwordNote
        a.addButton(withTitle: SigningIdentitiesPage.importButton)
        a.addButton(withTitle: SigningIdentitiesPage.cancelButton)
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        field.placeholderString = SigningIdentitiesPage.passwordLabel.replacingOccurrences(of: ":", with: "")
        a.accessoryView = field
        a.window.initialFirstResponder = field
        return (a, field)
    }

    func askPassword() {
        guard let w = view.window, w.isVisible else { return }
        let (a, field) = makePasswordAlert()
        a.beginSheetModal(for: w) { [weak self] response in
            guard let self else { return }
            let typed = field.stringValue
            field.stringValue = ""
            guard response == .alertFirstButtonReturn else { self.model.cancelImport(); return }
            if !self.submit(password: typed) { self.askPassword() }
        }
    }

    /// Imports the chosen file with `password`; false keeps the prompt (with the reason).
    @discardableResult public func submit(password: String) -> Bool {
        model.password = password
        let ok = model.importPending()
        refresh()
        return ok
    }

    /// Chooses a file without a panel (tests and the automation).
    public func choose(_ file: URL) { model.choose(file) }

    @objc public func removeClicked() {
        model.removeSelected()
        refresh()
    }

    @objc func doneClicked() {
        guard let w = view.window else { return }
        w.sheetParent?.endSheet(w)
    }
}
