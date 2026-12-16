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
// B7-F15-APPLEID (after the first live sign-in): the devices are asked
// for a code whenever a second factor is needed (also for a mode name
// Ycode doesn't know), and a refusal is said on the code step instead of
// being ignored; a text message first lists the trusted numbers (`GET
// /auth`, as xtool's pull request #405 found Apple's sign-in does) and
// follows a 412's list once; a refused text keeps the sign-in open.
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
    /// Apple did not send a code to the other devices (its reason, short). A code
    /// generated on a device signed in to the account still works, or a text message.
    case notSent(String)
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

    /// The phone number GrandSlam is asked to text: the first one `GET /auth` lists,
    /// else 1 (xtool's choice); a 412 answer's list corrects it once.
    private(set) var phoneNumberID = 1
    /// The device the first password exchange presented (digests, in memory, compared only).
    var firstIdentity: DeviceIdentity?
    var exchanges = 0
    /// A text message wasn't sent and one of its requests (`GET /auth`, `PUT
    /// /auth/verify/phone`) answered 403, also when the sign-in then asked the devices
    /// instead: the sheet suggests a macOS-based anisette server (B7-F15).
    public private(set) var textRefused = false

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

    /// The second factor GrandSlam asks for after the password, from the
    /// decrypted answer's "url": a mode name ("trustedDeviceSecondaryAuth",
    /// "secondaryAuth", "repair"), or a URL compared with the lookup's.
    enum SecondFactorMode: Equatable { case trustedDevice, textMessage, repair, unknown }

    static func secondFactorMode(_ url: String?, endpoints e: GrandSlamEndpoints?) -> SecondFactorMode {
        guard let url, !url.isEmpty else { return .unknown }
        let u = url.lowercased()
        if u == "repair" || u.hasSuffix("/repair") { return .repair }
        if u.contains("trusteddevice") || url == e?.trustedDeviceSecondaryAuth { return .trustedDevice }
        if u == "secondaryauth" || url == e?.secondaryAuth { return .textMessage }
        return .unknown
    }

    /// The "url" for the log: a mode name as is, a URL as host and path, or "none".
    static func describe(_ url: String?) -> String {
        guard let url, !url.isEmpty else { return "none" }
        if let u = URL(string: url), let host = u.host { return host + u.path }
        return url.count > 60 ? String(url.prefix(60)) + "…" : url
    }

    /// The password exchange; then either the token or a code request.
    public func start() async throws -> Step {
        do {
            let (status, url, data) = try await exchange()
            if status == 409 {
                login = data
                let mode = Self.secondFactorMode(url, endpoints: try? await client.endpoints())
                AppleIDLog.line("second factor required (409, url \(Self.describe(url)), mode \(mode))")
                switch mode {
                case .repair:
                    return .signedIn(try await finish(data))
                case .textMessage:
                    try await requestText(fallBack: true)
                case .trustedDevice, .unknown:
                    // Apple notifies the devices only when asked: ask whenever a second factor is
                    // needed, also when the answer names no mode Ycode knows (it used to ask nothing).
                    try await requestTrustedDevice()
                }
                return .needsCode(delivery)
            }
            return .signedIn(try await finish(data))
        } catch {
            cancel()
            throw error
        }
    }

    /// Asks for the code by text message instead. A refusal keeps the sign-in open
    /// (a code from a device still works) and throws `GrandSlamError.notAccepted`.
    public func sendTextMessage() async throws -> Step {
        try await requestText(fallBack: false)
        return .needsCode(delivery)
    }

    /// Checks the code, signs in again with it accepted, and fetches the token: one
    /// try each, no retries. A wrong code throws `GrandSlamError.incorrectCode` and
    /// keeps the sign-in open; anything after the code was accepted ends it.
    public func submit(code: String) async throws -> Step {
        guard let login else { throw GrandSlamError.secondFactorFailed }
        let digits = code.filter(\.isNumber)
        let e = try await client.endpoints()
        let (data, response): (Data, HTTPURLResponse)
        if delivery == .textMessage {
            (data, response) = try await client.secondFactor(Self.securityCodeURL, method: "POST", login: login, headers: Self.jsonHeaders,
                                                             json: ["securityCode": ["code": digits], "phoneNumber": ["id": phoneNumberID], "mode": "sms"])
        } else {
            (data, response) = try await client.secondFactor(URL(string: e.validateCode)!, login: login, headers: ["security-code": digits])
        }
        try Self.checkCodeAnswer(data, response)
        AppleIDLog.line("code accepted; signing in again")
        do {
            let (status, url, again) = try await exchange()
            guard status != 409 else { throw GrandSlamError.stillNeedsSecondFactor(Self.describe(url)) }
            return .signedIn(try await finish(again))
        } catch {
            cancel()
            throw error
        }
    }

    static let authURL = URL(string: "https://gsa.apple.com/auth")!
    static let phoneURL = URL(string: "https://gsa.apple.com/auth/verify/phone")!
    static let securityCodeURL = URL(string: "https://gsa.apple.com/auth/verify/phone/securitycode")!
    static let jsonHeaders = ["Content-Type": "application/json", "Accept": "application/json"]

    /// A wrong code shows as GrandSlam's -21669 in a property-list answer, as that code
    /// in a JSON service error, or as a 400, 401 or 412. Other refusals (403, 429) carry
    /// Apple's reason; anything else is an HTTP error.
    static func checkCodeAnswer(_ data: Data, _ response: HTTPURLResponse) throws {
        if let status = AppleAnswer.status(data), status.code != 0 {
            throw status.code == GrandSlamError.wrongVerificationCode ? GrandSlamError.incorrectCode
                : GrandSlamError.refused(code: status.code, message: status.message)
        }
        if let e = AppleAnswer.serviceError(data), e.code == "\(GrandSlamError.wrongVerificationCode)" { throw GrandSlamError.incorrectCode }
        if [400, 401, 412].contains(response.statusCode) { throw GrandSlamError.incorrectCode }
        if (400..<500).contains(response.statusCode) { throw GrandSlamError.notAccepted(AppleAnswer.refusal(data, response)) }
        guard response.isSuccess else { throw AppleIDNetworkError.http(status: response.statusCode, url: response.url?.absoluteString ?? "") }
    }

    /// Asks Apple to show the code on the account's other devices. A refusal (403, or a
    /// Status error) doesn't end the sign-in: a code generated on a device still works,
    /// so the code step says Apple didn't send one, with Apple's reason.
    func requestTrustedDevice() async throws {
        guard let login else { throw GrandSlamError.secondFactorFailed }
        let e = try await client.endpoints()
        let (data, response) = try await client.secondFactor(URL(string: e.trustedDeviceSecondaryAuth)!, login: login)
        if response.isSuccess, (AppleAnswer.status(data)?.code ?? 0) == 0 {
            delivery = .trustedDevice
        } else {
            delivery = .notSent(AppleAnswer.refusal(data, response))
        }
    }

    /// The account's trusted phone numbers (`GET /auth`, JSON), as Apple's own sign-in
    /// lists them before a text message; [] when the list can't be read (one try), with
    /// the answer's status (nil when the request failed).
    func trustedPhoneNumbers(_ login: GrandSlamLoginData) async -> (ids: [Int], status: Int?) {
        guard let (data, response) = try? await client.secondFactor(Self.authURL, login: login, headers: Self.jsonHeaders) else { return ([], nil) }
        return (response.isSuccess ? AppleAnswer.phoneNumberIDs(data) : [], response.statusCode)
    }

    func putPhone(_ login: GrandSlamLoginData) async throws -> (Data, HTTPURLResponse) {
        try await client.secondFactor(Self.phoneURL, method: "PUT", login: login, headers: Self.jsonHeaders,
                                      json: ["phoneNumber": ["id": phoneNumberID], "mode": "sms"])
    }

    /// Lists the numbers, then asks for a text to the first; a 412 (the ID isn't the
    /// account's) is asked once more with the ID its answer lists. `fallBack` (the
    /// password answer asked for a text message): a refusal asks the devices instead.
    func requestText(fallBack: Bool) async throws {
        guard let login else { throw GrandSlamError.secondFactorFailed }
        let list = await trustedPhoneNumbers(login)
        if let first = list.ids.first { phoneNumberID = first }
        var (data, response) = try await putPhone(login)
        if response.statusCode == 412, let listed = AppleAnswer.phoneNumberIDs(data).first, listed != phoneNumberID {
            phoneNumberID = listed
            (data, response) = try await putPhone(login)
        }
        if response.isSuccess {
            delivery = .textMessage
            return
        }
        // A 403 on either request has been reported with Android-based anisette servers (xtool #345,
        // #378) and seen with a macOS-derived server whose client profile is old (spec §4.1).
        let forbidden = response.statusCode == 403 || list.status == 403
        if forbidden { textRefused = true }
        if fallBack {
            try await requestTrustedDevice()
            return
        }
        let refused = "Apple didn't send a text message (\(AppleAnswer.refusal(data, response)))."
        throw GrandSlamError.notAccepted(forbidden ? refused + "\n" + AppleIDErrorText.twoFactorRefusedHint : refused)
    }

    /// One SRP exchange: returns the decrypted answer's status, second-factor mode and login data.
    func exchange() async throws -> (status: Int, mode: String?, login: GrandSlamLoginData) {
        guard let password else { throw GrandSlamError.secondFactorFailed }
        var srp = GrandSlamSRPClient(privateKey: privateKey)
        let protocols = GrandSlamPasswordProtocol.allCases.map(\.rawValue)
        srp.add(string: protocols.joined(separator: ","))
        srp.add(string: "|")
        let seen = SeenIdentities()
        let initAnswer = try await client.operation("init", user: appleID, parameters: ["ps": protocols, "A2k": srp.publicKey], seen: seen.add)
        guard let sp = initAnswer["sp"] as? String, let proto = GrandSlamPasswordProtocol(rawValue: sp) else {
            throw GrandSlamError.badAnswer("no password protocol")
        }
        srp.add(string: "|")
        srp.add(string: sp)
        let m1 = try srp.respond(appleID: appleID, password: password, salt: try GrandSlamPlist.data(initAnswer, "s"),
                                 iterations: try GrandSlamPlist.int(initAnswer, "i"), protocol: proto,
                                 serverPublicKey: try GrandSlamPlist.data(initAnswer, "B"))
        let complete = try await client.operation("complete", user: appleID,
                                                  parameters: ["c": try GrandSlamPlist.string(initAnswer, "c"), "M1": m1], seen: seen.add)
        let spd = try GrandSlamPlist.data(complete, "spd")
        srp.add(string: "|")
        srp.add(data: spd)
        srp.add(string: "|")
        if let sc = complete["sc"] as? Data { srp.add(data: sc) }
        srp.add(string: "|")
        try srp.verify(m2: try GrandSlamPlist.data(complete, "M2"), negotiationProof: try GrandSlamPlist.data(complete, "np"))
        let answer = try GrandSlamPlist.dictionary(try srp.decrypt(spd))
        let status = (try? GrandSlamPlist.int(answer, "status-code")) ?? 200
        logExchange(status: status, url: answer["url"] as? String, identities: seen.all)
        let data = GrandSlamLoginData(adsid: try GrandSlamPlist.string(answer, "adsid"), idmsToken: try GrandSlamPlist.string(answer, "GsIdmsToken"),
                                      sk: try GrandSlamPlist.data(answer, "sk"), cookie: try GrandSlamPlist.data(answer, "c"))
        return (status, answer["url"] as? String, data)
    }

    /// The log after each password exchange: the decrypted answer's status and "url",
    /// whether init and complete presented one device, and on the exchange after the
    /// code whether it is the device of the first (yes or no per value, never a value).
    func logExchange(status: Int, url: String?, identities: [DeviceIdentity]) {
        exchanges += 1
        AppleIDLog.line("password exchange \(exchanges): status-code \(status), url \(Self.describe(url))")
        guard let first = identities.first else { return }
        let inside = identities.dropFirst().allSatisfy { $0.sameDevice(first) }
        if let earlier = firstIdentity {
            AppleIDLog.line("device identity against the first exchange: \(first.comparison(earlier)); init and complete the same: \(inside ? "yes" : "no")")
        } else {
            firstIdentity = first
            AppleIDLog.line("device identity: init and complete the same: \(inside ? "yes" : "no")")
        }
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

/// The device a request presented, as SHA-256 digests of its anisette values: kept in
/// memory for one sign-in and only compared, so the log can say whether the device
/// stayed the same without showing any value.
struct DeviceIdentity: Equatable, Sendable {
    var deviceID: Data
    var localUser: Data
    var machineID: Data
    var routingInfo: Data
    var clientInfo: Data
    var userAgent: Data

    init(_ a: AnisetteData) {
        func digest(_ s: String) -> Data { Data(SHA256.hash(data: Data(s.utf8))) }
        deviceID = digest(a.device.deviceID)
        localUser = digest(a.localUserID)
        machineID = digest(a.machineID)
        routingInfo = digest("\(a.routingInfo)")
        clientInfo = digest(a.device.clientInfo)
        userAgent = digest(a.device.userAgent)
    }

    func sameDevice(_ o: DeviceIdentity) -> Bool { self == o }

    /// "device ID same, local user same, machine ID changed, …".
    func comparison(_ o: DeviceIdentity) -> String {
        [("device ID", deviceID == o.deviceID), ("local user", localUser == o.localUser), ("machine ID", machineID == o.machineID),
         ("routing info", routingInfo == o.routingInfo), ("client info", clientInfo == o.clientInfo), ("user agent", userAgent == o.userAgent)]
            .map { "\($0.0) \($0.1 ? "same" : "changed")" }.joined(separator: ", ")
    }
}

/// The devices one password exchange presented (init, complete).
final class SeenIdentities: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [DeviceIdentity] = []
    var all: [DeviceIdentity] { lock.withLock { list } }
    @Sendable func add(_ a: AnisetteData) { lock.withLock { list.append(DeviceIdentity(a)) } }
}
