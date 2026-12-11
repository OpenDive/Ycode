import Foundation
import XCTest
import YcodeCodeSigner
@testable import YcodeProvisioning
import YcodeSigning
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The engine and the App Store Connect backend against `FakeAppStoreConnect`
/// (an in-memory server with the documented JSON:API shapes). No test sends
/// a request anywhere.
final class AutomaticProvisionerTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("autoprov-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func store() -> YcodeIdentityStore {
        YcodeIdentityStore(directory: dir.appendingPathComponent("store"), keyProvider: .memory())
    }

    func service(_ fake: FakeAppStoreConnect) -> AppStoreConnectProvisioning {
        AppStoreConnectProvisioning(keyID: "ABC123DEFG", transport: fake, token: { "test-token" })
    }

    func provisioner(_ fake: FakeAppStoreConnect, keyring: any ProvisioningKeyring) -> AutomaticProvisioner {
        AutomaticProvisioner(service: service(fake), keyring: keyring, profilesDirectory: dir.appendingPathComponent("Profiles"))
    }

    func withDevice(_ fake: FakeAppStoreConnect) -> FakeAppStoreConnect {
        fake.devices = [FakeAppStoreConnect.deviceResource(id: "D1", name: "Test iPhone", udid: "00008140-000A1B2C3D4E5F60", platform: "IOS")]
        return fake
    }

    func lines(_ fake: FakeAppStoreConnect) -> [String] { fake.recordedCalls.map { "\($0.method) \($0.path)" } }

    // MARK: The whole flow

    func testFirstRunRegistersEnablesCreatesAndInstalls() async throws {
        let fake = withDevice(FakeAppStoreConnect())
        let keyring = store()
        let request = AutomaticProvisioningRequest(team: "ABCDE12345", bundleIdentifier: "com.example.Demo", targetName: "Demo",
                                                   entitlements: ["aps-environment": .string("development")])
        let result = try await provisioner(fake, keyring: keyring).provision(request)

        XCTAssertEqual(lines(fake), [
            "GET bundleIds?filter[identifier]=com.example.Demo&limit=200",
            "POST bundleIds",
            "GET bundleIds/BUNDLE1/bundleIdCapabilities",
            "POST bundleIdCapabilities",
            "GET certificates?filter[certificateType]=DEVELOPMENT,IOS_DEVELOPMENT,MAC_APP_DEVELOPMENT&limit=200",
            "POST certificates",
            "GET devices?filter[platform]=IOS&limit=200",
            "GET bundleIds/BUNDLE1/profiles?limit=200",
            "POST profiles",
        ])
        XCTAssertEqual(result.enabledCapabilities, [.pushNotifications])
        XCTAssertTrue(result.certificateCreated)
        XCTAssertTrue(result.profileCreated)
        XCTAssertEqual(result.profile.name, "Ycode Managed: iOS App Development com.example.Demo")
        XCTAssertTrue(result.profile.certificateHashes.contains(result.identity.hash))
        XCTAssertEqual(result.profile.provisionedDevices, ["00008140-000A1B2C3D4E5F60"])
        XCTAssertNotNil(result.profile.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.profile.path ?? ""))
        XCTAssertTrue(result.profile.path?.hasSuffix(".mobileprovision") ?? false)
        // The new key is in the store and signs.
        XCTAssertTrue(keyring.contains(result.identity.hash))
        XCTAssertNoThrow(try keyring.signer(for: result.identity.hash))
        // The resolver now finds an identity and profile for the request.
        let profilesPath = dir.appendingPathComponent("Profiles").path
        let env = SigningEnvironment(identities: { keyring.identities() },
                                     profiles: { ProfileStore.load(directories: [profilesPath]) })
        let r = ProvisioningResolver.resolve(SigningRequest(targetName: "Demo", identity: "Apple Development", style: .automatic,
                                                            team: "ABCDE12345", bundleIdentifier: "com.example.Demo",
                                                            projectEntitlements: ["aps-environment": .string("development")],
                                                            sdk: "iphoneos27.1"), environment: env)
        XCTAssertEqual(r.errors, [])
        XCTAssertEqual(r.profile?.uuid, result.profile.uuid)
        XCTAssertEqual(r.identityHash, result.identity.hash)

        // The request bodies have the documented shapes.
        let calls = fake.recordedCalls
        let bundleBody = try XCTUnwrap(calls[1].body)
        XCTAssertEqual(bundleBody, #"{"data":{"attributes":{"identifier":"com.example.Demo","name":"Ycode com example Demo","platform":"IOS"},"type":"bundleIds"}}"#)
        XCTAssertEqual(calls[3].body, #"{"data":{"attributes":{"capabilityType":"PUSH_NOTIFICATIONS"},"relationships":{"bundleId":{"data":{"id":"BUNDLE1","type":"bundleIds"}}},"type":"bundleIdCapabilities"}}"#)
        XCTAssertTrue(calls[5].body?.contains(#""certificateType":"DEVELOPMENT""#) ?? false)
        XCTAssertTrue(calls[5].body?.contains("-----BEGIN CERTIFICATE REQUEST-----") ?? false)
        XCTAssertTrue(calls[8].body?.contains(#""profileType":"IOS_APP_DEVELOPMENT""#) ?? false)
        XCTAssertTrue(calls[8].body?.contains(#""devices":{"data":[{"id":"D1","type":"devices"}]}"#) ?? false)
        XCTAssertTrue(calls[8].body?.contains(#""certificates":{"data":[{"id":"CERT2","type":"certificates"}]}"#) ?? false)
    }

    func testSecondRunReusesEverythingAndSendsNoWrites() async throws {
        let fake = withDevice(FakeAppStoreConnect())
        let keyring = store()
        let request = AutomaticProvisioningRequest(team: "ABCDE12345", bundleIdentifier: "com.example.Demo")
        let first = try await provisioner(fake, keyring: keyring).provision(request)
        let before = fake.recordedCalls.count
        let second = try await provisioner(fake, keyring: keyring).provision(request)
        let writes = fake.recordedCalls.dropFirst(before).filter { $0.method != "GET" }
        XCTAssertEqual(writes, [])
        XCTAssertFalse(second.certificateCreated)
        XCTAssertFalse(second.profileCreated)
        XCTAssertEqual(second.profile.uuid, first.profile.uuid)
        XCTAssertEqual(second.identity.hash, first.identity.hash)
    }

    func testCapabilityChangeRegeneratesYcodeProfile() async throws {
        let fake = withDevice(FakeAppStoreConnect())
        let keyring = store()
        _ = try await provisioner(fake, keyring: keyring).provision(AutomaticProvisioningRequest(team: "ABCDE12345", bundleIdentifier: "com.example.Demo"))
        let before = fake.recordedCalls.count
        let r = try await provisioner(fake, keyring: keyring).provision(AutomaticProvisioningRequest(
            team: "ABCDE12345", bundleIdentifier: "com.example.Demo",
            entitlements: ["com.apple.security.application-groups": .array([.string("group.com.example.Demo")])]))
        let writes = fake.recordedCalls.dropFirst(before).filter { $0.method != "GET" }.map { "\($0.method) \($0.path)" }
        XCTAssertEqual(writes, ["POST bundleIdCapabilities", "DELETE profiles/PROFILE3", "POST profiles"])
        XCTAssertEqual(r.enabledCapabilities, [.appGroups])
        XCTAssertTrue(r.profileCreated)
        XCTAssertNotNil(r.profile.entitlements["com.apple.security.application-groups"])
    }

    func testCertificateWithoutLocalKeyIsNotUsed() async throws {
        let fake = withDevice(FakeAppStoreConnect())
        let other = try SelfSignedCertificate.make(commonName: "Apple Development: Someone Else (ABCDE12345)", organizationalUnit: "ABCDE12345")
        fake.certificates = [["type": "certificates", "id": "OLD", "attributes": [
            "certificateType": "DEVELOPMENT", "name": "Apple Development: Someone Else (ABCDE12345)",
            "certificateContent": Data(other.certificate.der).base64EncodedString()]]]
        let r = try await provisioner(fake, keyring: store()).provision(AutomaticProvisioningRequest(team: "ABCDE12345", bundleIdentifier: "com.example.Demo"))
        XCTAssertTrue(r.certificateCreated)
        XCTAssertNotEqual(r.certificate.id, "OLD")
    }

    func testDistributionProfilesForEachDestination() async throws {
        for (distribution, type, devices) in [(ProvisioningDistribution.appStore, "IOS_APP_STORE", false),
                                              (.adHoc, "IOS_APP_ADHOC", true)] {
            let fake = withDevice(FakeAppStoreConnect())
            let r = try await provisioner(fake, keyring: store()).provision(AutomaticProvisioningRequest(
                team: "ABCDE12345", bundleIdentifier: "com.example.Demo", distribution: distribution))
            XCTAssertEqual(r.certificate.kind, .distribution)
            let create = try XCTUnwrap(fake.recordedCalls.last { $0.method == "POST" && $0.path == "profiles" })
            XCTAssertTrue(create.body?.contains(#""profileType":"\#(type)""#) ?? false, type)
            XCTAssertEqual(create.body?.contains(#""devices""#), devices, type)
            XCTAssertFalse(fake.recordedCalls.contains { $0.path.hasPrefix("devices") } && !devices, type)
        }
    }

    func testMacDevelopmentProfileIsAProvisionprofile() async throws {
        let fake = FakeAppStoreConnect()
        fake.devices = [FakeAppStoreConnect.deviceResource(id: "M1", name: "Mac", udid: "00006000-000000000000001E", platform: "MAC_OS")]
        let r = try await provisioner(fake, keyring: store()).provision(AutomaticProvisioningRequest(
            team: "ABCDE12345", bundleIdentifier: "com.example.MacApp", platform: .macOS))
        XCTAssertTrue(r.profile.path?.hasSuffix(".provisionprofile") ?? false)
        XCTAssertEqual(fake.recordedCalls[1].body?.contains(#""platform":"MAC_OS""#), true)
    }

    // MARK: Errors

    func testNoDevices() async {
        do {
            _ = try await provisioner(FakeAppStoreConnect(), keyring: store()).provision(
                AutomaticProvisioningRequest(team: "ABCDE12345", bundleIdentifier: "com.example.Demo"))
            XCTFail("expected an error")
        } catch let e as ProvisioningError {
            XCTAssertEqual(e, .noDevices(team: "ABCDE12345"))
            XCTAssertTrue(e.description.hasPrefix("Your team has no devices from which to generate a provisioning profile."))
        } catch { XCTFail("\(error)") }
    }

    func testRegisteringDevicesFirst() async throws {
        let fake = FakeAppStoreConnect()
        let r = try await provisioner(fake, keyring: store()).provision(AutomaticProvisioningRequest(
            team: "ABCDE12345", bundleIdentifier: "com.example.Demo",
            registerDevices: [.init(name: "Jane's iPhone", udid: "00008140-0011223344556677")]))
        XCTAssertEqual(r.profile.provisionedDevices, ["00008140-0011223344556677"])
        XCTAssertTrue(fake.recordedCalls.contains { $0.method == "POST" && $0.path == "devices" })
    }

    func testHTTPErrorsMapToProvisioningErrors() async {
        let cases: [(String, Int, ProvisioningError)] = [
            ("GET bundleIds", 401, .notAuthorized(account: "ABC123DEFG", detail: "Provide a properly configured and signed bearer token")),
            ("GET bundleIds", 403, .forbidden(detail: "Provide a properly configured and signed bearer token")),
            ("POST bundleIds", 409, .bundleIDUnavailable(identifier: "com.example.Demo", detail: "Provide a properly configured and signed bearer token")),
            ("POST certificates", 409, .certificateLimit(kind: .development, detail: "Provide a properly configured and signed bearer token")),
        ]
        for (key, status, expected) in cases {
            let fake = withDevice(FakeAppStoreConnect())
            fake.failures[key] = (status, "Provide a properly configured and signed bearer token")
            do {
                _ = try await provisioner(fake, keyring: store()).provision(AutomaticProvisioningRequest(team: "ABCDE12345", bundleIdentifier: "com.example.Demo"))
                XCTFail("expected \(expected)")
            } catch let e as ProvisioningError {
                XCTAssertEqual(e, expected)
            } catch { XCTFail("\(error)") }
        }
    }

    func testInHouseHasNoMacProfileType() {
        XCTAssertNil(ProvisioningProfileType(platform: .macOS, distribution: .inHouse))
        XCTAssertNil(ProvisioningProfileType(platform: .iOS, distribution: .developerID))
        XCTAssertEqual(ProvisioningProfileType(platform: .tvOS, distribution: .adHoc)?.rawValue, "TVOS_APP_ADHOC")
        XCTAssertEqual(ProvisioningProfileType(platform: .macCatalyst, distribution: .developerID)?.rawValue, "MAC_CATALYST_APP_DIRECT")
        XCTAssertEqual(ProvisioningProfileType(rawValue: "MAC_CATALYST_APP_STORE").platform, .macCatalyst)
        XCTAssertEqual(ProvisioningProfileType(rawValue: "MAC_APP_STORE").platform, .macOS)
        XCTAssertEqual(ProvisioningProfileType(rawValue: "IOS_APP_INHOUSE").distribution, .inHouse)
        XCTAssertEqual(ProvisioningDistribution(exportMethod: "release-testing"), .adHoc)
        XCTAssertEqual(ProvisioningDistribution(exportMethod: "app-store-connect"), .appStore)
    }

    // MARK: Pieces

    func testCertificateSigningRequest() throws {
        let csr = try CertificateSigningRequest.make(commonName: "Ycode Apple Development", emailAddress: "dev@example.com")
        XCTAssertTrue(csr.verifies())
        XCTAssertTrue(csr.pem.hasPrefix("-----BEGIN CERTIFICATE REQUEST-----\n"))
        XCTAssertTrue(csr.pem.split(separator: "\n").dropFirst().dropLast().allSatisfy { $0.count <= 64 })
        let top = try ASN1Node([UInt8](csr.der))
        XCTAssertEqual(top.children.count, 3)
        XCTAssertEqual(top.children[1].children.first?.oid, "1.2.840.113549.1.1.11")
        let info = top.children[0]
        XCTAssertEqual(info.children[0].intValue, 0)
        XCTAssertEqual(info.children[3].tag, 0xA0)
        if case .rsa(let k) = csr.privateKey { XCTAssertEqual(k.keySizeInBits, 2048) } else { XCTFail("RSA expected") }
    }

    func testCapabilitiesFromEntitlements() {
        let caps = CapabilityEntitlements.required(by: [
            "aps-environment": .string("production"),
            "com.apple.developer.icloud-services": .array([.string("CloudKit")]),
            "com.apple.developer.icloud-container-identifiers": .array([.string("iCloud.com.example")]),
            "com.apple.developer.default-data-protection": .string("NSFileProtectionCompleteUnlessOpen"),
            "get-task-allow": .bool(true),
            "keychain-access-groups": .array([.string("$(AppIdentifierPrefix)com.example")]),
            "com.apple.developer.healthkit": .bool(false),
        ])
        XCTAssertEqual(caps.map(\.type.rawValue), ["DATA_PROTECTION", "ICLOUD", "PUSH_NOTIFICATIONS"])
        XCTAssertEqual(caps[0].settings, [ProvisioningCapabilitySetting(key: "DATA_PROTECTION_PERMISSION_LEVEL", options: ["PROTECTED_UNLESS_OPEN"])])
        XCTAssertEqual(caps[1].settings, [ProvisioningCapabilitySetting(key: "ICLOUD_VERSION", options: ["XCODE_6"])])
        // macOS app groups named with the team prefix need no capability.
        XCTAssertEqual(CapabilityEntitlements.required(by: ["com.apple.security.application-groups": .array([.string("ABCDE12345.shared")])],
                                                       platform: .macOS), [])
    }

    func testTeamsFromAProfileThenACertificate() async throws {
        let fake = withDevice(FakeAppStoreConnect(team: ("TEAM123456", "Example Inc.")))
        let svc = service(fake)
        let none = try await svc.teams()
        XCTAssertEqual(none, [])
        _ = try await provisioner(fake, keyring: store()).provision(AutomaticProvisioningRequest(team: "TEAM123456", bundleIdentifier: "com.example.Demo"))
        let fromProfile = try await svc.teams()
        XCTAssertEqual(fromProfile, [ProvisioningTeam(id: "TEAM123456", name: "Example Inc.", accountID: "ABC123DEFG")])
        fake.profiles = []
        let fromCertificate = try await svc.teams()
        XCTAssertEqual(fromCertificate.map(\.id), ["TEAM123456"])
    }

    func testAppIDNamesHaveOnlyLettersDigitsAndSpaces() {
        XCTAssertEqual(ProvisioningTexts.appIDName("com.example-co.My_App2"), "Ycode com example co My App2")
    }

    func testLiveTransportRefusesInTests() async throws {
        let live = LiveAppStoreConnectTransport()
        do {
            _ = try await live.send(URLRequest(url: AppStoreConnectProvisioning.baseURL.appendingPathComponent("bundleIds")))
            XCTFail("a test must never send a live request")
        } catch let e as ProvisioningError {
            guard case .transport = e else { return XCTFail("\(e)") }
        }
        XCTAssertTrue(ProvisioningNetwork.isOffline(environment: [:]))
    }

    func testDryRunPrintsEveryRequestAndSendsNothing() async throws {
        final class Lines: @unchecked Sendable { var all: [String] = []; let lock = NSLock() }
        let printed = Lines()
        let transport = ProvisioningNetwork.transport(environment: ["YCODE_PROVISIONING_TRANSPORT": "dry-run"]) { line in
            printed.lock.withLock { printed.all.append(line) }
        }
        XCTAssertTrue(transport is FakeAppStoreConnect)
        let svc = AppStoreConnectProvisioning(keyID: "ABC123DEFG", transport: transport, token: { "unused" })
        let r = try await AutomaticProvisioner(service: svc, keyring: store(), profilesDirectory: dir.appendingPathComponent("P"))
            .provision(AutomaticProvisioningRequest(team: "DRYRUN0000", bundleIdentifier: "com.example.Dry"))
        XCTAssertTrue(r.profileCreated)
        XCTAssertEqual(printed.all.first, "GET bundleIds?filter[identifier]=com.example.Dry&limit=200")
        XCTAssertTrue(printed.all.contains { $0.hasPrefix("POST profiles {") })
        XCTAssertFalse(printed.all.joined().contains("unused"))
    }
}
