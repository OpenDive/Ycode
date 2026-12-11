import Foundation
import SwiftUI
import YcodeAppleID
import YcodeIDECore
import YcodeIDEShell
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(Linux)
import OVPlatform
#endif

// Settings ▸ Accounts, Apple Accounts walk (B7-APPLEID, OpenViews only):
//
//   YCODE_IDE_B7APPLEID=<p>  open Settings ▸ Accounts, press +, photograph
//                            the account-kind chooser (<p>-chooser.png),
//                            choose Apple Account, photograph the sign-in
//                            (<p>-signin.png: the fields, the password note,
//                            the anisette server with its disclosure), fill
//                            it in without signing in, photograph it
//                            (<p>-signin-filled.png), show the code step
//                            (<p>-code.png), cancel; then list a stand-in
//                            signed-in account, select it and photograph the
//                            teams card (<p>-teams.png), press − ; then the
//                            same in the Dark appearance (<p>-dark-*.png).
//                            Prints "appleid: …" lines and "appleid: ok" or
//                            "appleid: FAILED …".
//
// Nothing is sent anywhere: the account list is in a temporary folder, its
// secrets in memory, and its network refuses every request.

#if os(Linux)
/// A network that refuses everything (the walk never signs in).
struct B7AppleIDNoNetwork: AppleIDTransport, AppleIDWebSocketFactory {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw AppleIDNetworkError.badResponse }
    func open(_ url: URL) async throws -> any AppleIDWebSocket { throw AppleIDNetworkError.webSocketUnavailable }
}

@MainActor
enum B7AppleIDWalk {
    static var say: (String) -> Void { ShellDriver.say }

    /// After + in another walk: picks App Store Connect API Key in the chooser.
    static func chooseAPIKey() async {
        await SettingsDriver.click("appleid kind key")
        await SettingsDriver.click("appleid continue")
        await ShellDriver.pause(0.3)
    }

    static func run(prefix: String) async {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            say("appleid: \(what) \(ok ? "yes" : "NO")")
            if !ok { failures.append(what) }
        }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-appleid-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        AccountsKeys.store = AppStoreConnectKeyFileStore(url: scratch.appendingPathComponent("keys.json"))
        let accounts = AppleIDAccounts(directory: scratch.appendingPathComponent("AppleAccounts"), secrets: MemorySecretStore(),
                                       transport: B7AppleIDNoNetwork())
        AppleIDLinuxAccounts.accounts = accounts
        let state = AppleIDLinuxAccounts.shared
        state.reset()
        let keys = AccountsKeys.shared

        OpenViewsAutomation.press(.character(","), modifiers: [.control])
        for _ in 0..<20 where OpenViewsAutomation.windowCount < 2 { await ShellDriver.pause(0.2) }
        guard OpenViewsAutomation.windowCount >= 2 else {
            say("appleid: FAILED the Settings window did not open")
            return
        }
        await ShellDriver.pause(0.8)
        let model = ShellSettingsModel.shared
        let prefs = Preferences.shared
        let appearance = prefs.appearance

        for dark in [false, true] {
            prefs.appearance = dark ? .dark : .light
            let p = dark ? "\(prefix)-dark" : prefix
            if model.pane == .accounts { await SettingsDriver.open(.general) }
            await SettingsDriver.open(.accounts)

            // + : the chooser.
            await SettingsDriver.click("settings accounts add")
            await ShellDriver.pause(0.4)
            var texts = OpenViewsAutomation.texts(1).map(\.text)
            check(model.isAccountsSheetShown && texts.contains(AppleIDSignInPage.chooserTitle), "+ shows the chooser")
            check(texts.contains(AppleIDSignInPage.appleAccountKind) && texts.contains(AppleIDSignInPage.apiKeyKind), "both kinds offered")
            await SettingsDriver.shot(p, "chooser")

            // Apple Account: the sign-in with the anisette server's disclosure.
            await SettingsDriver.click("appleid kind account")
            await SettingsDriver.click("appleid continue")
            await ShellDriver.pause(0.4)
            texts = OpenViewsAutomation.texts(1).map(\.text)
            check(state.model.stage == .credentials && texts.contains(AppleIDSignInPage.signInTitle), "Continue shows the sign-in")
            check(texts.contains(AppleIDSignInPage.passwordNote), "the sign-in says the password is not kept")
            check(texts.contains(AppleIDSignInPage.serverDisclosure), "the sign-in discloses the anisette server")
            check(SettingsDriver.frame("appleid password") != nil, "a secure password field")
            await SettingsDriver.shot(p, "signin")
            await SettingsDriver.type("dana@example.com", into: "appleid account")
            await SettingsDriver.type("not a real password", into: "appleid password")
            await SettingsDriver.type("https://anisette.example.org", into: "appleid server")
            check(state.model.appleID == "dana@example.com" && state.model.serverAddress == "https://anisette.example.org", "the fields take typing")
            let shownTexts = OpenViewsAutomation.texts(1).map(\.text)
            check(!shownTexts.contains("not a real password"), "the password is not shown")
            check(state.model.credentialsProblem?.contains("third party") == true, "Sign In waits for the acknowledgement")
            await SettingsDriver.click("appleid server acknowledge")
            check(state.model.serverAcknowledged && state.model.canSignIn, "the acknowledgement enables Sign In")
            await SettingsDriver.shot(p, "signin-filled")

            // The code step (shown directly: the walk never signs in).
            state.model.password = ""
            state.model.stage = .code(.trustedDevice)
            await ShellDriver.pause(0.4)
            texts = OpenViewsAutomation.texts(1).map(\.text)
            check(texts.contains(AppleIDSignInPage.codeTitle) && texts.contains(AppleIDSignInPage.sendText), "the code step")
            await SettingsDriver.type("123456", into: "appleid code")
            check(state.model.code == "123456", "the code field takes typing")
            await SettingsDriver.shot(p, "code")
            await SettingsDriver.click("appleid cancel")
            await ShellDriver.pause(0.4)
            check(!model.isAccountsSheetShown && state.model.stage == .chooseKind, "Cancel closes and resets the sheet")

            // A signed-in account: listed after the keys, its name in a card, its teams in the teams card.
            _ = try? accounts.add(AppleIDCredentials(appleID: "dana@example.com", adsid: "000000-00-walk", token: "WALK", expiry: Date().addingTimeInterval(86_400)),
                                  name: "Dana Example",
                                  teams: [DeveloperTeam(id: "ABCDE12345", name: "Example Company", memberships: ["Apple Developer Program"]),
                                          DeveloperTeam(id: "FGHIJ67890", name: "Dana Example (Personal Team)")])
            keys.revision += 1
            state.revision += 1
            await ShellDriver.pause(0.4)
            check(SettingsDriver.frame("settings accounts row dana@example.com") != nil, "the account is listed")
            await SettingsDriver.click("settings accounts row dana@example.com")
            await ShellDriver.pause(0.4)
            await SettingsDriver.reveal("settings accounts teams")   // B7-ACCOUNTS: the one teams list, in the teams card
            texts = OpenViewsAutomation.texts(1).map(\.text)
            check(texts.contains("Dana Example (dana@example.com)") && texts.contains { $0.hasPrefix("Example Company") } && texts.contains("FGHIJ67890")
                  && texts.filter { $0 == AccountsProvisioning.teamsHeader }.count == 1, "the account and its teams, in one list")
            await SettingsDriver.shot(p, "teams")
            await SettingsDriver.click("settings accounts remove")
            await ShellDriver.pause(0.4)
            check(accounts.accounts().isEmpty && SettingsDriver.frame("appleid details") == nil, "− signs the account out")
        }
        prefs.appearance = appearance
        say(failures.isEmpty ? "appleid: ok" : "appleid: FAILED \(failures.joined(separator: "; "))")
    }
}
#endif
