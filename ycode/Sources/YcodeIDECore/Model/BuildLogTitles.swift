import Foundation

// P-122: the build log's human step titles and its "Prepare build" section
// (`specs/ide/parity-inventory.md` P-122, `reference-ui-2.md` §5.3).
//
// One table maps a raw task (an xcodebuild rule name such as
// `WriteAuxiliaryFile`, a SwiftPM progress verb such as `Write`) to the
// titles the log shows. The spec gives "Compiling <file>" / "Compile <file>"
// (§5.3); the other titles are Ycode's own wording, held here as open
// best-evidence values until the dirty capture of the "Prepare build"
// titles lands (`docs/beta7/b7-debug-log.md`). A later spec update changes
// one row of `rules`.

/// How a task's title is made and where its step goes.
public struct BuildLogTitleRule: Equatable, Sendable {
    /// What follows the verb in the title.
    public enum Object: Sendable {
        /// The task's last argument, as a file name ("main.swift").
        case file
        /// The target's name.
        case target
        /// Nothing: the title is the phrase alone.
        case none
    }

    /// The group step's verb ("Compiling"); nil for a step without a
    /// group (one row, no nested task).
    public var group: String?
    /// The task's verb or phrase ("Compile", "Write auxiliary file").
    public var task: String
    public var object: Object
    /// The step belongs to the "Prepare build" section.
    public var prepare: Bool
    /// The wording is the spec's (`reference-ui-2.md` §5.3) rather than an
    /// open best-evidence value.
    public var fromSpec: Bool

    public init(group: String? = nil, task: String, object: Object = .file, prepare: Bool = false, fromSpec: Bool = false) {
        self.group = group
        self.task = task
        self.object = object
        self.prepare = prepare
        self.fromSpec = fromSpec
    }

    func text(_ verb: String, object name: String) -> String { name.isEmpty || object == .none ? verb : "\(verb) \(name)" }
}

/// The human titles of build-log steps and the "Prepare build" section.
public enum BuildLogTitles {
    /// The first section's title (the parity row's wording).
    public static let prepareSectionTitle = "Prepare build"

    /// Raw task → titles. xcodebuild rule names and the SwiftPM verbs Ycode
    /// reads ("Planning build", "SwiftPM Write …"). Rows with `fromSpec` false are open
    /// best-evidence values.
    public static let rules: [String: BuildLogTitleRule] = {
        typealias R = BuildLogTitleRule
        let compile = R(group: "Compiling", task: "Compile", fromSpec: true)
        let copy = R(group: "Copying", task: "Copy", fromSpec: true)
        let emit = R(group: "Emitting module", task: "Emit module", object: .target, fromSpec: true)
        return [
            // Compile, link, sign, copy: a group step holding its task (§5.3).
            "CompileSwift": compile, "SwiftCompile": compile, "CompileC": compile,
            "CompileSwiftSources": R(group: "Compiling", task: "Compile Swift sources of", object: .target),
            "Ld": R(group: "Linking", task: "Link", fromSpec: true),
            "CodeSign": R(group: "Signing", task: "Sign", fromSpec: true),
            "CpResource": copy, "Copy": copy, "CopySwiftLibs": R(group: "Copying", task: "Copy Swift libraries into"),
            "Ditto": copy, "CopyPlistFile": copy, "CopyStringsFile": copy,
            "SwiftEmitModule": emit, "EmitSwiftModule": emit,
            // One row each (best evidence).
            "SwiftDriver": R(task: "Plan Swift module", object: .target),
            "SwiftMergeGeneratedHeaders": R(task: "Merge generated headers of", object: .target),
            "SwiftMergeModule": R(task: "Merge module", object: .target),
            "CompileAssetCatalog": R(task: "Compile asset catalog"),
            "CompileAssetCatalogVariant": R(task: "Compile asset catalog variant"),
            "ProcessInfoPlistFile": R(task: "Process"),
            "PhaseScriptExecution": R(task: "Run script", object: .none),
            "GenerateDSYMFile": R(task: "Generate"),
            "Libtool": R(task: "Create static library"),
            "CompileStoryboard": R(task: "Compile"), "CompileXIB": R(task: "Compile"),
            "LinkStoryboards": R(task: "Link storyboards", object: .none),
            "CompileXCStrings": R(task: "Compile"), "CompileMetalFile": R(task: "Compile"),
            "MetalLink": R(task: "Link"), "ProcessPCH": R(task: "Precompile"),
            "ProcessProductPackaging": R(task: "Process product packaging"),
            "ProcessProductPackagingDER": R(task: "Process product packaging"),
            "RegisterExecutionPolicyException": R(task: "Register execution policy exception for"),
            "Touch": R(task: "Touch"), "Strip": R(task: "Strip"),
            "WriteAuxiliaryFile": R(task: "Write auxiliary file"),
            "MkDir": R(task: "Create directory"),
            "SymLink": R(task: "Create symbolic link"),
            "Validate": R(task: "Validate"), "ValidateEmbeddedBinary": R(task: "Validate embedded binary"),
            "ExtractAppIntentsMetadata": R(task: "Extract app intents metadata", object: .none),
            "AppIntentsSSUTraining": R(task: "Train app intents", object: .none),
            "GenerateAssetSymbols": R(task: "Generate asset symbols"),
            "ScanDependencies": R(task: "Scan dependencies of"),
            // The "Prepare build" section: planning, the dependency graph, the
            // build description, tool versions (the parity row's list).
            "ComputeTargetDependencyGraph": R(task: "Compute target dependency graph", object: .none, prepare: true),
            "ComputePackagePrebuildTargetDependencyGraph": R(task: "Compute package dependency graph", object: .none, prepare: true),
            "CreateBuildDescription": R(task: "Create build description", object: .none, prepare: true),
            "ExecuteExternalTool": R(task: "Gather tool versions", object: .none, prepare: true),
            "ClangStatCache": R(task: "Create Clang stat cache", object: .none, prepare: true),
            "CreateBuildDirectory": R(task: "Create build directory", prepare: true),
            "Prepare packages": R(task: "Prepare packages", object: .none, prepare: true),
            "Resolve Package Graph": R(task: "Resolve package graph", object: .none, prepare: true),
            "Planning build": R(task: "Plan build", object: .none, prepare: true),
            // SwiftPM's "[1/5] Write sources", "[2/5] Write swift-version-….txt"
            // (keyed apart from xcodebuild's rule names).
            "SwiftPM Write sources": R(task: "Write source list", object: .none, prepare: true),
            "SwiftPM Write swift-version": R(task: "Gather tool versions", object: .none, prepare: true),
            "SwiftPM Write": R(task: "Write", prepare: true),
        ]
    }()

    /// The rule for a raw task, nil when the table has none.
    public static func rule(_ raw: String) -> BuildLogTitleRule? { rules[raw] }

    /// (group title or nil, task title, belongs to Prepare build) for a raw
    /// task. A task without a rule keeps its raw name, split into words
    /// ("FooBarTask" → "Foo bar task"), so no CamelCase rule name shows.
    public static func titles(raw: String, object: String, target: String) -> (group: String?, task: String, prepare: Bool) {
        guard let r = rules[raw] else {
            let words = humanized(raw)
            return (nil, object.isEmpty ? words : "\(words) \(object)", false)
        }
        let name = switch r.object {
        case .file: object
        case .target: target
        case .none: ""
        }
        return (r.group.map { r.text($0, object: name) }, r.text(r.task, object: name), r.prepare)
    }

    /// "WriteAuxiliaryFile" → "Write auxiliary file".
    public static func humanized(_ raw: String) -> String {
        var words: [String] = []
        var current = ""
        let chars = Array(raw)
        for (i, ch) in chars.enumerated() {
            let next = i + 1 < chars.count ? chars[i + 1] : nil
            // A capital starts a word, except inside an acronym ("PCH").
            if ch.isUppercase, !current.isEmpty,
               !(current.last?.isUppercase == true && (next == nil || next?.isUppercase == true)) {
                words.append(current)
                current = ""
            }
            current.append(ch)
        }
        if !current.isEmpty { words.append(current) }
        return words.enumerated().map { i, w in
            i == 0 || w.count > 1 && w.allSatisfy(\.isUppercase) ? w : w.lowercased()
        }.joined(separator: " ")
    }
}
