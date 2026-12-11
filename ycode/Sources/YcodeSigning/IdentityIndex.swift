import Foundation

/// The public half of Ycode's identity store (`YcodeCodeSigner.YcodeIdentityStore`):
/// `identities.json` in the store folder lists each identity's SHA-1, name,
/// team, expiry and certificate. The private keys are sealed in separate
/// files and are not read here. Foundation only, so `ycode-swb` (which
/// compiles this module) can offer Ycode's identities to swift-build's
/// provisioning question on Linux, where there is no keychain
/// (specs/ide/signing.md §2, §10).
public enum IdentityIndex {
    public static let fileName = "identities.json"

    /// One entry of `identities.json`.
    public struct Entry: Codable, Equatable, Sendable {
        /// SHA-1 of the certificate, upper-case hex.
        public var hash: String
        public var name: String
        public var team: String?
        public var expires: Date?
        /// The certificate (DER).
        public var certificate: Data
        /// When the identity was imported.
        public var added: Date?

        public init(hash: String, name: String, team: String?, expires: Date?, certificate: Data, added: Date? = nil) {
            self.hash = hash.uppercased()
            self.name = name
            self.team = team
            self.expires = expires
            self.certificate = certificate
            self.added = added
        }

        public var identity: SigningIdentity { SigningIdentity(hash: hash, name: name, team: team, expires: expires) }
    }

    /// The store folder: `YCODE_SIGNING_STORE`, else
    /// `$XDG_DATA_HOME/Ycode/Signing` (`~/.local/share/Ycode/Signing`) on
    /// Linux and `~/Library/Application Support/Ycode/Signing` on macOS.
    public static func directory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let p = environment["YCODE_SIGNING_STORE"], !p.isEmpty { return URL(fileURLWithPath: p, isDirectory: true) }
        let home = environment["HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.homeDirectoryForCurrentUser
        #if os(macOS)
        return home.appendingPathComponent("Library/Application Support/Ycode/Signing", isDirectory: true)
        #else
        let data = environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".local/share", isDirectory: true)
        return data.appendingPathComponent("Ycode/Signing", isDirectory: true)
        #endif
    }

    static func coder() -> (JSONEncoder, JSONDecoder) {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        e.dataEncodingStrategy = .base64
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.dataDecodingStrategy = .base64
        return (e, d)
    }

    /// The entries in `directory` (empty when there is no store).
    public static func entries(in directory: URL) -> [Entry] {
        guard let data = FileManager.default.contents(atPath: directory.appendingPathComponent(fileName).path) else { return [] }
        return (try? coder().1.decode([Entry].self, from: data)) ?? []
    }

    /// Writes the entries (the folder is created with mode 0700).
    public static func write(_ entries: [Entry], to directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try coder().0.encode(entries.sorted { $0.name == $1.name ? $0.hash < $1.hash : $0.name < $1.name })
        let url = directory.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The identities of the store in `directory`.
    public static func identities(in directory: URL) -> [SigningIdentity] { entries(in: directory).map(\.identity) }
}
