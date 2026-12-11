import Crypto
import _CryptoExtras
import Foundation
import YcodeSigning

/// A signing identity loaded from files the user chose: a certificate,
/// the certificates above it, and the private key. It signs code
/// directories with CMS (RFC 5652) the way code signatures carry them: a
/// detached SignedData over the first code directory, SHA-256, signed
/// attributes content type, signing time, message digest and Apple's two
/// code-directory-hash attributes (TN3126).
public struct CodeSigningIdentity: CodeSignatureSigner {
    public var certificate: CodeSigningCertificate
    /// Intermediate and root certificates (DER), included in the signature.
    public var chain: [[UInt8]]
    public var key: CodeSigningKey
    /// Fixed signing time for reproducible signatures; nil means now.
    public var signingTime: Date?

    public init(certificate: CodeSigningCertificate, chain: [[UInt8]] = [], key: CodeSigningKey, signingTime: Date? = nil) throws {
        guard certificate.subjectPublicKeyInfo == key.subjectPublicKeyInfo else { throw CodeSignerError.keyDoesNotMatch }
        self.certificate = certificate
        self.chain = chain
        self.key = key
        self.signingTime = signingTime
    }

    /// From a PKCS #12 file the user chose and its password.
    public static func load(pkcs12 url: URL, password: String) throws -> CodeSigningIdentity {
        guard let data = FileManager.default.contents(atPath: url.path) else { throw CodeSignatureError.io("cannot read \(url.lastPathComponent)") }
        return try load(pkcs12: data, password: password)
    }

    public static func load(pkcs12 data: Data, password: String) throws -> CodeSigningIdentity {
        let contents = try PKCS12.open(data, password: password)
        guard let keyDER = contents.privateKey else { throw PKCS12Error.noKey }
        let key = try CodeSigningKey(der: keyDER)
        let certs = try contents.certificates.map { try CodeSigningCertificate(der: $0) }
        guard let leaf = certs.first(where: { $0.subjectPublicKeyInfo == key.subjectPublicKeyInfo }) else { throw CodeSignerError.noCertificate }
        return try CodeSigningIdentity(certificate: leaf, chain: certs.filter { $0 != leaf }.map(\.der), key: key)
    }

    /// From PEM files: certificates (leaf first) and a private key.
    public static func load(certificatePEM: String, keyPEM: String) throws -> CodeSigningIdentity {
        let key = try CodeSigningKey(pem: keyPEM)
        let certs = try CodeSigningCertificate.pem(certificatePEM).map { try CodeSigningCertificate(der: $0) }
        guard let leaf = certs.first(where: { $0.subjectPublicKeyInfo == key.subjectPublicKeyInfo }) else { throw CodeSignerError.noCertificate }
        return try CodeSigningIdentity(certificate: leaf, chain: certs.filter { $0 != leaf }.map(\.der), key: key)
    }

    public var leafCertificateSHA1: [UInt8] { Array(Insecure.SHA1.hash(data: certificate.der)) }
    public var teamIdentifier: String? { certificate.organizationalUnit }

    public var maximumSignatureSize: Int {
        // Certificates, signer info with attributes, signature, and DER overhead.
        certificate.der.count + chain.reduce(0) { $0 + $1.count } + key.maximumSignatureSize + 1024
    }

    public func sign(codeDirectories: [[UInt8]], digests: SigningDigests) throws -> [UInt8] {
        guard let first = codeDirectories.first else { throw CodeSignatureError.malformed("no code directory to sign") }
        let hashes = codeDirectories.map { cd -> (oid: String, full: [UInt8]) in
            // A code directory's hash type is byte 37 of its header.
            cd.count > 37 && cd[37] == 1 ? (OID.sha1, digests.sha1(cd)) : (OID.sha256, digests.sha256(cd))
        }
        let cdhashPlist = try PropertyListSerialization.data(
            fromPropertyList: ["cdhashes": hashes.map { Data($0.full.prefix(20)) }], format: .xml, options: 0)
        let attributes = [
            DER.sequence([DER.oid(OID.contentType), DER.set([DER.oid(OID.data)])]),
            DER.sequence([DER.oid(OID.signingTime), DER.set([DER.time(signingTime ?? Date())])]),
            DER.sequence([DER.oid(OID.messageDigest), DER.set([DER.octetString(digests.sha256(first))])]),
            DER.sequence([DER.oid(OID.appleCDHashes), DER.set([DER.octetString([UInt8](cdhashPlist))])]),
            DER.sequence([DER.oid(OID.appleCDHashes2), DER.set(hashes.map { DER.sequence([DER.oid($0.oid), DER.octetString($0.full)]) })]),
        ]
        // The signature covers the attributes encoded as a SET OF (sorted).
        let signedAttributes = DER.set(attributes)
        let signature = try key.sign(signedAttributes)
        let signerInfo = DER.sequence([
            DER.integer(1),
            DER.sequence([certificate.issuerDER, certificate.serialDER]),
            DER.algorithm(OID.sha256, nullParameters: false),
            [0xA0] + Array(signedAttributes.dropFirst()), // [0] IMPLICIT
            key.signatureAlgorithm,
            DER.octetString(signature),
        ])
        let certificates = ([certificate.der] + chain).flatMap { $0 }
        let signedData = DER.sequence([
            DER.integer(1),
            DER.set([DER.algorithm(OID.sha256, nullParameters: false)]),
            DER.sequence([DER.oid(OID.data)]),
            DER.tlv(0xA0, certificates),
            DER.set([signerInfo]),
        ])
        return DER.sequence([DER.oid(OID.signedData), DER.explicit(0, signedData)])
    }
}

/// Checks the CMS signature of a code signature on any platform: the
/// message digest is the code directory's hash, and the signer's
/// certificate signed the attributes. Trust (the chain to a root) is not
/// evaluated; on the Mac `codesign --verify` does that.
public enum CMSSignatureVerifier {
    public static func verify(cms: [UInt8], codeDirectory: [UInt8], digests: SigningDigests = CodeSignerDigests.crypto) throws {
        let signed = try CMSSignedData(der: cms)
        guard let signer = signed.signerInfos.first else { throw CodeSignerError.badSignature("no signer") }
        let sid = try signer.child(1, "signer identifier")
        let certs = try signed.certificates.map { try CodeSigningCertificate(der: $0) }
        guard sid.children.count == 2,
              let cert = certs.first(where: { $0.issuerDER == sid.children[0].encoded && $0.serialDER == sid.children[1].encoded }) else {
            throw CodeSignerError.badSignature("the signer's certificate is missing")
        }
        guard let attributesNode = signer.children.first(where: { $0.tag == 0xA0 }) else { throw CodeSignerError.badSignature("no signed attributes") }
        var digest: [UInt8]?
        for attribute in attributesNode.children where attribute.children.count == 2 {
            if attribute.children[0].oid == OID.messageDigest { digest = attribute.children[1].children.first?.octets }
        }
        guard digest == digests.sha256(codeDirectory) else { throw CodeSignerError.badSignature("the message digest is not the code directory's hash") }
        let signedBytes = [0x31] + Array(attributesNode.encoded.dropFirst())
        let signature = signer.children.last { $0.tag == 0x04 }.map(\.content) ?? []
        let algorithm = try signer.child(4, "signature algorithm").child(0, "algorithm").oid
        let valid: Bool
        switch algorithm {
        case OID.rsaEncryption, OID.sha256WithRSA:
            let key = try _RSA.Signing.PublicKey(derRepresentation: cert.subjectPublicKeyInfo)
            valid = key.isValidSignature(_RSA.Signing.RSASignature(rawRepresentation: signature), for: SHA256.hash(data: signedBytes), padding: .insecurePKCS1v1_5)
        case OID.ecdsaWithSHA256:
            let key = try P256.Signing.PublicKey(derRepresentation: cert.subjectPublicKeyInfo)
            valid = key.isValidSignature(try P256.Signing.ECDSASignature(derRepresentation: signature), for: SHA256.hash(data: signedBytes))
        default:
            throw CodeSignerError.badSignature("unsupported algorithm \(algorithm ?? "?")")
        }
        guard valid else { throw CodeSignerError.badSignature("the signature does not match the signer's key") }
    }
}

/// swift-crypto's digests for YcodeSigning (faster than the built-in ones).
public enum CodeSignerDigests {
    public static let crypto = SigningDigests(sha1: { Array(Insecure.SHA1.hash(data: $0)) }, sha256: { Array(SHA256.hash(data: $0)) })
}
