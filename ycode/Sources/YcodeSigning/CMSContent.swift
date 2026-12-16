// The content of a CMS-signed provisioning profile, read without
// `security cms -D`, so that profiles open on Linux too.
//
// Adapted from xtool (https://github.com/xtool-org/xtool),
// Sources/XKit/Model/Mobileprovision.swift and Sources/CXKit/mobileprovision.c
// (the profile's "digest": the property list inside the CMS envelope, and
// the keys read from it). Copyright (c) 2024 Kabir Oberai, MIT License; see
// THIRD_PARTY_NOTICES.md. Ycode reads the envelope with its own ASN.1
// reader instead of OpenSSL's PKCS7 functions, and keeps its own profile
// model (ProvisioningProfile.swift).
import Foundation

/// Reads a CMS SignedData envelope (RFC 5652 §5): the encapsulated
/// content and the certificates. Verifying the signature is not needed to
/// read a profile (Apple TN3125).
public struct CMSSignedData: Sendable {
    /// The encapsulated content (the profile's property list), nil when detached.
    public var content: [UInt8]?
    /// The certificates the envelope carries, as DER.
    public var certificates: [[UInt8]]
    /// The signer infos, as parsed nodes.
    public var signerInfos: [ASN1Node]

    public init(der bytes: [UInt8]) throws {
        let info = try ASN1Node(bytes)
        guard info.tag == 0x30, try info.child(0, "content type").oid == OID.signedData else {
            throw ASN1Node.ParseError.unexpected("not a CMS SignedData envelope")
        }
        let explicit = try info.child(1, "signed data")
        let signed = try explicit.child(0, "signed data")
        // version, digestAlgorithms, encapContentInfo, [0] certificates, [1] crls, signerInfos
        let encap = try signed.child(2, "encapsulated content")
        if encap.children.count > 1 {
            let wrapper = encap.children[1]
            content = wrapper.children.first?.octets
        }
        certificates = signed.children.dropFirst(3).first { $0.tag == 0xA0 }?.children.map(\.encoded) ?? []
        signerInfos = signed.children.last?.tag == 0x31 ? signed.children.last!.children : []
    }

    /// The property list of a profile file: the content of its CMS
    /// envelope, or the file itself when it already is a property list.
    public static func profileContent(_ data: Data) -> Data? {
        if data.starts(with: Array("<?xml".utf8)) || data.starts(with: Array("bplist".utf8)) { return data }
        guard let cms = try? CMSSignedData(der: [UInt8](data)), let content = cms.content else { return nil }
        return Data(content)
    }
}
