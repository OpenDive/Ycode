import Crypto
import Foundation
import YcodeCodeSigner
import YcodeSigning

/// What a target needs provisioned: one bundle ID, for one platform and
/// destination (`AutomaticSigning.request(settings:…)` builds it from a
/// target's build settings).
public struct AutomaticProvisioningRequest: Equatable, Sendable {
    public var team: String
    public var bundleIdentifier: String
    public var targetName: String
    public var platform: ProvisioningProfilePlatform
    public var distribution: ProvisioningDistribution
    /// The target's entitlements (settings expanded); they choose the capabilities.
    public var entitlements: Entitlements
    /// Devices to register first (`-allowProvisioningDeviceRegistration`):
    /// name and UDID. Physical devices are out of scope in beta 7, so the
    /// IDE passes none.
    public var registerDevices: [DeviceRegistration]

    public struct DeviceRegistration: Equatable, Sendable {
        public var name: String
        public var udid: String
        public init(name: String, udid: String) {
            self.name = name
            self.udid = udid
        }
    }

    public init(team: String, bundleIdentifier: String, targetName: String = "", platform: ProvisioningProfilePlatform = .iOS,
                distribution: ProvisioningDistribution = .development, entitlements: Entitlements = [:], registerDevices: [DeviceRegistration] = []) {
        self.team = team
        self.bundleIdentifier = bundleIdentifier
        self.targetName = targetName
        self.platform = platform
        self.distribution = distribution
        self.entitlements = entitlements
        self.registerDevices = registerDevices
    }

    /// The profile type the request needs.
    public var profileType: ProvisioningProfileType? { ProvisioningProfileType(platform: platform, distribution: distribution) }
}

/// One step's progress, for the status rows and the build log.
public struct ProvisioningProgress: Equatable, Sendable {
    public enum Step: String, Sendable {
        case account, bundleID, capabilities, certificate, devices, profile, install
    }
    public var step: Step
    public var message: String
    public init(_ step: Step, _ message: String) {
        self.step = step
        self.message = message
    }
}

/// What provisioning did.
public struct AutomaticProvisioningResult: Sendable {
    public var bundleID: ProvisioningBundleID
    /// Capabilities it enabled (empty when the App ID already had them).
    public var enabledCapabilities: [ProvisioningCapabilityType]
    public var certificate: ProvisioningCertificate
    /// The identity the certificate gives (SHA-1, common name, team).
    public var identity: SigningIdentity
    public var certificateCreated: Bool
    /// The installed profile (with its `path`).
    public var profile: ProvisioningProfile
    public var profileCreated: Bool
    /// Every progress message, in order (the build log's lines).
    public var log: [String]
}

/// Where the private keys of the user's certificates are: Ycode's identity
/// store (both platforms) and, on macOS, the keychain.
public protocol ProvisioningKeyring: Sendable {
    /// SHA-1s (upper-case hex) of the certificates whose private key is here.
    func identityHashes() -> Set<String>
    /// Keeps a new certificate and its private key; returns the identity.
    func add(certificate der: [UInt8], key: CodeSigningKey) throws -> SigningIdentity
}

extension YcodeIdentityStore: ProvisioningKeyring {
    public func identityHashes() -> Set<String> { Set(identities().map { $0.hash.uppercased() }) }

    public func add(certificate der: [UInt8], key: CodeSigningKey) throws -> SigningIdentity {
        try add(CodeSigningIdentity(certificate: CodeSigningCertificate(der: der), key: key))
    }
}

/// The user's keys: Ycode's identity store, plus the keychain's identities
/// on macOS (read only: a certificate Ycode creates goes into the store).
public struct UserProvisioningKeyring: ProvisioningKeyring {
    public var store: YcodeIdentityStore
    public var includeKeychain: Bool

    public init(store: YcodeIdentityStore = .user(), includeKeychain: Bool = true) {
        self.store = store
        self.includeKeychain = includeKeychain
    }

    public func identityHashes() -> Set<String> {
        var out = store.identityHashes()
        #if os(macOS)
        if includeKeychain { out.formUnion(Keychain.identities().map { $0.hash.uppercased() }) }
        #endif
        return out
    }

    public func add(certificate der: [UInt8], key: CodeSigningKey) throws -> SigningIdentity {
        try store.add(certificate: der, key: key)
    }
}

/// Runs "Automatically manage signing" for one target against any
/// `ProvisioningService` (specs/ide/automatic-provisioning.md):
///
/// 1. the bundle ID: found, or registered;
/// 2. capabilities: those the entitlements need are enabled (none removed);
/// 3. a certificate of the destination's kind whose private key is on this
///    computer: found, or created from a new key and CSR (the key goes to
///    the keyring);
/// 4. devices (development and ad hoc): the requested ones registered, the
///    team's enabled ones listed; none is an error;
/// 5. a profile of the right type that is active, not expired, lists the
///    certificate and every device and allows the entitlements: found, or
///    created (a Ycode-made one it replaces is deleted first);
/// 6. the profile is installed where `ProfileStore` finds it.
public struct AutomaticProvisioner: Sendable {
    public var service: any ProvisioningService
    public var keyring: any ProvisioningKeyring
    /// The folder profiles are installed into.
    public var profilesDirectory: URL
    public var now: @Sendable () -> Date
    /// Makes the key and CSR for a new certificate (tests pass a fixed key).
    public var makeCSR: @Sendable (_ commonName: String) throws -> CertificateSigningRequest

    public init(service: any ProvisioningService, keyring: any ProvisioningKeyring, profilesDirectory: URL,
                now: @escaping @Sendable () -> Date = { Date() },
                makeCSR: @escaping @Sendable (_ commonName: String) throws -> CertificateSigningRequest = { try CertificateSigningRequest.make(commonName: $0) }) {
        self.service = service
        self.keyring = keyring
        self.profilesDirectory = profilesDirectory
        self.now = now
        self.makeCSR = makeCSR
    }

    /// The first folder `ProfileStore` reads.
    public static func defaultProfilesDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        URL(fileURLWithPath: ProfileStore.directories(environment: environment)[0])
    }

    public func provision(_ r: AutomaticProvisioningRequest, progress: @Sendable (ProvisioningProgress) -> Void = { _ in }) async throws
        -> AutomaticProvisioningResult {
        var log: [String] = []
        func say(_ step: ProvisioningProgress.Step, _ m: String) {
            log.append(m)
            progress(ProvisioningProgress(step, m))
        }
        guard let type = r.profileType else { throw ProvisioningError.unsupported(ProvisioningTexts.noProfileType(r.platform, r.distribution)) }
        let team = r.team
        say(.account, ProvisioningTexts.checkingAccount(team))

        // 1. Bundle ID.
        let bundle: ProvisioningBundleID
        if let found = try await service.bundleIDs(team: team, identifier: r.bundleIdentifier).first(where: { $0.identifier == r.bundleIdentifier }) {
            bundle = found
        } else {
            say(.bundleID, ProvisioningTexts.registeringBundleID(r.bundleIdentifier))
            bundle = try await service.registerBundleID(team: team, identifier: r.bundleIdentifier,
                                                        name: ProvisioningTexts.appIDName(r.bundleIdentifier),
                                                        platform: r.platform.bundleIDPlatform)
        }

        // 2. Capabilities.
        let wanted = CapabilityEntitlements.required(by: r.entitlements, platform: r.platform.bundleIDPlatform)
        var enabled: [ProvisioningCapabilityType] = []
        if !wanted.isEmpty {
            let have = Set(try await service.capabilities(team: team, bundleID: bundle).map(\.type))
            let missing = wanted.filter { !have.contains($0.type) }
            if !missing.isEmpty {
                say(.capabilities, ProvisioningTexts.updatingCapabilities(r.bundleIdentifier, missing.map(\.type.rawValue)))
                for c in missing { enabled.append(try await service.enableCapability(team: team, bundleID: bundle, c).type) }
            }
        }

        // 3. Certificate with a local key.
        let usableKinds = ProvisioningCertificateKind.usable(for: r.distribution)
        let local = keyring.identityHashes()
        let candidates = try await service.certificates(team: team, kinds: usableKinds).filter { c in
            guard let der = c.content, local.contains(Self.sha1(der)) else { return false }
            return c.expirationDate.map { $0 > now() } ?? true
        }
        var certificate: ProvisioningCertificate
        var identity: SigningIdentity
        let certificateCreated: Bool
        if let best = candidates.max(by: { ($0.expirationDate ?? .distantPast) < ($1.expirationDate ?? .distantPast) }), let der = best.content {
            certificate = best
            identity = Self.identity(der: der, fallbackName: best.name)
            certificateCreated = false
        } else {
            let kind = r.distribution.certificateKind
            say(.certificate, ProvisioningTexts.creatingCertificate(kind))
            let csr = try makeCSR(ProvisioningTexts.csrCommonName(kind))
            certificate = try await service.createCertificate(team: team, kind: kind, csr: csr)
            guard let der = certificate.content else { throw ProvisioningError.transport("the new certificate has no content") }
            identity = try keyring.add(certificate: [UInt8](der), key: csr.privateKey)
            if certificate.name.isEmpty { certificate.name = identity.name }
            certificateCreated = true
        }

        // 4. Devices.
        var devices: [ProvisioningDevice] = []
        if r.distribution.needsDevices {
            var all = try await service.devices(team: team, platform: r.platform.devicePlatform)
            for d in r.registerDevices where !all.contains(where: { $0.udid.caseInsensitiveCompare(d.udid) == .orderedSame }) {
                say(.devices, ProvisioningTexts.registeringDevice(d.name))
                all.append(try await service.registerDevice(team: team, name: d.name, udid: d.udid, platform: r.platform.devicePlatform))
            }
            devices = all.filter(\.isEnabled)
            if devices.isEmpty { throw ProvisioningError.noDevices(team: team) }
        }

        // 5. Profile.
        let records = try await service.profiles(team: team, bundleID: bundle, types: [type])
        var chosen: (ProvisioningProfileRecord, ProvisioningProfile, Data)?
        for record in records.sorted(by: { Self.preference($0) < Self.preference($1) }) where record.isActive && record.type == type {
            if let e = record.expirationDate, e <= now() { continue }
            let data = try await content(record, team: team)
            guard let p = ProfileContent.decode(data),
                  usable(p, certificate: identity.hash, devices: devices, wanted: wanted, bundle: r.bundleIdentifier) else { continue }
            chosen = (record, p, data)
            break
        }
        let profileCreated = chosen == nil
        if chosen == nil {
            let name = ProvisioningTexts.profileName(type, r.bundleIdentifier)
            for old in records where old.name == name {
                say(.profile, ProvisioningTexts.deletingProfile(old.name))
                try await service.deleteProfile(team: team, old)
            }
            say(.profile, ProvisioningTexts.creatingProfile(name))
            let created = try await service.createProfile(team: team, ProvisioningProfileRequest(
                name: name, type: type, bundleID: bundle, certificates: [certificate], devices: devices))
            let data = try await content(created, team: team)
            guard let p = ProfileContent.decode(data) else { throw ProvisioningError.transport("the new profile cannot be read") }
            chosen = (created, p, data)
        } else if let c = chosen {
            say(.profile, ProvisioningTexts.downloadingProfile(c.0.name))
        }
        guard let (record, _, data) = chosen else { throw ProvisioningError.transport("no profile") }

        // 6. Install.
        let url = try Self.install(data, uuid: record.uuid.isEmpty ? (ProfileContent.decode(data)?.uuid ?? record.id) : record.uuid,
                                   mac: type.platform == .macOS || type.platform == .macCatalyst, into: profilesDirectory)
        guard let installed = ProfileContent.decode(data, path: url.path) else { throw ProvisioningError.transport("the profile cannot be read") }
        say(.install, ProvisioningTexts.installedProfile(installed.name))
        return AutomaticProvisioningResult(bundleID: bundle, enabledCapabilities: enabled, certificate: certificate, identity: identity,
                                           certificateCreated: certificateCreated, profile: installed, profileCreated: profileCreated, log: log)
    }

    func content(_ r: ProvisioningProfileRecord, team: String) async throws -> Data {
        if let c = r.content { return c }
        return try await service.downloadProfile(team: team, r)
    }

    /// Ycode's own profiles first, then the rest by name.
    static func preference(_ r: ProvisioningProfileRecord) -> String {
        (r.name.hasPrefix(ProvisioningTexts.profileNamePrefix) ? "0" : "1") + r.name
    }

    /// Whether an existing profile can sign the request.
    func usable(_ p: ProvisioningProfile, certificate: String, devices: [ProvisioningDevice], wanted: [ProvisioningCapabilityRequest],
                bundle: String) -> Bool {
        if p.isExpired(at: now()) || !p.covers(bundleIdentifier: bundle) { return false }
        if !p.certificateHashes.contains(where: { $0.uppercased() == certificate.uppercased() }) { return false }
        let listed = Set(p.provisionedDevices.map { $0.uppercased() })
        if !devices.allSatisfy({ listed.contains($0.udid.uppercased()) }) { return false }
        let keys = Set(p.entitlements.keys)
        for c in wanted {
            let needed = CapabilityEntitlements.table.filter { $0.value == c.type }.map(\.key)
            if !needed.contains(where: keys.contains) { return false }
        }
        return true
    }

    static func sha1(_ der: Data) -> String { Insecure.SHA1.hash(data: der).map { String(format: "%02X", $0) }.joined() }

    static func identity(der: Data, fallbackName: String) -> SigningIdentity {
        if let c = try? CodeSigningCertificate(der: [UInt8](der)) { return c.signingIdentity }
        return SigningIdentity(hash: sha1(der), name: fallbackName)
    }

    /// Writes a profile as `<UUID>.mobileprovision` (`.provisionprofile` for macOS).
    public static func install(_ data: Data, uuid: String, mac: Bool, into directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(uuid).\(mac ? "provisionprofile" : "mobileprovision")")
        try data.write(to: url, options: .atomic)
        return url
    }
}
