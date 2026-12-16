import AppKit
import Foundation
import Testing
import YcodeCodeSigner
import YcodeProject
@testable import YcodeIDECore
import YcodeProvisioning
@testable import YcodeUI

/// B7-AUTOPROV on the macOS IDE, offscreen: Settings ▸ Accounts' teams card
/// (Refresh, Download Manual Profiles, Manage Certificates) against
/// `FakeAppStoreConnect`, and the Signing tab's Team pop-up with the
/// accounts' teams. With `YCODE_AUTOPROV_SHOTS` set to a folder it writes
/// `mac-<appearance>-accounts-teams.png` and `mac-<appearance>-manage-certificates.png`
/// (drawn with `cacheDisplay`; no window is put on screen).
@MainActor
@Suite(.serialized) struct B7AutoprovUITests {
    nonisolated static let outDir = ProcessInfo.processInfo.environment["YCODE_AUTOPROV_SHOTS"]

    static func setUp(_ name: String) throws -> (dir: URL, store: AppStoreConnectKeyFileStore, fake: FakeAppStoreConnect, state: AccountsProvisioningState) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let keyFile = dir.appendingPathComponent("AuthKey_ABC123DEFG.p8")
        try "-----BEGIN PRIVATE KEY-----\nMIGT\n-----END PRIVATE KEY-----\n".write(to: keyFile, atomically: true, encoding: .utf8)
        let store = AppStoreConnectKeyFileStore(url: dir.appendingPathComponent("keys.json"))
        try store.add(AppStoreConnectAPIKey(keyID: "ABC123DEFG", issuerID: "6053b7fe-68a8-4acb-89be-165aa6465141", keyFile: keyFile))
        let fake = FakeAppStoreConnect()
        fake.devices = [FakeAppStoreConnect.deviceResource(id: "D1", name: "Test iPhone", udid: "00008140-000A1B2C3D4E5F60", platform: "IOS")]
        let service = AppStoreConnectProvisioning(keyID: "ABC123DEFG", transport: fake, token: { "test-token" })
        let state = AccountsProvisioningState(cache: ProvisioningTeamCache(url: dir.appendingPathComponent("teams.json")),
                                              profilesDirectory: dir.appendingPathComponent("Profiles"),
                                              store: YcodeIdentityStore(directory: dir.appendingPathComponent("ids"), keyProvider: .memory()),
                                              environment: [:], makeService: { _ in service })
        return (dir, store, fake, state)
    }

    /// The team's first profile, made through the fake (so `teams()` finds the team's name).
    static func prime(_ fake: FakeAppStoreConnect, _ dir: URL) async throws {
        let service = AppStoreConnectProvisioning(keyID: "ABC123DEFG", transport: fake, token: { "test-token" })
        _ = try await AutomaticProvisioner(service: service,
                                           keyring: YcodeIdentityStore(directory: dir.appendingPathComponent("seed"), keyProvider: .memory()),
                                           profilesDirectory: dir.appendingPathComponent("seed-profiles"))
            .provision(AutomaticProvisioningRequest(team: "ABCDE12345", bundleIdentifier: "com.example.Seed"))
    }

    static func scrollDocument(in view: NSView) -> NSView? {
        if let s = view as? NSScrollView, let d = s.documentView, !(d is NSTableView) { return d }
        for v in view.subviews { if let d = scrollDocument(in: v) { return d } }
        return nil
    }

    static func card(in view: NSView) -> AccountsProvisioningCard? {
        if let c = view as? AccountsProvisioningCard { return c }
        for v in view.subviews { if let c = card(in: v) { return c } }
        return nil
    }

    static func settle() async {
        for _ in 0..<50 {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @Test func accountsTeamsCard() async throws {
        _ = NSApplication.shared
        let td = TestDefaults("autoprov-card")
        defer { td.remove() }
        let (dir, store, fake, state) = try Self.setUp("autoprov-card")
        defer { try? FileManager.default.removeItem(at: dir) }
        try await Self.prime(fake, dir)
        // Its own card on the state (other suites build panes on `.shared` in parallel).
        let pane = AccountsSettingsPane(prefs: Preferences(defaults: td.defaults), keyStore: store)
        _ = pane.view
        #expect(Self.card(in: pane.view) != nil)
        let card = AccountsProvisioningCard(pane: pane, state: state)
        #expect(card.placeholder.stringValue == AccountsProvisioning.selectAccountText && !card.downloadButton.isEnabled)
        #expect(card.downloadButton.title == "Download Manual Profiles" && card.certificatesButton.title == "Manage Certificates…")
        // Manage Certificates and Import Profiles work without an account.
        #expect(card.certificatesButton.isEnabled && card.importProfilesButton.isEnabled && card.importProfilesButton.title == "Import Profiles…")
        pane.table?.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        card.followSelection()
        #expect(state.key?.keyID == "ABC123DEFG" && card.downloadButton.isEnabled)
        #expect(card.placeholder.stringValue == AccountsProvisioning.noTeamsText && !card.placeholder.isHidden)

        await state.refreshTeams()
        #expect(card.table.numberOfRows == 1 && card.placeholder.isHidden, "\(state.status ?? "")")
        #expect(card.tableView(card.table, objectValueFor: card.table.tableColumns[1], row: 0) as? String == "ABCDE12345")
        await state.downloadManualProfiles()
        #expect(card.statusLabel.stringValue.hasPrefix("Downloaded"), "\(card.statusLabel.stringValue)")
        // Manage Certificates: one sheet; + offers Import from File… and the account's kinds.
        let sheet = SigningCertificatesSheetController(library: StoreIdentityLibrary(store: YcodeIdentityStore(directory: dir.appendingPathComponent("imported"),
                                                                                                                  keyProvider: .memory())),
                                                       account: state)
        _ = sheet.view
        #expect(sheet.addChoices.map(\.title) == ["Import from File…", "Apple Development", "Apple Distribution"])
        #expect(SigningCertificatesSheetController(library: StoreIdentityLibrary(store: state.store)).addChoices.map(\.title) == ["Import from File…"])
        await sheet.create(.development)
        #expect(card.statusLabel.stringValue.hasPrefix("Created"), "\(card.statusLabel.stringValue)")
        #expect(sheet.statusLabel?.stringValue.hasPrefix("Created") == true)
        #expect(sheet.table?.numberOfRows == 1 && sheet.model.rows.first?.name.hasPrefix("Apple Development") == true)
        #expect(fake.recordedCalls.allSatisfy { !$0.path.isEmpty })
        // Nothing reached a live transport (the fake recorded every call).
        #expect(fake.recordedCalls.contains { $0.method == "POST" && $0.path == "certificates" })
    }

    @Test func teamPopUpShowsAccountTeams() throws {
        try TeamMenu.$testTeams.withValue([ProvisioningTeam(id: "ABCDE12345", name: "Example Team", kind: "App Store Connect API Key", accountID: "K")]) {
            let (m, _) = try Self.helloModel()
            #expect(m.teamChoices() == ["None", "Example Team (App Store Connect API Key)"])
        }
    }

    static func helloModel() throws -> (ProjectEditorModel, URL) {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("YcodeProjectTests/Fixtures/Hello.xcodeproj/project.pbxproj")
        let text = try String(contentsOf: fixture, encoding: .utf8)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Hello.xcodeproj")
        return (ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: url), url)
    }

    @Test(.enabled(if: outDir != nil)) func shots() async throws {
        _ = NSApplication.shared
        let out = URL(fileURLWithPath: try #require(Self.outDir))
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let td = TestDefaults("autoprov-shots")
        defer { td.remove() }
        let (dir, store, fake, state) = try Self.setUp("autoprov-shots")
        defer { try? FileManager.default.removeItem(at: dir) }
        try await Self.prime(fake, dir)
        let savedStore = AccountsSettingsPane.defaultKeyStore
        AccountsSettingsPane.defaultKeyStore = store
        let savedState = AccountsProvisioningState.shared
        AccountsProvisioningState.shared = state
        defer {
            AccountsSettingsPane.defaultKeyStore = savedStore
            AccountsProvisioningState.shared = savedState
        }
        for appearance in ["light", "dark"] {
            let look = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
            let settings = SettingsWindowController(prefs: Preferences(defaults: td.defaults), components: [])
            let sw = try #require(settings.window)
            sw.appearance = look
            settings.select(try #require(SettingsWindowController.paneTitles.firstIndex(of: AccountsPage.title)))
            let pane = try #require(settings.pane(AccountsSettingsPane.self))
            pane.table?.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            Self.card(in: pane.view)?.followSelection()
            await state.refreshTeams()
            await state.downloadManualProfiles()
            try AccountsPaneShotTests.write(try #require(sw.contentView?.superview), "mac-\(appearance)-accounts-teams", to: out)
            // The whole pane (it scrolls in the window): the key list and the teams card.
            let doc = Self.scrollDocument(in: pane.view) ?? pane.view
            doc.appearance = look
            try AccountsPaneShotTests.write(doc, "mac-\(appearance)-accounts-pane", to: out)
            if state.identities.isEmpty { await state.createCertificate(.development) }
            let sheet = SigningCertificatesSheetController(library: StoreIdentityLibrary(store: state.store), account: state)
            let sheetWindow = NSWindow(contentViewController: sheet)
            sheetWindow.styleMask = [.titled]
            sheetWindow.appearance = look
            sheet.refresh()
            try AccountsPaneShotTests.write(try #require(sheetWindow.contentView?.superview), "mac-\(appearance)-manage-certificates", to: out)
            sw.close()
        }
    }
}
