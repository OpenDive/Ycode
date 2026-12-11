import Foundation
import YcodePlist
import YcodeProject

// Build Rules' system rules (P-105): the All scope lists every rule the
// build system applies to the target (Process, Using, "Copy to Target"),
// after the target's own rules. UI-free; both IDEs draw `BuildRuleEntry`.

/// A rule the build system provides.
public struct SystemBuildRule: Equatable, Sendable {
    /// The rule's title ("Swift Compiler", "System C rule").
    public var name: String
    /// The file type it processes (a file type identifier).
    public var fileType: String
    /// The file name patterns ("*.tiff *.tif"); empty when the rule has none.
    public var patterns: String
    /// The tool's identifier: the Using row's help text.
    public var tool: String
    /// The tool's name where the capture shows one ("Swift Compiler");
    /// nil where it shows only the identifier.
    public var toolName: String?

    public init(_ name: String, _ fileType: String, _ patterns: String, _ tool: String, toolName: String? = nil) {
        self.name = name
        self.fileType = fileType
        self.patterns = patterns
        self.tool = tool
        self.toolName = toolName
    }

    /// The Process row's text: the file type's description where one is
    /// known, else the identifier itself (`workflows-observed.md` §3).
    public var processText: String { SystemBuildRules.fileTypeDescriptions[fileType] ?? fileType }
    /// The Using row's text: the tool's name, else its identifier.
    public var usingText: String { toolName ?? tool }
    /// The Process row's accessibility value: the description, the file
    /// type identifier and the patterns.
    public var processAccessibilityValue: String {
        ([processText, fileType] + (patterns.isEmpty ? [] : [patterns])).joined(separator: ", ")
    }
}

/// The system rules, as one table (P-105).
///
/// The reference lists the same 42 rules, in this order, for an app, a
/// unit-test bundle and a framework (`specs/ide/workflows-observed.md` §3,
/// level 3; the file type, pattern and tool identifiers are interop facts).
/// The capture will change this table, not the code.
public enum SystemBuildRules {
    /// The table is the capture's list (no longer best evidence).
    public static let isPendingCapture = false

    public static let all: [SystemBuildRule] = [
        .init("Compile Reality Assets", "folder.rkassets", "*.rkassets", "com.apple.build-tasks.compile-rk-assets.xcplugin"),
        .init("Compile SceneKit Shaders", "wrapper.scncache", "*.scncache", "com.apple.build-tasks.compile-scenekit-shadercache"),
        .init("Compile Skybox", "file.skybox", "*.skybox", "com.apple.build-tasks.compile-skybox.xcplugin"),
        .init("Compress PNG Files", "image.png", "*.png", "com.apple.build-tasks.copy-png-file"),
        .init("Copy SceneKit Assets", "wrapper.scnassets", "*.scnassets", "com.apple.build-tasks.copy-scenekit-assets"),
        .init("Copy Tiff File", "image.tiff", "*.tiff *.tif", "com.apple.build-tasks.copy-tiff-file"),
        .init("Generate SpriteKit Texture Atlas", "folder.skatlas", "*.atlas", "com.apple.build-tasks.generate-texture-atlas.xcplugin"),
        .init("Asset Catalog Compiler", "folder.assetcatalog", "*.xcassets", "com.apple.compilers.assetcatalog"),
        .init("Asset Catalog Compiler", "folder.imagecatalog", "*.imagecatalog", "com.apple.compilers.assetcatalog"),
        .init("Asset Catalog Compiler", "folder.stickers", "*.xcstickers", "com.apple.compilers.assetcatalog"),
        .init("Asset Catalog Compiler", "folder.iconcomposer.icon", "*.icon", "com.apple.compilers.assetcatalog"),
        .init("CoreML Model Compiler", "file.mlmodel", "*.mlmodel *.mlkitmodel", "com.apple.compilers.coreml"),
        .init("CoreML Model Compiler", "folder.mlpackage", "*.mlpackage", "com.apple.compilers.coreml"),
        .init("Iconutil", "folder.iconset", "*.iconset", "com.apple.compilers.iconutil"),
        .init("IOKit Interface Generator", "sourcecode.iig", "*.iig", "com.apple.compilers.iig"),
        .init("Instruments Package Builder", "com.apple.instruments.package-definition", "*.instrpkg", "com.apple.compilers.instruments-package-builder"),
        .init("Intent Definition Compiler", "file.intentdefinition", "*.intentdefinition", "com.apple.compilers.intents"),
        .init("Metal Compiler", "sourcecode.metal", "*.metal", "com.apple.compilers.metal"),
        .init("Metal Linker", "compiled.air", "*.air", "com.apple.compilers.metal-linker"),
        .init("MiG", "sourcecode.mig", "*.defs *.mig", "com.apple.compilers.mig"),
        .init("Data Model Compiler (MOMC)", "wrapper.xcdatamodeld", "*.xcdatamodeld", "com.apple.compilers.model.coredata"),
        .init("Data Model Compiler (MOMC)", "wrapper.xcdatamodel", "*.xcdatamodel", "com.apple.compilers.model.coredata"),
        .init("Core Data Mapping Model Compiler (MAPC)", "wrapper.xcmappingmodel", "*.xcmappingmodel", "com.apple.compilers.model.coredatamapping"),
        .init("Process XCAppExtensionPoints", "text.plist.xcappextensionpoints", "*.xcappextensionpoints", "com.apple.compilers.process-xcappextensionpoints"),
        .init("Reference Object Compiler", "file.referenceobject", "*.referenceobject", "com.apple.compilers.referenceobject"),
        .init("Process SceneKit Document", "text.xml.dae", "*.dae", "com.apple.compilers.scntool"),
        .init("XCStrings Compiler", "text.json.xcstrings", "*.xcstrings", "com.apple.compilers.xcstrings"),
        .init("Interface Builder XIB Compiler", "file.xib", "*.xib", "com.apple.xcode.tools.ibtool.compiler"),
        .init("Interface Builder NIB Postprocessor", "wrapper.nib", "*.nib *.nib~", "com.apple.xcode.tools.ibtool.postprocessor"),
        .init("Interface Builder Storyboard Compiler", "file.storyboard", "*.storyboard", "com.apple.xcode.tools.ibtool.storyboard.compiler"),
        .init("Interface Builder Storyboard Linker", "wrapper.storyboardc", "*.storyboardc", "com.apple.xcode.tools.ibtool.storyboard.linker"),
        .init("Interface Builder Storyboard Postprocessor", "wrapper.storyboardc", "*.storyboardc", "com.apple.xcode.tools.ibtool.storyboard.postprocessor"),
        .init("Copy Plist File", "text.plist", "*.plist *.dict", "builtin-copyPlist", toolName: "Copy Plist File"),
        .init("Copy Plist File", "file.bplist", "", "builtin-copyPlist", toolName: "Copy Plist File"),
        .init("Copy Strings File", "text.plist.strings", "*.strings", "builtin-copyStrings", toolName: "Copy Strings File"),
        .init("Copy Strings File", "text.plist.stringsdict", "*.stringsdict", "builtin-copyStrings", toolName: "Copy Strings File"),
        .init("AI Model Compiler", "folder.aimodel", "*.aimodel", "aimodelc", toolName: "AI Model Compiler"),
        .init("Documentation Compiler", "folder.documentationcatalog", "*.docc", "$(DOCC_EXEC)", toolName: "Documentation Compiler"),
        .init("DTrace", "sourcecode.dtrace", "*.d", "/usr/sbin/dtrace", toolName: "DTrace"),
        .init("Swift Compiler", "sourcecode.swift", "*.swift", "$(SWIFT_EXEC)", toolName: "Swift Compiler"),
        .init("System C rule", "sourcecode.c", "", "com.apple.compilers.gcc", toolName: "Default Compiler"),
        .init("System Assembler rule", "sourcecode.asm", "*.s", "com.apple.compilers.gcc", toolName: "Default Compiler"),
    ]

    /// File type descriptions the capture shows in the Process row. Other
    /// types show their identifier (the capture's examples: image.png,
    /// folder.assetcatalog, text.plist); descriptions not captured stay
    /// identifiers until a capture names them.
    public static let fileTypeDescriptions: [String: String] = [
        "sourcecode.swift": "Swift source files",
        "sourcecode.metal": "Metal shader source files",
        "folder.rkassets": "Reality Assets",
        "wrapper.scncache": "SceneKit shader cache",
    ]

    /// The system rules of a target: the same list, in the reference's
    /// order, for every native target type and platform.
    public static func rules(platform: String, productType: String?) -> [SystemBuildRule] { all }
}

/// One rule section of the Build Rules tab.
public struct BuildRuleEntry: Equatable, Sendable {
    /// A custom rule's `PBXBuildRule` ID, or "system:<index>" (the row of `SystemBuildRules.all`).
    public var id: String
    public var title: String
    /// "Process: <file type>".
    public var process: String
    /// "Using: <tool>".
    public var using: String
    public var isSystem: Bool
    /// A system rule's Process accessibility value (description, file
    /// type, patterns); nil for a custom rule.
    public var detail: String?
    /// A system rule's tool identifier (the Using row's help); nil for a
    /// custom rule.
    public var toolIdentifier: String?
    /// A trash button (custom rules).
    public var isRemovable: Bool { !isSystem }
    /// "Copy to Target" (every rule).
    public static let copyTitle = "Copy to Target"
}

extension ProjectEditorModel {
    /// Build Rules' sections: the target's own rules first, then (All
    /// scope) the system rules, each group sorted by name. `scope` is
    /// "All" or "Custom"; `filter` keeps rules whose title, file type or
    /// tool contains it.
    public func buildRuleEntries(target name: String, scope: String, filter: String = "") -> [BuildRuleEntry] {
        guard let t = target(named: name) else { return [] }
        var out = ruleSectionIDs(target: name).map { BuildRuleEntry(id: $0.id, title: $0.section.title, process: $0.section.process,
                                                                    using: $0.section.using, isSystem: false) }
        if scope != "Custom", t.isa == "PBXNativeTarget" {
            let platform = settingsPlatform(target: name, configuration: configurations(of: name).defaultName ?? "Debug")
            out += SystemBuildRules.rules(platform: platform, productType: t.string("productType")).enumerated().map { i, r in
                BuildRuleEntry(id: "system:\(i)", title: r.name, process: "Process: \(r.processText)", using: "Using: \(r.usingText)", isSystem: true,
                               detail: r.processAccessibilityValue, toolIdentifier: r.tool)
            }
        }
        let q = filter.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return out }
        return out.filter { [$0.title, $0.process, $0.using].contains { $0.localizedCaseInsensitiveContains(q) } }
    }

    /// "Copy to Target" for either kind of rule: a custom rule is copied
    /// as is; a system rule becomes an editable `PBXBuildRule` with its file
    /// type and tool. Returns the new rule's ID.
    @discardableResult
    public mutating func copyRuleEntry(_ id: String, toTarget name: String) -> String? {
        guard id.hasPrefix("system:") else { return copyBuildRule(id, toTarget: name) }
        guard let index = Int(id.dropFirst("system:".count)), SystemBuildRules.all.indices.contains(index), var t = target(named: name), t.isa == "PBXNativeTarget" else {
            return nil
        }
        let rule = SystemBuildRules.all[index]
        let copy = proj.makeObjectID()
        proj[copy] = PBXObject(id: copy, attributes: PlistDictionary([
            ("isa", "PBXBuildRule"), ("compilerSpec", .string(rule.tool)), ("fileType", .string(rule.fileType)), ("inputFiles", .array([])),
            ("isEditable", "1"), ("name", .string(rule.name)), ("outputFiles", .array([])),
        ]))
        t["buildRules"] = .array((t.references("buildRules") + [copy]).map(PlistValue.string))
        proj[t.id] = t
        return copy
    }
}
