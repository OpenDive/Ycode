import Foundation
import SwiftUI
import YcodeCodeSigner
import YcodeIDECore
import YcodeIDEShell
import YcodeProvisioning
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7AUTOPROV=<prefix>: B7-AUTOPROV (1.0.0-beta.7), automatic
// signing on the Linux IDE. Open a copy of the Hello fixture. Every request
// goes to an in-process FakeAppStoreConnect; the key list, team cache,
// profiles and identities are in a temporary folder (the user's are never
// read or written).
//
//   accounts-teams       Settings ▸ Accounts with a key selected, after Refresh
//   accounts-downloaded  after Download Manual Profiles
//   manage-certificates  the Manage Certificates sheet after + ▸ Apple Development
//   signing-team         the Signing tab with the account's team chosen
//   signing-manual       the same with "Automatically manage signing" off
//
// Each state writes <prefix>-<state>.png and prints "b7autoprov …" lines,
// then "b7autoprov: ok" or "b7autoprov: FAILED […]".
extension ShellDriver {
    #if os(Linux)
    static func b7AutoprovWalk(_ app: ShellAppModel, prefix: String) async {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            say("b7autoprov: \(what) \(ok ? "yes" : "NO")")
            if !ok { failures.append(what) }
        }
        func shot(_ state: String, window: Int = 0) async {
            await pause(0.6)
            say("b7autoprov \(state): " + OpenViewsAutomation.screenshot(window, to: "\(prefix)-\(state).png"))
        }
        defer { say(failures.isEmpty ? "b7autoprov: ok" : "b7autoprov: FAILED \(failures)") }

        // The scratch account: a key file, the fake server with one team profile.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7autoprov-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let keyFile = scratch.appendingPathComponent("AuthKey_ABC123DEFG.p8")
        try? "-----BEGIN PRIVATE KEY-----\nMIGT\n-----END PRIVATE KEY-----\n".write(to: keyFile, atomically: true, encoding: .utf8)
        let store = AppStoreConnectKeyFileStore(url: scratch.appendingPathComponent("keys.json"))
        try? store.add(AppStoreConnectAPIKey(keyID: "ABC123DEFG", issuerID: "6053b7fe-68a8-4acb-89be-165aa6465141", keyFile: keyFile))
        AccountsKeys.store = store
        let fake = FakeAppStoreConnect()
        fake.devices = [FakeAppStoreConnect.deviceResource(id: "D1", name: "Test iPhone", udid: "00008140-000A1B2C3D4E5F60", platform: "IOS")]
        let service = AppStoreConnectProvisioning(keyID: "ABC123DEFG", transport: fake, token: { "walk-token" })
        _ = try? await AutomaticProvisioner(service: service,
                                            keyring: YcodeIdentityStore(directory: scratch.appendingPathComponent("seed"), keyProvider: .memory()),
                                            profilesDirectory: scratch.appendingPathComponent("seed-profiles"))
            .provision(AutomaticProvisioningRequest(team: "ABCDE12345", bundleIdentifier: "com.example.Seed"))
        let state = AccountsProvisioningState(cache: ProvisioningTeamCache(url: scratch.appendingPathComponent("teams.json")),
                                              profilesDirectory: scratch.appendingPathComponent("Profiles"),
                                              store: YcodeIdentityStore(directory: scratch.appendingPathComponent("ids"), keyProvider: .memory()),
                                              environment: [:], makeService: { _ in service })
        AccountsProvisioningView.shared.use(state)
        let cache = state.cache
        TeamMenu.accountTeams = { cache.all() }

        // Settings ▸ Accounts.
        OpenViewsAutomation.press(.character(","), modifiers: [.control])
        for _ in 0..<20 where OpenViewsAutomation.windowCount < 2 { await pause(0.2) }
        guard OpenViewsAutomation.windowCount >= 2 else {
            failures.append("the Settings window did not open")
            return
        }
        await pause(0.8)
        await SettingsDriver.open(.accounts)
        await SettingsDriver.click("settings accounts row ABC123DEFG")
        check(AccountsKeys.shared.selected == "ABC123DEFG" && state.key?.keyID == "ABC123DEFG", "clicking the key selects its account")
        check(OpenViewsAutomation.texts(1).map(\.text).contains(AccountsProvisioning.noTeamsText), "no teams before Refresh")
        await SettingsDriver.click("settings accounts refresh")
        for _ in 0..<20 where state.isWorking || state.teams.isEmpty { await pause(0.2) }
        check(state.teams.map(\.id) == ["ABCDE12345"], "Refresh finds the team (\(state.status ?? "-"))")
        await pause(0.4)
        check(OpenViewsAutomation.texts(1).map(\.text).contains("ABCDE12345"), "the teams table shows the team ID")
        await shot("accounts-teams", window: 1)

        await SettingsDriver.click("settings accounts download profiles")
        for _ in 0..<20 where state.isWorking { await pause(0.2) }
        check(state.status == AccountsProvisioning.downloadedText(1), "Download Manual Profiles installs the team's profile (\(state.status ?? "-"))")
        await shot("accounts-downloaded", window: 1)

        let signing = SigningIdentities.shared
        SigningIdentities.library = StoreIdentityLibrary(store: YcodeIdentityStore(directory: scratch.appendingPathComponent("imported"), keyProvider: .memory()))
        await SettingsDriver.click("settings accounts manage certificates")
        await pause(0.4)
        check(signing.isShown, "Manage Certificates shows the signing certificates sheet")
        check(signing.addChoices.map(\.title) == [SigningIdentitiesPage.importFromFileTitle] + AccountsProvisioning.createCertificateItems.map(\.title),
              "+ offers Import from File… and the account's kinds (\(signing.addChoices.map(\.title)))")
        await signing.create(.development)   // what + ▸ Apple Development does
        await pause(0.4)
        check(state.identities.contains { $0.name.hasPrefix("Apple Development") }, "+ creates an Apple Development certificate (\(state.status ?? "-"))")
        check(OpenViewsAutomation.texts(1).map(\.text).contains { $0.hasPrefix("Apple Development") }, "the sheet lists it")
        await shot("manage-certificates", window: 1)
        await SettingsDriver.click("settings signing done")
        await pause(0.3)
        check(!signing.isShown, "Done closes the sheet")
        OpenViewsAutomation.press(.character("w"), modifiers: [.control], window: 1)
        await pause(0.5)

        // The Signing tab's Team pop-up and the automatic switch.
        guard let w = app.workspace else { failures.append("no workspace"); return }
        let xcodeproj = w.session.model.url.path
        guard let e = w.projectEditor(for: xcodeproj) else { failures.append("no project editor"); return }
        w.openProjectEditor(xcodeproj)
        await pause(0.5)
        let target = e.sidebarRows.compactMap(\.target).first
        e.select(target: target, tab: .signing)
        let title = "Example Team"   // App Store Connect gives no membership kind
        say("b7autoprov team choices: \(e.teamChoices)")
        check(e.teamChoices.contains(title), "the Team pop-up lists the account's team by name")
        e.setTeam(title)
        check(e.signingResolved("DEVELOPMENT_TEAM") == "ABCDE12345" && e.selectedTeam == title, "choosing it writes the team ID")
        await shot("signing-team")
        e.setAutomaticSigning(false)
        check(e.signingResolved("CODE_SIGN_STYLE") == "Manual", "the switch off writes Manual")
        await shot("signing-manual")
        e.setAutomaticSigning(true)
        check(e.signingResolved("CODE_SIGN_STYLE") == "Automatic" && e.signingResolved("PROVISIONING_PROFILE_SPECIFIER").isEmpty,
              "the switch on writes Automatic and clears the profile")
        e.setTeam("None")
        say("b7autoprov requests: \(fake.recordedCalls.map(\.line))")
    }
    #endif
}
