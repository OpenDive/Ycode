import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// Settings ▸ Accounts automation (OpenViews only), started from ShellDriver:
//
//   YCODE_IDE_ACCOUNTS=<p>  open Settings with Ctrl+,, check the pane list's
//                           order, click Accounts in it, photograph the page
//                           (<p>-accounts.png), click +, press Add with the
//                           fields empty (the sheet says why,
//                           <p>-accounts-sheet-refused.png), fill in the
//                           issuer ID and a stand-in .p8 file (as the file
//                           chooser would), photograph the sheet
//                           (<p>-accounts-sheet.png), press Add, photograph
//                           the list with the key (<p>-accounts-key.png),
//                           select it and press −; then the same in the Dark
//                           appearance (<p>-dark-accounts*.png). Prints one
//                           "accounts: …" line per step and "accounts: ok"
//                           or "accounts: FAILED …" at the end.
//
// Run it with XDG_CONFIG_HOME pointing at a scratch folder: the appearance
// it sets is written to the user defaults. The key list and the .p8 file
// are in a temporary folder; the user's key list is never read or written.

#if os(Linux)
@MainActor
enum AccountsDriver {
    static var say: (String) -> Void { ShellDriver.say }

    static func run(prefix: String) async {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            say("accounts: \(what) \(ok ? "yes" : "NO")")
            if !ok { failures.append(what) }
        }

        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-accounts-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = AppStoreConnectKeyFileStore(url: scratch.appendingPathComponent("keys.json"))
        AccountsKeys.store = store
        let keyFile = scratch.appendingPathComponent("AuthKey_ABCDE12345.p8")
        try? "-----BEGIN PRIVATE KEY-----\nMIGT\n-----END PRIVATE KEY-----\n".write(to: keyFile, atomically: true, encoding: .utf8)
        let keys = AccountsKeys.shared

        let panes = ShellSettingsPane.allCases.map(\.title)
        say("accounts: panes \(panes)")
        check(panes == SettingsPaneOrder.linux, "pane order is the spec's")

        OpenViewsAutomation.press(.character(","), modifiers: [.control])
        for _ in 0..<20 where OpenViewsAutomation.windowCount < 2 { await ShellDriver.pause(0.2) }
        guard OpenViewsAutomation.windowCount >= 2 else {
            say("accounts: FAILED the Settings window did not open")
            return
        }
        await ShellDriver.pause(0.8)
        let model = ShellSettingsModel.shared
        let prefs = Preferences.shared
        let appearance = prefs.appearance

        for dark in [false, true] {
            prefs.appearance = dark ? .dark : .light
            let name = dark ? "dark-accounts" : "accounts"
            if model.pane == .accounts { await SettingsDriver.open(.general) }
            await SettingsDriver.open(.accounts)
            check(model.pane == .accounts, "\(name) shown")
            await ShellDriver.pause(0.4)
            let texts = OpenViewsAutomation.texts(1).map(\.text)
            check(texts.contains(AccountsPage.emptyText), "\(name) says \(AccountsPage.emptyText)")
            if let add = SettingsDriver.frame("settings accounts add") { say("accounts: + \(add.width)x\(add.height) pt at \(add.origin)") }
            await SettingsDriver.shot(prefix, name)

            await SettingsDriver.click("settings accounts add")
            await B7AppleIDWalk.chooseAPIKey()   // the account-kind chooser comes first (ShellDriver+B7AppleID.swift)
            check(model.isAccountsSheetShown, "\(name) + shows the sheet")
            let sheet = OpenViewsAutomation.texts(1).map(\.text)
            check(sheet.contains(AccountsPage.sheetTitle), "\(name) sheet title")
            check(sheet.contains(AccountsPage.explanation), "\(name) sheet explanation")
            check(sheet.contains(AccountsPage.keyNote), "\(name) sheet says what a key is for")
            // Add with nothing filled in: refused, and the sheet says why.
            await SettingsDriver.click("settings accounts confirm")
            check(model.isAccountsSheetShown && keys.problem != nil && store.keys().isEmpty, "\(name) empty form refused (\(keys.problem ?? "-"))")
            check(OpenViewsAutomation.texts(1).map(\.text).contains(keys.problem ?? "?"), "\(name) the sheet shows why")
            await SettingsDriver.shot(prefix, "\(name)-sheet-refused")
            await SettingsDriver.type("6053b7fe-68a8-4acb-89be-165aa6465141", into: "settings accounts issuer")
            keys.form.choose(keyFile)   // what the file chooser does
            await ShellDriver.pause(0.3)
            check(keys.form.keyID == "ABCDE12345", "\(name) the key ID comes from the file name")
            check(OpenViewsAutomation.texts(1).map(\.text).contains(keyFile.lastPathComponent), "\(name) the sheet shows the chosen file")
            await SettingsDriver.shot(prefix, "\(name)-sheet")
            await SettingsDriver.click("settings accounts confirm")
            await ShellDriver.pause(0.5)
            check(!model.isAccountsSheetShown, "\(name) Add closes the sheet")
            check(store.keys().map(\.keyID) == ["ABCDE12345"], "\(name) the key is stored (\(store.keys().map(\.keyID)))")
            check(OpenViewsAutomation.texts(1).map(\.text).contains("ABCDE12345"), "\(name) the list shows the key")
            await SettingsDriver.shot(prefix, "\(name)-key")
            await SettingsDriver.click("settings accounts row ABCDE12345")
            check(keys.selected == "ABCDE12345", "\(name) clicking the row selects it")
            await SettingsDriver.click("settings accounts remove")
            check(store.keys().isEmpty && FileManager.default.fileExists(atPath: keyFile.path), "\(name) − removes the key, the file stays")
        }
        prefs.appearance = appearance
        say(failures.isEmpty ? "accounts: ok" : "accounts: FAILED \(failures)")
    }
}
#endif
