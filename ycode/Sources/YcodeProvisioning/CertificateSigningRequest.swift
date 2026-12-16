import Crypto
import _CryptoExtras
import Foundation
import YcodeCodeSigner
import YcodeSigning

/// A certificate signing request (PKCS #10, RFC 2986) and the private key
/// it was made with. The key is made here, on this computer, and never
/// leaves it: only the request goes to the account's backend, which
/// answers with the certificate (`ProvisioningService.createCertificate`).
///
/// Apple's certificate pages ask for an RSA 2048-bit key ("Create a
/// certificate signing request", Apple Developer Help), so that is the
/// default. The subject carries the common name and, when given, the
/// e-mail address; Apple replaces the subject in the certificate it issues.
public struct CertificateSigningRequest: Sendable {
    /// The request (DER).
    public var der: Data
    /// The private key the request was signed with.
    public var privateKey: CodeSigningKey

    /// The request as PEM (`-----BEGIN CERTIFICATE REQUEST-----`), the form
    /// App Store Connect's `csrContent` takes.
    public var pem: String {
        let b64 = der.base64EncodedString()
        var lines: [String] = []
        var i = b64.startIndex
        while i < b64.endIndex {
            let j = b64.index(i, offsetBy: 64, limitedBy: b64.endIndex) ?? b64.endIndex
            lines.append(String(b64[i..<j]))
            i = j
        }
        return "-----BEGIN CERTIFICATE REQUEST-----\n" + lines.joined(separator: "\n") + "\n-----END CERTIFICATE REQUEST-----\n"
    }

    public init(der: Data, privateKey: CodeSigningKey) {
        self.der = der
        self.privateKey = privateKey
    }

    static let sha256WithRSA = "1.2.840.113549.1.1.11"
    static let emailAddress = "1.2.840.113549.1.9.1"

    /// A new RSA 2048 key and a request signed with it (SHA-256 with RSA).
    public static func make(commonName: String, emailAddress: String? = nil) throws -> CertificateSigningRequest {
        try make(commonName: commonName, emailAddress: emailAddress, key: _RSA.Signing.PrivateKey(keySize: .bits2048))
    }

    /// A request for an existing RSA key (tests).
    public static func make(commonName: String, emailAddress: String? = nil, key: _RSA.Signing.PrivateKey) throws -> CertificateSigningRequest {
        var rdns: [[UInt8]] = []
        if let emailAddress, !emailAddress.isEmpty {
            rdns.append(DER.set([DER.sequence([DER.oid(Self.emailAddress), DER.tlv(0x16, Array(emailAddress.utf8))])]))
        }
        rdns.append(DER.set([DER.sequence([DER.oid("2.5.4.3"), DER.utf8String(commonName)])]))
        let info = DER.sequence([
            DER.integer(0),
            DER.sequence(rdns),
            Array(key.publicKey.derRepresentation),
            DER.tlv(0xA0, []),
        ])
        let signature = Array(try key.signature(for: info, padding: .insecurePKCS1v1_5).rawRepresentation)
        let der = DER.sequence([info, DER.algorithm(Self.sha256WithRSA), DER.bitString(signature)])
        return CertificateSigningRequest(der: Data(der), privateKey: .rsa(key))
    }

    /// Checks the request's own signature (tests; RFC 2986 §4.2).
    public func verifies() -> Bool {
        guard case .rsa(let key) = privateKey,
              let top = try? ASN1Node([UInt8](der)), top.children.count == 3,
              let sig = top.children.last, sig.content.first == 0 else { return false }
        let signature = _RSA.Signing.RSASignature(rawRepresentation: Data(sig.content.dropFirst()))
        return key.publicKey.isValidSignature(signature, for: Data(top.children[0].encoded), padding: .insecurePKCS1v1_5)
    }
}
