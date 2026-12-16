// The Apple ID backend of B7-AUTOPROV's `ProvisioningService`
// (`YcodeProvisioning`, docs/beta7/b7-autoprov.md "Contract"): the same
// operations as the App Store Connect backend, through developer services
// with an Apple Account's token (`DeveloperServicesClient`). Request shapes
// adapted from xtool (MIT, https://github.com/xtool-org/xtool, a6373094):
// Sources/XKit/DeveloperServices (ProvisioningOperation, AddAppOperation,
// FetchCertificateOperation, AddDeviceOperation, FetchProfileOperation and
// the Capability table). See docs/beta7/b7-appleid.md.

import Foundation
import YcodeCodeSigner
import YcodeProvisioning
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// `ProvisioningService` for one signed-in Apple Account.
public struct AppleIDProvisioningService: ProvisioningService {
    public static let accountKind = "Apple ID"
    /// Capabilities a personal team cannot enable (the paid entries of xtool's table, `AppleIDCapability.required`).
    public static let paidCapabilities: Set<String> = ["ASSOCIATED_DOMAINS", "MULTIPATH", "NETWORK_EXTENSIONS", "PERSONAL_VPN",
                                                       "PUSH_NOTIFICATIONS", "SIRIKIT", "APPLE_ID_AUTH"]

    public let account: ProvisioningAccountInfo
    let client: DeveloperServicesClient
    /// The teams' memberships, read once (a personal team cannot enable paid capabilities).
    let knownTeams: [DeveloperTeam]

    public init(client: DeveloperServicesClient, title: String = "", teams: [DeveloperTeam] = []) {
        account = ProvisioningAccountInfo(id: client.credentials.appleID, kind: Self.accountKind, title: title.isEmpty ? client.credentials.appleID : title)
        self.client = client
        knownTeams = teams
    }

    // MARK: Errors

    enum Context { case other, bundleID(String), certificate(ProvisioningCertificateKind) }

    func map(_ error: Error, _ context: Context = .other) -> ProvisioningError {
        switch error {
        case let e as ProvisioningError: return e
        case DeveloperServicesError.sessionExpired: return .notAuthorized(account: account.id, detail: DeveloperServicesError.sessionExpired.description)
        case DeveloperServicesError.conflict(let detail):
            switch context {
            case .bundleID(let id): return .bundleIDUnavailable(identifier: id, detail: detail)
            case .certificate(let kind): return .certificateLimit(kind: kind, detail: detail)
            case .other: return .rejected(status: 409, detail: detail)
            }
        case DeveloperServicesError.http(let status, let detail):
            if status == 403 { return .forbidden(detail: detail) }
            return .rejected(status: status, detail: detail)
        case DeveloperServicesError.refused(let code, let reason): return .rejected(status: code, detail: reason)
        case let e as DeveloperServicesError: return .transport(e.description)
        case let e as AnisetteError: return .transport(e.description)
        default: return .transport("\(error)")
        }
    }

    func run<T>(_ context: Context = .other, _ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch { throw map(error, context) }
    }

    // MARK: Reading resources (App Store Connect's names; developer services use the same)

    static func platform(_ s: String?) -> ProvisioningPlatform { ProvisioningPlatform(rawValue: s ?? "") ?? .iOS }

    static func date(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd'T'HH:mm:ssZ"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return ISO8601DateFormatter().date(from: s)
    }

    static func bundleID(_ r: DeveloperResource) -> ProvisioningBundleID {
        ProvisioningBundleID(id: r.id, identifier: r.attributes["identifier"] ?? "", name: r.attributes["name"] ?? "",
                             platform: platform(r.attributes["platform"]), seedID: r.attributes["seedId"] ?? "")
    }

    static func capability(_ r: DeveloperResource) -> ProvisioningCapability {
        ProvisioningCapability(id: r.id, type: ProvisioningCapabilityType(rawValue: r.attributes["capabilityType"] ?? r.id))
    }

    static func certificate(_ r: DeveloperResource) -> ProvisioningCertificate {
        ProvisioningCertificate(id: r.id, kind: ProvisioningCertificateKind(rawValue: r.attributes["certificateType"] ?? ""),
                                name: r.attributes["name"] ?? "", displayName: r.attributes["displayName"] ?? "",
                                serialNumber: r.attributes["serialNumber"] ?? "", expirationDate: date(r.attributes["expirationDate"]),
                                content: r.attributes["certificateContent"].flatMap { Data(base64Encoded: $0) })
    }

    static func device(_ r: DeveloperResource) -> ProvisioningDevice {
        ProvisioningDevice(id: r.id, name: r.attributes["name"] ?? "", udid: r.attributes["udid"] ?? "", platform: platform(r.attributes["platform"]),
                           deviceClass: r.attributes["deviceClass"] ?? "", isEnabled: (r.attributes["status"] ?? "ENABLED") != "DISABLED")
    }

    static func profile(_ r: DeveloperResource) -> ProvisioningProfileRecord {
        ProvisioningProfileRecord(id: r.id, name: r.attributes["name"] ?? "", uuid: r.attributes["uuid"] ?? "",
                                  type: ProvisioningProfileType(rawValue: r.attributes["profileType"] ?? ""),
                                  isActive: (r.attributes["profileState"] ?? "ACTIVE") == "ACTIVE", expirationDate: date(r.attributes["expirationDate"]),
                                  content: r.attributes["profileContent"].flatMap { Data(base64Encoded: $0) },
                                  bundleID: r.relationships["bundleId"]?.first, certificateIDs: r.relationships["certificates"] ?? [],
                                  deviceIDs: r.relationships["devices"] ?? [])
    }

    // MARK: ProvisioningService

    public func teams() async throws -> [ProvisioningTeam] {
        try await run {
            try await client.teams().map { ProvisioningTeam(id: $0.id, name: $0.name, kind: $0.isPersonal ? "Personal Team" : "", accountID: account.id) }
        }
    }

    public func bundleIDs(team: String, identifier: String?) async throws -> [ProvisioningBundleID] {
        try await run {
            let query = identifier.map { [URLQueryItem(name: "filter[identifier]", value: $0)] } ?? []
            // The filter matches by prefix: keep exact matches only.
            return try await client.team(team).list("bundleIds", query: query).map(Self.bundleID)
                .filter { identifier == nil || $0.identifier == identifier }
        }
    }

    public func registerBundleID(team: String, identifier: String, name: String, platform: ProvisioningPlatform) async throws -> ProvisioningBundleID {
        try await run(.bundleID(identifier)) {
            Self.bundleID(try await client.team(team).create("bundleIds", type: "bundleIds",
                                                              attributes: ["identifier": identifier, "name": name, "platform": platform.rawValue,
                                                                           "seedId": team]))
        }
    }

    public func capabilities(team: String, bundleID: ProvisioningBundleID) async throws -> [ProvisioningCapability] {
        try await run { try await client.team(team).list("bundleIds/\(bundleID.id)/bundleIdCapabilities").map(Self.capability) }
    }

    public func enableCapability(team: String, bundleID: ProvisioningBundleID, _ capability: ProvisioningCapabilityRequest) async throws
        -> ProvisioningCapability {
        if let t = knownTeams.first(where: { $0.id == team }), t.isPersonal, Self.paidCapabilities.contains(capability.type.rawValue) {
            throw ProvisioningError.unsupported(AppleIDServiceTexts.paidCapability(capability.type.rawValue))
        }
        return try await run {
            var attributes: [String: Any] = ["capabilityType": capability.type.rawValue]
            if !capability.settings.isEmpty {
                attributes["settings"] = capability.settings.map { ["key": $0.key, "options": $0.options.map { ["key": $0] }] }
            }
            // Developer services also need the capability as a relationship (xtool's AddAppOperation).
            return Self.capability(try await client.team(team).create("bundleIdCapabilities", type: "bundleIdCapabilities", attributes: attributes,
                                                                      relationships: ["bundleId": DeveloperServicesClient.link("bundleIds", bundleID.id),
                                                                                      "capability": DeveloperServicesClient.link("capabilities", capability.type.rawValue)]))
        }
    }

    public func disableCapability(team: String, bundleID: ProvisioningBundleID, _ capability: ProvisioningCapability) async throws {
        try await run { try await client.team(team).delete("bundleIdCapabilities/\(capability.id)") }
    }

    public func certificates(team: String, kinds: [ProvisioningCertificateKind]) async throws -> [ProvisioningCertificate] {
        try await run {
            let query = kinds.isEmpty ? [] : [URLQueryItem(name: "filter[certificateType]", value: kinds.map(\.rawValue).joined(separator: ","))]
            return try await client.team(team).list("certificates", query: query).map(Self.certificate)
                .filter { kinds.isEmpty || kinds.contains($0.kind) }
        }
    }

    public func createCertificate(team: String, kind: ProvisioningCertificateKind, csr: CertificateSigningRequest) async throws -> ProvisioningCertificate {
        try await run(.certificate(kind)) {
            let c = Self.certificate(try await client.team(team).create("certificates", type: "certificates",
                                                                        attributes: ["csrContent": csr.pem, "certificateType": kind.rawValue]))
            guard c.content != nil else { throw ProvisioningError.transport(AppleIDServiceTexts.noCertificateContent) }
            return c
        }
    }

    public func revokeCertificate(team: String, _ certificate: ProvisioningCertificate) async throws {
        try await run { try await client.team(team).delete("certificates/\(certificate.id)") }
    }

    public func devices(team: String, platform: ProvisioningPlatform?) async throws -> [ProvisioningDevice] {
        try await run {
            let query = platform.map { [URLQueryItem(name: "filter[platform]", value: $0.rawValue)] } ?? []
            return try await client.team(team).list("devices", query: query).map(Self.device)
                .filter { platform == nil || $0.platform == platform }
        }
    }

    public func registerDevice(team: String, name: String, udid: String, platform: ProvisioningPlatform) async throws -> ProvisioningDevice {
        do {
            return try await run {
                Self.device(try await client.team(team).create("devices", type: "devices", attributes: ["name": name, "udid": udid, "platform": platform.rawValue]))
            }
        } catch ProvisioningError.rejected(status: 409, _) {
            // Already registered: answer the existing one.
            if let d = try await devices(team: team, platform: nil).first(where: { $0.udid.caseInsensitiveCompare(udid) == .orderedSame }) { return d }
            throw ProvisioningError.rejected(status: 409, detail: AppleIDServiceTexts.deviceConflict(udid))
        }
    }

    public func profiles(team: String, bundleID: ProvisioningBundleID?, types: [ProvisioningProfileType]) async throws -> [ProvisioningProfileRecord] {
        try await run {
            let query = [URLQueryItem(name: "include", value: "bundleId,certificates,devices")]
                + (types.isEmpty ? [] : [URLQueryItem(name: "filter[profileType]", value: types.map(\.rawValue).joined(separator: ","))])
            return try await client.team(team).list("profiles", query: query).map(Self.profile)
                .filter { (types.isEmpty || types.contains($0.type)) && (bundleID == nil || $0.bundleID == nil || $0.bundleID == bundleID?.id) }
        }
    }

    public func createProfile(team: String, _ request: ProvisioningProfileRequest) async throws -> ProvisioningProfileRecord {
        try await run {
            var relationships: [String: Any] = ["bundleId": DeveloperServicesClient.link("bundleIds", request.bundleID.id),
                                                "certificates": DeveloperServicesClient.link("certificates", request.certificates.map(\.id))]
            if !request.devices.isEmpty { relationships["devices"] = DeveloperServicesClient.link("devices", request.devices.map(\.id)) }
            return Self.profile(try await client.team(team).create("profiles", type: "profiles",
                                                                   attributes: ["name": request.name, "profileType": request.type.rawValue],
                                                                   relationships: relationships))
        }
    }

    public func deleteProfile(team: String, _ profile: ProvisioningProfileRecord) async throws {
        try await run { try await client.team(team).delete("profiles/\(profile.id)") }
    }

    public func downloadProfile(team: String, _ profile: ProvisioningProfileRecord) async throws -> Data {
        if let content = profile.content { return content }
        return try await run {
            let object = try await client.team(team).send("GET", "profiles/\(profile.id)")
            guard let item = object["data"] as? [String: Any], let r = DeveloperResource.read(item),
                  let content = Self.profile(r).content else { throw ProvisioningError.transport(AppleIDServiceTexts.noProfileContent) }
            return content
        }
    }
}

enum AppleIDServiceTexts {
    static func paidCapability(_ type: String) -> String {
        "\(type) needs a paid Apple Developer Program membership; a personal team cannot enable it."
    }
    static let noCertificateContent = "Developer services created the certificate but did not send it."
    static let noProfileContent = "Developer services did not send the profile's content."
    static func deviceConflict(_ udid: String) -> String { "The device \(udid) is registered but not listed for this team." }
}

/// The Apple Accounts Settings ▸ Accounts keeps, for `ProvisioningAccounts`.
public struct AppleIDAccountProvider: ProvisioningAccountProvider {
    public let store: AppleIDAccounts

    public init(accounts: AppleIDAccounts = .user()) { store = accounts }

    public func accounts() -> [ProvisioningAccountInfo] {
        store.accounts().map { ProvisioningAccountInfo(id: $0.appleID, kind: AppleIDProvisioningService.accountKind, title: $0.name.isEmpty ? $0.appleID : $0.name) }
    }

    /// The account's teams as the Team pop-up lists them.
    public static func teams(of account: AppleIDAccount) -> [ProvisioningTeam] {
        account.teams.map { ProvisioningTeam(id: $0.id, name: $0.name, kind: $0.isPersonal ? "Personal Team" : "", accountID: account.appleID) }
    }

    public func service(for account: ProvisioningAccountInfo, environment: [String: String]) -> (any ProvisioningService)? {
        guard account.kind == AppleIDProvisioningService.accountKind, let stored = store.account(account.id) else { return nil }
        // Tests, offline runs and dry runs never reach Apple through an Apple Account.
        if ProvisioningNetwork.isTestProcess || ProvisioningNetwork.isOffline(environment: environment) || ProvisioningNetwork.isDryRun(environment: environment) {
            return nil
        }
        guard let client = try? store.client(stored.appleID) else { return nil }
        return AppleIDProvisioningService(client: client, title: stored.name, teams: stored.teams)
    }
}

extension AppleIDAccounts {
    /// Registers the Apple ID provider with `ProvisioningAccounts` once. Both IDEs, `ycode provision`
    /// and `ycodebuild` call it at start-up, so the command line uses the signed-in accounts too.
    /// `teamCache` is where account changes update the Team pop-up's cache (tests pass their own).
    public static func registerProvisioning(_ accounts: @autoclosure () -> AppleIDAccounts = .user(),
                                            teamCache: @autoclosure @escaping @Sendable () -> ProvisioningTeamCache = .user()) {
        AppleIDProvisioningRegistration.once.lock.withLock {
            guard !AppleIDProvisioningRegistration.once.done else { return }
            AppleIDProvisioningRegistration.once.done = true
            ProvisioningAccounts.register(AppleIDAccountProvider(accounts: accounts()))
            didChange = { appleID, account in
                let cache = teamCache()
                if let account {
                    try? cache.set(AppleIDAccountProvider.teams(of: account), account: appleID)
                } else {
                    try? cache.remove(account: appleID)
                }
            }
        }
    }
}

final class AppleIDProvisioningRegistration: @unchecked Sendable {
    static let once = AppleIDProvisioningRegistration()
    let lock = NSLock()
    var done = false
}
