import Foundation
import Testing
@testable import YcodeAppleID
import YcodeCodeSigner
import YcodeProvisioning
import YcodeSigning

/// The Apple ID backend of `ProvisioningService`, driven by B7-AUTOPROV's
/// `AutomaticProvisioner` against the fake developer services (no network).
@Suite(.serialized) struct AppleIDServiceTests {
    static func service(personal: Bool = false) -> (FakeDeveloperServices, AppleIDProvisioningService) {
        let (_, ds, client) = DeveloperServicesTests.client()
        let team = personal ? DeveloperTeam(id: "TEAM123456", name: "Dana (Personal Team)")
            : DeveloperTeam(id: "TEAM123456", name: "Example Team", memberships: ["Apple Developer Program"])
        return (ds, AppleIDProvisioningService(client: client, title: "Dana Developer", teams: [team]))
    }

    @Test func accountAndTeams() async throws {
        let (ds, s) = Self.service()
        ds.teams.append(["teamId": "FREE000001", "name": "Dana Developer", "status": "active", "memberships": [[String: Any]]()])
        #expect(s.account == ProvisioningAccountInfo(id: "dev@example.com", kind: "Apple ID", title: "Dana Developer"))
        let teams = try await s.teams()
        #expect(teams.map(\.menuTitle) == ["Example Team", "Dana Developer (Personal Team)"] && teams.allSatisfy { $0.accountID == "dev@example.com" })
    }

    @Test func automaticProvisioning() async throws {
        let (ds, s) = Self.service()
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = YcodeIdentityStore(directory: dir.appendingPathComponent("Signing"), keyProvider: .memory())
        let p = AutomaticProvisioner(service: s, keyring: store, profilesDirectory: dir.appendingPathComponent("Profiles"))
        let request = AutomaticProvisioningRequest(team: "TEAM123456", bundleIdentifier: "org.example.App", targetName: "App",
                                                   entitlements: ["com.apple.security.application-groups": .array([.string("group.org.example")]),
                                                                  "aps-environment": .string("development")],
                                                   registerDevices: [.init(name: "Dana's iPhone", udid: "00008140-000A1B2C3D4E")])
        let r = try await p.provision(request)
        #expect(r.certificateCreated && r.profileCreated && r.bundleID.identifier == "org.example.App")
        #expect(Set(r.enabledCapabilities.map(\.rawValue)) == ["APP_GROUPS", "PUSH_NOTIFICATIONS"])
        #expect(store.identityHashes() == [r.identity.hash.uppercased()])
        #expect(FileManager.default.fileExists(atPath: r.profile.path ?? ""))
        #expect(ds.resources["devices"]?.count == 1 && ds.resources["certificates"]?.count == 1 && ds.resources["profiles"]?.count == 1)
        // The bundle ID was looked up by exact identifier, then registered with the team as seed.
        let seed = (ds.resources["bundleIds"]?.first?["attributes"] as? [String: Any])?["seedId"] as? String
        #expect(seed == "TEAM123456")
        // Again: the certificate and bundle ID are reused.
        let again = try await p.provision(request)
        #expect(!again.certificateCreated && again.identity.hash == r.identity.hash && ds.resources["bundleIds"]?.count == 1)
    }

    @Test func personalTeamAndErrors() async throws {
        let (ds, s) = Self.service(personal: true)
        let bundle = try await s.registerBundleID(team: "TEAM123456", identifier: "org.example.Free", name: "Ycode org example Free", platform: .iOS)
        await #expect(throws: ProvisioningError.self) {
            try await s.enableCapability(team: "TEAM123456", bundleID: bundle, ProvisioningCapabilityRequest(type: .init(rawValue: "PUSH_NOTIFICATIONS")))
        }
        let groups = try await s.enableCapability(team: "TEAM123456", bundleID: bundle, ProvisioningCapabilityRequest(type: .init(rawValue: "APP_GROUPS")))
        #expect(groups.type.rawValue == "APP_GROUPS")
        let caps = try await s.capabilities(team: "TEAM123456", bundleID: bundle)
        #expect(caps.map(\.type.rawValue) == ["APP_GROUPS"])
        // A device registered twice answers the existing one.
        let d1 = try await s.registerDevice(team: "TEAM123456", name: "Phone", udid: "U1", platform: .iOS)
        let d2 = try await s.registerDevice(team: "TEAM123456", name: "Phone", udid: "U1", platform: .iOS)
        #expect(d1.id == d2.id && ds.resources["devices"]?.count == 1)
        // An expired session is "not authorized" for the account.
        let expired = AppleIDProvisioningService(client: DeveloperServicesClient(credentials: DeveloperServicesTests.credentials, transport: FakeNetwork(),
                                                                                 anisette: FixedAnisette(), now: { Date(timeIntervalSince1970: 2_000_000_000) }))
        do {
            _ = try await expired.teams()
            Issue.record("expected an error")
        } catch ProvisioningError.notAuthorized(let account, _) {
            #expect(account == "dev@example.com")
        }
    }

    @Test func providerListsAccountsButNeverGoesLiveInTests() throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let accounts = AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: FakeNetwork())
        try accounts.add(DeveloperServicesTests.credentials, name: "Dana Developer", teams: [DeveloperTeam(id: "FREE000001", name: "Dana Developer")])
        let provider = AppleIDAccountProvider(accounts: accounts)
        let info = try #require(provider.accounts().first)
        #expect(info.kind == AppleIDProvisioningService.accountKind && info.title == "Dana Developer")
        #expect(provider.service(for: info, environment: [:]) == nil, "a test process never gets a live Apple ID service")
        #expect(AppleIDAccountProvider.teams(of: try #require(accounts.account("dev@example.com"))).map(\.menuTitle) == ["Dana Developer (Personal Team)"])
    }

    /// What `ycode provision` and `ycodebuild` do at start-up: after registration,
    /// `ProvisioningAccounts` lists a stored Apple Account and caches its teams.
    @Test func registrationAddsStoredAppleAccounts() throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let accounts = AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: FakeNetwork())
        try accounts.add(DeveloperServicesTests.credentials, name: "Dana Developer", teams: [DeveloperTeam(id: "FREE000001", name: "Dana Developer")])
        let cache = ProvisioningTeamCache(url: dir.appendingPathComponent("teams.json"))
        // Process-wide state, put back afterwards.
        let providers = ProvisioningAccounts.providers
        let didChange = AppleIDAccounts.didChange
        let wasDone = AppleIDProvisioningRegistration.once.lock.withLock { () -> Bool in
            defer { AppleIDProvisioningRegistration.once.done = false }
            return AppleIDProvisioningRegistration.once.done
        }
        defer {
            ProvisioningAccounts.setProviders(providers)
            AppleIDAccounts.didChange = didChange
            AppleIDProvisioningRegistration.once.lock.withLock { AppleIDProvisioningRegistration.once.done = wasDone }
        }
        ProvisioningAccounts.setProviders([])   // no API keys read from this computer
        #expect(ProvisioningAccounts.accounts().isEmpty)

        AppleIDAccounts.registerProvisioning(accounts, teamCache: cache)
        AppleIDAccounts.registerProvisioning(accounts, teamCache: cache)
        let listed = ProvisioningAccounts.accounts().filter { $0.kind == AppleIDProvisioningService.accountKind }
        #expect(listed.map(\.id) == ["dev@example.com"] && listed.first?.title == "Dana Developer", "registered once, the stored account listed")
        // A test process never gets a live service, so nothing reaches Apple.
        #expect(ProvisioningAccounts.service(for: try #require(listed.first), environment: [:]) == nil)
        // Account changes now update the given team cache.
        try accounts.add(DeveloperServicesTests.credentials, name: "Dana Developer", teams: [DeveloperTeam(id: "FREE000001", name: "Dana Developer")])
        #expect(ProvisioningAccounts.cachedTeams(cache: cache).map(\.id) == ["FREE000001"])
    }
}
