import AppKit
import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeUI

/// Screenshots of the macOS IDE's Settings ▸ Accounts for comparison with
/// the Linux IDE's (`ycode-ide`, `YCODE_IDE_ACCOUNTS`). With
/// `YCODE_ACCOUNTS_SHOTS` set to a folder it writes, per appearance,
/// `mac-<appearance>-accounts.png` (the Settings window on Accounts) and
/// `mac-<appearance>-accounts-sheet.png` (the sheet + shows, filled in) and
/// `mac-<appearance>-accounts-key.png` (the list with the key), drawn with
/// `cacheDisplay`, so no window is put on screen. It never runs without
/// the variable.
@MainActor
@Suite(.serialized) struct AccountsPaneShotTests {
    nonisolated static let outDir = ProcessInfo.processInfo.environment["YCODE_ACCOUNTS_SHOTS"]

    /// A scratch key list and a stand-in `.p8` file (only its PEM header is
    /// checked here; the key itself is read when a request is signed).
    static func scratch(_ name: String) throws -> (dir: URL, store: AppStoreConnectKeyFileStore, keyFile: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let keyFile = dir.appendingPathComponent("AuthKey_ABCDE12345.p8")
        try "-----BEGIN PRIVATE KEY-----\nMIGT\n-----END PRIVATE KEY-----\n".write(to: keyFile, atomically: true, encoding: .utf8)
        return (dir, AppStoreConnectKeyFileStore(url: dir.appendingPathComponent("keys.json")), keyFile)
    }

    @Test func accountsPane() throws {
        let td = TestDefaults("accounts-pane")
        defer { td.remove() }
        let (dir, store, keyFile) = try Self.scratch("accounts-pane")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pane = AccountsSettingsPane(prefs: Preferences(defaults: td.defaults), keyStore: store)
        _ = pane.view
        #expect(pane.emptyLabel?.isHidden == false && pane.removeButton?.isEnabled == false)
        pane.addClicked()
        #expect(pane.shownMessage == AccountsPage.explanation(keychain: true))
        let alert = pane.makeAlert()
        #expect(alert.messageText == AccountsPage.sheetTitle && alert.informativeText.contains("never stores passwords"))
        #expect(alert.buttons.map(\.title) == [AccountsPage.addTitle, "Cancel"])
        // Missing values are refused with the reason; nothing is stored.
        pane.form = AccountsPage.KeyForm(issuerID: "6053b7fe-68a8-4acb-89be-165aa6465141")
        #expect(!pane.addKey() && pane.formProblem?.contains("key ID") == true && store.keys().isEmpty)
        // Choosing AuthKey_<ID>.p8 fills the key ID; Add stores IDs and the path.
        pane.form.choose(keyFile)
        #expect(pane.form.keyID == "ABCDE12345")
        #expect(pane.addKey() && pane.formProblem == nil)
        #expect(store.keys().map(\.keyID) == ["ABCDE12345"] && pane.emptyLabel?.isHidden == true)
        #expect(pane.table?.numberOfRows == 1)
        // − removes the selected key; the .p8 file stays.
        pane.table?.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        pane.removeClicked()
        #expect(store.keys().isEmpty && pane.emptyLabel?.isHidden == false)
        #expect(FileManager.default.fileExists(atPath: keyFile.path))
    }

    @Test(.enabled(if: outDir != nil)) func shots() throws {
        _ = NSApplication.shared
        let out = URL(fileURLWithPath: try #require(Self.outDir))
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let td = TestDefaults("accounts-shots")
        defer { td.remove() }
        let (dir, store, keyFile) = try Self.scratch("accounts-shots")
        defer { try? FileManager.default.removeItem(at: dir) }
        let saved = AccountsSettingsPane.defaultKeyStore
        AccountsSettingsPane.defaultKeyStore = store
        defer { AccountsSettingsPane.defaultKeyStore = saved }
        for appearance in ["light", "dark"] {
            let look = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
            let settings = SettingsWindowController(prefs: Preferences(defaults: td.defaults), components: [])
            let sw = try #require(settings.window)
            sw.appearance = look
            settings.select(try #require(SettingsWindowController.paneTitles.firstIndex(of: AccountsPage.title)))
            #expect(settings.selectedPane == AccountsPage.title)
            try Self.write(try #require(sw.contentView?.superview), "mac-\(appearance)-accounts", to: out)
            let pane = try #require(settings.pane(AccountsSettingsPane.self))
            pane.form = AccountsPage.KeyForm(issuerID: "6053b7fe-68a8-4acb-89be-165aa6465141")
            pane.form.choose(keyFile)
            let alert = pane.makeAlert()
            alert.window.appearance = look
            alert.layout()
            try Self.write(try #require(alert.window.contentView?.superview), "mac-\(appearance)-accounts-sheet", to: out)
            #expect(pane.addKey())
            try Self.write(try #require(sw.contentView?.superview), "mac-\(appearance)-accounts-key", to: out)
            try store.remove(keyID: "ABCDE12345")
            sw.close()
        }
    }

    static func write(_ view: NSView, _ name: String, to out: URL) throws {
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent("\(name).png"))
    }
}
