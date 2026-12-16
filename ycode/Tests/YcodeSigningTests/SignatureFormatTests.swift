import Foundation
import Testing
@testable import YcodeSigning

// This target has its own small `DER` for synthetic certificates.
private typealias SigDER = YcodeSigning.DER

// The Foundation-only formats behind Ycode's own signer (B7-SIGNING).
// Mach-O signing itself is tested in YcodeCodeSignerTests.

@Suite struct SignatureFormatTests {
    @Test func sha256MatchesFIPSVectors() {
        #expect(SHA256Hasher.hash(Array("abc".utf8)).hexString == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(SHA256Hasher.hash([]).hexString == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        let long = Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)
        #expect(SHA256Hasher.hash(long).hexString == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        // Fed in pieces, the same digest.
        var h = SHA256Hasher()
        h.update(long.prefix(10)); h.update(long.dropFirst(10))
        #expect(h.finalize() == SHA256Hasher.hash(long))
    }

    @Test func derWritesAndReadsBack() throws {
        let encoded = SigDER.sequence([SigDER.oid(OID.signedData), SigDER.integer(300), SigDER.integer(-129), SigDER.octetString([1, 2, 3]), SigDER.utf8String("é")])
        let node = try ASN1Node(encoded)
        #expect(node.children.count == 5)
        #expect(node.children[0].oid == OID.signedData)
        #expect(node.children[1].intValue == 300)
        #expect(node.children[2].intValue == -129)
        #expect(node.children[3].octets == [1, 2, 3])
        #expect(SigDER.integer(bytes: [0x80]) == [0x02, 0x02, 0x00, 0x80])
        // SET OF sorts its elements.
        #expect(SigDER.set([[0x04, 0x01, 0x02], [0x04, 0x01, 0x01]]) == [0x31, 0x06, 0x04, 0x01, 0x01, 0x04, 0x01, 0x02])
    }

    @Test func berIndefiniteLengthsAndConstructedStrings() throws {
        // SEQUENCE (indefinite) { OCTET STRING (constructed, indefinite) { "ab", "c" } }
        let ber: [UInt8] = [0x30, 0x80, 0x24, 0x80, 0x04, 0x02, 0x61, 0x62, 0x04, 0x01, 0x63, 0x00, 0x00, 0x00, 0x00]
        let node = try ASN1Node(ber)
        #expect(node.children.count == 1)
        #expect(node.children[0].octets == Array("abc".utf8))
    }

    /// A CMS envelope around a property list, as profiles are made.
    static func cmsEnvelope(_ content: [UInt8], certificates: [[UInt8]] = []) -> [UInt8] {
        let encap = SigDER.sequence([SigDER.oid(OID.data), SigDER.explicit(0, SigDER.octetString(content))])
        let signed = SigDER.sequence([SigDER.integer(1), SigDER.set([]), encap, SigDER.tlv(0xA0, certificates.flatMap { $0 }), SigDER.set([])])
        return SigDER.sequence([SigDER.oid(OID.signedData), SigDER.explicit(0, signed)])
    }

    @Test func profileOpensWithoutSecurityTool() throws {
        let plist: Entitlements = [
            "UUID": .string("11111111-2222-3333-4444-555555555555"), "Name": .string("Synthetic Profile"),
            "TeamIdentifier": .array([.string("TEAMAAAAAA")]), "Platform": .array([.string("iOS")]),
            "Entitlements": .dictionary(["application-identifier": .string("TEAMAAAAAA.org.ycode.sample"), "get-task-allow": .bool(true)]),
            "DeveloperCertificates": .array([.data(Data("synthetic certificate".utf8))]),
        ]
        let content = try [UInt8](plist.xmlPropertyList())
        let envelope = Self.cmsEnvelope(content)
        #expect(CMSSignedData.profileContent(Data(envelope)) == Data(content))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-cms-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(envelope).write(to: dir.appendingPathComponent("p.mobileprovision"))
        // No security tool: the runner fails if it is called.
        let never = CommandRunner { _, _ in (1, Data()) }
        let profiles = ProfileStore.load(directories: [dir.path], runner: never)
        #expect(profiles.map(\.name) == ["Synthetic Profile"])
        #expect(profiles.first?.certificates == [Data("synthetic certificate".utf8)])
        #expect(profiles.first?.kind == .development)
    }

    @Test func codeDirectoryRoundTrips() throws {
        var cd = CodeDirectory(identifier: "org.ycode.sample", teamIdentifier: "TEAMAAAAAA", flags: [.runtime], codeLimit: 8192)
        cd.execSegLimit = 4096
        cd.execSegFlags = CodeDirectory.execSegMainBinary
        cd.specialSlots = [1: [UInt8](repeating: 1, count: 32), 5: [UInt8](repeating: 5, count: 32)]
        cd.codeHashes = [[UInt8](repeating: 0xAA, count: 32), [UInt8](repeating: 0xBB, count: 32)]
        let blob = cd.encoded()
        #expect(blob.be32(0) == CodeSignatureMagic.codeDirectory)
        #expect(Int(blob.be32(4)) == blob.count)
        #expect(try CodeDirectory(blob: blob) == cd)
    }

    @Test func requirementsAndEntitlementsBlobs() throws {
        #expect(CodeRequirement.requirementsSet(designated: nil) == [0xFA, 0xDE, 0x0C, 0x01, 0, 0, 0, 12, 0, 0, 0, 0])
        let dr = CodeRequirement.identifierAndLeaf(identifier: "abc", leafSHA1: [UInt8](repeating: 7, count: 20))
        // magic, length, kind, and, ident, len 3 + "abc" + pad, anchor hash, slot 0, len 20 + hash
        #expect(dr.count == 12 + 4 + 4 + 8 + 4 + 4 + 4 + 20)
        #expect(CodeRequirement.text(identifier: "a\"b", leafSHA1: [0xAB], cdhash: []) == "identifier \"a\\\"b\" and certificate leaf = H\"ab\"")
        #expect(CodeRequirement.text(identifier: "x", leafSHA1: nil, cdhash: [0x01, 0xFF]) == "cdhash H\"01ff\"")
        let der = EntitlementsBlob.derBody(["b": .bool(true), "a": .array([.string("x")])])
        let node = try ASN1Node(der)
        #expect(node.tag == 0x70)
        #expect(node.children[0].intValue == 1)
        let dict = node.children[1]
        #expect(dict.tag == 0xB0)
        #expect(dict.children.map { String(decoding: $0.children[0].content, as: UTF8.self) } == ["a", "b"])
        #expect(dict.children[1].children[1].encoded == [0x01, 0x01, 0xFF])
    }

    static func profile(entitlements: Entitlements, devices: [String] = []) -> ProvisioningProfile {
        ProvisioningProfile(uuid: "P", name: "P", teamIdentifiers: ["TEAMAAAAAA"], applicationIdentifierPrefixes: ["TEAMAAAAAA"], platforms: ["iOS"],
                            entitlements: entitlements, provisionedDevices: devices, certificateHashes: [])
    }

    @Test func profileMergeReplacesIdentifiersAndDropsWhatIsNotAllowed() {
        let p = Self.profile(entitlements: [
            "application-identifier": .string("TEAMAAAAAA.*"), "get-task-allow": .bool(true),
            "keychain-access-groups": .array([.string("TEAMAAAAAA.*")]),
            "com.apple.security.application-groups": .array([.string("group.org.ycode.*")]),
        ])
        let app: Entitlements = [
            "application-identifier": .string("OLDTEAM.org.other"), "com.apple.developer.team-identifier": .string("OLDTEAM"),
            "com.apple.security.application-groups": .array([.string("group.org.ycode.shared")]),
            "com.apple.developer.healthkit": .bool(true),
        ]
        let m = ProfileEntitlements.merge(app: app, profile: p, bundleIdentifier: "org.ycode.sample", platform: .device("iphoneos"))
        #expect(m.entitlements["application-identifier"] == .string("TEAMAAAAAA.org.ycode.sample"))
        #expect(m.entitlements["com.apple.developer.team-identifier"] == .string("TEAMAAAAAA"))
        #expect(m.entitlements["keychain-access-groups"] == .array([.string("TEAMAAAAAA.org.ycode.sample")]))
        #expect(m.entitlements["get-task-allow"] == .bool(true))
        #expect(m.entitlements["com.apple.security.application-groups"] == .array([.string("group.org.ycode.shared")]))
        #expect(m.dropped == ["com.apple.developer.healthkit"])
        // A distribution profile gives no get-task-allow.
        let dist = Self.profile(entitlements: ["application-identifier": .string("TEAMAAAAAA.org.ycode.sample")])
        #expect(ProfileEntitlements.merge(app: ["get-task-allow": .bool(true)], profile: dist, bundleIdentifier: "org.ycode.sample",
                                          platform: .device("iphoneos")).entitlements["get-task-allow"] == nil)
    }

    @Test func resourceRulesDecideByWeight() {
        let (_, mac) = CodeResources.rules(macStyle: true)
        #expect(CodeResources.decide("Info.plist", mac)?.omit == true)
        #expect(CodeResources.decide("Resources/en.lproj/Main.strings", mac)?.optional == true)
        #expect(CodeResources.decide("Frameworks/A.framework", mac)?.nested == true)
        #expect(CodeResources.decide("Resources/a.png", mac)?.nested == false)
        #expect(CodeResources.decide("Resources/.DS_Store", mac)?.omit == true)
        let (_, ios) = CodeResources.rules(macStyle: false)
        #expect(CodeResources.decide("Frameworks/A.framework/A", ios)?.nested == false)
        #expect(CodeResources.decide("embedded.mobileprovision", ios)?.omit == false)
    }
}
