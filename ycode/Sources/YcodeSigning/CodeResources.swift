import Foundation

/// A bundle's resource seal, `_CodeSignature/CodeResources`: a property
/// list with the hash of every resource file and, for nested code, its
/// code directory hash and designated requirement, chosen by rules. The
/// main executable's code directory carries the seal's hash (special slot
/// 3). Format: TN2206 "macOS Code Signing In Depth" (resource rules,
/// version 2 sealing, nested code), the `CodeResources` files in signed
/// bundles (a file format), and the rule set codesign documents as its
/// default. See docs/beta7/b7-signing.md.
public enum CodeResources {
    public struct Rule: Sendable {
        public var pattern: String
        public var weight: Double
        public var omit = false
        public var optional = false
        public var nested = false
        /// Written as plain `true` (no attributes).
        public var plain = false
        let regex: NSRegularExpression?

        init(_ pattern: String, weight: Double = 1, omit: Bool = false, optional: Bool = false, nested: Bool = false, plain: Bool = false) {
            self.pattern = pattern
            self.weight = weight
            self.omit = omit
            self.optional = optional
            self.nested = nested
            self.plain = plain
            regex = try? NSRegularExpression(pattern: pattern)
        }

        func matches(_ path: String) -> Bool {
            regex?.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil
        }

        var value: EntitlementValue {
            if plain { return .bool(true) }
            var d: [String: EntitlementValue] = [:]
            if omit { d["omit"] = .bool(true) }
            if optional { d["optional"] = .bool(true) }
            if nested { d["nested"] = .bool(true) }
            d["weight"] = .real(weight)
            return .dictionary(d)
        }
    }

    /// The version 1 and version 2 rules for a bundle whose contents are
    /// in `Contents/` or `Versions/<v>/` (macOS: resources under
    /// `Resources/`, code in the code folders) or at its root (iOS and the
    /// other platforms).
    public static func rules(macStyle: Bool) -> (v1: [Rule], v2: [Rule]) {
        let r = macStyle ? "^Resources/" : "^"
        let lproj: [Rule] = [
            Rule(macStyle ? "^Resources/.*\\.lproj/" : "^.*\\.lproj/", weight: 1000, optional: true),
            Rule(macStyle ? "^Resources/.*\\.lproj/locversion.plist$" : "^.*\\.lproj/locversion.plist$", weight: 1100, omit: true),
            Rule("\(r)Base\\.lproj/", weight: 1010),
        ]
        var v1 = [Rule(macStyle ? "^Resources/" : "^.*", plain: true)] + lproj + [Rule("^version.plist$", plain: true)]
        var v2: [Rule] = [
            Rule(".*\\.dSYM($|/)", weight: 11),
            Rule("^(.*/)?\\.DS_Store$", weight: 2000, omit: true),
        ]
        if macStyle {
            v2 += [
                Rule("^(Frameworks|SharedFrameworks|PlugIns|Plug-ins|XPCServices|Helpers|MacOS|Library/(Automator|Spotlight|LoginItems))/", weight: 10, nested: true),
                Rule("^.*", plain: true),
                Rule("^Info\\.plist$", weight: 20, omit: true),
                Rule("^PkgInfo$", weight: 20, omit: true),
                Rule("^Resources/", weight: 20),
            ] + lproj + [
                Rule("^[^/]+$", weight: 10, nested: true),
                Rule("^embedded\\.provisionprofile$", weight: 20),
                Rule("^version\\.plist$", weight: 20),
            ]
        } else {
            v2 += [Rule("^.*", plain: true)] + lproj + [
                Rule("^Info\\.plist$", weight: 20, omit: true),
                Rule("^PkgInfo$", weight: 20, omit: true),
                Rule("^embedded\\.provisionprofile$", weight: 20),
                Rule("^version\\.plist$", weight: 20),
            ]
        }
        v1.sort { $0.pattern < $1.pattern }
        v2.sort { $0.pattern < $1.pattern }
        return (v1, v2)
    }

    /// The rule that decides a path: the matching rule with the highest weight.
    static func decide(_ path: String, _ rules: [Rule]) -> Rule? {
        var best: Rule?
        for rule in rules where rule.matches(path) {
            if best == nil || rule.weight > best!.weight { best = rule }
        }
        return best
    }

    /// Nested code's seal: its code directory hash and designated requirement.
    public struct NestedSeal: Sendable {
        public var cdhash: [UInt8]
        public var requirement: String
        public init(cdhash: [UInt8], requirement: String) {
            self.cdhash = cdhash
            self.requirement = requirement
        }
    }

    /// The seal of signed code on disk: a bundle (its main executable) or a Mach-O file.
    public static func nestedSeal(at url: URL, digests: SigningDigests = .builtIn) throws -> NestedSeal {
        var executable = url
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            guard let exe = BundleLayout(url).executableURL else { throw CodeSignatureError.malformed("nested bundle \(url.lastPathComponent) without an executable") }
            executable = exe
        }
        guard let data = FileManager.default.contents(atPath: executable.path) else { throw CodeSignatureError.io("cannot read \(executable.path)") }
        let infos = try MachOSignatureReader.read([UInt8](data), digests: digests)
        let primary = infos.first { $0.cpuType == MachOLayout.cpuARM64 } ?? infos.first { $0.cpuType == MachOLayout.cpuX86_64 } ?? infos[0]
        var leaf: [UInt8]?
        if !primary.codeDirectory.flags.contains(.adhoc), let cms = try? CMSSignedData(der: primary.cms), let cert = cms.certificates.first {
            leaf = digests.sha1(cert)
        }
        return NestedSeal(cdhash: primary.cdhash, requirement: CodeRequirement.text(identifier: primary.codeDirectory.identifier, leafSHA1: leaf, cdhash: primary.cdhash))
    }

    /// Builds the seal for a bundle's contents folder. `mainExecutable` is
    /// relative to it (`MacOS/App`, `App`); nested code must already be signed.
    public static func build(contents: URL, mainExecutable: String?, macStyle: Bool, digests: SigningDigests = .builtIn) throws -> [UInt8] {
        let (v1, v2) = rules(macStyle: macStyle)
        var files: [String: EntitlementValue] = [:]
        var files2: [String: EntitlementValue] = [:]
        let fm = FileManager.default

        func walk(_ dir: URL, _ prefix: String) throws {
            let names = try fm.contentsOfDirectory(atPath: dir.path).sorted()
            for name in names {
                let rel = prefix.isEmpty ? name : prefix + "/" + name
                if prefix.isEmpty && name == "_CodeSignature" { continue }
                if rel == mainExecutable { continue }
                let url = dir.appendingPathComponent(name)
                let attributes = try fm.attributesOfItem(atPath: url.path)
                let type = attributes[.type] as? FileAttributeType
                let rule2 = decide(rel, v2)
                if type == .typeSymbolicLink {
                    if let rule2, !rule2.omit {
                        files2[rel] = .dictionary(["symlink": .string(try fm.destinationOfSymbolicLink(atPath: url.path))])
                    }
                    continue
                }
                if type == .typeDirectory {
                    if let rule2, rule2.nested, BundleLayout.isBundle(url) {
                        let seal = try nestedSeal(at: url, digests: digests)
                        files2[rel] = .dictionary(["cdhash": .data(Data(seal.cdhash)), "requirement": .string(seal.requirement)])
                        // Version 1 seals a nested bundle's files as resources where its rules reach them.
                        try walkV1Only(url, rel)
                        continue
                    }
                    try walk(url, rel)
                    continue
                }
                guard let data = fm.contents(atPath: url.path) else { throw CodeSignatureError.io("cannot read \(url.path)") }
                let bytes = [UInt8](data)
                if let rule1 = decide(rel, v1), !rule1.omit {
                    let h = EntitlementValue.data(Data(digests.sha1(bytes)))
                    files[rel] = rule1.optional ? .dictionary(["hash": h, "optional": .bool(true)]) : h
                }
                guard let rule2, !rule2.omit else { continue }
                if rule2.nested && NestedCode.isMachO(url.path) {
                    let seal = try nestedSeal(at: url, digests: digests)
                    files2[rel] = .dictionary(["cdhash": .data(Data(seal.cdhash)), "requirement": .string(seal.requirement)])
                    continue
                }
                var entry: [String: EntitlementValue] = ["hash": .data(Data(digests.sha1(bytes))), "hash2": .data(Data(digests.sha256(bytes)))]
                if rule2.optional { entry["optional"] = .bool(true) }
                files2[rel] = .dictionary(entry)
            }
        }

        func walkV1Only(_ dir: URL, _ prefix: String) throws {
            for name in try fm.contentsOfDirectory(atPath: dir.path).sorted() {
                let rel = prefix + "/" + name
                let url = dir.appendingPathComponent(name)
                let type = try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
                if type == .typeDirectory { try walkV1Only(url, rel); continue }
                guard type == .typeRegular, let rule1 = decide(rel, v1), !rule1.omit, let data = fm.contents(atPath: url.path) else { continue }
                let h = EntitlementValue.data(Data(digests.sha1([UInt8](data))))
                files[rel] = rule1.optional ? .dictionary(["hash": h, "optional": .bool(true)]) : h
            }
        }

        try walk(contents, "")
        var ruleDict1: [String: EntitlementValue] = [:]
        for r in v1 { ruleDict1[r.pattern] = r.value }
        var ruleDict2: [String: EntitlementValue] = [:]
        for r in v2 { ruleDict2[r.pattern] = r.value }
        let plist: Entitlements = ["files": .dictionary(files), "files2": .dictionary(files2), "rules": .dictionary(ruleDict1), "rules2": .dictionary(ruleDict2)]
        return try [UInt8](plist.xmlPropertyList())
    }
}

/// Where a bundle keeps its contents, Info.plist and executable.
public struct BundleLayout: Sendable {
    public var bundle: URL
    /// `Contents` (Mac apps), `Versions/<Current>` (Mac frameworks) or the bundle.
    public var contents: URL
    /// Whether resources live under `Resources/` (Mac-style bundles).
    public var macStyle: Bool
    public var infoPlist: URL

    public init(_ bundle: URL) {
        self.bundle = bundle
        contents = NestedCode.contentsFolder(bundle)
        macStyle = contents.path != bundle.path
        let resourcesInfo = contents.appendingPathComponent("Resources/Info.plist")
        // Mac frameworks keep Info.plist in Resources.
        if contents.path.contains("/Versions/") && FileManager.default.fileExists(atPath: resourcesInfo.path) {
            infoPlist = resourcesInfo
        } else {
            infoPlist = contents.appendingPathComponent("Info.plist")
        }
    }

    public var info: Entitlements? {
        FileManager.default.contents(atPath: infoPlist.path).flatMap { try? Entitlements.fromPropertyList($0) }
    }

    public var bundleIdentifier: String? { info?["CFBundleIdentifier"]?.stringValue }

    /// The main executable, relative to `contents`.
    public var executablePath: String? {
        guard let name = info?["CFBundleExecutable"]?.stringValue else { return nil }
        if macStyle && !contents.path.contains("/Versions/") { return "MacOS/" + name }
        return name
    }

    public var executableURL: URL? { executablePath.map { contents.appendingPathComponent($0) } }

    /// The folder `_CodeSignature/CodeResources` goes in.
    public var codeResourcesURL: URL { contents.appendingPathComponent("_CodeSignature/CodeResources") }

    static func isBundle(_ url: URL) -> Bool {
        if NestedCode.bundleExtensions.contains(url.pathExtension) { return true }
        let fm = FileManager.default
        return fm.fileExists(atPath: url.appendingPathComponent("Info.plist").path) || fm.fileExists(atPath: url.appendingPathComponent("Contents/Info.plist").path)
    }
}
