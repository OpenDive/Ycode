import Foundation
import YcodeCodeSigner
import YcodeSigning
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// `ProvisioningService` over Apple's public App Store Connect API
// (developer.apple.com/documentation/appstoreconnectapi: "Bundle IDs",
// "Bundle ID Capabilities", "Certificates", "Devices", "Profiles"). JSON:API
// documents: `{"data": {"type", "id", "attributes", "relationships"}}`,
// errors as `{"errors": [{"status", "code", "title", "detail"}]}`, pages
// through `links.next`. Requests carry the key's ES256 token
// (`AppStoreConnectTokenGenerator`, YcodeCodeSigner). The HTTP layer is
// `AppStoreConnectTransport`: tests and `--dry-run` pass their own.

/// One App Store Connect request, as `--dry-run` prints it and tests check it.
public struct AppStoreConnectCall: Equatable, Sendable {
    public var method: String
    /// The path under `/v1/` with its query (`bundleIds?filter[identifier]=…`).
    public var path: String
    /// The JSON body (sorted keys), or nil.
    public var body: String?

    public init(method: String, path: String, body: String? = nil) {
        self.method = method
        self.path = path
        self.body = body
    }

    /// From a request the client built.
    public init(_ request: URLRequest) {
        method = request.httpMethod ?? "GET"
        let url = request.url?.absoluteString ?? ""
        let base = AppStoreConnectProvisioning.baseURL.absoluteString
        path = (url.hasPrefix(base) ? String(url.dropFirst(base.count)) : url).removingPercentEncoding ?? url
        body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) }
    }

    /// `POST bundleIds {…}`.
    public var line: String { "\(method) \(path)" + (body.map { " " + $0 } ?? "") }
}

/// The App Store Connect API as a `ProvisioningService`.
public struct AppStoreConnectProvisioning: ProvisioningService {
    public static let baseURL = URL(string: "https://api.appstoreconnect.apple.com/v1/")!
    public static let accountKind = "App Store Connect API Key"

    public let account: ProvisioningAccountInfo
    let token: @Sendable () throws -> String
    let transport: any AppStoreConnectTransport
    /// The team, when the caller knows it (an App Store Connect key reaches
    /// exactly one team; see `teams()`).
    public var teamID: String?

    /// With the user's key. The `.p8` file is read when a request is signed.
    public init(key: AppStoreConnectKey, transport: any AppStoreConnectTransport, teamID: String? = nil,
                now: @escaping @Sendable () -> Date = { Date() }) {
        let tokens = AppStoreConnectTokenGenerator(key: key, now: now)
        self.init(keyID: key.keyID, transport: transport, teamID: teamID, token: { try tokens.token() })
    }

    /// With any token source (`--dry-run` without a readable key, tests).
    public init(keyID: String, transport: any AppStoreConnectTransport, teamID: String? = nil, token: @escaping @Sendable () throws -> String) {
        account = ProvisioningAccountInfo(id: keyID, kind: Self.accountKind, title: keyID)
        self.transport = transport
        self.teamID = teamID
        self.token = token
    }

    // MARK: Requests

    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?/[]")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    func request(_ method: String, _ path: String, query: [(String, String)] = [], body: [String: Any]? = nil) throws -> URLRequest {
        var s = Self.baseURL.absoluteString + path
        if !query.isEmpty { s += "?" + query.map { "\(Self.encode($0.0))=\(Self.encode($0.1))" }.joined(separator: "&") }
        guard let url = URL(string: s) else { throw ProvisioningError.transport("bad URL \(s)") }
        return try request(method, url: url, body: body)
    }

    func request(_ method: String, url: URL, body: [String: Any]? = nil) throws -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = method
        let bearer: String
        do { bearer = try token() } catch { throw ProvisioningError.notAuthorized(account: account.title, detail: "\(error)") }
        r.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        return r
    }

    /// Sends a request and returns its JSON object (empty for 204).
    func send(_ r: URLRequest, context: Context = .other) async throws -> [String: Any] {
        let data: Data, response: HTTPURLResponse
        do { (data, response) = try await transport.send(r) } catch let e as ProvisioningError { throw e } catch {
            throw ProvisioningError.transport("\(error)")
        }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(response.statusCode) else {
            throw Self.error(status: response.statusCode, object: object, context: context, account: account.title)
        }
        return object
    }

    /// What a request was about, for error mapping.
    enum Context: Equatable {
        case other
        case bundleID(String)
        case certificate(ProvisioningCertificateKind)
    }

    static func error(status: Int, object: [String: Any], context: Context, account: String) -> ProvisioningError {
        let first = (object["errors"] as? [[String: Any]])?.first ?? [:]
        let detail = (first["detail"] as? String) ?? (first["title"] as? String) ?? ""
        switch status {
        case 401: return .notAuthorized(account: account, detail: detail)
        case 403: return .forbidden(detail: detail)
        case 409:
            switch context {
            case .certificate(let kind): return .certificateLimit(kind: kind, detail: detail)
            case .bundleID(let id): return .bundleIDUnavailable(identifier: id, detail: detail)
            case .other: return .rejected(status: status, detail: detail)
            }
        default: return .rejected(status: status, detail: detail)
        }
    }

    /// Every resource of a collection, following `links.next`.
    func list(_ path: String, query: [(String, String)] = []) async throws -> [[String: Any]] {
        var out: [[String: Any]] = []
        var r = try request("GET", path, query: query)
        for _ in 0..<50 {
            let object = try await send(r)
            out += (object["data"] as? [[String: Any]]) ?? []
            guard let next = (object["links"] as? [String: Any])?["next"] as? String, let url = URL(string: next),
                  url.absoluteString.hasPrefix(Self.baseURL.absoluteString) else { break }
            r = try request("GET", url: url)
        }
        return out
    }

    func single(_ object: [String: Any]) throws -> [String: Any] {
        guard let d = object["data"] as? [String: Any] else { throw ProvisioningError.transport("App Store Connect's answer has no data") }
        return d
    }

    static func attributes(_ r: [String: Any]) -> [String: Any] { (r["attributes"] as? [String: Any]) ?? [:] }
    static func string(_ r: [String: Any], _ k: String) -> String {
        let a = attributes(r)
        if let s = a[k] as? String { return s }
        if let n = a[k] as? NSNumber { return n.stringValue }
        return ""
    }
    static func relationshipIDs(_ r: [String: Any], _ name: String) -> [String] {
        let rel = ((r["relationships"] as? [String: Any])?[name] as? [String: Any])?["data"]
        if let one = rel as? [String: Any], let id = one["id"] as? String { return [id] }
        return ((rel as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
    }

    static func date(_ s: String) -> Date? {
        guard !s.isEmpty else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        let p = DateFormatter()
        p.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd'T'HH:mm:ssZ"] {
            p.dateFormat = format
            if let d = p.date(from: s) { return d }
        }
        return nil
    }

    // MARK: Decoding

    static func bundleID(_ r: [String: Any]) -> ProvisioningBundleID {
        ProvisioningBundleID(id: r["id"] as? String ?? "", identifier: string(r, "identifier"), name: string(r, "name"),
                             platform: ProvisioningPlatform(rawValue: string(r, "platform")) ?? .iOS, seedID: string(r, "seedId"))
    }

    static func capability(_ r: [String: Any]) -> ProvisioningCapability {
        let settings = ((attributes(r)["settings"] as? [[String: Any]]) ?? []).map { s in
            ProvisioningCapabilitySetting(key: s["key"] as? String ?? "",
                                          options: ((s["options"] as? [[String: Any]]) ?? []).compactMap { $0["key"] as? String })
        }
        return ProvisioningCapability(id: r["id"] as? String ?? "", type: ProvisioningCapabilityType(rawValue: string(r, "capabilityType")),
                                      settings: settings)
    }

    static func certificate(_ r: [String: Any]) -> ProvisioningCertificate {
        ProvisioningCertificate(id: r["id"] as? String ?? "", kind: ProvisioningCertificateKind(rawValue: string(r, "certificateType")),
                                name: string(r, "name"), displayName: string(r, "displayName"), serialNumber: string(r, "serialNumber"),
                                expirationDate: date(string(r, "expirationDate")), content: Data(base64Encoded: string(r, "certificateContent")))
    }

    static func device(_ r: [String: Any]) -> ProvisioningDevice {
        ProvisioningDevice(id: r["id"] as? String ?? "", name: string(r, "name"), udid: string(r, "udid"),
                           platform: ProvisioningPlatform(rawValue: string(r, "platform")) ?? .iOS, deviceClass: string(r, "deviceClass"),
                           isEnabled: string(r, "status") != "DISABLED")
    }

    static func profile(_ r: [String: Any]) -> ProvisioningProfileRecord {
        ProvisioningProfileRecord(id: r["id"] as? String ?? "", name: string(r, "name"), uuid: string(r, "uuid"),
                                  type: ProvisioningProfileType(rawValue: string(r, "profileType")),
                                  isActive: string(r, "profileState") != "INVALID", expirationDate: date(string(r, "expirationDate")),
                                  content: Data(base64Encoded: string(r, "profileContent")),
                                  bundleID: relationshipIDs(r, "bundleId").first, certificateIDs: relationshipIDs(r, "certificates"),
                                  deviceIDs: relationshipIDs(r, "devices"))
    }

    static func resource(_ type: String, _ id: String) -> [String: Any] { ["type": type, "id": id] }

    // MARK: ProvisioningService

    /// An App Store Connect key belongs to one team, and the API has no
    /// team resource. The team's ID and name are read from what it holds,
    /// in this order: a profile's `TeamIdentifier`/`TeamName`, a
    /// certificate's subject (organizational unit and organization), a
    /// bundle ID's `seedId`. A team that holds none of them is unknown
    /// until `teamID` is set (Ycode decision, b7-autoprov.md).
    public func teams() async throws -> [ProvisioningTeam] {
        let profiles = try await send(request("GET", "profiles", query: [("limit", "1")]))
        for r in (profiles["data"] as? [[String: Any]]) ?? [] {
            if let content = Data(base64Encoded: Self.string(r, "profileContent")), let p = ProfileContent.decode(content),
               let team = p.teamIdentifiers.first {
                return [ProvisioningTeam(id: team, name: p.teamName ?? team, accountID: account.id)]
            }
        }
        let certificates = try await send(request("GET", "certificates", query: [("limit", "1")]))
        for r in (certificates["data"] as? [[String: Any]]) ?? [] {
            if let der = Data(base64Encoded: Self.string(r, "certificateContent")), let subject = CertificateSubject(der: der),
               let team = subject.organizationalUnit {
                return [ProvisioningTeam(id: team, name: subject.organization ?? team, accountID: account.id)]
            }
        }
        let bundles = try await send(request("GET", "bundleIds", query: [("limit", "1")]))
        if let seed = ((bundles["data"] as? [[String: Any]]) ?? []).map({ Self.string($0, "seedId") }).first(where: { !$0.isEmpty }) {
            return [ProvisioningTeam(id: seed, name: seed, accountID: account.id)]
        }
        if let teamID, !teamID.isEmpty { return [ProvisioningTeam(id: teamID, name: teamID, accountID: account.id)] }
        return []
    }

    public func bundleIDs(team: String, identifier: String?) async throws -> [ProvisioningBundleID] {
        var query = [("limit", "200")]
        if let identifier { query.insert(("filter[identifier]", identifier), at: 0) }
        let all = try await list("bundleIds", query: query).map(Self.bundleID)
        return identifier.map { id in all.filter { $0.identifier == id } } ?? all
    }

    public func registerBundleID(team: String, identifier: String, name: String, platform: ProvisioningPlatform) async throws
        -> ProvisioningBundleID {
        let body: [String: Any] = ["data": ["type": "bundleIds",
                                            "attributes": ["identifier": identifier, "name": name, "platform": platform.rawValue]]]
        return Self.bundleID(try single(try await send(request("POST", "bundleIds", body: body), context: .bundleID(identifier))))
    }

    public func capabilities(team: String, bundleID: ProvisioningBundleID) async throws -> [ProvisioningCapability] {
        try await list("bundleIds/\(bundleID.id)/bundleIdCapabilities").map(Self.capability)
    }

    public func enableCapability(team: String, bundleID: ProvisioningBundleID, _ capability: ProvisioningCapabilityRequest) async throws
        -> ProvisioningCapability {
        var attributes: [String: Any] = ["capabilityType": capability.type.rawValue]
        if !capability.settings.isEmpty {
            attributes["settings"] = capability.settings.map { ["key": $0.key, "options": $0.options.map { ["key": $0] }] }
        }
        let body: [String: Any] = ["data": ["type": "bundleIdCapabilities", "attributes": attributes,
                                            "relationships": ["bundleId": ["data": Self.resource("bundleIds", bundleID.id)]]]]
        return Self.capability(try single(try await send(request("POST", "bundleIdCapabilities", body: body))))
    }

    public func disableCapability(team: String, bundleID: ProvisioningBundleID, _ capability: ProvisioningCapability) async throws {
        _ = try await send(request("DELETE", "bundleIdCapabilities/\(capability.id)"))
    }

    public func certificates(team: String, kinds: [ProvisioningCertificateKind]) async throws -> [ProvisioningCertificate] {
        var query = [("limit", "200")]
        if !kinds.isEmpty { query.insert(("filter[certificateType]", kinds.map(\.rawValue).joined(separator: ",")), at: 0) }
        return try await list("certificates", query: query).map(Self.certificate)
    }

    public func createCertificate(team: String, kind: ProvisioningCertificateKind, csr: CertificateSigningRequest) async throws
        -> ProvisioningCertificate {
        let body: [String: Any] = ["data": ["type": "certificates", "attributes": ["certificateType": kind.rawValue, "csrContent": csr.pem]]]
        return Self.certificate(try single(try await send(request("POST", "certificates", body: body), context: .certificate(kind))))
    }

    public func revokeCertificate(team: String, _ certificate: ProvisioningCertificate) async throws {
        _ = try await send(request("DELETE", "certificates/\(certificate.id)"))
    }

    public func devices(team: String, platform: ProvisioningPlatform?) async throws -> [ProvisioningDevice] {
        var query = [("limit", "200")]
        if let platform { query.insert(("filter[platform]", platform.rawValue), at: 0) }
        return try await list("devices", query: query).map(Self.device)
    }

    public func registerDevice(team: String, name: String, udid: String, platform: ProvisioningPlatform) async throws -> ProvisioningDevice {
        let body: [String: Any] = ["data": ["type": "devices", "attributes": ["name": name, "udid": udid, "platform": platform.rawValue]]]
        return Self.device(try single(try await send(request("POST", "devices", body: body))))
    }

    public func profiles(team: String, bundleID: ProvisioningBundleID?, types: [ProvisioningProfileType]) async throws
        -> [ProvisioningProfileRecord] {
        let all: [ProvisioningProfileRecord]
        if let bundleID {
            all = try await list("bundleIds/\(bundleID.id)/profiles", query: [("limit", "200")]).map {
                var p = Self.profile($0)
                p.bundleID = p.bundleID ?? bundleID.id
                return p
            }
        } else {
            var query = [("limit", "200")]
            if !types.isEmpty { query.insert(("filter[profileType]", types.map(\.rawValue).joined(separator: ",")), at: 0) }
            all = try await list("profiles", query: query).map(Self.profile)
        }
        return types.isEmpty ? all : all.filter { types.contains($0.type) }
    }

    public func createProfile(team: String, _ r: ProvisioningProfileRequest) async throws -> ProvisioningProfileRecord {
        var relationships: [String: Any] = [
            "bundleId": ["data": Self.resource("bundleIds", r.bundleID.id)],
            "certificates": ["data": r.certificates.map { Self.resource("certificates", $0.id) }],
        ]
        if !r.devices.isEmpty { relationships["devices"] = ["data": r.devices.map { Self.resource("devices", $0.id) }] }
        let body: [String: Any] = ["data": ["type": "profiles", "attributes": ["name": r.name, "profileType": r.type.rawValue],
                                            "relationships": relationships]]
        var p = Self.profile(try single(try await send(request("POST", "profiles", body: body))))
        p.bundleID = p.bundleID ?? r.bundleID.id
        return p
    }

    public func deleteProfile(team: String, _ profile: ProvisioningProfileRecord) async throws {
        _ = try await send(request("DELETE", "profiles/\(profile.id)"))
    }

    public func downloadProfile(team: String, _ profile: ProvisioningProfileRecord) async throws -> Data {
        if let content = profile.content { return content }
        let p = Self.profile(try single(try await send(request("GET", "profiles/\(profile.id)"))))
        guard let content = p.content else { throw ProvisioningError.transport("the profile \(profile.name) has no content") }
        return content
    }
}

/// Reads a profile file (CMS, or a plain property list in tests).
public enum ProfileContent {
    public static func decode(_ data: Data, path: String? = nil) -> ProvisioningProfile? {
        let plist = CMSSignedData.profileContent(data) ?? data
        return try? ProvisioningProfile(propertyList: plist, path: path)
    }
}

/// The subject fields of a certificate Apple issued: common name,
/// organizational unit (the team ID) and organization (the team's name).
public struct CertificateSubject: Equatable, Sendable {
    public var commonName: String?
    public var organizationalUnit: String?
    public var organization: String?

    /// From a certificate (DER, RFC 5280 §4.1: tbsCertificate's subject is
    /// the sixth field, or fifth without the explicit version).
    public init?(der: Data) {
        guard let cert = try? ASN1Node([UInt8](der)), let tbs = cert.children.first else { return nil }
        let offset = tbs.children.first?.tag == 0xA0 ? 1 : 0
        guard tbs.children.count > 4 + offset else { return nil }
        let subject = tbs.children[4 + offset]
        for rdn in subject.children {
            for pair in rdn.children where pair.children.count == 2 {
                let value = String(decoding: pair.children[1].content, as: UTF8.self)
                switch pair.children[0].oid {
                case "2.5.4.3": commonName = value
                case "2.5.4.11": organizationalUnit = value
                case "2.5.4.10": organization = value
                default: break
                }
            }
        }
    }
}
