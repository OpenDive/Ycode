// Signing in to an Apple Account the way Xcode's developer tools do:
// GrandSlam's SRP exchange ("init", "complete"), two-factor
// authentication with a code from a trusted device or a text message, and
// the developer-services app token. Adapted from xtool
// (https://github.com/xtool-org/xtool) at a6373094:
// Sources/XKit/GrandSlam/Operations/GrandSlamAuthenticateOperation.swift,
// GrandSlamTwoFactorAuthenticateOperation.swift,
// GrandSlamFetchAppTokensOperation.swift, Crypto/AppTokens.swift,
// Requests/Concrete/*.swift, Model/GrandSlamLoginData.swift and
// DeveloperServices/DeveloperServicesLoginManager.swift (the operations'
// parameters, the transcript the negotiation proof covers, status 409 and
// its "url" choosing the second factor, the SMS calls to phone number 1,
// a second password exchange after the code, the app-token checksum and
// its AES-GCM envelope). Copyright (c) 2024 Kabir Oberai, MIT License;
// see THIRD_PARTY_NOTICES.md.
//
// Ycode's changes: the flow is split into steps a sheet can drive
// (`start`, `sendTextMessage`, `submit(code:)`), the password lives only
// in this object's memory and is dropped when the sign-in ends or is
// cancelled, and a wrong code leaves the sheet on the code step.
import Crypto
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What a finished sign-in yields and Ycode stores (sealed): the Apple
/// Account, its directory ID and the developer-services token. Never the
/// password.
public struct AppleIDCredentials: Codable, Equatable, Sendable {
    public var appleID: String
    public var adsid: String
    public var token: String
    public var expiry: Date

    public init(appleID: String, adsid: String, token: String, expiry: Date) {
        self.appleID = appleID
        self.adsid = adsid
        self.token = token
        self.expiry = expiry
    }

    public func isExpired(at now: Date = Date()) -> Bool { expiry <= now }
}

/// How the verification code reaches the user.
public enum AppleIDCodeDelivery: Equatable, Sendable {
    /// A notification on the user's other devices.
    case trustedDevice
    /// A text message to the account's trusted phone number.
    case textMessage
    /// Apple already sent one (no "url" in the answer).
    case alreadySent
}

/// One sign-in, from the password to the token. The password is held only
/// until the sign-in ends.
public actor AppleIDSignIn {
    public enum Step: Equatable, Sendable {
        case signedIn(AppleIDCredentials)
        case needsCode(AppleIDCodeDelivery)
    }

    public let appleID: String
    let client: GrandSlamClient
    private var password: String?
    private var login: GrandSlamLoginData?
    private var delivery: AppleIDCodeDelivery = .alreadySent
    private var endpoints: GrandSlamEndpoints?
    let now: @Sendable () -> Date
    let privateKey: [UInt8]?

    /// The phone number xtool asks GrandSlam to text (the account's first).
    static let phoneNumberID = 1

    /// `privateKey` fixes the SRP secret (tests only).
    public init(appleID: String, password: String, client: GrandSlamClient, now: @escaping @Sendable () -> Date = { Date() },
                privateKey: [UInt8]? = nil) {
        // GrandSlam requires the Apple Account in lower case for SRP.
        self.appleID = appleID.trimmingCharacters(in: .whitespaces).lowercased()
        self.password = password
        self.client = client
        self.now = now
        self.privateKey = privateKey
    }

    /// Whether the password is still held (tests check it is dropped).
    public var holdsPassword: Bool { password != nil }

    /// Ends the sign-in and forgets the password.
    public func cancel() {
        password = nil
        login = nil
    }

    /// The password exchange; then either the token or a code request.
    public func start() async throws -> Step {
        do {
            let (status, mode, data) = try await exchange()
            if status == 409 {
                login = data
                switch mode {
                case "repair":
                    return .signedIn(try await finish(data))
                case "secondaryAuth":
                    try await requestText(fallBack: true)
                case "trustedDeviceSecondaryAuth":
                    try await requestTrustedDevice()
                default:
                    delivery = .alreadySent
                }
                return .needsCode(delivery)
            }
            return .signedIn(try await finish(data))
        } catch {
            cancel()
            throw error
        }
    }

    /// Asks for the code by text message instead.
    public func sendTextMessage() async throws -> Step {
        try await requestText(fallBack: false)
        return .needsCode(delivery)
    }

    /// Checks the code, signs in again with it accepted, and fetches the token.
    /// A wrong code throws `GrandSlamError.incorrectCode` and keeps the sign-in open.
    public func submit(code: String) async throws -> Step {
        guard let login else { throw GrandSlamError.secondFactorFailed }
        let digits = code.filter(\.isNumber)
        let e = try await client.endpoints()
        let (data, response): (Data, HTTPURLResponse)
        if delivery == .textMessage {
            (data, response) = try await client.secondFactor(URL(string: "https://gsa.apple.com/auth/verify/phone/securitycode")!, method: "POST",
                                                             login: login, headers: Self.jsonHeaders,
                                                             json: ["securityCode": ["code": digits], "phoneNumber": ["id": Self.phoneNumberID], "mode": "sms"])
        } else {
            (data, response) = try await client.secondFactor(URL(string: e.validateCode)!, login: login, headers: ["security-code": digits])
        }
        try Self.checkCodeAnswer(data, response)
        do {
            let (status, _, again) = try await exchange()
            guard status != 409 else { throw GrandSlamError.secondFactorFailed }
            return .signedIn(try await finish(again))
        } catch {
            cancel()
            throw error
        }
    }

    static let jsonHeaders = ["Content-Type": "application/json", "Accept": "application/json"]

    /// A wrong code shows as GrandSlam's -21669 in a property-list answer,
    /// or as a 4xx status.
    static func checkCodeAnswer(_ data: Data, _ response: HTTPURLResponse) throws {
        if let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            let status = (root["Status"] as? [String: Any]) ?? root
            if let ec = (status["ec"] as? Int) ?? Int(status["ec"] as? String ?? ""), ec != 0 {
                throw ec == GrandSlamError.wrongVerificationCode ? GrandSlamError.incorrectCode
                    : GrandSlamError.refused(code: ec, message: status["em"] as? String ?? "")
            }
        }
        if (400..<500).contains(response.statusCode) { throw GrandSlamError.incorrectCode }
        guard response.isSuccess else { throw AppleIDNetworkError.http(status: response.statusCode, url: response.url?.absoluteString ?? "") }
    }

    func requestTrustedDevice() async throws {
        guard let login else { return }
        let e = try await client.endpoints()
        let (_, response) = try await client.secondFactor(URL(string: e.trustedDeviceSecondaryAuth)!, login: login)
        // A refusal (403) still lets the user type a code they generate on a device (xtool).
        guard response.isSuccess || response.statusCode == 403 else {
            throw AppleIDNetworkError.http(status: response.statusCode, url: e.trustedDeviceSecondaryAuth)
        }
        delivery = .trustedDevice
    }

    func requestText(fallBack: Bool) async throws {
        guard let login else { throw GrandSlamError.secondFactorFailed }
        let (_, response) = try await client.secondFactor(URL(string: "https://gsa.apple.com/auth/verify/phone")!, method: "PUT", login: login,
                                                          headers: Self.jsonHeaders, json: ["phoneNumber": ["id": Self.phoneNumberID], "mode": "sms"])
        if response.statusCode == 403, fallBack {
            try await requestTrustedDevice()
            return
        }
        guard response.isSuccess else { throw AppleIDNetworkError.http(status: response.statusCode, url: "https://gsa.apple.com/auth/verify/phone") }
        delivery = .textMessage
    }

    /// One SRP exchange: returns the decrypted answer's status, second-factor mode and login data.
    func exchange() async throws -> (status: Int, mode: String?, login: GrandSlamLoginData) {
        guard let password else { throw GrandSlamError.secondFactorFailed }
        var srp = GrandSlamSRPClient(privateKey: privateKey)
        let protocols = GrandSlamPasswordProtocol.allCases.map(\.rawValue)
        srp.add(string: protocols.joined(separator: ","))
        srp.add(string: "|")
        let initAnswer = try await client.operation("init", user: appleID, parameters: ["ps": protocols, "A2k": srp.publicKey])
        guard let sp = initAnswer["sp"] as? String, let proto = GrandSlamPasswordProtocol(rawValue: sp) else {
            throw GrandSlamError.badAnswer("no password protocol")
        }
        srp.add(string: "|")
        srp.add(string: sp)
        let m1 = try srp.respond(appleID: appleID, password: password, salt: try GrandSlamPlist.data(initAnswer, "s"),
                                 iterations: try GrandSlamPlist.int(initAnswer, "i"), protocol: proto,
                                 serverPublicKey: try GrandSlamPlist.data(initAnswer, "B"))
        let complete = try await client.operation("complete", user: appleID,
                                                  parameters: ["c": try GrandSlamPlist.string(initAnswer, "c"), "M1": m1])
        let spd = try GrandSlamPlist.data(complete, "spd")
        srp.add(string: "|")
        srp.add(data: spd)
        srp.add(string: "|")
        if let sc = complete["sc"] as? Data { srp.add(data: sc) }
        srp.add(string: "|")
        try srp.verify(m2: try GrandSlamPlist.data(complete, "M2"), negotiationProof: try GrandSlamPlist.data(complete, "np"))
        let answer = try GrandSlamPlist.dictionary(try srp.decrypt(spd))
        let status = (try? GrandSlamPlist.int(answer, "status-code")) ?? 200
        let data = GrandSlamLoginData(adsid: try GrandSlamPlist.string(answer, "adsid"), idmsToken: try GrandSlamPlist.string(answer, "GsIdmsToken"),
                                      sk: try GrandSlamPlist.data(answer, "sk"), cookie: try GrandSlamPlist.data(answer, "c"))
        return (status, answer["url"] as? String, data)
    }

    /// Fetches the developer-services token and ends the sign-in.
    func finish(_ data: GrandSlamLoginData) async throws -> AppleIDCredentials {
        defer { cancel() }
        let apps = [AppleIDClientIdentity.xcodeAppToken]
        let answer = try await client.operation("apptokens", user: data.adsid, parameters: [
            "app": apps, "c": data.cookie, "t": data.idmsToken, "checksum": AppTokens.checksum(sk: data.sk, adsid: data.adsid, apps: apps),
        ])
        let sealed = try GrandSlamPlist.data(answer, "et")
        let tokens = try GrandSlamPlist.dictionary(try AppTokens.open(sealed, sk: data.sk))
        guard let t = (tokens["t"] as? [String: Any])?[AppleIDClientIdentity.xcodeAppToken] as? [String: Any],
              let token = t["token"] as? String else { throw GrandSlamError.noAppToken }
        let ms = (t["expiry"] as? NSNumber)?.doubleValue ?? Double(t["expiry"] as? String ?? "") ?? 0
        return AppleIDCredentials(appleID: appleID, adsid: data.adsid, token: token, expiry: Date(timeIntervalSince1970: ms / 1000))
    }
}

/// The app-token request's checksum and the answer's envelope.
enum AppTokens {
    /// HMAC-SHA256 under the session key over "apptokens", the directory ID and each app name.
    static func checksum(sk: Data, adsid: String, apps: [String]) -> Data {
        var h = HMAC<SHA256>(key: SymmetricKey(data: sk))
        h.update(data: Data("apptokens".utf8))
        h.update(data: Data(adsid.utf8))
        for app in apps { h.update(data: Data(app.utf8)) }
        return Data(h.finalize())
    }

    /// "XYZ" (authenticated data), a 16-byte nonce, the ciphertext, a 16-byte tag; AES-GCM under the session key.
    static func open(_ data: Data, sk: Data) throws -> Data {
        let b = [UInt8](data)
        guard b.count >= 35 else { throw GrandSlamError.badAnswer("a short token envelope") }
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: b[3..<19]), ciphertext: b[19..<(b.count - 16)], tag: b[(b.count - 16)...])
        return try AES.GCM.open(box, using: SymmetricKey(data: sk), authenticating: b[0..<3])
    }

    /// The envelope `open` reads (tests play the server).
    static func seal(_ plain: Data, sk: Data, nonce: [UInt8]? = nil) throws -> Data {
        let n = try AES.GCM.Nonce(data: nonce ?? (0..<16).map { _ in UInt8.random(in: 0...255) })
        let box = try AES.GCM.seal(plain, using: SymmetricKey(data: sk), nonce: n, authenticating: Array("XYZ".utf8))
        return Data("XYZ".utf8) + Data(n) + box.ciphertext + box.tag
    }
}
