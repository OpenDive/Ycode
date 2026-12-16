import Foundation
import Testing
@testable import YcodeCodeSigner
@testable import YcodeSigning

// Ycode's own code signer (B7-SIGNING, #43 and #90), on macOS and Linux.
// Every certificate is a throwaway made in the test.

@Suite struct LegacyCipherTests {
    @Test func desMatchesTheClassicVector() {
        let des = DES(key: [0x13, 0x34, 0x57, 0x79, 0x9B, 0xBC, 0xDF, 0xF1])
        let plain = DES.block([0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF])
        let cipher = DES.block([0x85, 0xE8, 0x13, 0x54, 0x0F, 0x0A, 0xB4, 0x05])
        #expect(des.crypt(plain, decrypt: false) == cipher)
        #expect(des.crypt(cipher, decrypt: true) == plain)
    }

    @Test func rc2MatchesRFC2268Vectors() {
        #expect(Set(RC2.piTable).count == 256)
        // RFC 2268 §5: key, effective bits, ciphertext of the plaintext.
        let vectors: [([UInt8], Int, [UInt8], [UInt8])] = [
            ([0, 0, 0, 0, 0, 0, 0, 0], 63, [0, 0, 0, 0, 0, 0, 0, 0], [0xEB, 0xB7, 0x73, 0xF9, 0x93, 0x27, 0x8E, 0xFF]),
            ([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], 64, [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], [0x27, 0x8B, 0x27, 0xE4, 0x2E, 0x2F, 0x0D, 0x49]),
            ([0x30, 0, 0, 0, 0, 0, 0, 0], 64, [0x10, 0, 0, 0, 0, 0, 0, 0x01], [0x30, 0x64, 0x9E, 0xDF, 0x9B, 0xE7, 0xD2, 0xC2]),
            ([0x88], 64, [0, 0, 0, 0, 0, 0, 0, 0], [0x61, 0xA8, 0xA2, 0x44, 0xAD, 0xAC, 0xCC, 0xF0]),
        ]
        for (key, bits, plain, cipher) in vectors {
            #expect(RC2(key: key, effectiveBits: bits).decryptBlock(cipher) == plain)
        }
    }
}

@Suite struct CodeSignerTests {
    static func identity(team: String = "YCODETEST1") throws -> CodeSigningIdentity {
        let (cert, key) = try SelfSignedCertificate.make(commonName: "Ycode Test Signing", organizationalUnit: team)
        return try CodeSigningIdentity(certificate: cert, key: key)
    }

    @Test func selfSignedCertificateParses() throws {
        let id = try Self.identity()
        #expect(id.certificate.commonName == "Ycode Test Signing")
        #expect(id.certificate.teamIdentifier == "YCODETEST1")
        #expect(id.certificate.serialNumber.count >= 30)
        #expect(id.certificate.hasSerialNumber("00" + id.certificate.serialNumber.lowercased()))
        #expect((id.certificate.notAfter ?? .distantPast) > Date())
        #expect(id.certificate.signingIdentity.hash == id.certificate.sha1Hex)
    }

    @Test func adHocSignsAThinFileAndReadsItBack() throws {
        let signed = try MachOCodeSigner.sign(SyntheticMachO.file(), input: MachOSignatureInput(identifier: "tool"), signer: nil)
        let info = try #require(MachOSignatureReader.read(signed.bytes).first)
        #expect(info.codeDirectory.identifier == "tool")
        #expect(info.codeDirectory.flags.contains(.adhoc))
        #expect(info.codeDirectory.execSegFlags == CodeDirectory.execSegMainBinary)
        #expect(info.badPages.isEmpty)
        #expect(info.cms.isEmpty)
        #expect(info.cdhash == signed.primaryCDHash)
        // Signing again replaces the signature in place.
        let again = try MachOCodeSigner.sign(signed.bytes, input: MachOSignatureInput(identifier: "tool"), signer: nil)
        #expect(again.bytes == signed.bytes)
    }

    @Test func identitySignsAUniversalFile() throws {
        let id = try Self.identity()
        let fat = SyntheticMachO.universal([(SyntheticMachO.x86_64, SyntheticMachO.file(cpu: SyntheticMachO.x86_64)), (SyntheticMachO.arm64, SyntheticMachO.file())])
        let entitlements: Entitlements = ["com.apple.security.get-task-allow": .bool(true)]
        let signed = try MachOCodeSigner.sign(fat, input: MachOSignatureInput(identifier: "org.ycode.fat", flags: [.runtime], entitlements: entitlements),
                                              signer: id, digests: CodeSignerDigests.crypto)
        let infos = try MachOSignatureReader.read(signed.bytes)
        #expect(infos.map(\.cpuType) == [SyntheticMachO.x86_64, SyntheticMachO.arm64])
        #expect(signed.primaryCDHash == infos[1].cdhash)
        for info in infos {
            #expect(info.badPages.isEmpty)
            #expect(info.codeDirectory.teamIdentifier == "YCODETEST1")
            #expect(info.codeDirectory.flags == [.runtime])
            #expect(info.codeDirectory.execSegFlags == CodeDirectory.execSegMainBinary | CodeDirectory.execSegAllowUnsigned)
            #expect(info.entitlements == entitlements)
            try CMSSignatureVerifier.verify(cms: info.cms, codeDirectory: info.codeDirectoryBlob)
        }
        // Another code directory's signature does not verify.
        #expect(throws: CodeSignerError.self) {
            try CMSSignatureVerifier.verify(cms: infos[0].cms, codeDirectory: infos[1].codeDirectoryBlob)
        }
    }

    @Test(arguments: [false, true])
    func signsABundleNestedCodeFirst(macStyle: Bool) throws {
        let dir = try SyntheticBundle.temporaryDirectory("sign-bundle")
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = macStyle ? try SyntheticBundle.macApp(in: dir) : try SyntheticBundle.iOSApp(in: dir)
        let id = try Self.identity()
        var entitlements: [String: Entitlements] = ["": ["get-task-allow": .bool(true), "application-identifier": .string("YCODETEST1.org.ycode.samples.sample")]]
        if !macStyle { entitlements["PlugIns/Widget.appex"] = ["get-task-allow": .bool(true)] }
        let profile = Data("synthetic profile bytes".utf8)
        let items = try BundleSigner.sign(app, options: BundleSigningOptions(signer: id, entitlements: entitlements, profiles: ["": profile],
                                                                              digests: CodeSignerDigests.crypto))
        #expect(items.last?.path == "")
        if macStyle {
            #expect(items.map(\.path) == ["Contents/Frameworks/libKit.dylib", "Contents/MacOS/helper", ""])
            #expect(FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/embedded.provisionprofile").path))
        } else {
            #expect(items.map(\.path) == ["Frameworks/Kit.framework", "PlugIns/Widget.appex", ""])
            #expect(FileManager.default.fileExists(atPath: app.appendingPathComponent("embedded.mobileprovision").path))
        }
        let check = SignatureVerifier.check(app, digests: CodeSignerDigests.crypto)
        #expect(check.problems == [])
        let layout = BundleLayout(app)
        let seal = try Entitlements.fromPropertyList(try Data(contentsOf: layout.codeResourcesURL))
        let files2 = try #require(seal["files2"]?.dictionaryValue)
        #expect(files2["Info.plist"] == nil)
        if macStyle {
            #expect(files2["MacOS/helper"]?.dictionaryValue?["requirement"]?.stringValue?.hasPrefix("identifier \"helper\" and certificate leaf = H\"") == true)
            #expect(files2["Resources/en.lproj/Localizable.strings"]?.dictionaryValue?["optional"] == .bool(true))
            #expect(files2["embedded.provisionprofile"] != nil)
        } else {
            #expect(files2["Frameworks/Kit.framework/Kit"]?.dictionaryValue?["hash2"] != nil)
            #expect(files2["en.lproj/Localizable.strings"]?.dictionaryValue?["optional"] == .bool(true))
            #expect(files2["embedded.mobileprovision"] != nil)
        }
        let executable = try #require(layout.executableURL)
        let main = try #require(try MachOSignatureReader.read([UInt8](try Data(contentsOf: executable))).first)
        #expect(main.codeDirectory.identifier == "org.ycode.samples.\(macStyle ? "macsample" : "sample")")
        #expect(main.entitlements == entitlements[""])
        try CMSSignatureVerifier.verify(cms: main.cms, codeDirectory: main.codeDirectoryBlob)
        // A changed resource breaks the seal.
        let resource = macStyle ? "Contents/Resources/image.dat" : "image.dat"
        try Data("changed".utf8).write(to: app.appendingPathComponent(resource))
        #expect(SignatureVerifier.check(app).problems.contains { $0.hasSuffix("image.dat: modified") })
    }

    @Test func adHocBundleUsesCDHashRequirements() throws {
        let dir = try SyntheticBundle.temporaryDirectory("adhoc-bundle")
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = try SyntheticBundle.macApp(in: dir)
        try BundleSigner.sign(app, options: BundleSigningOptions())
        #expect(SignatureVerifier.check(app).problems == [])
        let seal = try Entitlements.fromPropertyList(try Data(contentsOf: BundleLayout(app).codeResourcesURL))
        #expect(seal["files2"]?.dictionaryValue?["MacOS/helper"]?.dictionaryValue?["requirement"]?.stringValue?.hasPrefix("cdhash H\"") == true)
    }

    @Test func profileSelectionForAFileIdentity() throws {
        let id = try Self.identity()
        let profile = ProvisioningProfile(uuid: "AAAA", name: "Dev", teamIdentifiers: ["YCODETEST1"], applicationIdentifierPrefixes: ["YCODETEST1"],
                                          platforms: ["iOS"], expirationDate: Date().addingTimeInterval(86400),
                                          entitlements: ["application-identifier": .string("YCODETEST1.org.ycode.*"), "get-task-allow": .bool(true)],
                                          provisionedDevices: ["00008000-0000000000000000"], certificateHashes: [id.certificate.sha1Hex])
        let request = SigningRequest(targetName: "Sample", identity: id.certificate.sha1Hex, team: "YCODETEST1", bundleIdentifier: "org.ycode.sample",
                                     profileSupport: .required, sdk: "iphoneos27.0")
        let env = SigningEnvironment(identities: { [id.certificate.signingIdentity] }, profiles: { [profile] })
        let r = ProvisioningResolver.resolve(request, environment: env)
        #expect(r.errors == [])
        #expect(r.profile?.uuid == "AAAA")
        #expect(r.identityHash == id.certificate.sha1Hex)
        #expect(r.signedEntitlements["application-identifier"] == .string("YCODETEST1.org.ycode.sample"))
    }

    /// openssl, to make PKCS #12 files the way users get them.
    static let openssl = tool("/usr/bin/openssl", "/usr/local/bin/openssl", "/opt/homebrew/bin/openssl")

    /// Makes a key and certificate with openssl and exports them as PKCS #12
    /// with the given extra `pkcs12 -export` options; nil when openssl lacks them.
    static func p12(_ dir: URL, options: [String], password: String) throws -> Data? {
        guard let openssl else { return nil }
        let key = dir.appendingPathComponent("key.pem").path, cert = dir.appendingPathComponent("cert.pem").path
        let made = run(openssl, ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", cert, "-days", "1",
                                 "-subj", "/CN=Ycode P12 Test/OU=YCODEP12T1"])
        guard made.status == 0 else { return nil }
        let out = dir.appendingPathComponent("id-\(UUID().uuidString).p12").path
        let args = ["pkcs12", "-export", "-inkey", key, "-in", cert, "-out", out, "-name", "Ycode P12 Test", "-passout", "pass:" + password] + options
        // OpenSSL 3 needs its legacy provider for RC2.
        guard run(openssl, args).status == 0 || run(openssl, args + ["-legacy"]).status == 0 else { return nil }
        return FileManager.default.contents(atPath: out)
    }

    @Test(arguments: [
        [String](),
        ["-keypbe", "PBE-SHA1-3DES", "-certpbe", "PBE-SHA1-3DES", "-macalg", "sha1"],
        ["-keypbe", "AES-256-CBC", "-certpbe", "AES-256-CBC", "-macalg", "sha256"],
        ["-keypbe", "PBE-SHA1-3DES", "-certpbe", "PBE-SHA1-RC2-40", "-macalg", "sha1"],
    ])
    func importsPKCS12(options: [String]) throws {
        let dir = try SyntheticBundle.temporaryDirectory("p12")
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let data = try Self.p12(dir, options: options, password: "pässword") else { return }
        let id = try CodeSigningIdentity.load(pkcs12: data, password: "pässword")
        #expect(id.certificate.commonName == "Ycode P12 Test")
        #expect(id.teamIdentifier == "YCODEP12T1")
        #expect(throws: PKCS12Error.wrongPassword) { try CodeSigningIdentity.load(pkcs12: data, password: "wrong") }
        let signed = try MachOCodeSigner.sign(SyntheticMachO.file(), input: MachOSignatureInput(identifier: "p12"), signer: id)
        let info = try #require(MachOSignatureReader.read(signed.bytes).first)
        try CMSSignatureVerifier.verify(cms: info.cms, codeDirectory: info.codeDirectoryBlob)
    }

    @Test func pemIdentityLoads() throws {
        let dir = try SyntheticBundle.temporaryDirectory("pem")
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let openssl = Self.openssl else { return }
        let key = dir.appendingPathComponent("key.pem"), cert = dir.appendingPathComponent("cert.pem")
        guard run(openssl, ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key.path, "-out", cert.path, "-days", "1",
                            "-subj", "/CN=Ycode PEM Test/OU=YCODEPEM01"]).status == 0 else { return }
        let id = try CodeSigningIdentity.load(certificatePEM: String(contentsOf: cert, encoding: .utf8), keyPEM: String(contentsOf: key, encoding: .utf8))
        #expect(id.teamIdentifier == "YCODEPEM01")
    }
}

/// Apple's `codesign` as the verifier, on the Mac only (it is run as a
/// tool to check Ycode's output, never to sign).
@Suite struct CodesignVerificationTests {
    static let codesign = tool("/usr/bin/codesign")

    static func verify(_ path: URL) -> (status: Int32, output: String) {
        run(codesign!, ["--verify", "--strict", "--deep", "-vvv", path.path])
    }

    @Test(.enabled(if: codesign != nil), arguments: [false, true])
    func codesignAcceptsSyntheticBundles(macStyle: Bool) throws {
        let dir = try SyntheticBundle.temporaryDirectory("codesign-synthetic")
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = macStyle ? try SyntheticBundle.macApp(in: dir) : try SyntheticBundle.iOSApp(in: dir)
        try BundleSigner.sign(app, options: BundleSigningOptions(signer: try CodeSignerTests.identity(), digests: CodeSignerDigests.crypto))
        let r = Self.verify(app)
        #expect(r.status == 0, "\(r.output)")
        let adHoc = macStyle ? try SyntheticBundle.macApp(in: dir, name: "AdHoc") : try SyntheticBundle.iOSApp(in: dir, name: "AdHoc")
        try BundleSigner.sign(adHoc, options: BundleSigningOptions())
        let r2 = Self.verify(adHoc)
        #expect(r2.status == 0, "\(r2.output)")
    }

    /// Ycode's SigningSamples/SandboxedMac app, compiled with swiftc into a
    /// bundle, signed by Ycode with a throwaway certificate and its
    /// entitlements, then checked with `codesign --verify --strict`.
    @Test(.enabled(if: codesign != nil && tool("/usr/bin/xcrun") != nil))
    func codesignAcceptsTheSandboxedMacSample() throws {
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Samples/SigningSamples/SandboxedMac")
        let dir = try SyntheticBundle.temporaryDirectory("codesign-sample")
        defer { try? FileManager.default.removeItem(at: dir) }
        let contents = dir.appendingPathComponent("SandboxedMac.app/Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let built = run("/usr/bin/xcrun", ["swiftc", "-O", sample.appendingPathComponent("main.swift").path, "-o", contents.appendingPathComponent("MacOS/SandboxedMac").path])
        try #require(built.status == 0, "\(built.output)")
        try SyntheticBundle.info(id: "org.ycode.samples.signing.sandboxedmac", executable: "SandboxedMac").write(to: contents.appendingPathComponent("Info.plist"))
        let bundleID = "org.ycode.samples.signing.sandboxedmac"
        var entitlements = try Entitlements.fromPropertyList(Data(contentsOf: sample.appendingPathComponent("SandboxedMac.entitlements")))
        entitlements["com.apple.security.application-groups"] = .array([.string(bundleID + ".shared")])
        entitlements["com.apple.security.get-task-allow"] = .bool(true)
        let app = dir.appendingPathComponent("SandboxedMac.app")
        try BundleSigner.sign(app, options: BundleSigningOptions(signer: try CodeSignerTests.identity(), entitlements: ["": entitlements],
                                                                  flags: [.runtime], digests: CodeSignerDigests.crypto))
        let r = Self.verify(app)
        #expect(r.status == 0, "\(r.output)")
        let shown = run(Self.codesign!, ["-d", "--entitlements", "-", "--xml", app.path])
        #expect(shown.output.contains("com.apple.security.app-sandbox"))
        // Ycode's own check agrees.
        #expect(SignatureVerifier.check(app).problems == [])
    }
}
