import Crypto
import Foundation
import Testing
@testable import YcodeAppleID
import YcodeCodeSigner
import YcodeSigning

/// The big integer under SRP.
@Suite struct BigUIntTests {
    @Test func arithmetic() throws {
        let a = try #require(BigUInt(hex: "FFFFFFFFFFFFFFFFFFFFFFFF"))
        #expect((a + BigUInt(1)).description == "01000000000000000000000000")
        #expect(((a + BigUInt(1)) - BigUInt(1)) == a)
        #expect((a * a).description == "FFFFFFFFFFFFFFFFFFFFFFFE000000000000000000000001")
        let n = try #require(BigUInt(hex: "123456789ABCDEF0123456789ABCDEF0123456789"))
        let d = try #require(BigUInt(hex: "FEDCBA9876543210FEDC"))
        let (q, r) = n.quotientAndRemainder(dividingBy: d)
        #expect(q * d + r == n && r < d)
        #expect(BigUInt(bytes: [0, 0, 1, 2]).bytes == [1, 2] && BigUInt().bytes.isEmpty)
        #expect(BigUInt(5).bytes(padded: 4) == [0, 0, 0, 5])
        // 3^200 mod 1000007 = 959082 (Python: pow(3, 200, 1000007))
        #expect(BigUInt(3).power(BigUInt(200), modulus: BigUInt(1_000_007)) == BigUInt(959_082))
    }

    @Test func divisionMatchesMultiplication() {
        for seed in 1...40 {
            let a = BigUInt(bytes: (0..<(seed * 3 + 9)).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ seed &* 11) })
            let b = BigUInt(bytes: (0..<(seed % 7 + 5)).map { UInt8(truncatingIfNeeded: $0 &* 91 &+ seed &* 5 &+ 1) })
            guard !b.isZero else { continue }
            let (q, r) = a.quotientAndRemainder(dividingBy: b)
            #expect(q * b + r == a && r < b, "seed \(seed)")
        }
    }
}

/// RFC 5054 Appendix B: the SRP-6a steps with the 1024-bit group and SHA-1.
@Suite struct SRPVectorTests {
    static let srp = SRP6a(N: BigUInt(hex: """
        EEAF0AB9 ADB38DD6 9C33F80A FA8FC5E8 60726187 75FF3C0B 9EA2314C 9C256576 D674DF74 96EA81D3 383B4813 D692C6E0 E0D5D8E2 50B98BE4
        8E495C1D 6089DAD1 5DC7D7B4 6154D6B6 CE8EF4AD 69B15D49 82559B29 7BCF1885 C529F566 660E57EC 68EDBC3C 05726CC0 2FD4CBF4 976EAA9A
        FD5138FE 8376435B 9FC61D2F C0EB06E3
        """)!, g: BigUInt(2), hash: { Array(Insecure.SHA1.hash(data: $0)) })

    static func hex(_ s: String) -> BigUInt { BigUInt(hex: s)! }

    @Test func rfc5054() {
        let srp = Self.srp
        let salt = Self.hex("BEB25379 D1A8581E B5A72767 3A2441EE").bytes
        #expect(srp.k == Self.hex("7556AA04 5AEF2CDD 07ABAF0F 665C3E81 8913186F"))
        let x = BigUInt(bytes: srp.H(salt, srp.H(Array("alice:password123".utf8))))
        #expect(x == Self.hex("94B7555A ABE9127C C58CCF49 93DB6CF8 4D16C124"))
        let v = srp.verifier(x: x)
        #expect(v == Self.hex("""
            7E273DE8 696FFC4F 4E337D05 B4B375BE B0DDE156 9E8FA00A 9886D812 9BADA1F1 822223CA 1A605B53 0E379BA4 729FDC59 F105B478 7E5186F5
            C671085A 1447B52A 48CF1970 B4FB6F84 00BBF4CE BFBB1681 52E08AB5 EA53D15C 1AFF87B2 B9DA6E04 E058AD51 CC72BFC9 033B564E 26480D78
            E955A5E2 9E7AB245 DB2BE315 E2099AFB
            """))
        let a = Self.hex("60975527 035CF2AD 1989806F 0407210B C81EDC04 E2762A56 AFD529DD DA2D4393")
        let b = Self.hex("E487CB59 D31AC550 471E81F0 0F6928E0 1DDA08E9 74A004F4 9E61F5D1 05284D20")
        let A = srp.A(a: a), B = srp.B(b: b, v: v)
        #expect(A == Self.hex("""
            61D5E490 F6F1B795 47B0704C 436F523D D0E560F0 C64115BB 72557EC4 4352E890 3211C046 92272D8B 2D1A5358 A2CF1B6E 0BFCF99F 921530EC
            8E393561 79EAE45E 42BA92AE ACED8251 71E1E8B9 AF6D9C03 E1327F44 BE087EF0 6530E69F 66615261 EEF54073 CA11CF58 58F0EDFD FE15EFEA
            B349EF5D 76988A36 72FAC47B 0769447B
            """))
        #expect(B == Self.hex("""
            BD0C6151 2C692C0C B6D041FA 01BB152D 4916A1E7 7AF46AE1 05393011 BAF38964 DC46A067 0DD125B9 5A981652 236F99D9 B681CBF8 7837EC99
            6C6DA044 53728610 D0C6DDB5 8B318885 D7D82C7F 8DEB75CE 7BD4FBAA 37089E6F 9C6059F3 88838E7A 00030B33 1EB76840 910440B1 B27AAEAE
            EB4012B7 D7665238 A8E3FB00 4B117B58
            """))
        let u = srp.u(A: A, B: B)
        #expect(u == Self.hex("CE38B959 3487DA98 554ED47D 70A7AE5F 462EF019"))
        let premaster = Self.hex("""
            B0DC82BA BCF30674 AE450C02 87745E79 90A3381F 63B387AA F271A10D 233861E3 59B48220 F7C4693C 9AE12B0A 6F67809F 0876E2D0 13800D6C
            41BB59B6 D5979B5C 00A172B4 A2A5903A 0BDCAF8A 709585EB 2AFAFA8F 3499B200 210DCC1F 10EB3394 3CD67FC8 8A2F39A4 BE5BEC4E C0A3212D
            C346D7E4 74B29EDE 8A469FFE CA686E5A
            """)
        #expect(srp.clientSecret(B: B, a: a, x: x, u: u) == premaster)
        #expect(srp.serverSecret(A: A, b: b, v: v, u: u) == premaster)
    }

    /// The 2048-bit group: client and server reach the same secret.
    @Test func group2048Agrees() {
        let srp = SRP6a.grandSlam
        #expect(srp.N.bitWidth == 2048)
        let x = BigUInt(bytes: Array(SHA256.hash(data: Data("x".utf8)))), v = srp.verifier(x: x)
        let a = BigUInt(bytes: Array(SHA256.hash(data: Data("a".utf8)))), b = BigUInt(bytes: Array(SHA256.hash(data: Data("b".utf8))))
        let A = srp.A(a: a), B = srp.B(b: b, v: v), u = srp.u(A: A, B: B)
        #expect(srp.clientSecret(B: B, a: a, x: x, u: u) == srp.serverSecret(A: A, b: b, v: v, u: u))
    }

    @Test func passkeyProtocols() throws {
        let salt = Data([1, 2, 3, 4])
        let s2k = try GrandSlamSRPClient.passkey(password: "pw", salt: salt, iterations: 10, protocol: .s2k)
        let fo = try GrandSlamSRPClient.passkey(password: "pw", salt: salt, iterations: 10, protocol: .s2k_fo)
        #expect(s2k.count == 32 && fo.count == 32 && s2k != fo)
        // s2k_fo derives from the lower-case hex of SHA-256(password).
        let hexInput = Array(SHA256.hash(data: Data("pw".utf8)).map { String(format: "%02x", $0) }.joined().utf8)
        let direct = try KDFCheck.pbkdf2(hexInput, salt: salt, rounds: 10)
        #expect(fo == direct)
    }
}

import _CryptoExtras
enum KDFCheck {
    static func pbkdf2(_ input: [UInt8], salt: Data, rounds: Int) throws -> [UInt8] {
        try KDF.Insecure.PBKDF2.deriveKey(from: input, salt: salt, using: .sha256, outputByteCount: 32, unsafeUncheckedRounds: rounds)
            .withUnsafeBytes { Array($0) }
    }
}

/// The sign-in against a fake GrandSlam (no network).
@Suite struct AppleIDSignInTests {
    static func setup(_ factor: FakeGrandSlam.SecondFactor = .none, proto: GrandSlamPasswordProtocol = .s2k) -> (FakeNetwork, FakeGrandSlam, GrandSlamClient) {
        let net = FakeNetwork()
        let gs = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", proto: proto, secondFactor: factor)
        net.grandSlam = gs
        return (net, gs, GrandSlamClient(transport: net, anisette: FixedAnisette()))
    }

    @Test(arguments: [GrandSlamPasswordProtocol.s2k, .s2k_fo]) func signsInWithoutSecondFactor(_ proto: GrandSlamPasswordProtocol) async throws {
        let (net, gs, client) = Self.setup(proto: proto)
        let s = AppleIDSignIn(appleID: "  Dev@Example.com ", password: "correct horse", client: client)
        let step = try await s.start()
        #expect(step == .signedIn(AppleIDCredentials(appleID: "dev@example.com", adsid: "000123-08-abcdef", token: "XCODE-TOKEN", expiry: gs.tokenExpiry)))
        let held1 = await s.holdsPassword
        #expect(!held1)
        // Nothing but the SRP proof leaves: the password is in no request.
        #expect(!net.requests.contains { String(decoding: $0.body, as: UTF8.self).contains("correct horse") })
        #expect(net.requests.allSatisfy { $0.url.host == "gsa.apple.com" })
        #expect(net.requests.map(\.url.path) == ["/grandslam/GsService2/lookup", "/grandslam/GsService2", "/grandslam/GsService2", "/grandslam/GsService2"])
    }

    @Test func wrongPassword() async throws {
        let (_, _, client) = Self.setup()
        let s = AppleIDSignIn(appleID: "dev@example.com", password: "wrong", client: client)
        await #expect(throws: GrandSlamError.self) { try await s.start() }
        let held1 = await s.holdsPassword
        #expect(!held1)
        do { _ = try await AppleIDSignIn(appleID: "dev@example.com", password: "wrong", client: client).start() } catch let e as GrandSlamError {
            #expect(e.description.hasPrefix("Your Apple Account or password was incorrect."))
        }
    }

    @Test func trustedDeviceCode() async throws {
        let (net, gs, client) = Self.setup(.trustedDevice)
        let s = AppleIDSignIn(appleID: "dev@example.com", password: "correct horse", client: client)
        let got1 = try await s.start()
        #expect(got1 == .needsCode(.trustedDevice))
        let held1 = await s.holdsPassword
        #expect(gs.codesRequested == ["trusted"] && held1)
        await #expect(throws: GrandSlamError.incorrectCode) { try await s.submit(code: "000000") }
        let held2 = await s.holdsPassword
        #expect(held2 == true)
        let step = try await s.submit(code: "123 456")
        guard case .signedIn(let c) = step else { Issue.record("not signed in: \(step)"); return }
        let held3 = await s.holdsPassword
        #expect(c.token == "XCODE-TOKEN" && !held3)
        let validate = try #require(net.requests.last { $0.url.path.hasSuffix("/validate") })
        #expect(validate.headers["security-code"] == "123456" && validate.headers["X-Apple-Identity-Token"] != nil)
        #expect(validate.headers["X-Apple-App-Info"] == AppleIDClientIdentity.xcodeAppToken && validate.headers["X-Apple-I-MD"] == "T1RQ")
    }

    @Test func textMessageCode() async throws {
        let (net, gs, client) = Self.setup(.textMessage)
        let s = AppleIDSignIn(appleID: "dev@example.com", password: "correct horse", client: client)
        let got1 = try await s.start()
        #expect(got1 == .needsCode(.textMessage))
        #expect(gs.codesRequested == ["list", "sms"])
        guard case .signedIn = try await s.submit(code: "123456") else { Issue.record("not signed in"); return }
        let check = try #require(net.requests.last { $0.url.path == "/auth/verify/phone/securitycode" })
        let body = try JSONSerialization.jsonObject(with: check.body) as? [String: Any]
        #expect((body?["phoneNumber"] as? [String: Any])?["id"] as? Int == 1 && body?["mode"] as? String == "sms")
    }

    @Test func switchToTextMessage() async throws {
        let (_, gs, client) = Self.setup(.trustedDevice)
        let s = AppleIDSignIn(appleID: "dev@example.com", password: "correct horse", client: client)
        _ = try await s.start()
        let got1 = try await s.sendTextMessage()
        #expect(got1 == .needsCode(.textMessage))
        #expect(gs.codesRequested == ["trusted", "list", "sms"])
        guard case .signedIn = try await s.submit(code: "123456") else { Issue.record("not signed in"); return }
    }

    @Test func cancelDropsPassword() async throws {
        let (_, _, client) = Self.setup(.trustedDevice)
        let s = AppleIDSignIn(appleID: "dev@example.com", password: "correct horse", client: client)
        _ = try await s.start()
        await s.cancel()
        let held1 = await s.holdsPassword
        #expect(!held1)
        await #expect(throws: GrandSlamError.self) { try await s.submit(code: "123456") }
    }

    @Test func appTokenEnvelope() throws {
        let sk = Data(repeating: 7, count: 32)
        let sealed = try AppTokens.seal(Data("hello".utf8), sk: sk, nonce: Array(repeating: 1, count: 16))
        #expect(sealed.prefix(3) == Data("XYZ".utf8) && sealed.count == 3 + 16 + 5 + 16)
        #expect(try AppTokens.open(sealed, sk: sk) == Data("hello".utf8))
        var tampered = sealed
        tampered[20] ^= 1
        #expect(throws: (any Error).self) { try AppTokens.open(tampered, sk: sk) }
    }
}

/// The anisette server's v3 protocol and the platform rules.
@Suite struct AnisetteTests {
    @Test func provisionsOnceThenAsksForHeaders() async throws {
        let net = FakeNetwork()
        let server = FakeAnisetteServer()
        net.anisetteServer = server
        net.grandSlam = FakeGrandSlam(appleID: "x", password: "y")
        let state = MemoryAnisetteState()
        let p = RemoteAnisetteProvider(server: URL(string: "https://anisette.test")!, transport: net, sockets: net, state: state,
                                       now: { Date(timeIntervalSince1970: 1_800_000_000) })
        let a = try await p.anisette()
        #expect(server.provisioned && server.messages.count == 3)
        #expect(server.messages[0].contains("identifier") && server.messages[1].contains(Data("SPIM".utf8).base64EncodedString()))
        #expect(server.messages[2].contains(Data("PTM".utf8).base64EncodedString()))
        let h = a.headers
        #expect(h["X-Apple-I-MD-M"] == Data("MID".utf8).base64EncodedString() && h["X-Apple-I-MD"] == Data("OTP1".utf8).base64EncodedString())
        #expect(h["X-Apple-I-MD-RINFO"] == "17106176" && h["X-Apple-I-Client-Time"] == "2027-01-15T08:00:00Z")
        let saved = try #require(state.load())
        #expect(h["X-Apple-I-MD-LU"] == saved.localUserID && saved.localUserID.count == 64 && h["X-Mme-Device-Id"] == saved.localUserUID.uuidString)
        #expect(saved.adiPb == Data("ADI-PB".utf8) && saved.routingInfo == 17_106_176)
        // A second request needs no provisioning.
        let b = try await p.anisette()
        #expect(b.headers["X-Apple-I-MD"] == Data("OTP2".utf8).base64EncodedString() && server.messages.count == 3)
        let mid = net.requests.filter { $0.url.path.contains("MidService") }
        #expect(mid.count == 2 && mid.allSatisfy { $0.headers["X-Apple-I-MD-LU"] == saved.localUserID })
        await p.reset()
        #expect(state.load() == nil)
    }

    @Test func serverSetting() {
        #expect(AnisetteServerSetting(address: "", acknowledged: true).problem != nil)
        #expect(AnisetteServerSetting(address: "ftp://x", acknowledged: true).problem != nil)
        #expect(AnisetteServerSetting(address: "http://anisette.example.com", acknowledged: true).problem?.contains("https") == true)
        #expect(AnisetteServerSetting(address: "https://anisette.example.com", acknowledged: false).problem?.contains("third party") == true)
        #expect(AnisetteServerSetting(address: "http://localhost:6969", acknowledged: true).isUsable)
        #expect(AnisetteServerSetting(address: " https://anisette.example.com ", acknowledged: true).isUsable)
    }

    @Test func offByDefaultAndPlatformRule() async throws {
        let p = AnisetteSetup.provider(server: nil, state: MemoryAnisetteState(), transport: FakeNetwork())
        let reason = try #require(p as? UnavailableAnisette).reason
        // Off by default on macOS and Linux alike: no server, no sign-in.
        #expect(AnisetteSetup.serverAllowed && reason == AnisetteSetup.needsServer)
        let unacknowledged = AnisetteSetup.provider(server: AnisetteServerSetting(address: "https://anisette.test", acknowledged: false),
                                                    state: MemoryAnisetteState(), transport: FakeNetwork())
        #expect(unacknowledged is UnavailableAnisette)
        let on = AnisetteSetup.provider(server: AnisetteServerSetting(address: "https://anisette.test", acknowledged: true),
                                        state: MemoryAnisetteState(), transport: FakeNetwork())
        #expect(on is RemoteAnisetteProvider)
        await #expect(throws: AnisetteError.self) { try await p.anisette() }
    }
}

/// Developer services with an Apple Account's token.
@Suite struct DeveloperServicesTests {
    static let credentials = AppleIDCredentials(appleID: "dev@example.com", adsid: "000123-08-abcdef", token: "XCODE-TOKEN",
                                                expiry: Date(timeIntervalSince1970: 1_900_000_000))

    static func client() -> (FakeNetwork, FakeDeveloperServices, DeveloperServicesClient) {
        let net = FakeNetwork()
        let ds = FakeDeveloperServices()
        net.developer = ds
        return (net, ds, DeveloperServicesClient(credentials: credentials, transport: net, anisette: FixedAnisette(),
                                                  now: { Date(timeIntervalSince1970: 1_800_000_000) }))
    }

    @Test func teamsAndDeveloper() async throws {
        let (net, ds, c) = Self.client()
        ds.teams.append(["teamId": "FREE000001", "name": "Dana Developer (Personal Team)", "status": "active", "memberships": [[String: Any]]()])
        let teams = try await c.teams()
        #expect(teams.map(\.id) == ["TEAM123456", "FREE000001"] && teams.map(\.isPersonal) == [false, true])
        #expect(teams.map(\.roleText) == ["Apple Developer Program", "Personal Team"])
        let got1 = try await c.developer().fullName
        #expect(got1 == "Dana Developer")
        let r = try #require(net.requests.first)
        #expect(r.url.absoluteString == "https://developerservices2.apple.com/services/QH65B2/listTeams.action?clientId=XABBG36SBA")
        #expect(r.headers["User-Agent"] == "Xcode" && r.headers["X-Xcode-Version"] == AppleIDClientIdentity.xcodeVersion)
        let body = try PropertyListSerialization.propertyList(from: r.body, format: nil) as? [String: Any]
        #expect(body?["protocolVersion"] as? String == "QH65B2" && body?["requestId"] != nil)
    }

    @Test func v1RequestsAreRewritten() throws {
        let (_, _, c) = Self.client()
        let get = try c.team("TEAM123456").request("GET", "bundleIds", query: [URLQueryItem(name: "filter[identifier]", value: "org.example.App")])
        #expect(get.httpMethod == "POST" && get.value(forHTTPHeaderField: "X-HTTP-Method-Override") == "GET")
        #expect(get.url?.absoluteString == "https://developerservices2.apple.com/services/v1/bundleIds")
        let q = (try JSONSerialization.jsonObject(with: get.httpBody!) as? [String: String])?["urlEncodedQueryParams"]
        #expect(q == "filter%5Bidentifier%5D=org.example.App&teamId=TEAM123456")
        let post = try c.team("TEAM123456").request("POST", "devices", body: ["data": ["type": "devices", "attributes": ["udid": "U"]]])
        let data = (try JSONSerialization.jsonObject(with: post.httpBody!) as? [String: Any])?["data"] as? [String: Any]
        #expect((data?["attributes"] as? [String: Any])?["teamId"] as? String == "TEAM123456" && post.value(forHTTPHeaderField: "X-HTTP-Method-Override") == nil)
    }

    @Test func pagesAndExpiry() async throws {
        let (_, ds, c) = Self.client()
        ds.pageSize = 2
        for i in 0..<5 { ds.resources["devices", default: []].append(["type": "devices", "id": "D\(i)", "attributes": ["udid": "U\(i)", "status": "ENABLED"]]) }
        let got1 = try await c.team("TEAM123456").list("devices").map(\.id)
        #expect(got1 == ["D0", "D1", "D2", "D3", "D4"])
        let expired = DeveloperServicesClient(credentials: Self.credentials, transport: FakeNetwork(), anisette: FixedAnisette(),
                                              now: { Date(timeIntervalSince1970: 2_000_000_000) })
        await #expect(throws: DeveloperServicesError.sessionExpired) { try await expired.teams() }
    }
}

/// Automatic provisioning against the fake developer services.
@Suite(.serialized) struct AppleIDProvisioningTests {
    static func scratch() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-appleid-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    @Test func provisionsAnApp() async throws {
        let (_, ds, c) = DeveloperServicesTests.client()
        let dir = Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = YcodeIdentityStore(directory: dir.appendingPathComponent("Signing"), keyProvider: .memory())
        let p = AppleIDProvisioner(client: c, identities: store, profileDirectory: dir.appendingPathComponent("Profiles"))
        let team = DeveloperTeam(id: "TEAM123456", name: "Example Team", memberships: ["Apple Developer Program"])
        let request = AppleIDProvisioningRequest(teamID: team.id, bundleIdentifier: "org.example.App", platform: .iOS,
                                                 entitlements: ["com.apple.security.application-groups": .array([.string("group.org.example")]),
                                                                "aps-environment": .string("development"), "get-task-allow": .bool(true)],
                                                 devices: [(udid: "00008140-000A1B2C3D4E", name: "Dana's iPhone")])
        let result = try await p.provision(request, team: team)
        #expect(result.skippedCapabilities.isEmpty && result.identity.team == "TEAM123456")
        #expect(store.identities().map(\.hash) == [result.identity.hash])
        #expect(try store.signer(for: result.identity.hash).certificate.organizationalUnit == "TEAM123456")
        let profile = try ProvisioningProfile(propertyList: Data(contentsOf: result.profile))
        #expect(profile.uuid == result.profileUUID && result.profile.pathExtension == "mobileprovision")
        #expect(ds.resources["bundleIds"]?.count == 1 && Set((ds.resources["bundleIdCapabilities"] ?? []).compactMap {
            ($0["attributes"] as? [String: Any])?["capabilityType"] as? String
        }) == ["APP_GROUPS", "PUSH_NOTIFICATIONS"])
        let made = try #require(ds.resources["profiles"]?.first)
        #expect((made["devices"] as? [String])?.count == 1 && (made["certificates"] as? [String])?.count == 1)

        // Again: the same certificate, the device and App ID reused, the profile replaced.
        let again = try await p.provision(request, team: team)
        #expect(again.identity.hash == result.identity.hash && ds.resources["certificates"]?.count == 1)
        #expect(ds.resources["bundleIds"]?.count == 1 && ds.resources["devices"]?.count == 1 && ds.resources["profiles"]?.count == 1)
        #expect(ds.resources["bundleIdCapabilities"]?.count == 2)
    }

    @Test func personalTeamSkipsPaidCapabilitiesAndAsksBeforeRevoking() async throws {
        let (_, ds, c) = DeveloperServicesTests.client()
        let dir = Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        ds.resources["certificates"] = [["type": "certificates", "id": "OLD", "attributes": ["certificateType": "DEVELOPMENT", "name": "Old Mac",
                                                                                             "serialNumber": "01"]]]
        let store = YcodeIdentityStore(directory: dir.appendingPathComponent("Signing"), keyProvider: .memory())
        let team = DeveloperTeam(id: "TEAM123456", name: "Dana (Personal Team)")
        let request = AppleIDProvisioningRequest(teamID: team.id, bundleIdentifier: "org.example.Free",
                                                 entitlements: ["aps-environment": .string("development"),
                                                                "com.apple.security.application-groups": .array([])])
        let declined = AppleIDProvisioner(client: c, identities: store, profileDirectory: dir)
        await #expect(throws: AppleIDProvisioningError.revocationDeclined) { try await declined.provision(request, team: team) }
        let asked = NamesBox()
        let p = AppleIDProvisioner(client: c, identities: store, profileDirectory: dir) { names in asked.set(names); return true }
        let result = try await p.provision(request, team: team)
        #expect(asked.names == ["Old Mac"] && result.skippedCapabilities == ["PUSH_NOTIFICATIONS"])
        #expect(ds.resources["certificates"]?.map { $0["id"] as? String } != ["OLD"])
    }

    @Test func capabilityTable() {
        let caps = AppleIDCapability.required(by: ["com.apple.developer.default-data-protection": .string("NSFileProtectionCompleteUnlessOpen"),
                                                   "com.apple.developer.healthkit": .bool(true), "keychain-access-groups": .array([])])
        #expect(caps.map(\.type) == ["DATA_PROTECTION", "HEALTHKIT"] && caps.allSatisfy(\.free))
        let settings = caps[0].settings?.first
        #expect(settings?["key"] as? String == "DATA_PROTECTION_PERMISSION_LEVEL")
        #expect((settings?["options"] as? [[String: String]])?.first?["key"] == "PROTECTED_UNLESS_OPEN")
        #expect(AppleIDPlatform(sdk: "iphoneos27.0") == .iOS && AppleIDPlatform(sdk: "macosx") == .macOS && AppleIDPlatform(sdk: "appletvos") == .tvOS)
    }
}

final class NamesBox: @unchecked Sendable {
    let lock = NSLock()
    var names: [String] = []
    func set(_ n: [String]) { lock.withLock { names = n } }
}

/// The account list and its secrets.
@Suite(.serialized) struct AppleIDAccountsTests {
    @Test func storesTokensNotPasswords() async throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let net = FakeNetwork()
        net.developer = FakeDeveloperServices()
        let secrets = MemorySecretStore()
        let accounts = AppleIDAccounts(directory: dir, secrets: secrets, transport: net)
        #expect(accounts.accounts().isEmpty && accounts.anisetteServer == nil)
        try accounts.add(DeveloperServicesTests.credentials, name: "Dana Developer", teams: [DeveloperTeam(id: "TEAM123456", name: "Example Team")])
        #expect(accounts.accounts().map(\.appleID) == ["dev@example.com"] && accounts.credentials("Dev@Example.com")?.token == "XCODE-TOKEN")
        let file = try String(contentsOf: dir.appendingPathComponent(AppleIDAccounts.fileName), encoding: .utf8)
        #expect(!file.contains("XCODE-TOKEN") && file.contains("Example Team"))
        #expect(secrets.keys == ["account:dev@example.com"])
        try accounts.remove("dev@example.com")
        #expect(accounts.accounts().isEmpty && secrets.keys.isEmpty)
    }

    @Test func sealedSecretsOnDisk() throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SealedSecretStore(directory: dir, keyProvider: .memory())
        try store.write("account:x", Data("TOKEN-VALUE".utf8))
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(files.count == 1 && files[0].hasSuffix(".sealed"))
        let raw = try Data(contentsOf: dir.appendingPathComponent(files[0]))
        #expect(!String(decoding: raw, as: UTF8.self).contains("TOKEN-VALUE"))
        #expect(try store.read("account:x") == Data("TOKEN-VALUE".utf8))
        let attrs = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(files[0]).path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        try store.write("account:x", nil)
        #expect(try store.read("account:x") == nil)
    }

    @Test func anisetteServerChangeForgetsProvisioning() throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let accounts = AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: FakeNetwork())
        try accounts.setAnisetteServer(AnisetteServerSetting(address: "https://anisette.test", acknowledged: true))
        accounts.anisetteState.save(AnisetteProvisioning(adiPb: Data([1]), server: "https://anisette.test"))
        try accounts.setAnisetteServer(AnisetteServerSetting(address: "https://other.test", acknowledged: true))
        #expect(accounts.anisetteState.load() == nil && accounts.anisetteServer?.address == "https://other.test")
    }
}

/// The sheet model both IDEs drive.
@MainActor @Suite(.serialized) struct AppleIDSignInModelTests {
    @Test func chooserAndChecks() {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = AppleIDSignInModel(accounts: AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: FakeNetwork()))
        #expect(m.stage == .chooseKind)
        m.kind = .apiKey
        #expect(!m.chooseKind() && m.stage == .chooseKind)
        m.kind = .appleAccount
        #expect(m.chooseKind() && m.stage == .credentials)
        #expect(m.showsServer && m.unavailableReason == nil && m.credentialsProblem == "Enter your Apple Account.")
        m.appleID = "dev@example.com"
        m.password = "pw"
        // The macOS-based server is filled in (B7-F15); emptied, its address is asked for.
        #expect(m.serverAddress == AnisetteServers.defaultAddress && m.credentialsProblem?.contains("third party") == true)
        m.serverAddress = ""
        #expect(m.credentialsProblem == "Enter the anisette server's address.")
        m.serverAddress = "https://anisette.test"
        #expect(m.credentialsProblem?.contains("third party") == true)
        m.serverAcknowledged = true
        #expect(m.canSignIn)
    }

    /// The whole sheet flow, with the fakes behind it.
    @Test func signInThroughTheModel() async throws {
        let dir = AppleIDProvisioningTests.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let net = FakeNetwork()
        net.grandSlam = FakeGrandSlam(appleID: "dev@example.com", password: "correct horse", secondFactor: .trustedDevice)
        net.anisetteServer = FakeAnisetteServer()
        net.developer = FakeDeveloperServices()
        let m = AppleIDSignInModel(accounts: AppleIDAccounts(directory: dir, secrets: MemorySecretStore(), transport: net))
        m.chooseKind()
        m.appleID = "dev@example.com"
        m.password = "correct horse"
        m.serverAddress = "https://anisette.test"
        m.serverAcknowledged = true
        await m.signIn()
        #expect(m.stage == .code(.trustedDevice) && m.password.isEmpty)
        m.code = "111111"
        await m.submitCode()
        #expect(m.stage == .code(.trustedDevice) && m.problem == GrandSlamError.incorrectCode.description)
        m.code = "123456"
        await m.submitCode()
        #expect(m.stage == .finished("dev@example.com") && m.account?.teams.map(\.id) == ["TEAM123456"] && m.account?.name == "Dana Developer")
    }
}
