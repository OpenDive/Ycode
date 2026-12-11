import Foundation

/// The App Store Connect API keys Settings ▸ Accounts lists, kept in Ycode's
/// user data (`Application Support/Ycode/AppStoreConnectKeys.json`; on
/// Linux Foundation's equivalent under `~/.local/share`). Only each key's
/// ID, issuer ID and the path of the `.p8` file the user chose are
/// recorded; the private key stays in that file and is read when a request
/// is signed (`YcodeCodeSigner.AppStoreConnectKey`). No password or secret
/// is stored. `specs/ide/settings.md` §Accounts, `docs/beta7/b7-signing.md` §5.
public final class AppStoreConnectKeyFileStore: AppStoreConnectKeyStore, @unchecked Sendable {
    public let url: URL
    let lock = NSLock()

    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Ycode/AppStoreConnectKeys.json")
    }

    public init(url: URL = AppStoreConnectKeyFileStore.defaultURL) { self.url = url }

    public func keys() -> [AppStoreConnectAPIKey] {
        lock.lock()
        defer { lock.unlock() }
        return read()
    }

    func read() -> [AppStoreConnectAPIKey] {
        guard let data = FileManager.default.contents(atPath: url.path) else { return [] }
        return (try? JSONDecoder().decode([AppStoreConnectAPIKey].self, from: data)) ?? []
    }

    func write(_ keys: [AppStoreConnectAPIKey]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(keys).write(to: url, options: .atomic)
    }

    /// Adds a key, or replaces the one with the same key ID.
    public func add(_ key: AppStoreConnectAPIKey) throws {
        lock.lock()
        defer { lock.unlock() }
        var all = read().filter { $0.keyID != key.keyID }
        all.append(key)
        try write(all)
    }

    public func remove(keyID: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try write(read().filter { $0.keyID != keyID })
    }
}
