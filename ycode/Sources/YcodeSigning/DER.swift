import Foundation

/// One element of an ASN.1 BER/DER encoding (ITU-T X.690), read eagerly.
/// Signing reads certificates, provisioning profiles (CMS) and PKCS #12
/// files with it; all are small. Indefinite lengths and constructed
/// strings (BER, as some PKCS #12 writers use) are accepted.
public struct ASN1Node: Sendable {
    public var tag: UInt8
    /// The whole encoding: header and contents.
    public var encoded: [UInt8]
    /// The contents (for a primitive element) or the children's encodings.
    public var content: [UInt8]
    public var children: [ASN1Node]

    public var isConstructed: Bool { tag & 0x20 != 0 }

    init(tag: UInt8, encoded: [UInt8], content: [UInt8], children: [ASN1Node]) {
        self.tag = tag
        self.encoded = encoded
        self.content = content
        self.children = children
    }

    public enum ParseError: Error, Equatable, CustomStringConvertible {
        case truncated, badLength, unexpected(String)
        public var description: String {
            switch self {
            case .truncated: "the ASN.1 data is truncated"
            case .badLength: "the ASN.1 data has an invalid length"
            case .unexpected(let what): "unexpected ASN.1 data: \(what)"
            }
        }
    }

    /// Parses one element at the start of `bytes`.
    public init(_ bytes: [UInt8]) throws {
        var i = 0
        self = try Self.parse(bytes, &i)
    }

    /// Parses every element in `bytes`.
    public static func sequence(_ bytes: [UInt8]) throws -> [ASN1Node] {
        var i = 0
        var out: [ASN1Node] = []
        while i < bytes.count { out.append(try parse(bytes, &i)) }
        return out
    }

    static func parse(_ b: [UInt8], _ i: inout Int) throws -> ASN1Node {
        let start = i
        guard i + 1 < b.count else { throw ParseError.truncated }
        let tag = b[i]
        // Multi-byte tags (number 31 and above) do not occur in the formats read here.
        guard tag & 0x1F != 0x1F else { throw ParseError.unexpected("a multi-byte tag") }
        i += 1
        let first = b[i]
        i += 1
        var children: [ASN1Node] = []
        if first == 0x80 {
            // Indefinite length: constructed only, ends with 00 00.
            guard tag & 0x20 != 0 else { throw ParseError.badLength }
            while true {
                guard i + 1 < b.count else { throw ParseError.truncated }
                if b[i] == 0 && b[i + 1] == 0 { i += 2; break }
                children.append(try parse(b, &i))
            }
            let encoded = Array(b[start..<i])
            return ASN1Node(tag: tag, encoded: encoded, content: Array(b[(start + 2)..<(i - 2)]), children: children)
        }
        var length = Int(first)
        if first & 0x80 != 0 {
            let n = Int(first & 0x7F)
            guard n > 0, n <= 4, i + n <= b.count else { throw ParseError.badLength }
            length = 0
            for k in 0..<n { length = length << 8 | Int(b[i + k]) }
            i += n
        }
        guard length >= 0, i + length <= b.count else { throw ParseError.truncated }
        let contentRange = i..<(i + length)
        if tag & 0x20 != 0 {
            var j = contentRange.lowerBound
            while j < contentRange.upperBound { children.append(try parse(b, &j)) }
            guard j == contentRange.upperBound else { throw ParseError.badLength }
        }
        i += length
        return ASN1Node(tag: tag, encoded: Array(b[start..<i]), content: Array(b[contentRange]), children: children)
    }

    /// The bytes of a string type, concatenating the pieces of a
    /// constructed (BER) string.
    public var octets: [UInt8] {
        isConstructed ? children.flatMap(\.octets) : content
    }

    /// The dotted form of an OBJECT IDENTIFIER.
    public var oid: String? {
        guard tag == 0x06, !content.isEmpty else { return nil }
        var parts: [UInt64] = []
        var value: UInt64 = 0
        for byte in content {
            value = value << 7 | UInt64(byte & 0x7F)
            if byte & 0x80 == 0 { parts.append(value); value = 0 }
        }
        guard let first = parts.first else { return nil }
        let head: [UInt64] = first < 40 ? [0, first] : first < 80 ? [1, first - 40] : [2, first - 80]
        return (head + parts.dropFirst()).map(String.init).joined(separator: ".")
    }

    /// An INTEGER that fits in an Int.
    public var intValue: Int? {
        guard tag == 0x02, !content.isEmpty, content.count <= 8 else { return nil }
        var v = Int(Int8(bitPattern: content[0]))
        for byte in content.dropFirst() { v = v << 8 | Int(byte) }
        return v
    }

    /// Child `n`, or an error naming what was expected.
    public func child(_ n: Int, _ what: String) throws -> ASN1Node {
        guard n < children.count else { throw ParseError.unexpected("missing \(what)") }
        return children[n]
    }
}

/// DER encoding (ITU-T X.690) of the few types signing writes.
public enum DER {
    public static func length(_ n: Int) -> [UInt8] {
        if n < 0x80 { return [UInt8(n)] }
        var bytes: [UInt8] = []
        var v = n
        while v > 0 { bytes.insert(UInt8(v & 0xFF), at: 0); v >>= 8 }
        return [0x80 | UInt8(bytes.count)] + bytes
    }

    public static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] { [tag] + length(content.count) + content }
    public static func sequence(_ items: [[UInt8]]) -> [UInt8] { tlv(0x30, items.flatMap { $0 }) }
    /// A SET OF; DER sorts the elements by their encodings.
    public static func set(_ items: [[UInt8]]) -> [UInt8] {
        tlv(0x31, items.sorted { $0.lexicographicallyPrecedes($1) }.flatMap { $0 })
    }
    /// `[n] EXPLICIT` (constructed, context-specific).
    public static func explicit(_ n: UInt8, _ content: [UInt8]) -> [UInt8] { tlv(0xA0 | n, content) }
    public static let null: [UInt8] = [0x05, 0x00]
    public static func boolean(_ b: Bool) -> [UInt8] { [0x01, 0x01, b ? 0xFF : 0x00] }
    public static func octetString(_ b: [UInt8]) -> [UInt8] { tlv(0x04, b) }
    public static func utf8String(_ s: String) -> [UInt8] { tlv(0x0C, Array(s.utf8)) }
    public static func printableString(_ s: String) -> [UInt8] { tlv(0x13, Array(s.utf8)) }
    public static func bitString(_ b: [UInt8]) -> [UInt8] { tlv(0x03, [0] + b) }

    /// An INTEGER from a big-endian magnitude (non-negative).
    public static func integer(bytes: [UInt8]) -> [UInt8] {
        var b = Array(bytes.drop { $0 == 0 })
        if b.isEmpty { b = [0] }
        if b[0] & 0x80 != 0 { b.insert(0, at: 0) }
        return tlv(0x02, b)
    }

    public static func integer(_ v: Int) -> [UInt8] {
        if v >= 0 {
            var bytes: [UInt8] = []
            var x = v
            repeat { bytes.insert(UInt8(x & 0xFF), at: 0); x >>= 8 } while x > 0
            return integer(bytes: bytes)
        }
        var bytes: [UInt8] = []
        var x = v
        repeat { bytes.insert(UInt8(truncatingIfNeeded: x), at: 0); x >>= 8 } while x != -1 || bytes[0] & 0x80 == 0
        return tlv(0x02, bytes)
    }

    public static func oid(_ dotted: String) -> [UInt8] {
        let parts = dotted.split(separator: ".").compactMap { UInt64($0) }
        precondition(parts.count >= 2, "an OID has at least two arcs")
        var out: [UInt8] = []
        for part in [parts[0] * 40 + parts[1]] + parts.dropFirst(2) {
            var chunk: [UInt8] = [UInt8(part & 0x7F)]
            var v = part >> 7
            while v > 0 { chunk.insert(UInt8(v & 0x7F) | 0x80, at: 0); v >>= 7 }
            out += chunk
        }
        return tlv(0x06, out)
    }

    /// An AlgorithmIdentifier with no parameters, or NULL parameters.
    public static func algorithm(_ dotted: String, nullParameters: Bool = true) -> [UInt8] {
        sequence(nullParameters ? [oid(dotted), null] : [oid(dotted)])
    }

    /// UTCTime for 1950–2049 and GeneralizedTime otherwise (RFC 5280 §4.1.2.5).
    public static func time(_ date: Date) -> [UInt8] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy"
        let year = Int(f.string(from: date)) ?? 2000
        if (1950..<2050).contains(year) {
            f.dateFormat = "yyMMddHHmmss'Z'"
            return tlv(0x17, Array(f.string(from: date).utf8))
        }
        f.dateFormat = "yyyyMMddHHmmss'Z'"
        return tlv(0x18, Array(f.string(from: date).utf8))
    }
}

/// Object identifiers used by signing.
public enum OID {
    public static let data = "1.2.840.113549.1.7.1"
    public static let signedData = "1.2.840.113549.1.7.2"
    public static let encryptedData = "1.2.840.113549.1.7.6"
    public static let contentType = "1.2.840.113549.1.9.3"
    public static let messageDigest = "1.2.840.113549.1.9.4"
    public static let signingTime = "1.2.840.113549.1.9.5"
    public static let friendlyName = "1.2.840.113549.1.9.20"
    public static let localKeyID = "1.2.840.113549.1.9.21"
    public static let x509Certificate = "1.2.840.113549.1.9.22.1"
    public static let sha1 = "1.3.14.3.2.26"
    public static let sha256 = "2.16.840.1.101.3.4.2.1"
    public static let rsaEncryption = "1.2.840.113549.1.1.1"
    public static let sha256WithRSA = "1.2.840.113549.1.1.11"
    public static let ecPublicKey = "1.2.840.10045.2.1"
    public static let prime256v1 = "1.2.840.10045.3.1.7"
    public static let ecdsaWithSHA256 = "1.2.840.10045.4.3.2"
    /// Apple's code-signing CMS attributes: the code directory hashes as a
    /// property list, and as (algorithm, hash) pairs.
    public static let appleCDHashes = "1.2.840.113635.100.9.1"
    public static let appleCDHashes2 = "1.2.840.113635.100.9.2"
}
