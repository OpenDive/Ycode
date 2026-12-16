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
//                            the anisette server with its disclosure, the
//                            macOS-based server filled in with its tick off),
//                            type a known Android-based server and photograph
//                            its warning (<p>-signin-warning.png), fill it in
//                            without signing in, photograph it
//                            (<p>-signin-filled.png), with a long problem and
//                            the server suggestion (<p>-signin-problem.png),
//                            press the suggestion, show the code step
//                            (<p>-code.png) and a refused device code
//                            (<p>-code-notsent.png), each with its buttons
//                            inside the window, cancel; then list a stand-in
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

    /// Whether each named button is drawn whole inside the Settings window (B7-F15: the
    /// sign-in sheet's own height hid them when the window couldn't grow to it).
    static func buttonsShown(_ names: [String]) -> Bool {
        guard let size = OpenViewsAutomation.windowSize(1)?.points else { return false }
        return names.allSatisfy { name in
            guard let f = SettingsDriver.frame(name) else { return false }
            return f.minY >= 0 && f.maxY <= size.height && f.minX >= 0 && f.maxX <= size.width && f.height > 4
        }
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
        // A local anisette server "answers" (B7-ANISETTE), whatever runs on this machine: the
        // macOS-based server in the field stays (B7-F15).
        let probe = AppleIDSignInModel.defaultLocalServerProbe
        AppleIDSignInModel.defaultLocalServerProbe = { _ in true }
        defer { AppleIDSignInModel.defaultLocalServerProbe = probe }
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
            check(state.model.serverAddress == AnisetteServers.defaultAddress && !state.model.serverAcknowledged,
                  "the self-run server's local address is filled in, its tick off")
            check(!texts.contains(AppleIDSignInPage.serverWarning), "no warning for the local server")
            await SettingsDriver.shot(p, "signin")
            // B7-F15: a server on the list of Android-based ones is warned about, not blocked.
            state.model.serverAddress = ""
            await ShellDriver.pause(0.2)
            await SettingsDriver.type("https://ani.sidestore.io", into: "appleid server")
            await ShellDriver.pause(0.4)
            texts = OpenViewsAutomation.texts(1).map(\.text)
            check(texts.contains(AppleIDSignInPage.serverWarning) && SettingsDriver.frame("appleid server warning") != nil,
                  "a known Android-based server is warned about under the field")
            check(buttonsShown(["appleid cancel", "appleid sign in"]), "Cancel and Sign In are inside the window with the warning")
            await SettingsDriver.shot(p, "signin-warning")
            state.model.serverAddress = ""
            await ShellDriver.pause(0.2)
            await SettingsDriver.type("dana@example.com", into: "appleid account")
            await SettingsDriver.type("not a real password", into: "appleid password")
            await SettingsDriver.type("https://anisette.example.org", into: "appleid server")
            check(state.model.appleID == "dana@example.com" && state.model.serverAddress == "https://anisette.example.org", "the fields take typing")
            let shownTexts = OpenViewsAutomation.texts(1).map(\.text)
            check(!shownTexts.contains("not a real password"), "the password is not shown")
            check(state.model.credentialsProblem?.contains("third party") == true, "Sign In waits for the acknowledgement")
            await SettingsDriver.click("appleid server acknowledge")
            check(state.model.serverAcknowledged && state.model.canSignIn, "the acknowledgement enables Sign In")
            check(buttonsShown(["appleid cancel", "appleid sign in"]), "Cancel and Sign In are inside the window")
            await SettingsDriver.shot(p, "signin-filled")

            // B7-F15: a long problem (the -29003 hint) keeps the buttons in view; the text is short,
            // names the macOS-based server and offers it with one click.
            state.model.fail(AnisetteError.provisioning(
                "gsa.apple.com answered 401 (-29003: This action could not be completed due to possible environment mismatch.)"))
            await ShellDriver.pause(0.4)
            texts = OpenViewsAutomation.texts(1).map(\.text)
            check(texts.contains { $0.contains(AppleIDErrorText.environmentMismatchHint) && $0.contains(AppleIDSignInPage.recommendedServerSuggestion) },
                  "the -29003 problem names the macOS-based server")
            check(buttonsShown(["appleid cancel", "appleid sign in", "appleid use recommended server"]),
                  "Cancel, Sign In and the server suggestion stay inside the window with a problem shown")
            await SettingsDriver.shot(p, "signin-problem")
            await SettingsDriver.click("appleid use recommended server")
            await ShellDriver.pause(0.4)
            check(state.model.serverAddress == AnisetteServers.recommended && !state.model.serverAcknowledged && state.model.problem == nil,
                  "the suggestion fills the field, its tick off")

            // The code step (shown directly: the walk never signs in).
            state.model.password = ""
            state.model.stage = .code(.trustedDevice)
            await ShellDriver.pause(0.4)
            texts = OpenViewsAutomation.texts(1).map(\.text)
            check(texts.contains(AppleIDSignInPage.codeTitle) && texts.contains(AppleIDSignInPage.sendText), "the code step")
            await SettingsDriver.type("123456", into: "appleid code")
            check(state.model.code == "123456", "the code field takes typing")
            await SettingsDriver.shot(p, "code")

            // B7-F15: Apple refused to notify the devices: the step says so and offers a text message.
            state.model.stage = .code(.notSent("Apple answered 403: Could not connect to iCloud"))
            await ShellDriver.pause(0.4)
            texts = OpenViewsAutomation.texts(1).map(\.text)
            check(texts.contains { $0.hasPrefix("Apple didn't send a code to your other devices (Apple answered 403") } && texts.contains(AppleIDSignInPage.sendText),
                  "a refused device code is said, with the text-message choice")
            check(buttonsShown(["appleid cancel", "appleid verify"]), "Cancel and Continue are inside the window")
            await SettingsDriver.shot(p, "code-notsent")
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
