import Foundation
import YcodeCodeSigner
import YcodeProvisioning
import YcodeSigning

/// Settings ▸ Accounts' provisioning part (B7-AUTOPROV), shared by the macOS
/// IDE (`AccountsProvisioningCard` in YcodeUI) and the Linux IDE
/// (`AccountsProvisioningSection` in ycode-ide): under the account list, the
/// selected account's teams (Team, Team ID), "Download Manual Profiles" and
/// "Manage Certificates…" whose + creates an Apple Development or Apple
/// Distribution certificate through the account. Texts are Ycode's
/// (automatic-provisioning.md §Accounts); the layout follows the reference's
/// account detail (a teams table, then the two buttons on the right).
public enum AccountsProvisioning {
    public static let teamsHeader = "Teams"
    public static let teamColumn = "Team"
    public static let teamIDColumn = "Team ID"
    public static let downloadProfilesTitle = "Download Manual Profiles"
    public static let manageCertificatesTitle = "Manage Certificates…"
    public static let manageCertificatesSheetTitle = "Signing certificates for "
    public static let refreshTitle = "Refresh"
    public static let noTeamsText = "No teams yet. Refresh asks the account for its team."
    public static let selectAccountText = "Select an account to see its teams."
    public static let workingText = "Contacting the account…"
    public static let signInAgainText = "sign in to the account again"
    public static func downloadedText(_ n: Int) -> String { n == 1 ? "Downloaded 1 profile." : "Downloaded \(n) profiles." }
    public static func createdText(_ name: String) -> String { "Created \u{201C}\(name)\u{201D}." }
    public static let noCertificatesText = "No signing certificates for this team on this computer."
    public static let doneTitle = "Done"
    /// The + menu of Manage Certificates: the certificates Ycode creates through the account.
    public static let createCertificateItems: [(title: String, kind: ProvisioningCertificateKind)] = [
        ("Apple Development", .development), ("Apple Distribution", .distribution),
    ]

    /// The service for an App Store Connect key the Accounts list holds.
    public static func service(for key: AppStoreConnectAPIKey, environment: [String: String] = ProcessInfo.processInfo.environment)
        -> any ProvisioningService {
        AppStoreConnectProvisioning(key: AppStoreConnectKey(keyID: key.keyID, issuerID: key.issuerID, keyFile: key.keyFile),
                                    transport: ProvisioningNetwork.transport(environment: environment))
    }

    static func failure(_ error: Error) -> ProvisioningError {
        (error as? ProvisioningError) ?? .transport("\(error)")
    }

    /// Download Manual Profiles: every active profile of each team,
    /// installed where `ProfileStore` finds them. Returns how many.
    public static func downloadManualProfiles(service: any ProvisioningService, teams: [ProvisioningTeam], directory: URL) async throws -> Int {
        var count = 0
        for team in teams.isEmpty ? [ProvisioningTeam(id: "", name: "", accountID: service.account.id)] : teams {
            for p in try await service.profiles(team: team.id, bundleID: nil, types: []) where p.isActive {
                let data: Data
                if let c = p.content { data = c } else { data = try await service.downloadProfile(team: team.id, p) }
                let mac = p.type.platform == .macOS || p.type.platform == .macCatalyst
                _ = try AutomaticProvisioner.install(data, uuid: p.uuid.isEmpty ? p.id : p.uuid, mac: mac, into: directory)
                count += 1
            }
        }
        return count
    }

    /// Manage Certificates' +: a new key and CSR here, the certificate from
    /// the account, both kept by the keyring (Ycode's identity store).
    public static func createCertificate(_ kind: ProvisioningCertificateKind, service: any ProvisioningService, team: String,
                                         keyring: any ProvisioningKeyring) async throws -> SigningIdentity {
        let csr = try CertificateSigningRequest.make(commonName: ProvisioningTexts.csrCommonName(kind))
        let cert = try await service.createCertificate(team: team, kind: kind, csr: csr)
        guard let der = cert.content else { throw ProvisioningError.transport("the new certificate has no content") }
        return try keyring.add(certificate: [UInt8](der), key: csr.privateKey)
    }

    /// The identities Manage Certificates lists for a team: those whose key
    /// is in Ycode's identity store (and the keychain's on macOS), by name.
    public static func identities(team: String, store: YcodeIdentityStore) -> [SigningIdentity] {
        store.identities().filter { team.isEmpty || $0.team == team }.sorted { $0.name < $1.name }
    }
}

/// The state behind the Accounts provisioning part on both IDEs: the
/// selected account (an App Store Connect key, or an Apple Account), its
/// cached teams, and the status line (progress, a result, or an error).
/// Both kinds work through a `ProvisioningService`. Work runs in a task;
/// `onChange` redraws.
@MainActor
public final class AccountsProvisioningState {
    public private(set) var key: AppStoreConnectAPIKey?
    /// The selected Apple Account (B7-APPLEID), when `key` is nil.
    public private(set) var account: ProvisioningAccountInfo?
    /// Makes the Apple Account's service when work starts (nil: it cannot be reached now).
    var accountService: (@MainActor () -> (any ProvisioningService)?)?
    /// A key or an Apple Account is selected.
    public var hasAccount: Bool { key != nil || account != nil }
    var accountID: String? { key?.keyID ?? account?.id }
    public private(set) var teams: [ProvisioningTeam] = []
    public private(set) var status: String?
    public private(set) var statusIsError = false
    public private(set) var isWorking = false
    public var onChange: (() -> Void)?

    public let cache: ProvisioningTeamCache
    public let profilesDirectory: URL
    public let store: YcodeIdentityStore
    let environment: [String: String]
    let makeService: (AppStoreConnectAPIKey) -> any ProvisioningService

    /// The process's state (the panes share it). In a test process it keeps
    /// its cache, profiles and keys in a temporary folder, so tests never
    /// touch the user's; tests may replace it.
    public static var shared: AccountsProvisioningState = {
        guard ProvisioningNetwork.isTestProcess else { return AccountsProvisioningState() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-accounts-provisioning-\(ProcessInfo.processInfo.processIdentifier)")
        return AccountsProvisioningState(cache: ProvisioningTeamCache(url: dir.appendingPathComponent("teams.json")),
                                         profilesDirectory: dir.appendingPathComponent("Profiles"),
                                         store: YcodeIdentityStore(directory: dir.appendingPathComponent("store"), keyProvider: .memory()))
    }()

    public init(cache: ProvisioningTeamCache = .user(), profilesDirectory: URL? = nil, store: YcodeIdentityStore? = nil,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                makeService: ((AppStoreConnectAPIKey) -> any ProvisioningService)? = nil) {
        self.cache = cache
        self.environment = environment
        self.profilesDirectory = profilesDirectory ?? AutomaticProvisioner.defaultProfilesDirectory(environment: environment)
        self.store = store ?? .user(environment: environment)
        self.makeService = makeService ?? { AccountsProvisioning.service(for: $0, environment: environment) }
    }

    /// Selects a key (nil: none): its teams come from the cache.
    public func select(_ key: AppStoreConnectAPIKey?) {
        guard key != self.key || account != nil else { return }
        self.key = key
        account = nil
        accountService = nil
        teams = key.map { cache.teams(account: $0.keyID) } ?? []
        status = nil
        statusIsError = false
        onChange?()
    }

    /// Selects an Apple Account: its teams come from the cache, else
    /// `known` (the teams the account was signed in with); `service` makes
    /// its service when Refresh, Download or a create starts.
    public func select(account: ProvisioningAccountInfo, teams known: [ProvisioningTeam],
                       service: @escaping @MainActor () -> (any ProvisioningService)?) {
        accountService = service
        guard account != self.account || key != nil else { return }
        key = nil
        self.account = account
        let cached = cache.teams(account: account.id)
        teams = cached.isEmpty ? known : cached
        status = nil
        statusIsError = false
        onChange?()
    }

    func run(_ work: @escaping @MainActor (any ProvisioningService, String) async throws -> String) async {
        guard let id = accountID, !isWorking else { return }
        isWorking = true
        status = AccountsProvisioning.workingText
        statusIsError = false
        onChange?()
        do {
            let service: any ProvisioningService
            if let key { service = makeService(key) } else if let s = accountService?() { service = s } else {
                throw ProvisioningError.notAuthorized(account: account?.title ?? id, detail: AccountsProvisioning.signInAgainText)
            }
            status = try await work(service, id)
        } catch {
            status = AccountsProvisioning.failure(error).description
            statusIsError = true
        }
        isWorking = false
        onChange?()
    }

    /// Asks the account for its teams and caches them.
    public func refreshTeams() async {
        await run { service, id in
            let t = try await service.teams()
            try? self.cache.set(t, account: id)
            self.teams = t
            return t.isEmpty ? AccountsProvisioning.noTeamsText : t.map(\.menuTitle).joined(separator: ", ")
        }
    }

    /// Download Manual Profiles.
    public func downloadManualProfiles() async {
        await run { service, id in
            if self.teams.isEmpty {
                self.teams = try await service.teams()
                try? self.cache.set(self.teams, account: id)
            }
            let n = try await AccountsProvisioning.downloadManualProfiles(service: service, teams: self.teams, directory: self.profilesDirectory)
            return AccountsProvisioning.downloadedText(n)
        }
    }

    /// Manage Certificates' + (`kind`: Apple Development or Apple Distribution).
    public func createCertificate(_ kind: ProvisioningCertificateKind) async {
        await run { service, id in
            if self.teams.isEmpty {
                self.teams = try await service.teams()
                try? self.cache.set(self.teams, account: id)
            }
            let identity = try await AccountsProvisioning.createCertificate(kind, service: service, team: self.teams.first?.id ?? "",
                                                                             keyring: self.store)
            return AccountsProvisioning.createdText(identity.name)
        }
    }

    /// Shows `text` in the status line (Import Profiles…' result).
    public func report(_ text: String, isError: Bool = false) {
        status = text
        statusIsError = isError
        onChange?()
    }

    /// The certificates Manage Certificates lists for the selected key's team.
    public var identities: [SigningIdentity] { AccountsProvisioning.identities(team: teams.first?.id ?? "", store: store) }
}
