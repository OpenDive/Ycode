// The share server's TLS identity: a P-256 key and a self-signed X.509 v3
// certificate (RFC 5280) naming the addresses links use. People check it by
// its SHA-256 fingerprint, which `ycrun share` and the IDEs show and every
// browser's certificate viewer prints. The key stays in the user's share
// folder (mode 0600) so the fingerprint does not change between runs.

import Crypto
import Foundation

/// Minimal DER encoding (X.690) for the one certificate shape we write.
enum DER {
    static func length(_ n: Int) -> [UInt8] {
        if n < 0x80 { return [UInt8(n)] }
        if n < 0x100 { return [0x81, UInt8(n)] }
        if n < 0x10000 { return [0x82, UInt8(n >> 8), UInt8(n & 0xFF)] }
        return [0x83, UInt8(n >> 16), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
    }

    static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] { [tag] + length(content.count) + content }
    static func sequence(_ parts: [[UInt8]]) -> [UInt8] { tlv(0x30, parts.flatMap { $0 }) }
    static func set(_ parts: [[UInt8]]) -> [UInt8] { tlv(0x31, parts.flatMap { $0 }) }

    /// A non-negative INTEGER from big-endian bytes.
    static func integer(_ bytes: [UInt8]) -> [UInt8] {
        var b = Array(bytes.drop { $0 == 0 })
        if b.isEmpty { b = [0] }
        if b[0] & 0x80 != 0 { b.insert(0, at: 0) }
        return tlv(0x02, b)
    }

    static func oid(_ components: [UInt]) -> [UInt8] {
        var out: [UInt8] = [UInt8(components[0] * 40 + components[1])]
        for c in components.dropFirst(2) {
            var v = c
            var chunk: [UInt8] = [UInt8(v & 0x7F)]
            v >>= 7
            while v > 0 {
                chunk.insert(UInt8(v & 0x7F) | 0x80, at: 0)
                v >>= 7
            }
            out += chunk
        }
        return tlv(0x06, out)
    }

    static func utf8String(_ s: String) -> [UInt8] { tlv(0x0C, Array(s.utf8)) }
    static func bitString(_ b: [UInt8]) -> [UInt8] { tlv(0x03, [0] + b) }
    static func octetString(_ b: [UInt8]) -> [UInt8] { tlv(0x04, b) }
    static let `true`: [UInt8] = [0x01, 0x01, 0xFF]

    /// UTCTime (YYMMDDHHMMSSZ) for years before 2050, else GeneralizedTime.
    static func time(_ d: Date) -> [UInt8] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        let y = c.year ?? 2026
        let rest = String(format: "%02d%02d%02d%02d%02dZ", c.month ?? 1, c.day ?? 1, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        if y < 2050 { return tlv(0x17, Array((String(format: "%02d", y % 100) + rest).utf8)) }
        return tlv(0x18, Array((String(format: "%04d", y) + rest).utf8))
    }
}

/// The server's TLS identity.
public struct ShareTLSIdentity: @unchecked Sendable {
    public let key: P256.Signing.PrivateKey
    /// The certificate (DER).
    public let certificate: [UInt8]
    public let names: [String]
    public let notAfter: Date

    /// SHA-256 of the certificate, `AB:CD:…` (as browsers' certificate viewers show it).
    public var fingerprint: String { Self.fingerprint(certificate) }

    public static func fingerprint(_ der: [UInt8]) -> String {
        SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    /// A new self-signed certificate for `names` (IP addresses and host names),
    /// valid from a day ago for `days` days.
    public static func make(names: [String], key: P256.Signing.PrivateKey = P256.Signing.PrivateKey(), now: Date = Date(),
                            days: Int = 30) throws -> ShareTLSIdentity {
        let ecdsaWithSHA256 = DER.sequence([DER.oid([1, 2, 840, 10045, 4, 3, 2])])
        let cn = names.first ?? "localhost"
        let name = DER.sequence([
            DER.set([DER.sequence([DER.oid([2, 5, 4, 10]), DER.utf8String("Ycode")])]),
            DER.set([DER.sequence([DER.oid([2, 5, 4, 3]), DER.utf8String("Ycode device sharing (\(cn))")])]),
        ])
        let notAfter = now.addingTimeInterval(TimeInterval(days) * 86400)
        var serial = [UInt8](repeating: 0, count: 16)
        var g = SystemRandomNumberGenerator()
        for i in serial.indices { serial[i] = UInt8.random(in: 0...255, using: &g) }
        serial[0] &= 0x7F
        var alt: [UInt8] = []
        for n in names {
            if let ip = ipv4Bytes(n) { alt += DER.tlv(0x87, ip) } else { alt += DER.tlv(0x82, Array(n.utf8)) }
        }
        func ext(_ id: [UInt], critical: Bool, _ value: [UInt8]) -> [UInt8] {
            DER.sequence([DER.oid(id)] + (critical ? [DER.true] : []) + [DER.octetString(value)])
        }
        let extensions = DER.sequence([
            ext([2, 5, 29, 19], critical: true, DER.sequence([])),                                   // basicConstraints: not a CA
            ext([2, 5, 29, 15], critical: true, DER.tlv(0x03, [0x07, 0x80])),                       // keyUsage: digitalSignature
            ext([2, 5, 29, 37], critical: false, DER.sequence([DER.oid([1, 3, 6, 1, 5, 5, 7, 3, 1])])),  // extKeyUsage: serverAuth
            ext([2, 5, 29, 17], critical: false, DER.tlv(0x30, alt)),                               // subjectAltName
        ])
        let tbs = DER.sequence([
            DER.tlv(0xA0, DER.integer([2])),
            DER.integer(serial),
            ecdsaWithSHA256,
            name,
            DER.sequence([DER.time(now.addingTimeInterval(-86400)), DER.time(notAfter)]),
            name,
            Array(key.publicKey.derRepresentation),
            DER.tlv(0xA3, extensions),
        ])
        let signature = try key.signature(for: tbs).derRepresentation
        let cert = DER.sequence([tbs, ecdsaWithSHA256, DER.bitString(Array(signature))])
        return ShareTLSIdentity(key: key, certificate: cert, names: names, notAfter: notAfter)
    }

    static func ipv4Bytes(_ s: String) -> [UInt8]? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let b = parts.compactMap { UInt8($0) }
        return b.count == 4 ? b : nil
    }

    // MARK: Keeping it

    /// The identity in `folder` (`tls-key.raw`, 0600, and `tls-cert.der`) when
    /// it names `names` and has more than two days left; else a new one there.
    public static func load(folder: URL, names: [String], now: Date = Date()) throws -> ShareTLSIdentity {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let keyURL = folder.appendingPathComponent("tls-key.raw")
        let certURL = folder.appendingPathComponent("tls-cert.der")
        let metaURL = folder.appendingPathComponent("tls-names.json")
        struct Meta: Codable { var names: [String]; var notAfter: Date }
        let key: P256.Signing.PrivateKey
        if let raw = try? Data(contentsOf: keyURL), raw.count == 32, let k = try? P256.Signing.PrivateKey(rawRepresentation: raw) {
            key = k
            if let cert = try? Data(contentsOf: certURL), let m = try? ShareJSON.decoder.decode(Meta.self, from: Data(contentsOf: metaURL)),
               m.names == names, m.notAfter.timeIntervalSince(now) > 2 * 86400 {
                return ShareTLSIdentity(key: k, certificate: Array(cert), names: names, notAfter: m.notAfter)
            }
        } else {
            key = P256.Signing.PrivateKey()
            fm.createFile(atPath: keyURL.path, contents: key.rawRepresentation, attributes: [.posixPermissions: 0o600])
        }
        let id = try make(names: names, key: key, now: now)
        try Data(id.certificate).write(to: certURL)
        try ShareJSON.encoder.encode(Meta(names: names, notAfter: id.notAfter)).write(to: metaURL)
        return id
    }
}
