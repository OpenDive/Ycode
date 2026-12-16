// The Apple Accounts Ycode is signed in to (Settings ▸ Accounts).
//
// Two halves, as with Ycode's identity store:
// - `AppleAccounts.json` (public): each account's Apple Account, name,
//   teams and token expiry, and the anisette server the user chose. No
//   secret is in it.
// - The secrets (the developer-services token with the account's directory
//   ID, and an anisette server's provisioning data): the login keychain on
//   macOS (generic passwords, service "Ycode Apple Accounts"); on Linux,
//   files sealed with AES-256-GCM under the identity store's key
//   (`YcodeIdentityStore`'s `StoreKeyProvider`: the Secret Service or the
//   0600 key file).
// The password is never stored: `AppleIDSignIn` holds it in memory for
// one sign-in only.
import Crypto
import Foundation
import YcodeCodeSigner
import YcodeSigning
#if canImport(Security)
import Security
#endif

/// Where secrets go.
public protocol AppleIDSecretStore: Sendable {
    /// Shown in Settings ▸ Accounts ("the login keychain", "the login keyring (Secret Service)", …).
    var name: String { get }
    func read(_ key: String) throws -> Data?
    /// Writes, or removes with nil.
    func write(_ key: String, _ data: Data?) throws
}

/// Secrets in memory (tests).
public final class MemorySecretStore: AppleIDSecretStore, @unchecked Sendable {
    let lock = NSLock()
    var values: [String: Data] = [:]
    public init() {}
    public var name: String { "memory" }
    public func read(_ key: String) throws -> Data? { lock.withLock { values[key] } }
    public func write(_ key: String, _ data: Data?) throws { lock.withLock { values[key] = data } }
    public var keys: [String] { lock.withLock { values.keys.sorted() } }
}

/// Secrets sealed with AES-GCM in files, under a `StoreKeyProvider`'s key.
public struct SealedSecretStore: AppleIDSecretStore {
    public var directory: URL
    public var keyProvider: StoreKeyProvider

    public init(directory: URL, keyProvider: StoreKeyProvider) {
        self.directory = directory
        self.keyProvider = keyProvider
    }

    public var name: String { keyProvider.name }

    func file(_ key: String) -> URL {
        let safe = SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(safe).sealed")
    }

    public func read(_ key: String) throws -> Data? {
        guard let box = FileManager.default.contents(atPath: file(key).path) else { return nil }
        guard let k = try keyProvider.key(create: false) else { return nil }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: box), using: k)
    }

    public func write(_ key: String, _ data: Data?) throws {
        let url = file(key)
        guard let data else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard let k = try keyProvider.key(create: true), let box = try AES.GCM.seal(data, using: k).combined else {
            throw YcodeIdentityStore.StoreError.noStoreKey("no key could be made (\(keyProvider.name))")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try box.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

#if canImport(Security)
/// Generic passwords in the user's login keychain.
public struct KeychainSecretStore: AppleIDSecretStore {
    public var service: String
    public init(service: String = "Ycode Apple Accounts") { self.service = service }
    public var name: String { "the login keychain" }

    func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }

    public func read(_ key: String) throws -> Data? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return out as? Data
    }

    public func write(_ key: String, _ data: Data?) throws {
        guard let data else {
            let status = SecItemDelete(query(key) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            return
        }
        let update = SecItemUpdate(query(key) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw KeychainError(status: update) }
        var add = query(key)
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = service
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public struct KeychainError: Error, CustomStringConvertible {
        public var status: OSStatus
        public var description: String { "The keychain refused the request (\(status))." }
    }
}
#endif

/// One signed-in Apple Account, as the list shows it.
public struct AppleIDAccount: Codable, Equatable, Sendable {
    public var appleID: String
    /// The account holder's name ("" until developer services said it).
    public var name: String
    public var teams: [DeveloperTeam]
    /// When the developer-services token expires (sign in again after).
    public var expiry: Date
    public var added: Date

    public init(appleID: String, name: String = "", teams: [DeveloperTeam] = [], expiry: Date, added: Date = Date()) {
        self.appleID = appleID
        self.name = name
        self.teams = teams
        self.expiry = expiry
        self.added = added
    }
}

/// The public file.
struct AppleAccountsFile: Codable, Equatable {
    var accounts: [AppleIDAccount] = []
    var anisetteServer: AnisetteServerSetting?
}

/// The signed-in accounts, their secrets and the anisette setting.
public final class AppleIDAccounts: @unchecked Sendable {
    public static let fileName = "AppleAccounts.json"
    public let directory: URL
    public let secrets: any AppleIDSecretStore
    let transport: any AppleIDTransport & AppleIDWebSocketFactory
    let lock = NSLock()

    public init(directory: URL, secrets: any AppleIDSecretStore, transport: any AppleIDTransport & AppleIDWebSocketFactory = URLSessionAppleIDTransport()) {
        self.directory = directory
        self.secrets = secrets
        self.transport = transport
    }

    /// The user's: `YCODE_APPLE_ACCOUNTS` (a folder), else `AppleAccounts`
    /// beside Ycode's identity store; secrets in the keychain (macOS) or
    /// sealed beside the file (Linux).
    public static func user(environment: [String: String] = ProcessInfo.processInfo.environment) -> AppleIDAccounts {
        let dir = userDirectory(environment: environment)
        #if canImport(Security)
        let secrets: any AppleIDSecretStore = KeychainSecretStore()
        #else
        let secrets: any AppleIDSecretStore = SealedSecretStore(directory: dir.appendingPathComponent("Secrets", isDirectory: true),
                                                               keyProvider: YcodeIdentityStore.user(environment: environment).keyProvider)
        #endif
        return AppleIDAccounts(directory: dir, secrets: secrets)
    }

    /// The user's Apple Accounts folder (see `user`).
    public static func userDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let p = environment["YCODE_APPLE_ACCOUNTS"], !p.isEmpty { return URL(fileURLWithPath: p, isDirectory: true) }
        return IdentityIndex.directory(environment: environment).deletingLastPathComponent().appendingPathComponent("AppleAccounts", isDirectory: true)
    }

    var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    static func coder() -> (JSONEncoder, JSONDecoder) {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return (e, d)
    }

    func read() -> AppleAccountsFile {
        guard let data = FileManager.default.contents(atPath: fileURL.path) else { return AppleAccountsFile() }
        return (try? Self.coder().1.decode(AppleAccountsFile.self, from: data)) ?? AppleAccountsFile()
    }

    func write(_ f: AppleAccountsFile) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Self.coder().0.encode(f).write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    func update(_ change: (inout AppleAccountsFile) -> Void) throws {
        try lock.withLock {
            var f = read()
            change(&f)
            try write(f)
        }
    }

    /// The accounts, in the order they were added.
    public func accounts() -> [AppleIDAccount] { lock.withLock { read().accounts } }

    public func account(_ appleID: String) -> AppleIDAccount? { accounts().first { $0.appleID == appleID.lowercased() } }

    // MARK: Anisette

    public var anisetteServer: AnisetteServerSetting? { lock.withLock { read().anisetteServer } }

    public func setAnisetteServer(_ s: AnisetteServerSetting?) throws {
        let old = anisetteServer
        try update { $0.anisetteServer = s }
        if old?.url != s?.url { anisetteState.save(nil) }
    }

    static let anisetteKey = "anisette-provisioning"

    /// The anisette provisioning state, sealed with the secrets.
    public var anisetteState: any AnisetteStateStore { SecretAnisetteState(secrets: secrets, key: Self.anisetteKey) }

    /// The transport with the sign-in log around it (`AppleIDLog`: names and statuses only).
    var logged: LoggedAppleIDTransport { LoggedAppleIDTransport(base: transport) }

    /// The anisette source for a sign-in or a request.
    public func anisette() -> any AnisetteProvider {
        AnisetteSetup.provider(server: anisetteServer, state: anisetteState, transport: logged)
    }

    // MARK: Accounts and secrets

    static func secretKey(_ appleID: String) -> String { "account:\(appleID.lowercased())" }

    public func credentials(_ appleID: String) -> AppleIDCredentials? {
        guard let d = try? secrets.read(Self.secretKey(appleID)) else { return nil }
        return try? Self.coder().1.decode(AppleIDCredentials.self, from: d)
    }

    /// Records a finished sign-in (replacing the account if it was there).
    @discardableResult
    public func add(_ credentials: AppleIDCredentials, name: String = "", teams: [DeveloperTeam] = [], now: Date = Date()) throws -> AppleIDAccount {
        try secrets.write(Self.secretKey(credentials.appleID), try Self.coder().0.encode(credentials))
        let account = AppleIDAccount(appleID: credentials.appleID, name: name, teams: teams, expiry: credentials.expiry,
                                     added: self.account(credentials.appleID)?.added ?? now)
        try update { f in
            if let i = f.accounts.firstIndex(where: { $0.appleID == account.appleID }) { f.accounts[i] = account } else { f.accounts.append(account) }
        }
        Self.didChange(account.appleID, account)
        return account
    }

    /// Called after an account is added, refreshed or removed (nil). The IDEs
    /// set it (`registerProvisioning`) to keep the Team pop-up's cache current;
    /// tests leave it doing nothing.
    public nonisolated(unsafe) static var didChange: @Sendable (_ appleID: String, _ account: AppleIDAccount?) -> Void = { _, _ in }

    /// Signs out: forgets the account and its token.
    public func remove(_ appleID: String) throws {
        try secrets.write(Self.secretKey(appleID), nil)
        try update { $0.accounts.removeAll { $0.appleID == appleID.lowercased() } }
        Self.didChange(appleID.lowercased(), nil)
    }

    /// A developer-services client for the account.
    public func client(_ appleID: String, now: @escaping @Sendable () -> Date = { Date() }) throws -> DeveloperServicesClient {
        guard let c = credentials(appleID), !c.isExpired(at: now()) else { throw DeveloperServicesError.sessionExpired }
        return DeveloperServicesClient(credentials: c, transport: logged, anisette: anisette(), now: now)
    }

    /// Reads the account's name and teams again.
    @discardableResult
    public func refresh(_ appleID: String) async throws -> AppleIDAccount {
        let c = try client(appleID)
        let teams = try await c.teams()
        let name = (try? await c.developer().fullName) ?? account(appleID)?.name ?? ""
        return try add(c.credentials, name: name, teams: teams)
    }

    /// Starts a sign-in with the current anisette source.
    public func signIn(appleID: String, password: String) -> AppleIDSignIn {
        AppleIDSignIn(appleID: appleID, password: password, client: GrandSlamClient(transport: logged, anisette: anisette()))
    }

    /// Records a finished sign-in and reads its name and teams.
    public func complete(_ credentials: AppleIDCredentials) async throws -> AppleIDAccount {
        try add(credentials)
        return try await refresh(credentials.appleID)
    }

    /// Every team of every account, with the account it comes from.
    public func teams() -> [(appleID: String, team: DeveloperTeam)] {
        accounts().flatMap { a in a.teams.map { (a.appleID, $0) } }
    }
}

/// The anisette provisioning state kept as a secret.
struct SecretAnisetteState: AnisetteStateStore {
    let secrets: any AppleIDSecretStore
    let key: String
    func load() -> AnisetteProvisioning? {
        guard let d = try? secrets.read(key) else { return nil }
        return try? JSONDecoder().decode(AnisetteProvisioning.self, from: d)
    }
    func save(_ state: AnisetteProvisioning?) {
        try? secrets.write(key, state.flatMap { try? JSONEncoder().encode($0) })
    }
}
