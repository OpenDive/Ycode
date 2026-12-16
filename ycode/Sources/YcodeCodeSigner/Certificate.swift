// X.509 certificate fields signing needs, and a throwaway self-signed
// code-signing certificate for tests and local signing.
//
// The developer-identity accessors (common name, team from the
// organizational unit, serial number in Apple's hexadecimal form and its
// numeric comparison) are adapted from xtool
// (https://github.com/xtool-org/xtool), Sources/XKit/Model/Certificate.swift,
// Copyright (c) 2024 Kabir Oberai, MIT License; see THIRD_PARTY_NOTICES.md.
// xtool reads certificates with swift-certificates; Ycode uses its own
// ASN.1 reader (YcodeSigning/DER.swift) and adds the fields CMS needs.
import Crypto
import _CryptoExtras
import Foundation
import YcodeSigning

/// A parsed X.509 certificate (RFC 5280 §4.1).
public struct CodeSigningCertificate: Equatable, Sendable {
    public var der: [UInt8]
    /// The DER of the issuer Name and of the serial number INTEGER (CMS
    /// `IssuerAndSerialNumber`).
    public var issuerDER: [UInt8]
    public var serialDER: [UInt8]
    public var subjectPublicKeyInfo: [UInt8]
    public var commonName: String?
    public var organizationalUnit: String?
    public var notBefore: Date?
    public var notAfter: Date?

    public init(der: [UInt8]) throws {
        self.der = der
        let cert = try ASN1Node(der)
        let tbs = try cert.child(0, "TBSCertificate")
        var fields = tbs.children
        if fields.first?.tag == 0xA0 { fields.removeFirst() }
        guard fields.count >= 6 else { throw ASN1Node.ParseError.unexpected("certificate fields") }
        serialDER = fields[0].encoded
        issuerDER = fields[2].encoded
        let validity = fields[3].children
        notBefore = validity.first.flatMap(Self.time)
        notAfter = validity.count > 1 ? Self.time(validity[1]) : nil
        subjectPublicKeyInfo = fields[5].encoded
        for rdn in fields[4].children {
            for attribute in rdn.children where attribute.children.count == 2 {
                let value = String(decoding: attribute.children[1].content, as: UTF8.self)
                switch attribute.children[0].oid {
                case "2.5.4.3": commonName = value
                case "2.5.4.11": organizationalUnit = value
                default: break
                }
            }
        }
    }

    static func time(_ n: ASN1Node) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = n.tag == 0x17 ? "yyMMddHHmmss'Z'" : "yyyyMMddHHmmss'Z'"
        return f.date(from: String(decoding: n.content, as: UTF8.self))
    }

    /// The developer identity: the subject's common name (xtool `developerIdentity()`).
    public var developerIdentity: String? { commonName }
    /// The team: the subject's organizational unit (xtool `teamID()`).
    public var teamIdentifier: String? { organizationalUnit }

    /// The serial number in upper-case hexadecimal, leading zero bytes
    /// dropped but not leading zero nibbles, as Apple prints serials
    /// (xtool `serialNumber()`).
    public var serialNumber: String {
        let integer = (try? ASN1Node(serialDER))?.content ?? []
        return integer.drop { $0 == 0 }.map { String(format: "%02X", $0) }.joined()
    }

    /// Whether a hexadecimal serial (from the App Store Connect API, for
    /// example) is this certificate's, compared numerically (xtool `hasSerialNumber`).
    public func hasSerialNumber(_ hex: String) -> Bool {
        hex.uppercased().drop { $0 == "0" } == serialNumber.drop { $0 == "0" }
    }

    /// SHA-1 of the DER, upper-case hex: the hash `codesign` and profiles use.
    public var sha1Hex: String { Insecure.SHA1.hash(data: der).map { String(format: "%02X", $0) }.joined() }

    /// The certificate as a YcodeSigning identity, for profile selection.
    public var signingIdentity: SigningIdentity {
        SigningIdentity(hash: sha1Hex, name: commonName ?? sha1Hex, team: organizationalUnit, expires: notAfter)
    }

    /// PEM certificates (`-----BEGIN CERTIFICATE-----` blocks) in text.
    public static func pem(_ text: String) -> [[UInt8]] {
        CertificateSummary.pemBlocks(text).map(\.der)
    }
}

/// A private key that signs code: RSA (Apple's developer certificates) or P-256.
public enum CodeSigningKey: Sendable {
    case rsa(_RSA.Signing.PrivateKey)
    case p256(P256.Signing.PrivateKey)

    /// From a PKCS #8 `PrivateKeyInfo` or a PKCS #1/SEC 1 key (DER).
    public init(der: [UInt8]) throws {
        if let rsa = try? _RSA.Signing.PrivateKey(derRepresentation: der) { self = .rsa(rsa); return }
        if let ec = try? P256.Signing.PrivateKey(derRepresentation: der) { self = .p256(ec); return }
        throw CodeSignerError.unsupportedKey
    }

    /// From PEM text (`PRIVATE KEY`, `RSA PRIVATE KEY`, `EC PRIVATE KEY`).
    public init(pem: String) throws {
        if let rsa = try? _RSA.Signing.PrivateKey(pemRepresentation: pem) { self = .rsa(rsa); return }
        if let ec = try? P256.Signing.PrivateKey(pemRepresentation: pem) { self = .p256(ec); return }
        throw CodeSignerError.unsupportedKey
    }

    /// The CMS signature algorithm.
    var signatureAlgorithm: [UInt8] {
        switch self {
        case .rsa: DER.algorithm(OID.rsaEncryption)
        case .p256: DER.algorithm(OID.ecdsaWithSHA256, nullParameters: false)
        }
    }

    /// Signs SHA-256 of `data`.
    func sign(_ data: [UInt8]) throws -> [UInt8] {
        switch self {
        case .rsa(let k): Array(try k.signature(for: data, padding: .insecurePKCS1v1_5).rawRepresentation)
        case .p256(let k): Array(try k.signature(for: data).derRepresentation)
        }
    }

    var maximumSignatureSize: Int {
        switch self {
        case .rsa(let k): k.keySizeInBits / 8
        case .p256: 72
        }
    }

    /// The public key's SubjectPublicKeyInfo (DER).
    public var subjectPublicKeyInfo: [UInt8] {
        switch self {
        case .rsa(let k): Array(k.publicKey.derRepresentation)
        case .p256(let k): Array(k.publicKey.derRepresentation)
        }
    }
}

public enum CodeSignerError: Error, Equatable, CustomStringConvertible {
    case unsupportedKey
    case noCertificate
    case keyDoesNotMatch
    case badSignature(String)

    public var description: String {
        switch self {
        case .unsupportedKey: "The private key is not an RSA (2048 bits or more) or P-256 key."
        case .noCertificate: "No certificate was found for the private key."
        case .keyDoesNotMatch: "The private key does not belong to the certificate."
        case .badSignature(let why): "The CMS signature is not valid: \(why)."
        }
    }
}

/// A throwaway self-signed code-signing certificate (RSA 2048, SHA-256,
/// extended key usage codeSigning). Tests make one per run; nothing is
/// stored or added to a keychain.
public enum SelfSignedCertificate {
    static func name(commonName: String, organizationalUnit: String?) -> [UInt8] {
        var rdns = [DER.set([DER.sequence([DER.oid("2.5.4.3"), DER.utf8String(commonName)])])]
        if let organizationalUnit { rdns.append(DER.set([DER.sequence([DER.oid("2.5.4.11"), DER.utf8String(organizationalUnit)])])) }
        return DER.sequence(rdns)
    }

    static func extensionField(_ oid: String, critical: Bool, _ value: [UInt8]) -> [UInt8] {
        DER.sequence([DER.oid(oid)] + (critical ? [DER.boolean(true)] : []) + [DER.octetString(value)])
    }

    /// A new key and its certificate, valid from an hour ago for `days`.
    public static func make(commonName: String, organizationalUnit: String? = nil, days: Int = 1) throws -> (certificate: CodeSigningCertificate, key: CodeSigningKey) {
        let key = try _RSA.Signing.PrivateKey(keySize: .bits2048)
        let now = Date()
        let serial = (0..<16).map { _ in UInt8.random(in: 0...255) }
        let subject = name(commonName: commonName, organizationalUnit: organizationalUnit)
        let extensions = DER.sequence([
            extensionField("2.5.29.19", critical: true, DER.sequence([])),
            extensionField("2.5.29.15", critical: true, DER.tlv(0x03, [0x07, 0x80])),
            extensionField("2.5.29.37", critical: false, DER.sequence([DER.oid("1.3.6.1.5.5.7.3.3")])),
        ])
        let signatureAlgorithm = DER.algorithm(OID.sha256WithRSA)
        let tbs = DER.sequence([
            DER.explicit(0, DER.integer(2)),
            DER.integer(bytes: [0x01] + serial.dropFirst()),
            signatureAlgorithm,
            subject,
            DER.sequence([DER.time(now.addingTimeInterval(-3600)), DER.time(now.addingTimeInterval(Double(days) * 86400))]),
            subject,
            Array(key.publicKey.derRepresentation),
            DER.explicit(3, extensions),
        ])
        let signature = Array(try key.signature(for: tbs, padding: .insecurePKCS1v1_5).rawRepresentation)
        let der = DER.sequence([tbs, signatureAlgorithm, DER.bitString(signature)])
        return (try CodeSigningCertificate(der: der), .rsa(key))
    }
}
