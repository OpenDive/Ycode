import _CryptoExtras
import Foundation
import YcodeCodeSigner
import YcodeSigning
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Which HTTP layer App Store Connect requests use.
///
/// - live (default): `URLSession`, but never inside a test process or with
///   `YCODE_PROVISIONING_OFFLINE=1` (`LiveAppStoreConnectTransport` refuses).
/// - `YCODE_PROVISIONING_TRANSPORT=dry-run`: nothing is sent; every request
///   is printed and `FakeAppStoreConnect` answers (`ycode provision --dry-run`).
/// - `YCODE_PROVISIONING_TRANSPORT=fake`: `FakeAppStoreConnect` answers
///   silently (the Linux walk and UI tests); `YCODE_PROVISIONING_FAKE_TEAM`
///   (`<ID>:<name>`) is its team.
public enum ProvisioningNetwork {
    public static let transportVariable = "YCODE_PROVISIONING_TRANSPORT"
    public static let offlineVariable = "YCODE_PROVISIONING_OFFLINE"
    public static let fakeTeamVariable = "YCODE_PROVISIONING_FAKE_TEAM"

    /// Whether live requests are refused here: a test process, or the variable.
    public static func isOffline(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment[offlineVariable] == "1" || isTestProcess
    }

    /// Whether this process runs tests (XCTest is loaded, or an `.xctest` runs).
    public static let isTestProcess: Bool = {
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil || env["XCTestSessionIdentifier"] != nil { return true }
        if NSClassFromString("XCTestCase") != nil || NSClassFromString("XCTest.XCTestCase") != nil { return true }
        return CommandLine.arguments.contains { $0.hasSuffix(".xctest") || $0.hasSuffix("xctest") || $0.contains("PackageTests") }
    }()

    /// The transport the environment asks for.
    public static func transport(environment: [String: String] = ProcessInfo.processInfo.environment,
                                 print: @escaping @Sendable (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) })
        -> any AppStoreConnectTransport {
        switch environment[transportVariable] {
        case "dry-run": FakeAppStoreConnect(team: fakeTeam(environment), printer: print)
        case "fake": shared(environment)
        default: LiveAppStoreConnectTransport(environment: environment)
        }
    }

    static func fakeTeam(_ environment: [String: String]) -> (id: String, name: String) {
        let parts = (environment[fakeTeamVariable] ?? "").split(separator: ":", maxSplits: 1).map(String.init)
        return (parts.first.flatMap { $0.isEmpty ? nil : $0 } ?? "DRYRUN0000", parts.count > 1 ? parts[1] : "Dry Run Team")
    }

    final class Box: @unchecked Sendable {
        let lock = NSLock()
        var fake: FakeAppStoreConnect?
    }
    static let box = Box()
    /// One fake per process, so the Accounts pane and builds see the same state.
    static func shared(_ environment: [String: String]) -> FakeAppStoreConnect {
        box.lock.withLock {
            if let f = box.fake { return f }
            let f = FakeAppStoreConnect(team: fakeTeam(environment))
            box.fake = f
            return f
        }
    }

    /// Whether requests are printed and answered without the network.
    public static func isDryRun(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment[transportVariable] == "dry-run"
    }
}

/// `URLSession`, refusing inside tests and when offline (`ProvisioningNetwork`).
public struct LiveAppStoreConnectTransport: AppStoreConnectTransport {
    let offline: Bool
    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        offline = ProvisioningNetwork.isOffline(environment: environment)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if offline { throw ProvisioningError.transport("live requests are off here (test process or \(ProvisioningNetwork.offlineVariable)=1)") }
        return try await URLSessionTransport().send(request)
    }
}

/// An in-memory App Store Connect for the subset Ycode calls: bundle IDs,
/// capabilities, certificates, devices, profiles. Answers have the
/// documented JSON:API shapes. Certificates it issues are throwaway
/// self-signed ones; profiles are plain property lists with the keys
/// TN3125 lists. Used by tests, walks and `--dry-run` (which also prints
/// each request with the token left out).
public final class FakeAppStoreConnect: AppStoreConnectTransport, @unchecked Sendable {
    public let teamID: String
    public let teamName: String
    let printer: (@Sendable (String) -> Void)?
    let lock = NSLock()
    var counter = 0
    public private(set) var calls: [AppStoreConnectCall] = []
    public var bundleIDs: [[String: Any]] = []
    public var capabilities: [String: [[String: Any]]] = [:]
    public var certificates: [[String: Any]] = []
    public var devices: [[String: Any]] = []
    public var profiles: [[String: Any]] = []
    /// Answers a status and errors for a path prefix (`POST certificates` → 409).
    public var failures: [String: (Int, String)] = [:]

    public init(team: (id: String, name: String) = ("ABCDE12345", "Example Team"), printer: (@Sendable (String) -> Void)? = nil) {
        teamID = team.id
        teamName = team.name
        self.printer = printer
        // A dry run reaches the profile step: the team has one device, as a
        // team that runs on devices does.
        if printer != nil { devices = [Self.deviceResource(id: "DEVICE1", name: "Dry Run iPhone", udid: "00000000-0000000000000001", platform: "IOS")] }
    }

    func nextID(_ prefix: String) -> String {
        counter += 1
        return "\(prefix)\(counter)"
    }

    public static func deviceResource(id: String, name: String, udid: String, platform: String) -> [String: Any] {
        ["type": "devices", "id": id, "attributes": ["name": name, "udid": udid, "platform": platform, "deviceClass": "IPHONE", "status": "ENABLED"]]
    }

    static func respond(_ status: Int, _ object: [String: Any]?, _ request: URLRequest) -> (Data, HTTPURLResponse) {
        let data = object.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) } ?? Data()
        return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { handle(request) }
    }

    /// The recorded requests, in order.
    public var recordedCalls: [AppStoreConnectCall] { lock.withLock { calls } }

    func handle(_ request: URLRequest) -> (Data, HTTPURLResponse) {
        let call = AppStoreConnectCall(request)
        calls.append(call)
        printer?(call.line)
        let pathOnly = String(call.path.split(separator: "?", maxSplits: 1).first ?? "")
        for (key, failure) in failures where "\(call.method) \(pathOnly)".hasPrefix(key) {
            return Self.respond(failure.0, ["errors": [["status": String(failure.0), "code": "ERROR", "title": "Error", "detail": failure.1]]], request)
        }
        let query = Self.query(call.path)
        let parts = pathOnly.split(separator: "/").map(String.init)
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["data"] as? [String: Any]
        let attributes = body?["attributes"] as? [String: Any] ?? [:]
        switch (call.method, parts.first ?? "", parts.count) {
        case ("GET", "bundleIds", 1):
            return Self.respond(200, page(bundleIDs.filter { b in
                query["filter[identifier]"].map { (Self.attr(b, "identifier")) == $0 } ?? true
            }, query), request)
        case ("POST", "bundleIds", 1):
            let id = nextID("BUNDLE")
            var a = attributes
            a["seedId"] = teamID
            let r: [String: Any] = ["type": "bundleIds", "id": id, "attributes": a]
            bundleIDs.append(r)
            return Self.respond(201, ["data": r], request)
        case ("GET", "bundleIds", 3) where parts[2] == "bundleIdCapabilities":
            return Self.respond(200, ["data": capabilities[parts[1]] ?? []], request)
        case ("GET", "bundleIds", 3) where parts[2] == "profiles":
            return Self.respond(200, ["data": profiles.filter { Self.relationship($0, "bundleId").contains(parts[1]) }], request)
        case ("POST", "bundleIdCapabilities", 1):
            let bundle = ((body?["relationships"] as? [String: Any])?["bundleId"] as? [String: Any])?["data"] as? [String: Any]
            let owner = bundle?["id"] as? String ?? ""
            let r: [String: Any] = ["type": "bundleIdCapabilities", "id": owner + "_" + (attributes["capabilityType"] as? String ?? ""),
                                    "attributes": attributes]
            capabilities[owner, default: []].append(r)
            for (i, p) in profiles.enumerated() where Self.relationship(p, "bundleId").contains(owner) {
                var a = p["attributes"] as? [String: Any] ?? [:]
                a["profileState"] = "INVALID"
                profiles[i]["attributes"] = a
            }
            return Self.respond(201, ["data": r], request)
        case ("DELETE", "bundleIdCapabilities", 2):
            for k in capabilities.keys { capabilities[k]?.removeAll { $0["id"] as? String == parts[1] } }
            return Self.respond(204, nil, request)
        case ("GET", "certificates", 1):
            let kinds = query["filter[certificateType]"].map { Set($0.split(separator: ",").map(String.init)) }
            return Self.respond(200, page(certificates.filter { kinds?.contains(Self.attr($0, "certificateType")) ?? true }, query), request)
        case ("POST", "certificates", 1):
            let kind = ProvisioningCertificateKind(rawValue: attributes["certificateType"] as? String ?? "DEVELOPMENT")
            let name = "\(kind.identityKind): \(teamName) (\(teamID))"
            // The certificate is for the request's own public key, as the real service issues it.
            guard let csr = attributes["csrContent"] as? String,
                  let der = try? Self.issue(csr: csr, commonName: name, team: teamID, teamName: teamName, days: 365) else {
                return Self.respond(400, ["errors": [["status": "400", "code": "PARAMETER_ERROR.INVALID", "title": "Invalid CSR",
                                                      "detail": "csrContent is not a certificate signing request"]]], request)
            }

            let r: [String: Any] = ["type": "certificates", "id": nextID("CERT"), "attributes": [
                "certificateType": kind.rawValue, "name": name, "displayName": teamName, "serialNumber": der.serialNumber,
                "expirationDate": Self.iso(Date().addingTimeInterval(365 * 86400)), "platform": "IOS",
                "certificateContent": Data(der.der).base64EncodedString(),
                "csrContent": NSNull(),
            ]]
            certificates.append(r)
            return Self.respond(201, ["data": r], request)
        case ("DELETE", "certificates", 2):
            certificates.removeAll { $0["id"] as? String == parts[1] }
            return Self.respond(204, nil, request)
        case ("GET", "devices", 1):
            return Self.respond(200, page(devices.filter { d in query["filter[platform]"].map { Self.attr(d, "platform") == $0 } ?? true }, query), request)
        case ("POST", "devices", 1):
            let r = Self.deviceResource(id: nextID("DEVICE"), name: attributes["name"] as? String ?? "", udid: attributes["udid"] as? String ?? "",
                                        platform: attributes["platform"] as? String ?? "IOS")
            devices.append(r)
            return Self.respond(201, ["data": r], request)
        case ("GET", "profiles", 1):
            let types = query["filter[profileType]"].map { Set($0.split(separator: ",").map(String.init)) }
            return Self.respond(200, page(profiles.filter { types?.contains(Self.attr($0, "profileType")) ?? true }, query), request)
        case ("GET", "profiles", 2):
            guard let p = profiles.first(where: { $0["id"] as? String == parts[1] }) else { return Self.respond(404, nil, request) }
            return Self.respond(200, ["data": p], request)
        case ("POST", "profiles", 1):
            return Self.respond(201, ["data": makeProfile(attributes, body?["relationships"] as? [String: Any] ?? [:])], request)
        case ("DELETE", "profiles", 2):
            profiles.removeAll { $0["id"] as? String == parts[1] }
            return Self.respond(204, nil, request)
        default:
            return Self.respond(404, ["errors": [["status": "404", "code": "NOT_FOUND", "title": "Not found", "detail": call.path]]], request)
        }
    }

    func page(_ items: [[String: Any]], _ query: [String: String]) -> [String: Any] {
        let limit = query["limit"].flatMap(Int.init) ?? 20
        return ["data": Array(items.prefix(limit)), "links": ["self": "https://api.appstoreconnect.apple.com/v1/"], "meta": ["paging": ["total": items.count, "limit": limit]]]
    }

    func makeProfile(_ attributes: [String: Any], _ relationships: [String: Any]) -> [String: Any] {
        func ids(_ name: String) -> [String] {
            let d = (relationships[name] as? [String: Any])?["data"]
            if let one = d as? [String: Any] { return [one["id"] as? String ?? ""] }
            return ((d as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
        }
        let bundleID = ids("bundleId").first ?? ""
        let bundle = bundleIDs.first { $0["id"] as? String == bundleID }
        let identifier = bundle.map { Self.attr($0, "identifier") } ?? "*"
        let type = ProvisioningProfileType(rawValue: attributes["profileType"] as? String ?? "IOS_APP_DEVELOPMENT")
        let certs = certificates.filter { ids("certificates").contains($0["id"] as? String ?? "") }
            .compactMap { Data(base64Encoded: Self.attr($0, "certificateContent")) }
        let udids = devices.filter { ids("devices").contains($0["id"] as? String ?? "") }.map { Self.attr($0, "udid") }
        let mac = type.platform == .macOS || type.platform == .macCatalyst
        var entitlements: [String: Any] = [(mac ? "com.apple.application-identifier" : "application-identifier"): "\(teamID).\(identifier)",
                                           "com.apple.developer.team-identifier": teamID]
        if type.distribution == .development { entitlements[mac ? "com.apple.security.get-task-allow" : "get-task-allow"] = true }
        let caps = capabilities[bundleID] ?? []
        for c in caps {
            let t = ProvisioningCapabilityType(rawValue: Self.attr(c, "capabilityType"))
            if let key = CapabilityEntitlements.table.filter({ $0.value == t }).map(\.key).sorted().first { entitlements[key] = "*" }
        }
        let uuid = UUID().uuidString
        var plist: [String: Any] = [
            "UUID": uuid, "Name": attributes["name"] as? String ?? "", "TeamIdentifier": [teamID], "TeamName": teamName,
            "AppIDName": bundle.map { Self.attr($0, "name") } ?? "", "ApplicationIdentifierPrefix": [teamID],
            "Platform": [mac ? "OSX" : (type.platform == .tvOS ? "tvOS" : "iOS")], "CreationDate": Date(),
            "ExpirationDate": Date().addingTimeInterval(365 * 86400), "Entitlements": entitlements, "DeveloperCertificates": certs,
        ]
        if type.distribution?.needsDevices == true { plist["ProvisionedDevices"] = udids }
        if type.distribution == .inHouse { plist["ProvisionsAllDevices"] = true }
        let content = (try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)) ?? Data()
        let r: [String: Any] = ["type": "profiles", "id": nextID("PROFILE"), "attributes": [
            "name": attributes["name"] as? String ?? "", "profileType": type.rawValue, "profileState": "ACTIVE", "uuid": uuid,
            "platform": mac ? "MAC_OS" : "IOS", "createdDate": Self.iso(Date()), "expirationDate": Self.iso(Date().addingTimeInterval(365 * 86400)),
            "profileContent": content.base64EncodedString(),
        ], "relationships": [
            "bundleId": ["data": ["type": "bundleIds", "id": bundleID]],
            "certificates": ["data": ids("certificates").map { ["type": "certificates", "id": $0] }],
            "devices": ["data": ids("devices").map { ["type": "devices", "id": $0] }],
        ]]
        profiles.append(r)
        return r
    }

    static func attr(_ r: [String: Any], _ k: String) -> String { ((r["attributes"] as? [String: Any])?[k] as? String) ?? "" }
    static func relationship(_ r: [String: Any], _ name: String) -> [String] {
        AppStoreConnectProvisioning.relationshipIDs(r, name)
    }
    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }
    static func query(_ path: String) -> [String: String] {
        guard let q = path.split(separator: "?", maxSplits: 1).dropFirst().first else { return [:] }
        var out: [String: String] = [:]
        for pair in q.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { out[kv[0]] = kv[1] }
        }
        return out
    }

    /// The fake authority's key (made once per process).
    nonisolated(unsafe) static var authorityKey: _RSA.Signing.PrivateKey?
    static let authorityLock = NSLock()

    /// A certificate for the public key of a PEM certificate signing
    /// request: subject CN, OU = team ID, O = team name; issued by the fake
    /// authority (an RSA key made here), valid for `days`.
    static func issue(csr pem: String, commonName: String, team: String, teamName: String, days: Int) throws -> CodeSigningCertificate {
        let body = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        guard let der = Data(base64Encoded: body) else { throw ProvisioningError.transport("bad CSR") }
        let request = try ASN1Node(Array(der))
        let spki = try request.child(0, "certificationRequestInfo").child(2, "subjectPKInfo").encoded
        let key = try authorityLock.withLock { () throws -> _RSA.Signing.PrivateKey in
            if let k = authorityKey { return k }
            let k = try _RSA.Signing.PrivateKey(keySize: .bits2048)
            authorityKey = k
            return k
        }
        func rdn(_ oid: String, _ value: String) -> [UInt8] { DER.set([DER.sequence([DER.oid(oid), DER.utf8String(value)])]) }
        let subject = DER.sequence([rdn("2.5.4.3", commonName), rdn("2.5.4.11", team), rdn("2.5.4.10", teamName)])
        let issuer = DER.sequence([rdn("2.5.4.3", "Ycode Test Authority")])
        let now = Date()
        let extensions = DER.sequence([
            DER.sequence([DER.oid("2.5.29.19"), DER.boolean(true), DER.octetString(DER.sequence([]))]),
            DER.sequence([DER.oid("2.5.29.15"), DER.boolean(true), DER.octetString(DER.tlv(0x03, [0x07, 0x80]))]),
            DER.sequence([DER.oid("2.5.29.37"), DER.octetString(DER.sequence([DER.oid("1.3.6.1.5.5.7.3.3")]))]),
        ])
        let algorithm = DER.algorithm("1.2.840.113549.1.1.11")
        let tbs = DER.sequence([
            DER.explicit(0, DER.integer(2)),
            DER.integer(bytes: [0x01] + (0..<15).map { _ in UInt8.random(in: 0...255) }),
            algorithm, issuer,
            DER.sequence([DER.time(now.addingTimeInterval(-3600)), DER.time(now.addingTimeInterval(Double(days) * 86400))]),
            subject, spki, DER.explicit(3, extensions),
        ])
        let signature = Array(try key.signature(for: tbs, padding: .insecurePKCS1v1_5).rawRepresentation)
        return try CodeSigningCertificate(der: DER.sequence([tbs, algorithm, DER.bitString(signature)]))
    }

    /// Seeds a profile file the team already has (tests).
    public func seed(team profiles: [[String: Any]]) {
        lock.withLock { self.profiles += profiles }
    }
}
