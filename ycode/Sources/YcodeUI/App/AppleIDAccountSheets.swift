import AppKit
import YcodeAppleID
import YcodeIDECore

// Settings ▸ Accounts, Apple Accounts (B7-APPLEID, specs/ide/apple-account.md):
// + first shows a chooser (Apple Account or App Store Connect API Key);
// Apple Account leads to the sign-in sheet (Apple Account, password, then
// the verification code); a signed-in account is listed after the API
// keys, and a card under the list shows the selected account (its name,
// where its token is kept). Its teams are in the teams card under it
// (`AccountsProvisioningCard`, B7-ACCOUNTS), one list for both account kinds.
// The Accounts pane itself belongs to B7-SIGNBUILD; it calls in here
// through one-line hooks (`AppleIDAccountsUI`).

/// The hooks the Accounts pane calls.
@MainActor
public enum AppleIDAccountsUI {
    /// The accounts the pane lists; tests set a scratch one.
    public nonisolated(unsafe) static var accounts: AppleIDAccounts = .user()
    /// The chooser and sign-in sheet in use (tests read it).
    public private(set) static var sheet: AppleIDSheetController?
    /// Set while the chooser hands over to the API key sheet.
    static var showKeySheetNext = false

    /// At launch: Apple Accounts become provisioning accounts (`ProvisioningAccounts`).
    public static func registerProvisioning() { AppleIDAccounts.registerProvisioning(accounts) }

    /// Lists Apple Accounts after the API keys (`AccountsPage.extraRows`).
    public static func install() {
        AccountsPage.extraRows = { accounts.accounts().map { AccountsPage.Row(title: AppleIDSignInPage.rowTitle, detail: $0.appleID) } }
    }

    /// + : shows the chooser as a sheet on `window`. Returns false when the
    /// pane should show its API key sheet itself (after the chooser picked it).
    @discardableResult
    public static func offerKinds(for pane: AccountsSettingsPane, in window: NSWindow) -> Bool {
        if showKeySheetNext {
            showKeySheetNext = false
            return false
        }
        let c = AppleIDSheetController(model: AppleIDSignInModel(accounts: accounts), pane: pane)
        sheet = c
        window.beginSheet(c.window!) { _ in sheet = nil }
        return true
    }

    /// − on an Apple Account row (rows after the API keys): signs it out.
    public static func remove(row: Int, from pane: AccountsSettingsPane) {
        let list = accounts.accounts()
        guard row >= 0, row < list.count else { return }
        try? accounts.remove(list[row].appleID)
        pane.table?.deselectAll(nil)
        pane.reload()
    }

    /// The details card under the list (the selected account's name and note).
    public static func addDetails(to pane: AccountsSettingsPane) {
        let details = AppleIDDetailsView(pane: pane)
        pane.endCard()
        pane.cardContent(details, inset: 0)
        // The card is hidden while no Apple Account is selected, and the stack
        // leaves hidden views out of its layout: pin it where every card sits.
        pane.cards.last?.leadingAnchor.constraint(equalTo: pane.stack.leadingAnchor, constant: SettingsMetrics.cardInset).isActive = true
        details.update()
    }
}

/// The selected Apple Account: its name and where its token is kept
/// (hidden while no Apple Account is selected). Its teams are listed by
/// the teams card under it (`AccountsProvisioningCard`).
@MainActor
public final class AppleIDDetailsView: NSView {
    weak var pane: AccountsSettingsPane?
    public let title = NSTextField(labelWithString: "")
    public let note = NSTextField(wrappingLabelWithString: "")
    public private(set) var account: AppleIDAccount?
    var heightConstraint: NSLayoutConstraint?
    static let height: CGFloat = 62

    init(pane: AccountsSettingsPane) {
        self.pane = pane
        super.init(frame: NSRect(x: 0, y: 0, width: SettingsMetrics.cardWidth, height: Self.height))
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [title, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let h = heightAnchor.constraint(equalToConstant: Self.height)
        heightConstraint = h
        NSLayoutConstraint.activate([
            h, widthAnchor.constraint(equalToConstant: SettingsMetrics.cardWidth),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SettingsMetrics.labelInset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SettingsMetrics.labelInset),
            note.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        if let table = pane.table {
            NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged), name: NSTableView.selectionDidChangeNotification, object: table)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc func selectionChanged() { update() }

    /// Shows the selected row's account, or hides the card.
    public func update() {
        let keys = AccountsSettingsPane.defaultKeyStoreCount(pane)
        let row = (pane?.table?.selectedRow ?? -1) - keys
        let list = AppleIDAccountsUI.accounts.accounts()
        account = row >= 0 && row < list.count ? list[row] : nil
        var card = superview
        while let c = card, !(c is SettingsCardView) { card = c.superview }
        card?.isHidden = account == nil
        guard let account else { return }
        title.stringValue = account.name.isEmpty ? account.appleID : "\(account.name) (\(account.appleID))"
        note.stringValue = account.expiry <= Date() ? AppleIDSignInPage.expired : AppleIDSignInPage.storedIn(AppleIDAccountsUI.accounts.secrets.name)
    }
}

extension AccountsSettingsPane {
    /// The number of API key rows before the Apple Accounts.
    static func defaultKeyStoreCount(_ pane: AccountsSettingsPane?) -> Int { pane?.keyStore.keys().count ?? 0 }
}

/// The chooser and the sign-in sheet: one panel whose content follows the model's stage.
@MainActor
public final class AppleIDSheetController: NSWindowController, NSTextFieldDelegate {
    public let model: AppleIDSignInModel
    weak var pane: AccountsSettingsPane?
    public private(set) var kindButtons: [NSButton] = []
    public private(set) var appleIDField: NSTextField?
    public private(set) var passwordField: NSSecureTextField?
    public private(set) var codeField: NSTextField?
    public private(set) var serverField: NSTextField?
    public private(set) var acknowledgeBox: NSButton?
    public private(set) var primaryButton: NSButton?
    public private(set) var problemLabel: NSTextField?
    public private(set) var serverWarningLabel: NSTextField?
    var serverWarningRow: NSStackView?
    public private(set) var useRecommendedButton: NSButton?
    public private(set) var shownTexts: [String] = []
    static let width: CGFloat = 480

    public init(model: AppleIDSignInModel, pane: AccountsSettingsPane?) {
        self.model = model
        self.pane = pane
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200), styleMask: [.titled, .docModalWindow], backing: .buffered,
                            defer: true)
        panel.isReleasedWhenClosed = false
        super.init(window: panel)
        model.changed = { [weak self] in self?.render() }
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func label(_ s: String, bold: Bool = false, small: Bool = false, color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = bold ? .boldSystemFont(ofSize: NSFont.systemFontSize) : .systemFont(ofSize: small ? NSFont.smallSystemFontSize : NSFont.systemFontSize)
        l.textColor = color
        l.preferredMaxLayoutWidth = Self.width - 40
        shownTexts.append(s)
        return l
    }

    func button(_ title: String, _ action: Selector, primary: Bool = false) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .push
        if primary { b.keyEquivalent = "\r" }
        if title == AppleIDSignInPage.cancelTitle { b.keyEquivalent = "\u{1b}" }
        return b
    }

    /// Rebuilds the panel's content for the model's stage.
    public func render() {
        guard let panel = window else { return }
        shownTexts = []
        kindButtons = []
        appleIDField = nil
        serverField = nil
        serverWarningLabel = nil
        serverWarningRow = nil
        useRecommendedButton = nil
        acknowledgeBox = nil
        passwordField = nil
        codeField = nil
        var views: [NSView] = []
        var buttons: [NSButton] = []
        switch model.stage {
        case .chooseKind:
            views.append(label(AppleIDSignInPage.chooserTitle, bold: true))
            for (kind, title, detail) in [(AppleIDSignInModel.Kind.appleAccount, AppleIDSignInPage.appleAccountKind, AppleIDSignInPage.appleAccountKindDetail),
                                          (.apiKey, AppleIDSignInPage.apiKeyKind, AppleIDSignInPage.apiKeyKindDetail)] {
                let b = NSButton(radioButtonWithTitle: title, target: self, action: #selector(kindChosen(_:)))
                b.tag = kind == .appleAccount ? 0 : 1
                b.state = model.kind == kind ? .on : .off
                kindButtons.append(b)
                shownTexts.append(title)
                let d = label(detail, small: true, color: .secondaryLabelColor)
                let s = NSStackView(views: [b, d])
                s.orientation = .vertical
                s.alignment = .leading
                s.spacing = 2
                s.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
                d.translatesAutoresizingMaskIntoConstraints = false
                views.append(s)
            }
            buttons = [button(AppleIDSignInPage.cancelTitle, #selector(cancel)), button(AppleIDSignInPage.continueTitle, #selector(continueKind), primary: true)]
        case .credentials:
            views.append(label(AppleIDSignInPage.signInTitle, bold: true))
            let id = NSTextField(string: model.appleID)
            id.placeholderString = AppleIDSignInPage.appleIDPlaceholder
            id.delegate = self
            let pw = NSSecureTextField(string: "")
            pw.placeholderString = AppleIDSignInPage.passwordPlaceholder
            pw.delegate = self
            for f in [id, pw] { f.widthAnchor.constraint(equalToConstant: 300).isActive = true }
            let grid = NSGridView(views: [[label(AppleIDSignInPage.appleIDLabel), id], [label(AppleIDSignInPage.passwordLabel), pw]])
            grid.column(at: 0).xPlacement = .trailing
            grid.rowAlignment = .firstBaseline
            views.append(grid)
            appleIDField = id
            passwordField = pw
            views.append(label(AppleIDSignInPage.passwordNote, small: true, color: .secondaryLabelColor))
            views.append(label(AppleIDSignInPage.riskNote, small: true, color: .secondaryLabelColor))
            if model.showsServer {
                views.append(label(AppleIDSignInPage.serverHeading, bold: true))
                views.append(label(AppleIDSignInPage.serverDisclosure, small: true))
                let server = NSTextField(string: model.serverAddress)
                server.placeholderString = AppleIDSignInPage.serverPlaceholder
                server.delegate = self
                server.widthAnchor.constraint(equalToConstant: 300).isActive = true
                let serverGrid = NSGridView(views: [[label(AppleIDSignInPage.serverLabel), server]])
                serverGrid.column(at: 0).xPlacement = .trailing
                serverGrid.rowAlignment = .firstBaseline
                views.append(serverGrid)
                // B7-F15: a known Android-based server: a warning, never a block. Made for every
                // credentials page and shown while the typed server is on the list.
                let w = label(AppleIDSignInPage.serverWarning, small: true)
                w.preferredMaxLayoutWidth = Self.width - 62
                let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil) ?? NSImage())
                icon.contentTintColor = .systemYellow
                let warningRow = NSStackView(views: [icon, w])
                warningRow.alignment = .top
                warningRow.spacing = 4
                warningRow.isHidden = model.serverWarning == nil
                if warningRow.isHidden { shownTexts.removeAll { $0 == AppleIDSignInPage.serverWarning } }
                serverWarningLabel = w
                serverWarningRow = warningRow
                views.append(warningRow)
                // A checkbox with a wrapping label beside it (a checkbox title does not wrap).
                let ack = NSButton(checkboxWithTitle: "", target: self, action: #selector(acknowledgeChanged(_:)))
                ack.state = model.serverAcknowledged ? .on : .off
                ack.setAccessibilityLabel(AppleIDSignInPage.serverAcknowledgement)
                let ackText = label(AppleIDSignInPage.serverAcknowledgement, small: true)
                ackText.preferredMaxLayoutWidth = Self.width - 70
                let ackRow = NSStackView(views: [ack, ackText])
                ackRow.alignment = .top
                ackRow.spacing = 4
                views.append(ackRow)
                serverField = server
                acknowledgeBox = ack
            }
            if let reason = model.unavailableReason {
                views.append(label(reason, small: true))
                let alt = NSButton(title: AppleIDSignInPage.useKeyInstead, target: self, action: #selector(useKeyInstead))
                alt.bezelStyle = .push
                views.append(alt)
            }
            let sign = button(AppleIDSignInPage.signInButton, #selector(signIn), primary: true)
            sign.isEnabled = model.unavailableReason == nil
            buttons = [button(AppleIDSignInPage.cancelTitle, #selector(cancel)), sign]
        case .code(let delivery):
            views.append(label(AppleIDSignInPage.codeTitle, bold: true))
            views.append(label(AppleIDSignInPage.codePrompt(delivery)))
            let f = NSTextField(string: model.code)
            f.placeholderString = AppleIDSignInPage.codePlaceholder
            f.alignment = .center
            f.font = .monospacedDigitSystemFont(ofSize: 20, weight: .regular)
            f.widthAnchor.constraint(equalToConstant: 160).isActive = true
            f.delegate = self
            codeField = f
            views.append(f)
            if delivery != .textMessage {
                let t = NSButton(title: AppleIDSignInPage.sendText, target: self, action: #selector(sendText))
                t.isBordered = false
                t.contentTintColor = .linkColor
                shownTexts.append(AppleIDSignInPage.sendText)
                views.append(t)
            }
            buttons = [button(AppleIDSignInPage.cancelTitle, #selector(cancel)), button(AppleIDSignInPage.verifyTitle, #selector(verify), primary: true)]
        case .working(let text):
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            let row = NSStackView(views: [spinner, label(text)])
            views.append(row)
            buttons = [button(AppleIDSignInPage.cancelTitle, #selector(cancel))]
        case .finished:
            pane?.reload()
            close(.OK)
            return
        }
        let problem = label(model.problem ?? "", small: true, color: .systemRed)
        problem.isHidden = model.problem == nil
        problemLabel = problem
        views.append(problem)
        // B7-F15: after a failure that points to the anisette server, one click fills the field.
        if model.suggestsRecommendedServer {
            let use = NSButton(title: AppleIDSignInPage.useRecommendedServer, target: self, action: #selector(useRecommendedServer))
            use.isBordered = false
            use.contentTintColor = .linkColor
            use.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            shownTexts.append(AppleIDSignInPage.useRecommendedServer)
            useRecommendedButton = use
            views.append(use)
        }
        primaryButton = buttons.last
        let bar = NSStackView(views: buttons)
        bar.spacing = 12
        let barRow = NSStackView(views: [NSView(), bar])
        barRow.distribution = .fill
        let stack = NSStackView(views: views + [barRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        barRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        stack.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        panel.contentView = stack
        stack.layoutSubtreeIfNeeded()
        panel.setContentSize(NSSize(width: Self.width, height: stack.fittingSize.height))
        if let f = codeField ?? appleIDField { panel.initialFirstResponder = f }
    }

    func readFields() {
        if let appleIDField { model.appleID = appleIDField.stringValue }
        if let passwordField { model.password = passwordField.stringValue }
        if let codeField { model.code = codeField.stringValue }
        if let serverField { model.serverAddress = serverField.stringValue }
        // Editing the address clears the acknowledgement (spec §4): the box follows the model.
        if let acknowledgeBox { acknowledgeBox.state = model.serverAcknowledged ? .on : .off }
    }

    @objc func acknowledgeChanged(_ sender: NSButton) { model.serverAcknowledged = sender.state == .on }

    public func controlTextDidChange(_ obj: Notification) {
        readFields()
        // The warning follows the typed server without rebuilding the fields (the caret stays).
        if let row = serverWarningRow, row.isHidden != (model.serverWarning == nil), let panel = window, let stack = panel.contentView {
            row.isHidden = model.serverWarning == nil
            stack.layoutSubtreeIfNeeded()
            panel.setContentSize(NSSize(width: Self.width, height: stack.fittingSize.height))
        }
    }

    @objc func kindChosen(_ sender: NSButton) {
        model.kind = sender.tag == 0 ? .appleAccount : .apiKey
        for b in kindButtons { b.state = b === sender ? .on : .off }
    }

    @objc public func continueKind() {
        if !model.chooseKind() { useKeyInstead() }
    }

    @objc public func useKeyInstead() {
        close(.cancel)
        guard let pane else { return }
        AppleIDAccountsUI.showKeySheetNext = true
        DispatchQueue.main.async { pane.addClicked() }
    }

    @objc public func signIn() {
        readFields()
        passwordField?.stringValue = ""
        Task { await model.signIn() }
    }

    @objc public func verify() {
        readFields()
        Task { await model.submitCode() }
    }

    @objc func sendText() { Task { await model.sendTextMessage() } }

    @objc public func useRecommendedServer() { model.useRecommendedServer() }

    @objc public func cancel() {
        model.cancel()
        close(.cancel)
    }

    func close(_ code: NSApplication.ModalResponse) {
        guard let w = window else { return }
        if let parent = w.sheetParent { parent.endSheet(w, returnCode: code) } else { w.orderOut(nil) }
    }
}
