import Foundation
import YcodeCodeSigner

/// A kind of account that can provision: App Store Connect API keys (this
/// module) and Apple IDs (B7-APPLEID). Register one with
/// `ProvisioningAccounts.register(_:)` at start-up.
public protocol ProvisioningAccountProvider: Sendable {
    /// The accounts of this kind Settings ▸ Accounts lists.
    func accounts() -> [ProvisioningAccountInfo]
    /// The service for one of them (nil when it is not this provider's).
    func service(for account: ProvisioningAccountInfo, environment: [String: String]) -> (any ProvisioningService)?
}

/// Every account that can provision, and the teams each reaches.
///
/// Teams are cached (`ProvisioningTeamCache`) so the Team pop-up lists
/// them without a request; `refreshTeams` asks the accounts again (when an
/// account is added, and from Accounts' team list).
public enum ProvisioningAccounts {
    final class Registry: @unchecked Sendable {
        let lock = NSLock()
        var providers: [any ProvisioningAccountProvider] = [AppStoreConnectAccountProvider()]
    }
    static let registry = Registry()

    /// Adds a provider (B7-APPLEID: its Apple ID provider).
    public static func register(_ provider: any ProvisioningAccountProvider) {
        registry.lock.withLock { registry.providers.append(provider) }
    }

    /// Replaces the providers (tests).
    public static func setProviders(_ providers: [any ProvisioningAccountProvider]) {
        registry.lock.withLock { registry.providers = providers }
    }

    public static var providers: [any ProvisioningAccountProvider] { registry.lock.withLock { registry.providers } }

    public static func accounts() -> [ProvisioningAccountInfo] { providers.flatMap { $0.accounts() } }

    public static func service(for account: ProvisioningAccountInfo,
                               environment: [String: String] = ProcessInfo.processInfo.environment) -> (any ProvisioningService)? {
        for p in providers { if let s = p.service(for: account, environment: environment) { return s } }
        return nil
    }

    /// The teams of every account, from the cache.
    public static func cachedTeams(cache: ProvisioningTeamCache = .user()) -> [ProvisioningTeam] {
        let known = Set(accounts().map(\.id))
        return cache.all().filter { known.contains($0.accountID) }
    }

    /// The service for a team: the first account whose cached teams include it.
    public static func service(forTeam team: String, cache: ProvisioningTeamCache = .user(),
                               environment: [String: String] = ProcessInfo.processInfo.environment) -> (any ProvisioningService)? {
        let accounts = accounts()
        let owner = cache.all().first { $0.id == team && accounts.map(\.id).contains($0.accountID) }?.accountID
        let ordered = accounts.filter { $0.id == owner } + accounts.filter { $0.id != owner }
        for a in ordered {
            if a.id == owner || cache.teams(account: a.id).isEmpty, let s = service(for: a, environment: environment) { return s }
        }
        return nil
    }

    /// Asks every account for its teams and caches them. Returns the
    /// accounts that failed, with their errors.
    @discardableResult
    public static func refreshTeams(cache: ProvisioningTeamCache = .user(),
                                    environment: [String: String] = ProcessInfo.processInfo.environment) async -> [String: ProvisioningError] {
        var failures: [String: ProvisioningError] = [:]
        for a in accounts() {
            guard let s = service(for: a, environment: environment) else { continue }
            do {
                try cache.set(try await s.teams(), account: a.id)
            } catch let e as ProvisioningError {
                failures[a.id] = e
            } catch {
                failures[a.id] = .transport("\(error)")
            }
        }
        return failures
    }
}

/// The App Store Connect API keys Settings ▸ Accounts keeps
/// (`Application Support/Ycode/AppStoreConnectKeys.json`, written by
/// `YcodeIDECore.AppStoreConnectKeyFileStore`: key ID, issuer ID and the
/// `.p8` file's path).
public struct AppStoreConnectAccountProvider: ProvisioningAccountProvider {
    public var file: URL

    /// Ycode's key list, or the file `YCODE_ACCOUNTS_KEYS` names (walks).
    public static var defaultFile: URL {
        if let path = ProcessInfo.processInfo.environment["YCODE_ACCOUNTS_KEYS"], !path.isEmpty { return URL(fileURLWithPath: path) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Ycode/AppStoreConnectKeys.json")
    }

    public init(file: URL = AppStoreConnectAccountProvider.defaultFile) { self.file = file }

    struct Record: Codable {
        var keyID: String
        var issuerID: String
        var keyFile: URL
    }

    func records() -> [Record] {
        guard let data = FileManager.default.contents(atPath: file.path) else { return [] }
        return (try? JSONDecoder().decode([Record].self, from: data)) ?? []
    }

    public func accounts() -> [ProvisioningAccountInfo] {
        records().map { ProvisioningAccountInfo(id: $0.keyID, kind: AppStoreConnectProvisioning.accountKind, title: $0.keyID) }
    }

    public func service(for account: ProvisioningAccountInfo, environment: [String: String]) -> (any ProvisioningService)? {
        guard account.kind == AppStoreConnectProvisioning.accountKind, let r = records().first(where: { $0.keyID == account.id }) else { return nil }
        return AppStoreConnectProvisioning(key: AppStoreConnectKey(keyID: r.keyID, issuerID: r.issuerID, keyFile: r.keyFile),
                                           transport: ProvisioningNetwork.transport(environment: environment))
    }
}

/// The teams each account reached last time
/// (`Application Support/Ycode/ProvisioningTeams.json`: account ID → teams).
/// Team IDs and names only; nothing secret.
public struct ProvisioningTeamCache: Sendable {
    public var url: URL

    public init(url: URL) { self.url = url }

    /// Ycode's cache, or the file `YCODE_PROVISIONING_TEAMS` names (walks).
    public static func user() -> ProvisioningTeamCache {
        if let path = ProcessInfo.processInfo.environment["YCODE_PROVISIONING_TEAMS"], !path.isEmpty {
            return ProvisioningTeamCache(url: URL(fileURLWithPath: path))
        }
        return ProvisioningTeamCache(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Ycode/ProvisioningTeams.json"))
    }

    func read() -> [String: [ProvisioningTeam]] {
        guard let data = FileManager.default.contents(atPath: url.path) else { return [:] }
        return (try? JSONDecoder().decode([String: [ProvisioningTeam]].self, from: data)) ?? [:]
    }

    public func teams(account: String) -> [ProvisioningTeam] { read()[account] ?? [] }

    /// Every cached team, sorted by name, each team once.
    public func all() -> [ProvisioningTeam] {
        var seen = Set<String>()
        return read().values.flatMap { $0 }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }.filter { seen.insert($0.id).inserted }
    }

    public func set(_ teams: [ProvisioningTeam], account: String) throws {
        var all = read()
        all[account] = teams
        try write(all)
    }

    public func remove(account: String) throws {
        var all = read()
        all[account] = nil
        try write(all)
    }

    func write(_ all: [String: [ProvisioningTeam]]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(all).write(to: url, options: .atomic)
    }
}
