import _CryptoExtras
import Crypto
import Foundation
@testable import YcodeAppleID
import YcodeCodeSigner
import YcodeSigning
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One request the fakes saw.
struct SeenRequest {
    var method: String
    var url: URL
    var headers: HeaderFields
    var body: Data
    var timeout: TimeInterval = 60
}

/// Header fields looked up without regard to case, as HTTP does (Linux's
/// Foundation reports "X-Apple-GS-Token" as "X-Apple-Gs-Token").
struct HeaderFields {
    let fields: [String: String]
    init(_ fields: [String: String]) {
        self.fields = Dictionary(fields.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { _, last in last })
    }
    subscript(name: String) -> String? { fields[name.lowercased()] }
}

/// A routing transport: every request goes to one of the fakes; anything
/// else fails the test (nothing is ever sent to the network).
final class FakeNetwork: AppleIDTransport, AppleIDWebSocketFactory, @unchecked Sendable {
    let lock = NSLock()
    var seen: [SeenRequest] = []
    var grandSlam: FakeGrandSlam?
    var developer: FakeDeveloperServices?
    var anisetteServer: FakeAnisetteServer?
    /// The host the anisette fake answers for (a test may stand it in for the suggested server).
    var anisetteHost = "anisette.test"
    /// What `finishMachineProvisioning` answers instead (status and body), nil: as usual.
    var provisioningRefusal: (Int, Data)?

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let r = SeenRequest(method: request.httpMethod ?? "GET", url: request.url!, headers: HeaderFields(request.allHTTPHeaderFields ?? [:]), body: request.httpBody ?? Data(),
                            timeout: request.timeoutInterval)
        lock.withLock { seen.append(r) }
        let (status, body): (Int, Data)
        switch r.url.host {
        case "gsa.apple.com" where r.url.lastPathComponent == "finishMachineProvisioning" && provisioningRefusal != nil:
            (status, body) = provisioningRefusal!
        case "gsa.apple.com": (status, body) = try FakeMidService.handle(r) ?? grandSlam!.handle(r)
        case "developerservices2.apple.com": (status, body) = try developer!.handle(r)
        case anisetteHost: (status, body) = try anisetteServer!.handle(r)
        default: fatalError("unexpected request to \(r.url)")
        }
        return (body, HTTPURLResponse(url: r.url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!)
    }

    func open(_ url: URL) async throws -> any AppleIDWebSocket {
        guard url.host == anisetteHost, let server = anisetteServer else { fatalError("unexpected WebSocket to \(url)") }
        return FakeSocket(server: server)
    }

    var requests: [SeenRequest] { lock.withLock { seen } }

    static func plist(_ o: [String: Any]) -> Data { try! PropertyListSerialization.data(fromPropertyList: o, format: .xml, options: 0) }
    static func json(_ o: Any) -> Data { try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) }
}

/// Fixed anisette data (no server).
struct FixedAnisette: AnisetteProvider {
    var summary: String { "fixed" }
    func deviceInfo() async throws -> AnisetteDeviceInfo {
        AnisetteDeviceInfo(deviceID: "DEVICE-ID", clientInfo: "<MacBookPro18,3> <macOS;14.0;23A344> <com.apple.AuthKit/1 (com.apple.dt.Xcode/3594.4.19)>",
                           userAgent: "akd/1.0 CFNetwork/1474 Darwin/23.0.0")
    }
    func anisette() async throws -> AnisetteData {
        AnisetteData(clientTime: Date(timeIntervalSince1970: 1_800_000_000), routingInfo: 17_106_176, machineID: "TUlE", localUserID: "LU",
                     oneTimePassword: "T1RQ", device: try await deviceInfo())
    }
    func reset() async {}
}

/// GrandSlam's server side for one account (SRP verifier, second factor, app tokens).
final class FakeGrandSlam: @unchecked Sendable {
    enum SecondFactor { case none, trustedDevice, textMessage, alreadySent }

    let appleID: String
    let password: String
    let proto: GrandSlamPasswordProtocol
    let salt = Data((0..<16).map { UInt8($0 * 7 + 3) })
    let iterations = 1000
    var secondFactor: SecondFactor
    let code = "123456"
    let sk = Data((0..<32).map { UInt8($0) })
    let srp = SRP6a.grandSlam
    let lock = NSLock()
    // Session state.
    var b = BigUInt()
    var A = BigUInt()
    var B = BigUInt()
    var protocols = ""
    var verified = false
    var codesRequested: [String] = []
    var tokenExpiry = Date(timeIntervalSince1970: 1_900_000_000)
    // B7-F15: how the second factor answers.
    /// The decrypted answer's "url" (nil: the mode's name, `.alreadySent`: none).
    var modeURL: String?
    /// The trusted-device request's status and body.
    var trustedDeviceAnswer: (Int, Data) = (200, Data())
    /// The account's trusted phone numbers (`GET /auth` lists them; a text to another ID is a 412).
    var phoneIDs = [1]
    var listStatus = 201
    /// A refused text message (status and body), instead of sending one.
    var textRefusal: (Int, Data)?
    /// What `/grandslam/GsService2` answers after the code was accepted (HTTP status), nil: as usual.
    var afterCodeStatus: Int?
    var textedID: Int?
    /// Apple accepts the code but the password exchange after it still answers 409.
    var asksAgainAfterCode = false

    init(appleID: String, password: String, proto: GrandSlamPasswordProtocol = .s2k, secondFactor: SecondFactor = .none) {
        self.appleID = appleID
        self.password = password
        self.proto = proto
        self.secondFactor = secondFactor
    }

    var verifier: BigUInt {
        let passkey = try! GrandSlamSRPClient.passkey(password: password, salt: salt, iterations: iterations, protocol: proto)
        return srp.verifier(x: GrandSlamSRPClient.x(salt: salt, passkey: passkey))
    }

    nonisolated(unsafe) static let endpoints: [String: Any] = [
        "gsService": "https://gsa.apple.com/grandslam/GsService2",
        "secondaryAuth": "https://gsa.apple.com/auth",
        "trustedDeviceSecondaryAuth": "https://gsa.apple.com/auth/verify/trusteddevice",
        "validateCode": "https://gsa.apple.com/grandslam/GsService2/validate",
        "midStartProvisioning": "https://gsa.apple.com/grandslam/MidService/startMachineProvisioning",
        "midFinishProvisioning": "https://gsa.apple.com/grandslam/MidService/finishMachineProvisioning",
    ]

    func status(_ ec: Int = 0, _ em: String = "") -> [String: Any] { ["ec": ec, "em": em] }

    func handle(_ r: SeenRequest) throws -> (Int, Data) {
        try lock.withLock { try route(r) }
    }

    func route(_ r: SeenRequest) throws -> (Int, Data) {
        switch r.url.path {
        case "/grandslam/GsService2/lookup":
            return (200, FakeNetwork.plist(["urls": Self.endpoints]))
        case "/grandslam/GsService2":
            if verified, let afterCodeStatus { return (afterCodeStatus, Data("<html><center>Apple</center></html>".utf8)) }
            let root = try PropertyListSerialization.propertyList(from: r.body, format: nil) as! [String: Any]
            let req = root["Request"] as! [String: Any]
            let cpd = req["cpd"] as! [String: Any]
            precondition(cpd["X-Apple-I-MD"] is String, "the anisette fields go in cpd")
            switch req["o"] as! String {
            case "init": return (200, FakeNetwork.plist(["Response": initAnswer(req)]))
            case "complete": return (200, FakeNetwork.plist(["Response": completeAnswer(req)]))
            case "apptokens": return (200, FakeNetwork.plist(["Response": try tokensAnswer(req)]))
            default: return (400, Data())
            }
        case "/auth/verify/trusteddevice":
            precondition(r.method == "GET")
            codesRequested.append("trusted")
            return trustedDeviceAnswer
        case "/grandslam/GsService2/validate":
            guard r.headers["security-code"] == code else {
                return (200, FakeNetwork.plist(["Status": status(GrandSlamError.wrongVerificationCode, "Incorrect verification code")]))
            }
            verified = true
            return (200, FakeNetwork.plist(["Status": status()]))
        case "/auth":
            precondition(r.method == "GET" && r.headers["Accept"] == "application/json")
            codesRequested.append("list")
            return (listStatus, FakeNetwork.json(["trustedPhoneNumbers": phoneIDs.map { ["id": $0, "pushMode": "sms", "numberWithDialCode": "+1 (•••) •••-••\($0)\($0)"] }]))
        case "/auth/verify/phone":
            precondition(r.method == "PUT")
            codesRequested.append("sms")
            if let textRefusal { return textRefusal }
            let body = try JSONSerialization.jsonObject(with: r.body) as! [String: Any]
            let id = (body["phoneNumber"] as? [String: Any])?["id"] as? Int ?? -1
            guard phoneIDs.contains(id) else {
                return (412, FakeNetwork.json(["success": 0, "mode": "sms", "trustedPhoneNumbers": phoneIDs.map { ["id": $0, "pushMode": "sms"] }]))
            }
            textedID = id
            return (200, FakeNetwork.json(["trustedPhoneNumber": ["id": id]]))
        case "/auth/verify/phone/securitycode":
            let body = try JSONSerialization.jsonObject(with: r.body) as! [String: Any]
            guard (body["phoneNumber"] as? [String: Any])?["id"] as? Int == textedID else { return (412, FakeNetwork.json([:])) }
            guard (body["securityCode"] as? [String: Any])?["code"] as? String == code else { return (400, FakeNetwork.json(["service_errors": []])) }
            verified = true
            return (200, FakeNetwork.json([:]))
        default:
            return (404, Data())
        }
    }

    func initAnswer(_ req: [String: Any]) -> [String: Any] {
        precondition(req["u"] as? String == appleID, "the Apple Account is sent in lower case")
        protocols = (req["ps"] as! [String]).joined(separator: ",")
        A = BigUInt(bytes: req["A2k"] as! Data)
        b = BigUInt(bytes: (0..<32).map { _ in UInt8.random(in: 0...255) })
        B = srp.B(b: b, v: verifier)
        return ["Status": status(), "sp": proto.rawValue, "c": "cookie-1", "s": salt, "i": iterations, "B": Data(B.bytes)]
    }

    func completeAnswer(_ req: [String: Any]) -> [String: Any] {
        precondition(req["c"] as? String == "cookie-1")
        let u = srp.u(A: A, B: B)
        let S = srp.serverSecret(A: A, b: b, v: verifier, u: u)
        let K = Array(SHA256.hash(data: S.bytes))
        let hN = Array(SHA256.hash(data: srp.N.bytes)), hg = Array(SHA256.hash(data: srp.g.bytes(padded: srp.length)))
        let m1 = Array(SHA256.hash(data: zip(hN, hg).map { $0 ^ $1 } + Array(SHA256.hash(data: Data(appleID.utf8))) + Array(salt) + A.bytes + B.bytes + K))
        guard (req["M1"] as? Data).map(Array.init) == m1 else {
            return ["Status": status(GrandSlamError.wrongPasswordCode, "Your Apple Account or password was entered incorrectly.")]
        }
        var answer: [String: Any] = ["adsid": "000123-08-abcdef", "GsIdmsToken": "IDMS-TOKEN", "sk": sk, "c": Data("cookie-2".utf8)]
        var outer = status()
        if !verified || asksAgainAfterCode, secondFactor != .none {
            answer["status-code"] = 409
            switch secondFactor {
            case .trustedDevice: answer["url"] = modeURL ?? "trustedDeviceSecondaryAuth"
            case .textMessage: answer["url"] = modeURL ?? "secondaryAuth"
            default: break
            }
            outer["au"] = answer["url"]
        }
        let key = SymmetricKey(data: HMAC<SHA256>.authenticationCode(for: Data("extra data key:".utf8), using: SymmetricKey(data: K)))
        let iv = Array(HMAC<SHA256>.authenticationCode(for: Data("extra data iv:".utf8), using: SymmetricKey(data: K))).prefix(16)
        let spd = try! AES._CBC.encrypt(FakeNetwork.plist(answer), using: key, iv: AES._CBC.IV(ivBytes: Array(iv)))
        // The negotiation proof over the transcript the client keeps.
        var t = Data("\(protocols)||\(proto.rawValue)|".utf8)
        withUnsafeBytes(of: UInt32(spd.count).littleEndian) { t.append(contentsOf: $0) }
        t += spd + Data("||".utf8)
        let np = HMAC<SHA256>.authenticationCode(for: Data(SHA256.hash(data: t)),
                                                 using: SymmetricKey(data: HMAC<SHA256>.authenticationCode(for: Data("HMAC key:".utf8), using: SymmetricKey(data: K))))
        let m2 = Data(SHA256.hash(data: A.bytes + m1 + K))
        return ["Status": outer, "M2": m2, "np": Data(np), "spd": spd]
    }

    func tokensAnswer(_ req: [String: Any]) throws -> [String: Any] {
        let apps = req["app"] as! [String]
        precondition(req["checksum"] as? Data == AppTokens.checksum(sk: sk, adsid: req["u"] as! String, apps: apps), "app-token checksum")
        precondition(req["t"] as? String == "IDMS-TOKEN")
        let tokens: [String: Any] = ["t": [AppleIDClientIdentity.xcodeAppToken: ["token": "XCODE-TOKEN", "expiry": Int(tokenExpiry.timeIntervalSince1970 * 1000)]]]
        return ["Status": status(), "et": try AppTokens.seal(FakeNetwork.plist(tokens), sk: sk)]
    }
}

/// Developer services: teams, the developer, and a small /v1 database.
final class FakeDeveloperServices: @unchecked Sendable {
    let lock = NSLock()
    var teams: [[String: Any]] = [["teamId": "TEAM123456", "name": "Example Team", "status": "active",
                                   "memberships": [["name": "Apple Developer Program", "platform": "ios"]]]]
    var resources: [String: [[String: Any]]] = ["bundleIds": [], "certificates": [], "devices": [], "profiles": [], "bundleIdCapabilities": []]
    var nextID = 1
    var log: [(method: String, path: String, query: String, body: [String: Any])] = []
    let ca = try! SelfSignedCertificate.make(commonName: "Fake Developer CA")
    var pageSize = 100
    /// listTeams' whole answer instead of `teams` (B7-F15-APPLEID3: other shapes).
    var listTeamsAnswer: Data?

    func handle(_ r: SeenRequest) throws -> (Int, Data) {
        try lock.withLock { try route(r) }
    }

    func id() -> String { defer { nextID += 1 }; return "ID\(nextID)" }

    func route(_ r: SeenRequest) throws -> (Int, Data) {
        precondition(r.headers["X-Apple-GS-Token"] == "XCODE-TOKEN" && r.headers["X-Apple-I-Identity-Id"] == "000123-08-abcdef", "developer-services auth")
        precondition(r.method == "POST", "developer services take POST only")
        let path = r.url.path
        if path.hasPrefix("/services/QH65B2/") {
            switch r.url.lastPathComponent {
            case "listTeams.action": return (200, listTeamsAnswer ?? FakeNetwork.plist(["resultCode": 0, "teams": teams]))
            case "viewDeveloper.action":
                return (200, FakeNetwork.plist(["resultCode": 0, "developer": ["email": "dev@example.com", "firstName": "Dana", "lastName": "Developer"]]))
            default: return (200, FakeNetwork.plist(["resultCode": 1100, "userString": "Unknown action"]))
            }
        }
        guard path.hasPrefix("/services/v1/") else { return (404, Data()) }
        let rest = String(path.dropFirst("/services/v1/".count))
        let body = (try? JSONSerialization.jsonObject(with: r.body) as? [String: Any]) ?? [:]
        let override = r.headers["X-HTTP-Method-Override"] ?? "POST"
        let query = (body["urlEncodedQueryParams"] as? String) ?? ""
        log.append((override, rest, query, body))
        let items = URLComponents(string: "?" + query)?.queryItems ?? []
        precondition(override != "GET" || items.contains { $0.name == "teamId" && $0.value == "TEAM123456" }, "GET carries the team")
        let parts = rest.split(separator: "/").map(String.init)
        switch (override, parts.count) {
        case ("GET", 1):
            var list = resources[parts[0]] ?? []
            for item in items where item.name.hasPrefix("filter[") {
                let field = String(item.name.dropFirst(7).dropLast())
                // A comma-separated value matches any of its parts (identifier filters match by prefix).
                let wanted = (item.value ?? "").split(separator: ",").map(String.init)
                list = list.filter { r in
                    guard let v = (r["attributes"] as? [String: Any])?[field] as? String else { return false }
                    return wanted.contains { v.hasPrefix($0) }
                }
            }
            let start = Int(items.first { $0.name == "cursor" }?.value ?? "0") ?? 0
            let page = Array(list.dropFirst(start).prefix(pageSize))
            var answer: [String: Any] = ["data": page]
            if start + pageSize < list.count { answer["links"] = ["next": "https://x/v1/\(parts[0])?cursor=\(start + pageSize)&limit=\(pageSize)"] }
            return (200, FakeNetwork.json(answer))
        case ("GET", 3) where parts[2] == "bundleIdCapabilities":
            return (200, FakeNetwork.json(["data": (resources["bundleIdCapabilities"] ?? []).filter { $0["bundleId"] as? String == parts[1] }]))
        case ("DELETE", 2):
            resources[parts[0]]?.removeAll { $0["id"] as? String == parts[1] }
            return (204, Data())
        case ("POST", 1):
            let data = body["data"] as! [String: Any]
            var attributes = data["attributes"] as! [String: Any]
            precondition(attributes["teamId"] as? String == "TEAM123456", "POST carries data.attributes.teamId")
            attributes["teamId"] = nil
            return create(parts[0], attributes: attributes, relationships: data["relationships"] as? [String: Any] ?? [:])
        default:
            return (404, Data())
        }
    }

    func create(_ type: String, attributes: [String: Any], relationships: [String: Any]) -> (Int, Data) {
        var a = attributes
        var item: [String: Any] = ["type": type, "id": id()]
        switch type {
        case "devices":
            if (resources["devices"] ?? []).contains(where: { ($0["attributes"] as? [String: Any])?["udid"] as? String == a["udid"] as? String }) {
                return (409, FakeNetwork.json(["errors": [["detail": "A device with number '\(a["udid"] ?? "")' already exists on this team."]]]))
            }
            a["status"] = "ENABLED"
        case "certificates":
            let der = try! Self.issue(csrPEM: a["csrContent"] as! String, ca: ca)
            let cert = try! CodeSigningCertificate(der: der)
            a = ["certificateType": a["certificateType"]!, "name": "Apple Development: Dana Developer", "serialNumber": cert.serialNumber,
                 "certificateContent": Data(der).base64EncodedString(), "expirationDate": "2027-12-01T00:00:00.000+0000"]
        case "bundleIdCapabilities":
            item["bundleId"] = ((relationships["bundleId"] as? [String: Any])?["data"] as? [String: Any])?["id"]
            precondition(((relationships["capability"] as? [String: Any])?["data"] as? [String: Any])?["id"] as? String == a["capabilityType"] as? String,
                         "developer services need the capability relationship")
        case "profiles":
            let uuid = UUID().uuidString
            let ids = { (k: String) in (((relationships[k] as? [String: Any])?["data"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String } }
            item["certificates"] = ids("certificates")
            item["devices"] = ids("devices")
            let plist = FakeNetwork.plist(["UUID": uuid, "Name": a["name"]!, "TeamIdentifier": ["TEAM123456"],
                                           "ExpirationDate": Date(timeIntervalSinceNow: 86400 * 7),
                                           "Entitlements": ["application-identifier": "TEAM123456.org.example.App"]])
            a["uuid"] = uuid
            a["profileContent"] = plist.base64EncodedString()
        default: break
        }
        item["attributes"] = a
        resources[type, default: []].append(item)
        return (201, FakeNetwork.json(["data": item]))
    }

    /// A certificate for the CSR's key, issued by the fake CA, after checking the CSR's signature.
    static func issue(csrPEM: String, ca: (certificate: CodeSigningCertificate, key: CodeSigningKey)) throws -> [UInt8] {
        let b64 = csrPEM.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        let csr = try ASN1Node(Array(Data(base64Encoded: b64)!))
        let info = try csr.child(0, "info"), spki = try info.child(2, "spki")
        let signature = try csr.child(2, "signature").content.dropFirst()
        let publicKey = try _RSA.Signing.PublicKey(derRepresentation: spki.encoded)
        guard publicKey.isValidSignature(_RSA.Signing.RSASignature(rawRepresentation: Array(signature)), for: info.encoded, padding: .insecurePKCS1v1_5) else {
            throw CertificateError.badSignature
        }
        let subject = DER.sequence([DER.set([DER.sequence([DER.oid("2.5.4.3"), DER.utf8String("Apple Development: Dana Developer (ABCDE12345)")])]),
                                    DER.set([DER.sequence([DER.oid("2.5.4.11"), DER.utf8String("TEAM123456")])])])
        let issuer = DER.sequence([DER.set([DER.sequence([DER.oid("2.5.4.3"), DER.utf8String("Fake Developer CA")])])])
        let alg = DER.algorithm(OID.sha256WithRSA)
        let now = Date()
        let tbs = DER.sequence([DER.explicit(0, DER.integer(2)), DER.integer(bytes: [0x00, 0x8A] + (0..<14).map { _ in UInt8.random(in: 0...255) }),
                                alg, issuer, DER.sequence([DER.time(now.addingTimeInterval(-60)), DER.time(now.addingTimeInterval(86400 * 365))]),
                                subject, spki.encoded])
        guard case .rsa(let caKey) = ca.key else { throw CertificateError.badSignature }
        let sig = Array(try caKey.signature(for: tbs, padding: .insecurePKCS1v1_5).rawRepresentation)
        return DER.sequence([tbs, alg, DER.bitString(sig)])
    }

    enum CertificateError: Error { case badSignature }
}

/// An anisette server (v3) that answers with fixed values.
final class FakeAnisetteServer: @unchecked Sendable {
    let lock = NSLock()
    var provisioned = false
    var getHeaders = 0
    var messages: [String] = []
    var grandSlamMid: [String] = []
    /// The provisioning session answers its second message with an error result carrying this message.
    var sessionError: String?
    /// The provisioning session's socket closes with this reason on its first receive.
    var closeReason: String?

    func handle(_ r: SeenRequest) throws -> (Int, Data) {
        try lock.withLock {
            switch r.url.path {
            case "/v3/client_info":
                return (200, FakeNetwork.json(["client_info": "<iMac20,2> <macOS;13.1;22C65> <com.apple.AuthKit/1 (com.apple.dt.Xcode/3594.4.19)>",
                                               "user_agent": "akd/1.0 CFNetwork/1404.0.5 Darwin/22.3.0"]))
            case "/v3/get_headers":
                let body = try JSONSerialization.jsonObject(with: r.body) as! [String: String]
                guard body["adi_pb"] == Data("ADI-PB".utf8).base64EncodedString() else { return (200, FakeNetwork.json(["result": "GetHeadersError", "message": "not provisioned"])) }
                getHeaders += 1
                return (200, FakeNetwork.json(["result": "Headers", "X-Apple-I-MD-M": Data("MID".utf8).base64EncodedString(),
                                               "X-Apple-I-MD": Data("OTP\(getHeaders)".utf8).base64EncodedString(), "X-Apple-I-MD-RINFO": "17106176"]))
            default:
                return (404, Data())
            }
        }
    }

    /// The provisioning session script: the server's side of xtool's v3 exchange.
    func reply(to text: String?) -> String? {
        lock.withLock {
            if let text { messages.append(text) }
            switch messages.count {
            case 0: return #"{"result":"GiveIdentifier"}"#
            case 1 where sessionError != nil: return String(decoding: FakeNetwork.json(["result": "ProvisioningError", "message": sessionError!]), as: UTF8.self)
            case 1: return #"{"result":"GiveStartProvisioningData"}"#
            case 2: return #"{"result":"GiveEndProvisioningData","cpim":"\#(Data("CPIM".utf8).base64EncodedString())"}"#
            case 3:
                provisioned = true
                return #"{"result":"ProvisioningSuccess","adi_pb":"\#(Data("ADI-PB".utf8).base64EncodedString())"}"#
            default: return nil
            }
        }
    }
}

final class FakeSocket: AppleIDWebSocket, @unchecked Sendable {
    let server: FakeAnisetteServer
    var pending: String?
    init(server: FakeAnisetteServer) {
        self.server = server
        pending = server.reply(to: nil)
    }
    func send(text: String) async throws { pending = server.reply(to: text) }
    func receive() async throws -> Data {
        if let reason = server.lock.withLock({ server.closeReason }) { throw WebSocketError.closed(code: 1011, reason: reason) }
        return Data((pending ?? "{}").utf8)
    }
    func close() {}
}

/// GrandSlam's machine-provisioning calls, added to the GrandSlam fake's routes for the anisette tests.
final class FakeMidService: @unchecked Sendable {
    static func handle(_ r: SeenRequest) -> (Int, Data)? {
        switch r.url.lastPathComponent {
        case "startMachineProvisioning":
            return (200, FakeNetwork.plist(["Response": ["Status": ["ec": 0], "spim": Data("SPIM".utf8).base64EncodedString()]]))
        case "finishMachineProvisioning":
            let root = try? PropertyListSerialization.propertyList(from: r.body, format: nil) as? [String: Any]
            let cpim = (root?["Request"] as? [String: Any])?["cpim"] as? String
            guard cpim == Data("CPIM".utf8).base64EncodedString() else { return (200, FakeNetwork.plist(["Response": ["Status": ["ec": -1]]])) }
            return (200, FakeNetwork.plist(["Response": ["Status": ["ec": 0], "ptm": Data("PTM".utf8).base64EncodedString(),
                                                         "tk": Data("TK".utf8).base64EncodedString(), "X-Apple-I-MD-RINFO": "17106176"]]))
        default: return nil
        }
    }
}
