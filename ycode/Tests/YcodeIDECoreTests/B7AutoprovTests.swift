import Foundation
import Testing
import YcodeBuild
import YcodeCodeSigner
import YcodePlist
import YcodeProject
import YcodeProvisioning
import YcodeSigning
@testable import YcodeIDECore

/// B7-AUTOPROV in the IDE model: the Team pop-up with the accounts' teams,
/// the automatic switch's settings, the build's provisioning step and the
/// Accounts provisioning card's state. Every request goes to
/// `FakeAppStoreConnect`; nothing is sent anywhere.
@Suite(.serialized) struct B7AutoprovTests {
    static func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7-autoprov-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func service(_ fake: FakeAppStoreConnect) -> AppStoreConnectProvisioning {
        AppStoreConnectProvisioning(keyID: "ABC123DEFG", transport: fake, token: { "test-token" })
    }

    static func device(_ fake: FakeAppStoreConnect) -> FakeAppStoreConnect {
        fake.devices = [FakeAppStoreConnect.deviceResource(id: "D1", name: "Test iPhone", udid: "00008140-000A1B2C3D4E5F60", platform: "IOS")]
        return fake
    }

    // MARK: Team pop-up

    @Test func teamMenuListsAccountTeamsByNameAndWritesTheID() throws {
        let teams = [ProvisioningTeam(id: "ABCDE12345", name: "Example Team", kind: "App Store Connect API Key", accountID: "K1")]
        let items = TeamMenu.items(projectTeams: ["ZZZZZ99999", "ABCDE12345", ""], accountTeams: teams)
        #expect(items.map(\.title) == ["None", "Example Team (App Store Connect API Key)", "ZZZZZ99999"])
        #expect(items.map(\.id) == ["", "ABCDE12345", "ZZZZZ99999"])
        #expect(TeamMenu.title(for: "ABCDE12345", items: items) == "Example Team (App Store Connect API Key)")
        #expect(TeamMenu.title(for: "", items: items) == "None" && TeamMenu.title(for: "QQQ", items: items) == "QQQ")
        #expect(TeamMenu.id(for: "Example Team (App Store Connect API Key)", items: items) == "ABCDE12345")
        #expect(TeamMenu.id(for: "None", items: items) == "" && TeamMenu.id(for: "NEWTEAM123", items: items) == "NEWTEAM123")

        // Through the model: the pop-up shows the name, the project gets the ID.
        try TeamMenu.$testTeams.withValue(teams) {
            var (m, _) = try B7ProjectModelTests.hello()
            #expect(m.teamChoices() == ["None", "Example Team (App Store Connect API Key)"])
            m.setTeam("Example Team (App Store Connect API Key)", target: "Hello", configuration: nil)
            #expect(m.resolve(target: "Hello", configuration: "Debug")?.settings["DEVELOPMENT_TEAM"] == "ABCDE12345")
            #expect(m.selectedTeam(target: "Hello", configuration: "Release") == "Example Team (App Store Connect API Key)")
        }
    }

    // MARK: Automatically manage signing

    @Test func automaticSwitchSetsTheStyleAndClearsManualChoices() throws {
        var (m, original) = try B7ProjectModelTests.hello()
        m.setSetting("PROVISIONING_PROFILE_SPECIFIER", "My Profile", target: "Hello")
        m.setSetting("CODE_SIGN_IDENTITY", "Apple Development: Jane Doe (ABCDE12345)", target: "Hello")
        m.setAutomaticSigning(false, target: "Hello", configuration: nil)
        #expect(m.resolve(target: "Hello", configuration: "Debug")?.settings["CODE_SIGN_STYLE"] == "Manual")
        #expect(m.resolve(target: "Hello", configuration: "Debug")?.settings["PROVISIONING_PROFILE_SPECIFIER"] == "My Profile")
        m.setAutomaticSigning(true, target: "Hello", configuration: nil)
        for c in ["Debug", "Release"] {
            let s = try #require(m.resolve(target: "Hello", configuration: c)?.settings)
            #expect(s["CODE_SIGN_STYLE"] == "Automatic")
            #expect(s["PROVISIONING_PROFILE_SPECIFIER"] == "")
            #expect(s["CODE_SIGN_IDENTITY"] == "Apple Development")
        }
        // One configuration only.
        m.setAutomaticSigning(false, target: "Hello", configuration: "Release")
        #expect(m.resolve(target: "Hello", configuration: "Release")?.settings["CODE_SIGN_STYLE"] == "Manual")
        #expect(m.resolve(target: "Hello", configuration: "Debug")?.settings["CODE_SIGN_STYLE"] == "Automatic")
        // A kind ("Sign to Run Locally") stays.
        var (k, _) = try B7ProjectModelTests.hello()
        k.setSetting("CODE_SIGN_IDENTITY", "-", target: "Hello")
        k.setAutomaticSigning(true, target: "Hello", configuration: nil)
        #expect(k.resolve(target: "Hello", configuration: "Debug")?.settings["CODE_SIGN_IDENTITY"] == "-")
        _ = original
    }

    // MARK: The build's provisioning step

    static func iosTarget() -> AutomaticSigning.Target {
        AutomaticSigning.Target(settings: [
            "TARGET_NAME": "Demo", "PROJECT_NAME": "Demo", "PRODUCT_BUNDLE_IDENTIFIER": "com.example.Demo",
            "DEVELOPMENT_TEAM": "ABCDE12345", "CODE_SIGN_STYLE": "Automatic", "CODE_SIGN_IDENTITY": "Apple Development",
            "SDK_NAME": "iphoneos27.1", "PLATFORM_NAME": "iphoneos", "WRAPPER_EXTENSION": "app",
            "PRODUCT_TYPE": "com.apple.product-type.application",
        ])
    }

    static func collect(_ op: BuildOperation) async -> (events: [BuildEvent], result: BuildResult?) {
        var events: [BuildEvent] = []
        var result: BuildResult?
        for await e in op.events {
            if case .finished(let r) = e { result = r }
            events.append(e)
        }
        return (events, result)
    }

    @Test func buildStepProvisionsThenStartsTheEngine() async throws {
        let dir = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = Self.device(FakeAppStoreConnect())
        let store = YcodeIdentityStore(directory: dir.appendingPathComponent("store"), keyProvider: .memory())
        let profiles = dir.appendingPathComponent("Profiles")
        let signing = SigningEnvironment(identities: { store.identities() }, profiles: { ProfileStore.load(directories: [profiles.path]) })
        final class Started: @unchecked Sendable { var count = 0 }
        let started = Started()
        let engine: @Sendable (BuildRequest) -> BuildOperation = { _ in
            started.count += 1
            let (s, c) = AsyncStream<BuildEvent>.makeStream()
            c.yield(.output("engine ran"))
            c.yield(.finished(BuildResult(status: .succeeded, exitCode: 0, issues: [])))
            c.finish()
            return BuildOperation(events: s) {}
        }
        let request = BuildRequest(container: .project(dir.appendingPathComponent("Demo.xcodeproj").path), action: .build)
        let op = AutomaticSigningBuild.wrap(engine, request: request, targets: [Self.iosTarget()], service: { _ in Self.service(fake) },
                                            keyring: store, profilesDirectory: profiles, signing: signing)
        let (events, result) = await Self.collect(op)
        #expect(result?.status == .succeeded && started.count == 1)
        let out = events.compactMap { if case .output(let s) = $0 { s } else { nil } }
        #expect(out.contains { $0.contains("Ycode Managed: iOS App Development com.example.Demo") })
        #expect(out.last == "engine ran")
        #expect(events.contains { if case .activity(let s) = $0 { s.hasPrefix("Registering bundle identifier") } else { false } })
        #expect(fake.recordedCalls.contains { $0.method == "POST" && $0.path == "profiles" })

        // The second build finds the installed profile: no request, the engine runs.
        let before = fake.recordedCalls.count
        let again = await Self.collect(AutomaticSigningBuild.wrap(engine, request: request, targets: [Self.iosTarget()],
                                                                  service: { _ in Self.service(fake) }, keyring: store,
                                                                  profilesDirectory: profiles, signing: signing))
        #expect(again.result?.status == .succeeded && started.count == 2 && fake.recordedCalls.count == before)
    }

    @Test func buildStepFailureStopsTheBuildWithAnIssue() async throws {
        let dir = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = FakeAppStoreConnect()   // no devices
        let store = YcodeIdentityStore(directory: dir.appendingPathComponent("store"), keyProvider: .memory())
        let profiles = dir.appendingPathComponent("Profiles")
        let signing = SigningEnvironment(identities: { store.identities() }, profiles: { ProfileStore.load(directories: [profiles.path]) })
        let engine: @Sendable (BuildRequest) -> BuildOperation = { _ in
            Issue.record("the engine must not start")
            let (s, c) = AsyncStream<BuildEvent>.makeStream()
            c.finish()
            return BuildOperation(events: s) {}
        }
        let request = BuildRequest(container: .project(dir.appendingPathComponent("Demo.xcodeproj").path), action: .build)
        let (events, result) = await Self.collect(AutomaticSigningBuild.wrap(engine, request: request, targets: [Self.iosTarget()],
                                                                             service: { _ in Self.service(fake) }, keyring: store,
                                                                             profilesDirectory: profiles, signing: signing))
        #expect(result?.status == .failed && result?.exitCode == 65)
        let issue = try #require(result?.issues.first)
        #expect(issue.severity == .error && issue.message.contains("no devices from which"))
        #expect(events.contains { if case .issue = $0 { true } else { false } })
    }

    @Test func noAccountForTheTeamLeavesTheBuildAlone() async throws {
        let request = BuildRequest(container: .project("/nonexistent/Demo.xcodeproj"), action: .build)
        let engine: @Sendable (BuildRequest) -> BuildOperation = { _ in
            let (s, c) = AsyncStream<BuildEvent>.makeStream()
            c.yield(.finished(BuildResult(status: .succeeded, exitCode: 0, issues: [])))
            c.finish()
            return BuildOperation(events: s) {}
        }
        let (_, result) = await Self.collect(AutomaticSigningBuild.wrap(engine, request: request, targets: [Self.iosTarget()],
                                                                       service: { _ in nil }))
        #expect(result?.status == .succeeded && result?.issues.isEmpty == true)
        #expect(AutomaticSigningBuild.deviceSDK(destination: "generic/platform=iOS") == "iphoneos")
        #expect(AutomaticSigningBuild.deviceSDK(destination: "platform=iOS Simulator,name=iPhone 17") == nil)
        #expect(AutomaticSigningBuild.deviceSDK(destination: "platform=macOS,variant=Mac Catalyst") == "macosx-catalyst")
        #expect(!AutomaticSigningBuild.isEnabled)   // off in test processes unless a test turns it on
    }

    // MARK: Settings ▸ Accounts

    @MainActor @Test func accountsCardRefreshesDownloadsAndCreates() async throws {
        let dir = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = Self.device(FakeAppStoreConnect())
        // One existing profile for the team (so teams() finds its name).
        let s = Self.service(fake)
        _ = try await AutomaticProvisioner(service: s, keyring: YcodeIdentityStore(directory: dir.appendingPathComponent("seed"), keyProvider: .memory()),
                                           profilesDirectory: dir.appendingPathComponent("seed-profiles"))
            .provision(AutomaticProvisioningRequest(team: "ABCDE12345", bundleIdentifier: "com.example.Seed"))
        let store = YcodeIdentityStore(directory: dir.appendingPathComponent("store"), keyProvider: .memory())
        let state = AccountsProvisioningState(cache: ProvisioningTeamCache(url: dir.appendingPathComponent("teams.json")),
                                              profilesDirectory: dir.appendingPathComponent("Profiles"), store: store,
                                              environment: [:], makeService: { _ in Self.service(fake) })
        var changes = 0
        state.onChange = { changes += 1 }
        #expect(state.key == nil && state.teams.isEmpty)
        let key = AppStoreConnectAPIKey(keyID: "ABC123DEFG", issuerID: "6053b7fe-68a8-4acb-89be-165aa6465141",
                                        keyFile: dir.appendingPathComponent("AuthKey_ABC123DEFG.p8"))
        state.select(key)
        await state.refreshTeams()
        #expect(state.teams.map(\.id) == ["ABCDE12345"] && !state.statusIsError, "\(state.status ?? "")")
        #expect(state.cache.teams(account: "ABC123DEFG").map(\.id) == ["ABCDE12345"])

        await state.downloadManualProfiles()
        #expect(state.status == AccountsProvisioning.downloadedText(1), "\(state.status ?? "")")
        let installed = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("Profiles").path)
        #expect(installed.count == 1 && installed[0].hasSuffix(".mobileprovision"))

        await state.createCertificate(.distribution)
        #expect(!state.statusIsError, "\(state.status ?? "")")
        #expect(state.identities.contains { $0.name.hasPrefix("Apple Distribution") })
        #expect(fake.recordedCalls.filter { $0.method == "POST" && $0.path == "certificates" }.count == 2)
        #expect(changes >= 6)

        // An error is shown, not thrown.
        fake.failures["GET profiles"] = (403, "This key has no access")
        fake.failures["GET bundleIds"] = (403, "This key has no access")
        await state.downloadManualProfiles()
        #expect(state.statusIsError && state.status?.contains("not allowed") == true, "\(state.status ?? "")")
        #expect(AccountsProvisioning.createCertificateItems.map(\.title) == ["Apple Development", "Apple Distribution"])
    }
}
