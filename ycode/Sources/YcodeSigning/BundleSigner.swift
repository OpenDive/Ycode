// Signs an app bundle and the code nested in it, without Apple's codesign.
//
// The interface (an identity or ad hoc, entitlements per bundle keyed by
// the bundle's path relative to the app, "" for the app itself, deep or
// shallow) is adapted from xtool (https://github.com/xtool-org/xtool),
// Sources/XKit/Signer/Signer.swift and RCodesignSigner.swift, Copyright (c)
// 2024 Kabir Oberai, MIT License; see THIRD_PARTY_NOTICES.md. xtool hands
// the work to rcodesign (Rust); Ycode signs in Swift (MachOCodeSigner,
// CodeResources) and orders nested code with NestedCode.signingOrder.
import Foundation

public struct BundleSigningOptions: Sendable {
    /// The certificate and key; nil signs ad hoc ("Sign to Run Locally").
    public var signer: CodeSignatureSigner?
    /// Entitlements by path relative to the signed bundle ("" for the
    /// bundle itself, `PlugIns/Widget.appex` for an extension). Code with
    /// no entry is signed without entitlements.
    public var entitlements: [String: Entitlements]
    /// Provisioning profiles to embed, by the same relative paths.
    public var profiles: [String: Data]
    /// `codesign --options` flags (the hardened runtime: `.runtime`).
    public var flags: CodeSignatureFlags
    /// Sign nested code too (false: only the bundle itself).
    public var deep: Bool
    public var digests: SigningDigests

    public init(signer: CodeSignatureSigner? = nil, entitlements: [String: Entitlements] = [:], profiles: [String: Data] = [:],
                flags: CodeSignatureFlags = [], deep: Bool = true, digests: SigningDigests = .builtIn) {
        self.signer = signer
        self.entitlements = entitlements
        self.profiles = profiles
        self.flags = flags
        self.deep = deep
        self.digests = digests
    }
}

/// One signed item.
public struct SignedItem: Equatable, Sendable {
    public var path: String
    public var identifier: String
    public var cdhash: [UInt8]

    public init(path: String, identifier: String, cdhash: [UInt8]) {
        self.path = path
        self.identifier = identifier
        self.cdhash = cdhash
    }
}

public enum BundleSigner {
    /// Signs a bundle (nested code first, the bundle last) or a single
    /// Mach-O file, in place. Returns what was signed, in order.
    @discardableResult
    public static func sign(_ url: URL, options: BundleSigningOptions) throws -> [SignedItem] {
        let root = url.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir) else { throw CodeSignatureError.io("\(root.path) does not exist") }
        guard isDir.boolValue else {
            let id = root.deletingPathExtension().lastPathComponent
            return [try signFile(root, input: MachOSignatureInput(identifier: id, flags: options.flags, entitlements: options.entitlements[""]), options: options, relative: "")]
        }
        let items = options.deep ? NestedCode.signingOrder(bundle: root) : [root]
        var out: [SignedItem] = []
        for item in items {
            let relative = relativePath(item, to: root)
            var itemIsDir: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: item.path, isDirectory: &itemIsDir)
            if itemIsDir.boolValue {
                out.append(try signBundle(item, relative: relative, options: options))
            } else {
                let id = item.deletingPathExtension().lastPathComponent
                let input = MachOSignatureInput(identifier: id, flags: options.flags, entitlements: options.entitlements[relative])
                out.append(try signFile(item, input: input, options: options, relative: relative))
            }
        }
        return out
    }

    /// The path of `item` inside `root`, by path components ("" for the root).
    public static func relativePath(_ item: URL, to root: URL) -> String {
        let r = root.standardizedFileURL.pathComponents, i = item.standardizedFileURL.pathComponents
        guard i.starts(with: r) else { return item.path }
        return i.dropFirst(r.count).joined(separator: "/")
    }

    static func signBundle(_ bundle: URL, relative: String, options: BundleSigningOptions) throws -> SignedItem {
        let fm = FileManager.default
        let layout = BundleLayout(bundle)
        guard let info = layout.info else { throw CodeSignatureError.malformed("\(bundle.lastPathComponent) has no readable Info.plist") }
        guard let executablePath = layout.executablePath, let executable = layout.executableURL, fm.fileExists(atPath: executable.path) else {
            throw CodeSignatureError.unsupported("\(bundle.lastPathComponent) has no executable (bundles without code are not signed)")
        }
        let identifier = info["CFBundleIdentifier"]?.stringValue ?? bundle.deletingPathExtension().lastPathComponent
        // The profile goes in first: the resource seal covers it.
        if let profile = options.profiles[relative] {
            let name = layout.macStyle ? "embedded.provisionprofile" : "embedded.mobileprovision"
            try profile.write(to: layout.contents.appendingPathComponent(name))
        }
        let seal = layout.codeResourcesURL
        try? fm.removeItem(at: seal.deletingLastPathComponent())
        let resources = try CodeResources.build(contents: layout.contents, mainExecutable: executablePath, macStyle: layout.macStyle, digests: options.digests)
        try fm.createDirectory(at: seal.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(resources).write(to: seal)
        guard let infoBytes = fm.contents(atPath: layout.infoPlist.path) else { throw CodeSignatureError.io("cannot read \(layout.infoPlist.path)") }
        let input = MachOSignatureInput(identifier: identifier, flags: options.flags, entitlements: options.entitlements[relative],
                                        infoPlist: [UInt8](infoBytes), codeResources: resources)
        var item = try signFile(executable, input: input, options: options, relative: relative)
        item.path = relative
        return item
    }

    static func signFile(_ file: URL, input: MachOSignatureInput, options: BundleSigningOptions, relative: String) throws -> SignedItem {
        let fm = FileManager.default
        guard let data = fm.contents(atPath: file.path) else { throw CodeSignatureError.io("cannot read \(file.path)") }
        let signed = try MachOCodeSigner.sign([UInt8](data), input: input, signer: options.signer, digests: options.digests)
        let permissions = (try? fm.attributesOfItem(atPath: file.path))?[.posixPermissions]
        try Data(signed.bytes).write(to: file, options: .atomic)
        if let permissions { try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path) }
        return SignedItem(path: relative, identifier: input.identifier, cdhash: signed.primaryCDHash)
    }
}

/// What a static check of a signed bundle found (Ycode's own check, for
/// Linux and tests; on the Mac `codesign --verify` is the reference).
public struct SignatureCheck: Equatable, Sendable {
    public var problems: [String] = []
    public var isValid: Bool { problems.isEmpty }
}

public enum SignatureVerifier {
    /// Checks page hashes, the Info.plist and resource-seal slots, the
    /// entitlements slot, and every file the seal lists. Nested code is
    /// checked first. CMS signatures are checked by `YcodeCodeSigner`.
    public static func check(_ url: URL, digests: SigningDigests = .builtIn) -> SignatureCheck {
        var out = SignatureCheck()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return SignatureCheck(problems: ["\(url.path) does not exist"]) }
        if !isDir.boolValue {
            checkFile(url, info: nil, resources: nil, into: &out, digests: digests)
            return out
        }
        for item in NestedCode.signingOrder(bundle: url.standardizedFileURL) {
            var d: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: item.path, isDirectory: &d)
            if !d.boolValue { checkFile(item, info: nil, resources: nil, into: &out, digests: digests); continue }
            let layout = BundleLayout(item)
            guard let exe = layout.executableURL else { out.problems.append("\(item.lastPathComponent): no executable"); continue }
            let info = FileManager.default.contents(atPath: layout.infoPlist.path).map { [UInt8]($0) }
            let resources = FileManager.default.contents(atPath: layout.codeResourcesURL.path).map { [UInt8]($0) }
            checkFile(exe, info: info, resources: resources, into: &out, digests: digests)
            if let resources { checkSeal(layout, resources, into: &out, digests: digests) } else { out.problems.append("\(item.lastPathComponent): no resource seal") }
        }
        return out
    }

    static func checkFile(_ file: URL, info: [UInt8]?, resources: [UInt8]?, into out: inout SignatureCheck, digests: SigningDigests) {
        guard let data = FileManager.default.contents(atPath: file.path) else { out.problems.append("\(file.lastPathComponent): unreadable"); return }
        do {
            for s in try MachOSignatureReader.read([UInt8](data), digests: digests) {
                if !s.badPages.isEmpty { out.problems.append("\(file.lastPathComponent): \(s.badPages.count) page hash(es) differ") }
                if let info, !s.slotMatches(CodeSignatureSlot.infoPlist, info, digests: digests) { out.problems.append("\(file.lastPathComponent): Info.plist hash differs") }
                if let resources, !s.slotMatches(CodeSignatureSlot.resourceDirectory, resources, digests: digests) { out.problems.append("\(file.lastPathComponent): resource seal hash differs") }
                for slot in [CodeSignatureSlot.requirements, CodeSignatureSlot.entitlements, CodeSignatureSlot.derEntitlements] {
                    if let blob = s.blobs[slot], !s.slotMatches(slot, blob, digests: digests) { out.problems.append("\(file.lastPathComponent): slot \(slot) hash differs") }
                }
            }
        } catch {
            out.problems.append("\(file.lastPathComponent): \(error)")
        }
    }

    static func checkSeal(_ layout: BundleLayout, _ seal: [UInt8], into out: inout SignatureCheck, digests: SigningDigests) {
        guard let plist = try? Entitlements.fromPropertyList(Data(seal)), let files2 = plist["files2"]?.dictionaryValue else {
            out.problems.append("\(layout.bundle.lastPathComponent): unreadable resource seal"); return
        }
        for (path, entry) in files2.sorted(by: { $0.key < $1.key }) {
            let url = layout.contents.appendingPathComponent(path)
            guard let e = entry.dictionaryValue else { continue }
            if let want = e["hash2"]?.dataValue {
                guard let data = FileManager.default.contents(atPath: url.path) else {
                    if e["optional"]?.boolValue != true { out.problems.append("\(path): missing") }
                    continue
                }
                if Data(digests.sha256([UInt8](data))) != want { out.problems.append("\(path): modified") }
            } else if let want = e["cdhash"]?.dataValue {
                guard let seal = try? CodeResources.nestedSeal(at: url, digests: digests) else { out.problems.append("\(path): nested code unreadable"); continue }
                if Data(seal.cdhash) != want { out.problems.append("\(path): nested code changed") }
            }
        }
    }
}
