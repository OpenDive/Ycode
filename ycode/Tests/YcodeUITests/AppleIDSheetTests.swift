import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeAppleID
import YcodeCodeSigner
@testable import YcodeIDECore
import YcodeProvisioning
@testable import YcodeUI
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A network that refuses everything: nothing here signs in.
struct AppleIDTestNoNetwork: AppleIDTransport, AppleIDWebSocketFactory {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw AppleIDNetworkError.badResponse }
    func open(_ url: URL) async throws -> any AppleIDWebSocket { throw AppleIDNetworkError.webSocketUnavailable }
}

/// Settings ▸ Accounts with Apple Accounts on the macOS IDE (B7-APPLEID,
/// specs/ide/apple-account.md): the account-kind chooser, the sign-in and
/// code steps, the account row after the keys, its teams card and −.
/// Offscreen: no window reaches a display. With `YCODE_APPLEID_SHOTS` set to
/// a folder it also writes `mac-<appearance>-appleid-{chooser,signin,signin-filled,code,teams}.png`.
@MainActor
@Suite(.serialized) struct AppleIDSheetTests {
    nonisolated static let outDir = ProcessInfo.processInfo.environment["YCODE_APPLEID_SHOTS"]

    static func scratch() throws -> (dir: URL, keys: AppStoreConnectKeyFileStore, accounts: AppleIDAccounts) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-appleid-ui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir, AppStoreConnectKeyFileStore(url: dir.appendingPathComponent("keys.json")),
                AppleIDAccounts(directory: dir.appendingPathComponent("AppleAccounts"), secrets: MemorySecretStore(), transport: AppleIDTestNoNetwork()))
    }

    static func addAccount(_ accounts: AppleIDAccounts) throws {
        _ = try accounts.add(AppleIDCredentials(appleID: "dana@example.com", adsid: "000000-00-test", token: "TEST", expiry: Date().addingTimeInterval(86_400)),
                             name: "Dana Example",
                             teams: [DeveloperTeam(id: "ABCDE12345", name: "Example Company", memberships: ["Apple Developer Program"]),
                                     DeveloperTeam(id: "FGHIJ67890", name: "Dana Example (Personal Team)")])
    }

    @Test func sheetStages() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let (dir, _, accounts) = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = AppleIDSheetController(model: AppleIDSignInModel(accounts: accounts), pane: nil)
        #expect(c.shownTexts.contains(AppleIDSignInPage.chooserTitle) && c.kindButtons.map(\.title) == [AppleIDSignInPage.appleAccountKind, AppleIDSignInPage.apiKeyKind])
        #expect(c.kindButtons.first?.state == .on && c.primaryButton?.title == AppleIDSignInPage.continueTitle)
        c.continueKind()
        #expect(c.model.stage == .credentials && c.shownTexts.contains(AppleIDSignInPage.signInTitle))
        #expect(c.appleIDField != nil && c.passwordField != nil && c.shownTexts.contains(AppleIDSignInPage.passwordNote))
        // The anisette server (the macOS-based one filled in, B7-F15; nothing sent until ticked) with
        // its third-party disclosure and acknowledgement.
        #expect(c.serverField?.stringValue == AnisetteServers.defaultAddress && c.acknowledgeBox?.state == .off && c.primaryButton?.isEnabled == true)
        #expect(c.shownTexts.contains(AppleIDSignInPage.serverDisclosure) && c.shownTexts.contains(AppleIDSignInPage.serverAcknowledgement))
        c.serverField?.stringValue = "https://anisette.example.org"
        c.passwordField?.stringValue = "not a real password"
        c.appleIDField?.stringValue = "dana@example.com"
        c.readFields()
        #expect(c.model.credentialsProblem?.contains("third party") == true)
        c.acknowledgeBox?.performClick(nil)
        #expect(c.model.serverAcknowledged && c.model.canSignIn)
        // Editing the address unticks the box (spec §4).
        c.serverField?.stringValue = "https://anisette.example.net"
        c.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: c.serverField))
        #expect(!c.model.serverAcknowledged && c.acknowledgeBox?.state == .off && !c.model.canSignIn)
        c.acknowledgeBox?.performClick(nil)
        #expect(c.model.serverAcknowledged && c.model.canSignIn)
        c.model.stage = .code(.trustedDevice)
        c.render()
        #expect(c.codeField != nil && c.shownTexts.contains(AppleIDSignInPage.codeTitle) && c.shownTexts.contains(AppleIDSignInPage.sendText))
        c.model.stage = .code(.textMessage)
        c.render()
        #expect(!c.shownTexts.contains(AppleIDSignInPage.sendText))
        c.model.problem = GrandSlamError.incorrectCode.description
        c.render()
        #expect(c.problemLabel?.isHidden == false && c.problemLabel?.stringValue == "The verification code is incorrect.")
        c.model.password = "typed"
        c.cancel()
        #expect(c.model.stage == .chooseKind && c.model.password.isEmpty && c.model.problem == nil)
    }

    /// B7-F15: the sheet is as tall as its content on every step, with the longest
    /// texts (the -29003 hint, a refused device code): Cancel and the primary button
    /// are inside the panel's content, and the problem is a short message.
    @Test func sheetFitsItsContent() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let (dir, _, accounts) = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = AppleIDSheetController(model: AppleIDSignInModel(accounts: accounts), pane: nil)
        let problem = AppleIDErrorText.message(for: AnisetteError.provisioning(
            "gsa.apple.com answered 401 (-29003: This action could not be completed due to possible environment mismatch.)"))
        #expect(problem.hasSuffix("\n" + AppleIDErrorText.environmentMismatchHint))
        let stages: [AppleIDSignInModel.Stage] = [.chooseKind, .credentials, .code(.trustedDevice), .code(.notSent("Apple answered 403: Could not connect to iCloud")),
                                                  .working(AppleIDSignInPage.verifying)]
        for stage in stages {
            for p in [nil, problem] {
                c.model.stage = stage
                c.model.problem = p
                c.render()
                let content = try #require(c.window?.contentView)
                content.layoutSubtreeIfNeeded()
                let bounds = content.bounds
                let buttons = content.allSubviewsAppleID.compactMap { $0 as? NSButton }.filter { [AppleIDSignInPage.cancelTitle, AppleIDSignInPage.signInButton,
                                                                                         AppleIDSignInPage.continueTitle].contains($0.title) }
                #expect(!buttons.isEmpty, "\(stage)")
                for b in buttons {
                    let f = b.convert(b.bounds, to: content)
                    #expect(bounds.contains(f), "\(stage), problem \(p != nil): \(b.title) at \(f) outside \(bounds)")
                }
                if p != nil, let label = c.problemLabel {
                    #expect(!label.isHidden && bounds.contains(label.convert(label.bounds, to: content)), "\(stage): the problem is shown whole")
                }
            }
        }
        // The raw NSURLError dump never reaches the sheet.
        c.model.stage = .credentials
        c.model.fail(URLError(.cannotFindHost, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "https://ani-example.io/v3/client_info")!]))
        #expect(c.problemLabel?.stringValue == "Can't find the server ani-example.io. Check the address.")
    }

    /// B7-F15 owner decisions on the macOS sheet: the macOS-based server in the field (unticked),
    /// the warning row for a known Android-based server (live while typing), and the one-click
    /// suggestion after a -29003 that fills the field.
    @Test func serverDefaultWarningAndSuggestion() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let (dir, _, accounts) = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = AppleIDSheetController(model: AppleIDSignInModel(accounts: accounts), pane: nil)
        c.model.stage = .credentials
        c.render()
        #expect(c.serverField?.stringValue == "http://127.0.0.1:6971" && c.acknowledgeBox?.state == .off)
        #expect(c.serverWarningLabel?.superview?.isHidden == true && !c.shownTexts.contains(AppleIDSignInPage.serverWarning))

        c.serverField?.stringValue = "https://ani.sidestore.io"
        c.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: c.serverField))
        #expect(c.model.serverWarning == AppleIDSignInPage.serverWarning)
        #expect(c.serverWarningLabel?.superview?.isHidden == false && c.serverWarningLabel?.stringValue == AppleIDSignInPage.serverWarning)
        let content = try #require(c.window?.contentView)
        content.layoutSubtreeIfNeeded()
        if let row = c.serverWarningLabel?.superview {
            #expect(content.bounds.contains(row.convert(row.bounds, to: content)), "the warning is inside the panel")
        }
        c.serverField?.stringValue = "https://anisette.example.com"
        c.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: c.serverField))
        #expect(c.serverWarningLabel?.superview?.isHidden == true)

        c.model.fail(AnisetteError.provisioning("gsa.apple.com answered 401 (-29003: This action could not be completed due to possible environment mismatch.)"))
        let use = try #require(c.useRecommendedButton)
        #expect(use.title == "Use mac-ani.jkcoxson.com")
        #expect(c.problemLabel?.stringValue.hasSuffix(AppleIDSignInPage.recommendedServerSuggestion) == true)
        let after = try #require(c.window?.contentView)
        after.layoutSubtreeIfNeeded()
        #expect(after.bounds.contains(use.convert(use.bounds, to: after)), "the suggestion is inside the panel")
        use.performClick(nil)
        #expect(c.model.serverAddress == AnisetteServers.recommended && !c.model.serverAcknowledged && c.model.problem == nil)
        #expect(c.serverField?.stringValue == AnisetteServers.recommended && c.useRecommendedButton == nil)
    }

    @Test func accountRowsTeamsAndRemove() async throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let td = TestDefaults("appleid-pane")
        defer { td.remove() }
        let (dir, keys, accounts) = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let saved = AppleIDAccountsUI.accounts
        AppleIDAccountsUI.accounts = accounts
        defer { AppleIDAccountsUI.accounts = saved }
        try keys.add(AppStoreConnectAPIKey(keyID: "ABCDE12345", issuerID: "6053b7fe-68a8-4acb-89be-165aa6465141", keyFile: dir.appendingPathComponent("k.p8")))
        try Self.addAccount(accounts)
        let pane = AccountsSettingsPane(prefs: Preferences(defaults: td.defaults), keyStore: keys)
        _ = pane.view
        let table = try #require(pane.table)
        #expect(table.numberOfRows == 2)
        #expect(AccountsPage.rows(from: keys).map(\.title) == ["App Store Connect API Key", AppleIDSignInPage.rowTitle])
        let details = try #require(Self.find(AppleIDDetailsView.self, in: pane.view))
        #expect(details.account == nil)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        details.update()
        #expect(details.account?.appleID == "dana@example.com")
        #expect(details.title.stringValue == "Dana Example (dana@example.com)")
        // One teams list for both account kinds: the teams card lists the Apple Account's teams.
        let state = AccountsProvisioningState(cache: ProvisioningTeamCache(url: dir.appendingPathComponent("teams.json")),
                                              profilesDirectory: dir.appendingPathComponent("Profiles"),
                                              store: YcodeIdentityStore(directory: dir.appendingPathComponent("ids"), keyProvider: .memory()),
                                              environment: [:])
        let card = AccountsProvisioningCard(pane: pane, state: state)
        #expect(state.account?.id == "dana@example.com" && state.key == nil && card.table.numberOfRows == 2)
        #expect(card.tableView(card.table, objectValueFor: card.table.tableColumns[1], row: 1) as? String == "FGHIJ67890")
        #expect(card.tableView(card.table, objectValueFor: card.table.tableColumns[0], row: 1) as? String == "Dana Example (Personal Team)")
        #expect(card.refreshButton.isEnabled && card.downloadButton.isEnabled && card.certificatesButton.isEnabled)
        let sheet = SigningCertificatesSheetController(library: StoreIdentityLibrary(store: state.store), account: state)
        #expect(sheet.addChoices.map(\.title) == ["Import from File…", "Apple Development", "Apple Distribution"])
        // A test process never reaches Apple: the account's service is not made, and the status says so.
        await sheet.create(.development)
        #expect(state.statusIsError && state.status?.contains("sign in to the account again") == true, "\(state.status ?? "")")
        // − on the Apple Account signs it out; the key stays.
        pane.removeClicked()
        #expect(accounts.accounts().isEmpty && keys.keys().count == 1 && table.numberOfRows == 1)
        #expect(accounts.credentials("dana@example.com") == nil)
    }

    static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let v = view as? T { return v }
        for s in view.subviews { if let v = find(type, in: s) { return v } }
        return nil
    }

    @Test(.enabled(if: outDir != nil)) func shots() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        _ = NSApplication.shared
        let out = URL(fileURLWithPath: try #require(Self.outDir))
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let td = TestDefaults("appleid-shots")
        defer { td.remove() }
        let (dir, keys, accounts) = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let savedAccounts = AppleIDAccountsUI.accounts, savedKeys = AccountsSettingsPane.defaultKeyStore
        AppleIDAccountsUI.accounts = accounts
        AccountsSettingsPane.defaultKeyStore = keys
        defer {
            AppleIDAccountsUI.accounts = savedAccounts
            AccountsSettingsPane.defaultKeyStore = savedKeys
        }
        for appearance in ["light", "dark"] {
            let look = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
            let c = AppleIDSheetController(model: AppleIDSignInModel(accounts: accounts), pane: nil)
            c.window?.appearance = look
            try Self.shot(try #require(c.window?.contentView), "mac-\(appearance)-appleid-chooser", to: out)
            c.continueKind()
            try Self.shot(try #require(c.window?.contentView), "mac-\(appearance)-appleid-signin", to: out)
            c.appleIDField?.stringValue = "dana@example.com"
            c.serverField?.stringValue = "https://anisette.example.org"
            c.acknowledgeBox?.state = .on
            try Self.shot(try #require(c.window?.contentView), "mac-\(appearance)-appleid-signin-filled", to: out)
            c.model.stage = .code(.trustedDevice)
            c.render()
            c.codeField?.stringValue = "123456"
            try Self.shot(try #require(c.window?.contentView), "mac-\(appearance)-appleid-code", to: out)
            c.cancel()

            try Self.addAccount(accounts)
            let settings = SettingsWindowController(prefs: Preferences(defaults: td.defaults), components: [])
            let sw = try #require(settings.window)
            sw.appearance = look
            settings.select(try #require(SettingsWindowController.paneTitles.firstIndex(of: AccountsPage.title)))
            let pane = try #require(settings.pane(AccountsSettingsPane.self))
            pane.table?.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            Self.find(AppleIDDetailsView.self, in: pane.view)?.update()
            try Self.shot(try #require(sw.contentView?.superview), "mac-\(appearance)-appleid-teams", to: out)
            try accounts.remove("dana@example.com")
            sw.close()
        }
    }

    /// A PNG of the view on its window's background (a cached display is
    /// transparent, so Dark text would otherwise sit on nothing).
    static func shot(_ view: NSView, _ name: String, to out: URL) throws {
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        // Resolve the dynamic colour in the view's own appearance first.
        var background = NSColor.windowBackgroundColor.cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance { background = NSColor.windowBackgroundColor.cgColor }
        let fill = NSColor(cgColor: background) ?? .windowBackgroundColor
        let image = NSImage(size: view.bounds.size, flipped: false) { rect in
            fill.setFill()
            rect.fill()
            rep.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)   // draw(in:) would copy
            return true
        }
        let tiff = try #require(image.tiffRepresentation)
        try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent("\(name).png"))
    }
}

extension NSView {
    /// This view and every view under it (B7-F15 sheet test).
    var allSubviewsAppleID: [NSView] { [self] + subviews.flatMap(\.allSubviewsAppleID) }
}
