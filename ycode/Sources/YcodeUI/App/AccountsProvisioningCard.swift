import AppKit
import YcodeAppleID
import YcodeIDECore
import YcodeProvisioning
import YcodeSigning

/// Settings ▸ Accounts' second card (B7-AUTOPROV, merged with B7-SIGNBUILD's
/// rows): the selected account's teams (Team, Team ID), a status line,
/// Refresh and "Manage Certificates…", then "Download Manual Profiles" and
/// "Import Profiles…" side by side. The Linux IDE draws the same
/// (`AccountsProvisioningSection`). It follows the account list's
/// selection; account work goes through `AccountsProvisioningState`.
/// Manage Certificates and Import Profiles work without an account.
@MainActor
public final class AccountsProvisioningCard: NSView, NSTableViewDataSource {
    public static let height: CGFloat = 226
    public static let tableHeight: CGFloat = 112

    public let state: AccountsProvisioningState
    weak var pane: AccountsSettingsPane?
    public private(set) var table = NSTableView()
    public private(set) var header = NSTextField(labelWithString: AccountsProvisioning.teamsHeader)
    public private(set) var statusLabel = NSTextField(wrappingLabelWithString: "")
    public private(set) var placeholder = NSTextField(labelWithString: AccountsProvisioning.selectAccountText)
    public private(set) var refreshButton = NSButton(title: AccountsProvisioning.refreshTitle, target: nil, action: nil)
    public private(set) var downloadButton = NSButton(title: AccountsProvisioning.downloadProfilesTitle, target: nil, action: nil)
    public private(set) var certificatesButton = NSButton(title: AccountsProvisioning.manageCertificatesTitle, target: nil, action: nil)
    public private(set) var importProfilesButton = NSButton(title: SigningIdentitiesPage.importProfilesTitle, target: nil, action: nil)
    nonisolated(unsafe) var observer: NSObjectProtocol?

    /// The card for `pane`; `state` defaults to the process's.
    public init(pane: AccountsSettingsPane, state: AccountsProvisioningState = .shared) {
        self.state = state
        self.pane = pane
        super.init(frame: NSRect(x: 0, y: 0, width: SettingsMetrics.cardWidth, height: Self.height))
        build()
        state.onChange = { [weak self] in self?.refresh() }
        if let t = pane.table {
            observer = NotificationCenter.default.addObserver(forName: NSTableView.selectionDidChangeNotification, object: t, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.followSelection() }
            }
        }
        followSelection()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func build() {
        translatesAutoresizingMaskIntoConstraints = false
        header.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        for (id, title, width) in [("team", AccountsProvisioning.teamColumn, 300.0), ("id", AccountsProvisioning.teamIDColumn, 150.0)] {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = width
            table.addTableColumn(c)
        }
        table.dataSource = self
        table.style = .plain
        table.usesAlternatingRowBackgroundColors = true
        table.setAccessibilityLabel(AccountsProvisioning.teamsHeader)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.borderType = .bezelBorder
        placeholder.textColor = .secondaryLabelColor
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        statusLabel.maximumNumberOfLines = 2
        for (b, action) in [(refreshButton, #selector(refreshClicked)), (downloadButton, #selector(downloadClicked)),
                            (certificatesButton, #selector(certificatesClicked)), (importProfilesButton, #selector(importProfilesClicked))] {
            b.target = self
            b.action = action
            b.bezelStyle = .push
            b.controlSize = .regular
        }
        let buttons = NSStackView(views: [refreshButton, NSView(), certificatesButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        let profiles = NSStackView(views: [NSView(), downloadButton, importProfilesButton])
        profiles.orientation = .horizontal
        profiles.spacing = 8
        for v in [header, scroll, placeholder, statusLabel, buttons, profiles] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let inset = SettingsMetrics.labelInset
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: SettingsMetrics.cardWidth),
            heightAnchor.constraint(equalToConstant: Self.height),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 10), header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            scroll.heightAnchor.constraint(equalToConstant: Self.tableHeight),
            placeholder.centerXAnchor.constraint(equalTo: scroll.centerXAnchor), placeholder.centerYAnchor.constraint(equalTo: scroll.centerYAnchor, constant: 8),
            statusLabel.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 4),
            statusLabel.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), statusLabel.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            buttons.bottomAnchor.constraint(equalTo: profiles.topAnchor, constant: -8),
            profiles.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            profiles.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            profiles.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    /// The selected row's key becomes the state's.
    /// Follows the list: an API key, or an Apple Account (the rows after
    /// the keys), whose teams this card lists too.
    func followSelection() {
        guard let pane else { return }
        let row = pane.table?.selectedRow ?? -1
        let keys = pane.keyStore.keys()
        let provider = AppleIDAccountProvider(accounts: AppleIDAccountsUI.accounts)
        let apple = provider.accounts()
        if row >= keys.count, row - keys.count < apple.count, let a = provider.store.account(apple[row - keys.count].id) {
            let info = apple[row - keys.count]
            state.select(account: info, teams: AppleIDAccountProvider.teams(of: a)) {
                provider.service(for: info, environment: ProcessInfo.processInfo.environment)
            }
        } else {
            state.select(row >= 0 && row < keys.count ? keys[row] : nil)
        }
        refresh()
    }

    func refresh() {
        table.reloadData()
        let hasKey = state.hasAccount
        placeholder.stringValue = hasKey ? AccountsProvisioning.noTeamsText : AccountsProvisioning.selectAccountText
        placeholder.isHidden = hasKey && !state.teams.isEmpty
        statusLabel.stringValue = state.status ?? ""
        statusLabel.textColor = state.statusIsError ? .systemRed : .secondaryLabelColor
        for b in [refreshButton, downloadButton] { b.isEnabled = hasKey && !state.isWorking }
        for b in [certificatesButton, importProfilesButton] { b.isEnabled = !state.isWorking }
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { state.teams.count }

    public func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        let t = state.teams[row]
        return tableColumn?.identifier.rawValue == "id" ? t.id : t.menuTitle
    }

    @objc public func refreshClicked() { Task { await state.refreshTeams() } }
    @objc public func downloadClicked() { Task { await state.downloadManualProfiles() } }

    /// Manage Certificates…: the signing certificates sheet
    /// (`SigningCertificatesSheetController`), with the account's create kinds on +.
    @objc public func certificatesClicked() { pane?.manageCertificates(account: state) }

    /// Import Profiles…: installs chosen profiles; the result goes to the status line.
    @objc public func importProfilesClicked() { pane?.importProfiles(account: state) }
}
