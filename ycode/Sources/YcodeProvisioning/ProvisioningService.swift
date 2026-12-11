import Foundation

// Automatic provisioning (docs/beta7/b7-autoprov.md "Contract",
// specs/ide/signing.md §3, specs/ide/automatic-provisioning.md): the operations "Automatically manage
// signing" needs from a developer account, independent of how Ycode talks
// to it. Two backends implement `ProvisioningService`:
//
// - `AppStoreConnectProvisioning` (this module): Apple's public App Store
//   Connect REST API with the user's API key (Settings ▸ Accounts).
// - B7-APPLEID: an Apple ID account through Apple's developer services.
//
// `AutomaticProvisioner` runs the steps (bundle ID, capabilities,
// certificate, devices, profile, install) against any backend. Every
// value type here is plain data (Codable, Sendable); nothing in this file
// sends a request.

// MARK: Accounts and teams

/// The account a service acts for: one row of Settings ▸ Accounts.
public struct ProvisioningAccountInfo: Hashable, Sendable, Codable {
    /// Stable ID of the account (the App Store Connect key ID; an Apple ID's
    /// address). Teams are cached under it.
    public var id: String
    /// The kind, as the Accounts list's row title shows it
    /// ("App Store Connect API Key", "Apple ID").
    public var kind: String
    /// The row's detail (the key ID, the Apple ID).
    public var title: String

    public init(id: String, kind: String, title: String) {
        self.id = id
        self.kind = kind
        self.title = title
    }
}

/// A development team an account belongs to.
public struct ProvisioningTeam: Hashable, Sendable, Codable {
    /// The team ID (10 characters), the value of `DEVELOPMENT_TEAM`.
    public var id: String
    /// The team's name ("Example Inc."); the ID when the backend has no name.
    public var name: String
    /// The membership kind when the backend knows it ("Individual",
    /// "Organization", "Enterprise", "Personal Team"); empty otherwise.
    public var kind: String
    /// The account that reaches the team (`ProvisioningAccountInfo.id`).
    public var accountID: String

    public init(id: String, name: String, kind: String = "", accountID: String) {
        self.id = id
        self.name = name
        self.kind = kind
        self.accountID = accountID
    }

    /// The Team pop-up's title: "<name> (<kind>)" when the kind is known,
    /// else the name (`ProvisioningTexts.teamTitle`).
    public var menuTitle: String { ProvisioningTexts.teamTitle(name: name, kind: kind) }
}

// MARK: Platforms and kinds

/// A bundle ID's or a device's platform (App Store Connect's
/// `BundleIdPlatform` / device platform values).
public enum ProvisioningPlatform: String, Hashable, Sendable, Codable, CaseIterable {
    /// iOS, iPadOS, tvOS, watchOS and visionOS share App IDs and devices.
    case iOS = "IOS"
    case macOS = "MAC_OS"
    case universal = "UNIVERSAL"

    /// From an SDK canonical name (`iphoneos27.1`, `macosx`, `xros`, …).
    public init(sdk: String) {
        self = sdk.hasPrefix("macosx") ? .macOS : .iOS
    }
}

/// What a profile is for: the destination of a build or an export.
public enum ProvisioningDistribution: String, Hashable, Sendable, Codable, CaseIterable {
    /// Run and debug on registered devices (Apple Development certificate).
    case development
    /// Install on registered devices without debugging (Release Testing, Ad Hoc).
    case adHoc
    /// App Store Connect and TestFlight.
    case appStore
    /// Apple Developer Enterprise Program, any device.
    case inHouse
    /// macOS outside the App Store (Developer ID).
    case developerID

    /// From an export method of `-exportOptionsPlist` (`specs/ide/distribution.md`).
    public init?(exportMethod: String) {
        switch exportMethod {
        case "development", "debugging": self = .development
        case "ad-hoc", "release-testing": self = .adHoc
        case "app-store", "app-store-connect": self = .appStore
        case "enterprise": self = .inHouse
        case "developer-id": self = .developerID
        default: return nil
        }
    }

    /// Whether the profile lists devices.
    public var needsDevices: Bool { self == .development || self == .adHoc }
    /// The certificate kind a new certificate for this distribution gets.
    public var certificateKind: ProvisioningCertificateKind {
        switch self {
        case .development: .development
        case .developerID: .developerIDApplication
        case .adHoc, .appStore, .inHouse: .distribution
        }
    }
}

/// The platform part of a profile type.
public enum ProvisioningProfilePlatform: String, Hashable, Sendable, Codable, CaseIterable {
    /// iOS, iPadOS, watchOS and visionOS apps.
    case iOS = "IOS"
    case tvOS = "TVOS"
    case macOS = "MAC"
    case macCatalyst = "MAC_CATALYST"

    /// From an SDK canonical name and variant (`SDK_VARIANT` `iosmac` is Mac Catalyst).
    public init(sdk: String, variant: String? = nil) {
        if sdk.hasPrefix("macosx") { self = variant == "iosmac" ? .macCatalyst : .macOS }
        else if sdk.hasPrefix("appletv") { self = .tvOS }
        else { self = .iOS }
    }

    /// The App ID platform a bundle ID for this profile platform is registered with.
    public var bundleIDPlatform: ProvisioningPlatform {
        switch self {
        case .iOS, .tvOS: .iOS
        case .macOS: .macOS
        case .macCatalyst: .universal
        }
    }

    /// The platform of the devices a profile of this platform lists.
    public var devicePlatform: ProvisioningPlatform { self == .macOS || self == .macCatalyst ? .macOS : .iOS }
}

/// A profile type: platform and distribution (App Store Connect's
/// `profileType` names, `IOS_APP_DEVELOPMENT`, …). Unknown names survive a
/// round trip in `rawValue`.
public struct ProvisioningProfileType: RawRepresentable, Hashable, Sendable, Codable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    /// The type for a platform and distribution, or nil where none exists
    /// (macOS has no ad hoc or in-house profiles; only macOS and Mac
    /// Catalyst have Developer ID).
    public init?(platform: ProvisioningProfilePlatform, distribution: ProvisioningDistribution) {
        let suffix: String? = switch (platform, distribution) {
        case (_, .development): "APP_DEVELOPMENT"
        case (.iOS, .adHoc), (.tvOS, .adHoc): "APP_ADHOC"
        case (_, .appStore): "APP_STORE"
        case (.iOS, .inHouse), (.tvOS, .inHouse): "APP_INHOUSE"
        case (.macOS, .developerID), (.macCatalyst, .developerID): "APP_DIRECT"
        default: nil
        }
        guard let suffix else { return nil }
        rawValue = platform.rawValue + "_" + suffix
    }

    public var platform: ProvisioningProfilePlatform? {
        ProvisioningProfilePlatform.allCases.sorted { $0.rawValue.count > $1.rawValue.count }
            .first { rawValue.hasPrefix($0.rawValue + "_APP_") }
    }

    public var distribution: ProvisioningDistribution? {
        if rawValue.hasSuffix("_APP_DEVELOPMENT") { return .development }
        if rawValue.hasSuffix("_APP_ADHOC") { return .adHoc }
        if rawValue.hasSuffix("_APP_STORE") { return .appStore }
        if rawValue.hasSuffix("_APP_INHOUSE") { return .inHouse }
        if rawValue.hasSuffix("_APP_DIRECT") { return .developerID }
        return nil
    }
}

/// A certificate type (App Store Connect's `certificateType` names).
public struct ProvisioningCertificateKind: RawRepresentable, Hashable, Sendable, Codable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    /// Apple Development (all platforms).
    public static let development = Self(rawValue: "DEVELOPMENT")
    /// Apple Distribution (all platforms).
    public static let distribution = Self(rawValue: "DISTRIBUTION")
    public static let iOSDevelopment = Self(rawValue: "IOS_DEVELOPMENT")
    public static let iOSDistribution = Self(rawValue: "IOS_DISTRIBUTION")
    public static let macAppDevelopment = Self(rawValue: "MAC_APP_DEVELOPMENT")
    public static let macAppDistribution = Self(rawValue: "MAC_APP_DISTRIBUTION")
    public static let macInstallerDistribution = Self(rawValue: "MAC_INSTALLER_DISTRIBUTION")
    public static let developerIDApplication = Self(rawValue: "DEVELOPER_ID_APPLICATION")

    /// The kinds whose certificates a profile of `distribution` can list
    /// (the current kind first, then the older per-platform ones).
    public static func usable(for distribution: ProvisioningDistribution) -> [Self] {
        switch distribution {
        case .development: [.development, .iOSDevelopment, .macAppDevelopment]
        case .adHoc, .appStore, .inHouse: [.distribution, .iOSDistribution, .macAppDistribution]
        case .developerID: [.developerIDApplication]
        }
    }

    /// The common-name prefix certificates of this kind carry
    /// ("Apple Development", …), which `CODE_SIGN_IDENTITY` kinds select.
    public var identityKind: String {
        switch self {
        case .development: "Apple Development"
        case .distribution: "Apple Distribution"
        case .iOSDevelopment: "iPhone Developer"
        case .iOSDistribution: "iPhone Distribution"
        case .macAppDevelopment: "Mac Developer"
        case .macAppDistribution: "3rd Party Mac Developer Application"
        case .macInstallerDistribution: "3rd Party Mac Developer Installer"
        case .developerIDApplication: "Developer ID Application"
        default: rawValue
        }
    }
}

// MARK: Resources

/// A registered bundle ID (an App ID).
public struct ProvisioningBundleID: Hashable, Sendable, Codable {
    /// The backend's resource ID (not the bundle identifier).
    public var id: String
    /// The bundle identifier (`com.example.App`, or a wildcard `com.example.*`).
    public var identifier: String
    public var name: String
    public var platform: ProvisioningPlatform
    /// The App ID prefix (the team ID for current teams).
    public var seedID: String

    public init(id: String, identifier: String, name: String, platform: ProvisioningPlatform, seedID: String = "") {
        self.id = id
        self.identifier = identifier
        self.name = name
        self.platform = platform
        self.seedID = seedID
    }
}

/// A capability type (App Store Connect's `capabilityType` names). Unknown
/// names survive in `rawValue`.
public struct ProvisioningCapabilityType: RawRepresentable, Hashable, Sendable, Codable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

/// One setting of a capability and its chosen options
/// (`ICLOUD_VERSION` = [`XCODE_6`], …).
public struct ProvisioningCapabilitySetting: Hashable, Sendable, Codable {
    public var key: String
    public var options: [String]

    public init(key: String, options: [String]) {
        self.key = key
        self.options = options
    }
}

/// A capability enabled on a bundle ID.
public struct ProvisioningCapability: Hashable, Sendable, Codable {
    /// The backend's resource ID.
    public var id: String
    public var type: ProvisioningCapabilityType
    public var settings: [ProvisioningCapabilitySetting]

    public init(id: String, type: ProvisioningCapabilityType, settings: [ProvisioningCapabilitySetting] = []) {
        self.id = id
        self.type = type
        self.settings = settings
    }
}

/// A capability to enable, derived from the target's entitlements
/// (`CapabilityEntitlements.required(by:)`).
public struct ProvisioningCapabilityRequest: Hashable, Sendable, Codable {
    public var type: ProvisioningCapabilityType
    public var settings: [ProvisioningCapabilitySetting]

    public init(type: ProvisioningCapabilityType, settings: [ProvisioningCapabilitySetting] = []) {
        self.type = type
        self.settings = settings
    }
}

/// A certificate the team holds.
public struct ProvisioningCertificate: Hashable, Sendable, Codable {
    /// The backend's resource ID.
    public var id: String
    public var kind: ProvisioningCertificateKind
    /// The certificate's common name ("Apple Development: Jane Doe (ABCDE12345)").
    public var name: String
    /// The short name the portal shows ("Jane Doe").
    public var displayName: String
    /// Serial number, upper-case hex as Apple prints it.
    public var serialNumber: String
    public var expirationDate: Date?
    /// The certificate (DER), when the backend returned it.
    public var content: Data?

    public init(id: String, kind: ProvisioningCertificateKind, name: String, displayName: String = "", serialNumber: String = "",
                expirationDate: Date? = nil, content: Data? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.displayName = displayName
        self.serialNumber = serialNumber
        self.expirationDate = expirationDate
        self.content = content
    }
}

/// A registered device.
public struct ProvisioningDevice: Hashable, Sendable, Codable {
    public var id: String
    public var name: String
    public var udid: String
    public var platform: ProvisioningPlatform
    /// `IPHONE`, `IPAD`, `APPLE_WATCH`, `APPLE_TV`, `APPLE_VISION_PRO`, `MAC`, …
    public var deviceClass: String
    /// Disabled devices are not put into new profiles.
    public var isEnabled: Bool

    public init(id: String, name: String, udid: String, platform: ProvisioningPlatform, deviceClass: String = "", isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.udid = udid
        self.platform = platform
        self.deviceClass = deviceClass
        self.isEnabled = isEnabled
    }
}

/// A provisioning profile as the backend lists it.
public struct ProvisioningProfileRecord: Hashable, Sendable, Codable {
    /// The backend's resource ID.
    public var id: String
    public var name: String
    /// The profile's UUID (the file name it is installed under).
    public var uuid: String
    public var type: ProvisioningProfileType
    /// Active profiles can sign; invalid ones (a certificate revoked, a
    /// capability changed) must be regenerated.
    public var isActive: Bool
    public var expirationDate: Date?
    /// The profile file (CMS), when the backend returned it.
    public var content: Data?
    /// The bundle ID's resource ID, when the backend returned it.
    public var bundleID: String?
    /// The certificates' and devices' resource IDs, when the backend returned them.
    public var certificateIDs: [String]
    public var deviceIDs: [String]

    public init(id: String, name: String, uuid: String, type: ProvisioningProfileType, isActive: Bool = true, expirationDate: Date? = nil,
                content: Data? = nil, bundleID: String? = nil, certificateIDs: [String] = [], deviceIDs: [String] = []) {
        self.id = id
        self.name = name
        self.uuid = uuid
        self.type = type
        self.isActive = isActive
        self.expirationDate = expirationDate
        self.content = content
        self.bundleID = bundleID
        self.certificateIDs = certificateIDs
        self.deviceIDs = deviceIDs
    }
}

/// A profile to create.
public struct ProvisioningProfileRequest: Hashable, Sendable, Codable {
    public var name: String
    public var type: ProvisioningProfileType
    public var bundleID: ProvisioningBundleID
    public var certificates: [ProvisioningCertificate]
    /// Empty for App Store, in-house and Developer ID profiles.
    public var devices: [ProvisioningDevice]

    public init(name: String, type: ProvisioningProfileType, bundleID: ProvisioningBundleID, certificates: [ProvisioningCertificate],
                devices: [ProvisioningDevice] = []) {
        self.name = name
        self.type = type
        self.bundleID = bundleID
        self.certificates = certificates
        self.devices = devices
    }
}

// MARK: Errors

/// Why an operation failed, backend-neutral, so the signing status rows
/// and the issue navigator can say what to do (`ProvisioningTexts`).
public enum ProvisioningError: Error, Hashable, Sendable, CustomStringConvertible {
    /// The account's credentials were refused (401/403, a revoked key, an
    /// expired session).
    case notAuthorized(account: String, detail: String)
    /// The account has no access to the team, or the role cannot do this.
    case forbidden(detail: String)
    /// The team already has the most certificates of this kind it may hold.
    case certificateLimit(kind: ProvisioningCertificateKind, detail: String)
    /// The bundle identifier is registered by another team or not available.
    case bundleIDUnavailable(identifier: String, detail: String)
    /// A development or ad hoc profile needs at least one device.
    case noDevices(team: String)
    /// The backend refused a request (status and its detail text).
    case rejected(status: Int, detail: String)
    /// The backend could not be reached or answered something unreadable.
    case transport(String)
    /// The dry-run transport answered instead of the network.
    case dryRun
    /// The operation is not available with this backend (in-house profiles
    /// through App Store Connect, …).
    case unsupported(String)

    public var description: String { ProvisioningTexts.describe(self) }
}

// MARK: The service

/// The provisioning operations of a developer account. Every call is for
/// one team (`DEVELOPMENT_TEAM`); an App Store Connect key reaches one
/// team, an Apple ID may reach several. Calls throw `ProvisioningError`.
///
/// Conformers: `AppStoreConnectProvisioning` (public REST API, API key);
/// B7-APPLEID's Apple ID service. Tests use `MockProvisioningService` or a
/// mocked HTTP layer; no test sends a request to Apple.
public protocol ProvisioningService: Sendable {
    /// The account it acts for.
    var account: ProvisioningAccountInfo { get }

    /// The teams the account belongs to.
    func teams() async throws -> [ProvisioningTeam]

    /// Bundle IDs, all of them or the one whose identifier is `identifier`.
    func bundleIDs(team: String, identifier: String?) async throws -> [ProvisioningBundleID]
    /// Registers a bundle ID.
    func registerBundleID(team: String, identifier: String, name: String, platform: ProvisioningPlatform) async throws -> ProvisioningBundleID

    /// The capabilities enabled on a bundle ID.
    func capabilities(team: String, bundleID: ProvisioningBundleID) async throws -> [ProvisioningCapability]
    /// Enables a capability (or updates its settings) on a bundle ID.
    func enableCapability(team: String, bundleID: ProvisioningBundleID, _ capability: ProvisioningCapabilityRequest) async throws
        -> ProvisioningCapability
    /// Disables a capability on a bundle ID.
    func disableCapability(team: String, bundleID: ProvisioningBundleID, _ capability: ProvisioningCapability) async throws

    /// The team's certificates of the given kinds (all kinds when empty).
    func certificates(team: String, kinds: [ProvisioningCertificateKind]) async throws -> [ProvisioningCertificate]
    /// Requests a certificate for a CSR the caller made (the private key
    /// stays with the caller). The answer carries the certificate (DER).
    func createCertificate(team: String, kind: ProvisioningCertificateKind, csr: CertificateSigningRequest) async throws
        -> ProvisioningCertificate
    /// Revokes a certificate (Manage Certificates ▸ Revoke).
    func revokeCertificate(team: String, _ certificate: ProvisioningCertificate) async throws

    /// Registered devices of a platform (all platforms when nil).
    func devices(team: String, platform: ProvisioningPlatform?) async throws -> [ProvisioningDevice]
    /// Registers a device.
    func registerDevice(team: String, name: String, udid: String, platform: ProvisioningPlatform) async throws -> ProvisioningDevice

    /// Active and invalid profiles of the given types (all types when
    /// empty), for one bundle ID when `bundleID` is set. Records carry
    /// their content when the backend returns it in the listing.
    func profiles(team: String, bundleID: ProvisioningBundleID?, types: [ProvisioningProfileType]) async throws
        -> [ProvisioningProfileRecord]
    /// Creates a profile; the answer carries its content.
    func createProfile(team: String, _ request: ProvisioningProfileRequest) async throws -> ProvisioningProfileRecord
    /// Deletes a profile (before regenerating one Ycode made).
    func deleteProfile(team: String, _ profile: ProvisioningProfileRecord) async throws
    /// The profile file (CMS) for a record without `content`.
    func downloadProfile(team: String, _ profile: ProvisioningProfileRecord) async throws -> Data
}
