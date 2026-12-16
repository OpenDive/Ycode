// A PKCS #10 certificate signing request for a new development
// certificate (RFC 2986), written with Ycode's DER writer. The idea (a
// fresh RSA-2048 key and a CSR sent as `csrContent` when creating a
// development certificate) follows xtool's Model/Keypair.swift and
// Certificates/DeveloperServicesFetchCertificateOperation.swift
// (https://github.com/xtool-org/xtool, MIT; see THIRD_PARTY_NOTICES.md);
// Ycode signs the request with SHA-256 instead of SHA-1.
import _CryptoExtras
import Crypto
import Foundation
import YcodeSigning

enum CertificateRequest {
    /// The request (PEM) for `key`, subject "CN=<commonName>, C=US".
    static func pem(key: _RSA.Signing.PrivateKey, commonName: String) throws -> String {
        let subject = DER.sequence([
            DER.set([DER.sequence([DER.oid("2.5.4.6"), DER.printableString("US")])]),
            DER.set([DER.sequence([DER.oid("2.5.4.3"), DER.utf8String(commonName)])]),
        ])
        let info = DER.sequence([DER.integer(0), subject, Array(key.publicKey.derRepresentation), DER.tlv(0xA0, [])])
        let signature = Array(try key.signature(for: info, padding: .insecurePKCS1v1_5).rawRepresentation)
        let der = DER.sequence([info, DER.algorithm(OID.sha256WithRSA), DER.bitString(signature)])
        let b64 = Data(der).base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN CERTIFICATE REQUEST-----\n\(b64)\n-----END CERTIFICATE REQUEST-----\n"
    }
}
