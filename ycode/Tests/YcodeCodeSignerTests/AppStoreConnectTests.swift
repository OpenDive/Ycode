import Crypto
import Foundation
import Testing
@testable import YcodeCodeSigner
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The App Store Connect API key with a throwaway P-256 key and a mocked
// HTTP layer: nothing is sent to Apple.

final class MockTransport: AppStoreConnectTransport, @unchecked Sendable {
    let lock = NSLock()
    var requests: [URLRequest] = []
    let status: Int
    let body: Data

    init(status: Int = 200, body: Data) {
        self.status = status
        self.body = body
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }
}

@Suite struct AppStoreConnectTests {
    static func key(in dir: URL) throws -> (AppStoreConnectKey, P256.Signing.PrivateKey) {
        let k = P256.Signing.PrivateKey()
        let file = dir.appendingPathComponent("AuthKey_ABCDE12345.p8")
        try k.pemRepresentation.write(to: file, atomically: true, encoding: .utf8)
        return (AppStoreConnectKey(keyID: "ABCDE12345", issuerID: "6053b7fe-68a8-4acb-89be-165aa6465141", keyFile: file), k)
    }

    static func decode(_ part: Substring) throws -> [String: Any] {
        var s = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        let data = try #require(Data(base64Encoded: s))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func tokenIsAnES256JWTReusedUntilNearExpiry() throws {
        let dir = try SyntheticBundle.temporaryDirectory("asc")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (key, privateKey) = try Self.key(in: dir)
        try key.validate()
        let clock = TestClock(Date(timeIntervalSince1970: 1_800_000_000))
        let gen = AppStoreConnectTokenGenerator(key: key, now: { clock.now })
        let token = try gen.token()
        let parts = token.split(separator: ".")
        #expect(parts.count == 3)
        let header = try Self.decode(parts[0]), payload = try Self.decode(parts[1])
        #expect(header["alg"] as? String == "ES256")
        #expect(header["kid"] as? String == "ABCDE12345")
        #expect(payload["aud"] as? String == "appstoreconnect-v1")
        #expect(payload["iss"] as? String == key.issuerID)
        #expect(payload["iat"] as? Int == 1_800_000_000)
        #expect(payload["exp"] as? Int == 1_800_000_000 + 900)
        var sig = String(parts[2]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while sig.count % 4 != 0 { sig += "=" }
        let raw = try #require(Data(base64Encoded: sig))
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: raw)
        #expect(privateKey.publicKey.isValidSignature(signature, for: Data((parts[0] + "." + parts[1]).utf8)))
        // Reused for 13 minutes, then renewed.
        clock.now = clock.now.addingTimeInterval(12 * 60)
        #expect(try gen.token() == token)
        clock.now = clock.now.addingTimeInterval(2 * 60)
        #expect(try gen.token() != token)
    }

    @Test func keyValidation() throws {
        let dir = try SyntheticBundle.temporaryDirectory("asc-validate")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (key, _) = try Self.key(in: dir)
        var bad = key
        bad.keyID = "short"
        #expect(throws: AppStoreConnectKey.KeyError.badKeyID) { try bad.validate() }
        bad = key
        bad.issuerID = "not-a-uuid"
        #expect(throws: AppStoreConnectKey.KeyError.badIssuerID) { try bad.validate() }
        bad = key
        bad.keyFile = dir.appendingPathComponent("missing.p8")
        #expect(throws: AppStoreConnectKey.KeyError.unreadable("missing.p8")) { try bad.validate() }
        try Data("not a key".utf8).write(to: dir.appendingPathComponent("junk.p8"))
        bad.keyFile = dir.appendingPathComponent("junk.p8")
        #expect(throws: AppStoreConnectKey.KeyError.notAP256Key) { try bad.validate() }
    }

    @Test func listsAndInstallsProfilesThroughTheMockedAPI() async throws {
        let dir = try SyntheticBundle.temporaryDirectory("asc-profiles")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (key, _) = try Self.key(in: dir)
        let content = Data("synthetic profile".utf8).base64EncodedString()
        let body = try JSONSerialization.data(withJSONObject: ["data": [
            ["type": "profiles", "id": "P1", "attributes": ["name": "Dev", "uuid": "AAAA-BBBB", "profileType": "IOS_APP_DEVELOPMENT", "profileContent": content]],
            ["type": "profiles", "id": "P2", "attributes": ["name": "Mac", "uuid": "CCCC", "profileType": "MAC_APP_DEVELOPMENT", "profileContent": content]],
        ]])
        let mock = MockTransport(body: body)
        let client = AppStoreConnectClient(key: key, transport: mock)
        let profiles = try await client.profiles()
        #expect(profiles.map(\.id) == ["P1", "P2"])
        let request = try #require(mock.requests.first)
        #expect(request.url?.host == "api.appstoreconnect.apple.com")
        #expect(request.url?.path == "/v1/profiles")
        #expect(request.url?.query?.contains("filter%5BprofileState%5D=ACTIVE") == true || request.url?.query?.contains("filter[profileState]=ACTIVE") == true)
        #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ey") == true)
        let installed = try profiles.map { try AppStoreConnectClient.install($0, into: dir.appendingPathComponent("Profiles")) }
        #expect(installed.map(\.lastPathComponent) == ["AAAA-BBBB.mobileprovision", "CCCC.provisionprofile"])
        #expect(try Data(contentsOf: installed[0]) == Data("synthetic profile".utf8))
    }

    @Test func reportsAnAPIError() async throws {
        let dir = try SyntheticBundle.temporaryDirectory("asc-error")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (key, _) = try Self.key(in: dir)
        let body = try JSONSerialization.data(withJSONObject: ["errors": [["status": "401", "detail": "Authentication credentials are missing or invalid."]]])
        let client = AppStoreConnectClient(key: key, transport: MockTransport(status: 401, body: body))
        await #expect(throws: AppStoreConnectError.http(status: 401, detail: "Authentication credentials are missing or invalid.")) {
            try await client.checkKey()
        }
    }
}

final class TestClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}
