import Foundation
import YcodeProject
import YcodeSettings

// The Build Settings tab as data (P-101): the Basic sections per platform,
// setting titles, title-cased values, built-in defaults for the Basic
// settings, and the Levels columns. Both IDEs draw `BuildSettingsTable`;
// neither computes rows itself. UI-free.

/// Setting titles and the sections they belong to, in the order the tab
/// lists sections. Titles are the public names of the settings (Apple's
/// build settings reference, level 1).
public enum BuildSettingsCatalog {
    public static let sections: [(title: String, settings: [(name: String, title: String)])] = [
        ("Architectures", [("ARCHS", "Architectures"), ("SDKROOT", "Base SDK"), ("ONLY_ACTIVE_ARCH", "Build Active Architecture Only"),
                           ("SUPPORTED_PLATFORMS", "Supported Platforms"), ("EXCLUDED_ARCHS", "Excluded Architectures")]),
        ("Build Options", [("DEBUG_INFORMATION_FORMAT", "Debug Information Format"), ("ENABLE_TESTABILITY", "Enable Testability"),
                           ("VALIDATE_PRODUCT", "Validate Built Product"), ("ENABLE_USER_SCRIPT_SANDBOXING", "User Script Sandboxing"),
                           ("COMPILER_INDEX_STORE_ENABLE", "Enable Index-While-Building Functionality")]),
        ("Deployment", [("INSTALL_PATH", "Installation Directory"), ("STRIP_INSTALLED_PRODUCT", "Strip Linked Product"),
                        ("TARGETED_DEVICE_FAMILY", "Targeted Device Families"), ("MACOSX_DEPLOYMENT_TARGET", "macOS Deployment Target"),
                        ("IPHONEOS_DEPLOYMENT_TARGET", "iOS Deployment Target"), ("XROS_DEPLOYMENT_TARGET", "visionOS Deployment Target"),
                        ("TVOS_DEPLOYMENT_TARGET", "tvOS Deployment Target"), ("WATCHOS_DEPLOYMENT_TARGET", "watchOS Deployment Target"),
                        ("SKIP_INSTALL", "Skip Install"), ("COPY_PHASE_STRIP", "Strip Debug Symbols During Copy"),
                        ("DEAD_CODE_STRIPPING", "Dead Code Stripping")]),
        ("Info.plist Values", [("INFOPLIST_KEY_UIApplicationSceneManifest_Generation", "Application Scene Manifest (Generation)"),
                               ("INFOPLIST_KEY_UILaunchScreen_Generation", "Launch Screen (Generation)"),
                               ("INFOPLIST_KEY_UISupportedInterfaceOrientations", "Supported Interface Orientations"),
                               ("INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents", "Supports Indirect Events"),
                               ("INFOPLIST_KEY_CFBundleDisplayName", "Bundle Display Name"),
                               ("INFOPLIST_KEY_LSApplicationCategoryType", "Application Category"),
                               ("INFOPLIST_KEY_NSHumanReadableCopyright", "Copyright (Human-Readable)")]),
        ("Linking - General", [("LD_RUNPATH_SEARCH_PATHS", "Runpath Search Paths"), ("OTHER_LDFLAGS", "Other Linker Flags"),
                               ("BUNDLE_LOADER", "Bundle Loader")]),
        ("Packaging", [("GENERATE_INFOPLIST_FILE", "Generate Info.plist File"), ("INFOPLIST_FILE", "Info.plist File"),
                       ("PRODUCT_BUNDLE_IDENTIFIER", "Product Bundle Identifier"), ("PRODUCT_NAME", "Product Name")]),
        ("Search Paths", [("HEADER_SEARCH_PATHS", "Header Search Paths"), ("FRAMEWORK_SEARCH_PATHS", "Framework Search Paths"),
                          ("ALWAYS_SEARCH_USER_PATHS", "Always Search User Paths (Deprecated)")]),
        ("Signing", [("CODE_SIGN_IDENTITY", "Code Signing Identity"), ("CODE_SIGN_STYLE", "Code Signing Style"),
                     ("DEVELOPMENT_TEAM", "Development Team"), ("CODE_SIGN_ENTITLEMENTS", "Code Signing Entitlements"),
                     ("ENABLE_HARDENED_RUNTIME", "Enable Hardened Runtime"), ("PROVISIONING_PROFILE_SPECIFIER", "Provisioning Profile")]),
        ("Testing", [("TEST_HOST", "Test Host"), ("TEST_TARGET_NAME", "Test Target")]),
        ("Versioning", [("CURRENT_PROJECT_VERSION", "Current Project Version"), ("MARKETING_VERSION", "Marketing Version")]),
        ("Apple Clang - Code Generation", [("GCC_OPTIMIZATION_LEVEL", "Optimization Level")]),
        ("Apple Clang - Language", [("GCC_C_LANGUAGE_STANDARD", "C Language Dialect")]),
        ("Apple Clang - Language - C++", [("CLANG_CXX_LANGUAGE_STANDARD", "C++ Language Dialect")]),
        ("Apple Clang - Preprocessing", [("GCC_PREPROCESSOR_DEFINITIONS", "Preprocessor Macros")]),
        ("Asset Catalog Compiler - Options", [("ASSETCATALOG_COMPILER_APPICON_NAME", "Primary App Icon Set Name"),
                                              ("ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME", "Global Accent Color Name")]),
        ("Swift Compiler - Code Generation", [("SWIFT_OPTIMIZATION_LEVEL", "Optimization Level"), ("SWIFT_COMPILATION_MODE", "Compilation Mode")]),
        ("Swift Compiler - Custom Flags", [("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "Active Compilation Conditions"),
                                           ("OTHER_SWIFT_FLAGS", "Other Swift Flags")]),
        ("Swift Compiler - Language", [("SWIFT_VERSION", "Swift Language Version")]),
        ("Swift Compiler - Concurrency", [("SWIFT_DEFAULT_ACTOR_ISOLATION", "Default Actor Isolation"),
                                          ("SWIFT_APPROACHABLE_CONCURRENCY", "Approachable Concurrency")]),
    ]

    public static let titles: [String: String] = Dictionary(sections.flatMap(\.settings).map { ($0.name, $0.title) },
                                                            uniquingKeysWith: { a, _ in a })
    public static let sectionOf: [String: String] = Dictionary(sections.flatMap { s in s.settings.map { ($0.name, s.title) } },
                                                               uniquingKeysWith: { a, _ in a })

    /// The Basic filter's sections. A macOS target (P-101: Deployment,
    /// Packaging, Signing with Code Signing Identity and Style, Swift
    /// Compiler - Language) differs from an iOS one (`reference-ui-3.md`
    /// §1.8, which adds Info.plist Values, Linking - General and Versioning
    /// and has no Code Signing Identity).
    public static func basicSections(platform: String) -> [(section: String, settings: [(name: String, title: String)])] {
        let deployment: [(name: String, title: String)] = [("INSTALL_PATH", "Installation Directory"), ("STRIP_INSTALLED_PRODUCT", "Strip Linked Product"),
                                                           ("TARGETED_DEVICE_FAMILY", "Targeted Device Families")]
        let packaging: [(name: String, title: String)] = [("GENERATE_INFOPLIST_FILE", "Generate Info.plist File"), ("INFOPLIST_FILE", "Info.plist File"),
                                                          ("PRODUCT_BUNDLE_IDENTIFIER", "Product Bundle Identifier"), ("PRODUCT_NAME", "Product Name")]
        let swift: [(name: String, title: String)] = [("SWIFT_VERSION", "Swift Language Version")]
        if platform == "macOS" {
            return [("Deployment", deployment), ("Packaging", packaging),
                    ("Signing", [("CODE_SIGN_IDENTITY", "Code Signing Identity"), ("CODE_SIGN_STYLE", "Code Signing Style")]),
                    ("Swift Compiler - Language", swift)]
        }
        return ProjectEditorModel.basicSections
    }
}

/// How values are shown (P-101): title-cased, as the reference shows them
/// in the Values mode ("Yes", "Swift 6", "iPhone, iPad"). Definitions mode
/// shows the raw text.
public enum BuildSettingValueDisplay {
    static let deviceFamilies = ["1": "iPhone", "2": "iPad", "3": "Apple TV", "4": "Apple Watch", "6": "Mac", "7": "Apple Vision"]
    static let sdks = ["macosx": "macOS", "iphoneos": "iOS", "iphonesimulator": "iOS Simulator", "xros": "visionOS",
                       "xrsimulator": "visionOS Simulator", "appletvos": "tvOS", "appletvsimulator": "tvOS Simulator",
                       "watchos": "watchOS", "watchsimulator": "watchOS Simulator"]
    static let enumerations: [String: [String: String]] = [
        "SWIFT_OPTIMIZATION_LEVEL": ["-Onone": "No Optimization [-Onone]", "-O": "Optimize for Speed [-O]", "-Osize": "Optimize for Size [-Osize]"],
        "GCC_OPTIMIZATION_LEVEL": ["0": "None [-O0]", "1": "Fast [-O, O1]", "2": "Faster [-O2]", "3": "Fastest [-O3]", "s": "Fastest, Smallest [-Os]",
                                   "fast": "Fastest, Aggressive Optimizations [-Ofast]", "z": "Smallest, Aggressive Size Optimizations [-Oz]"],
        "DEBUG_INFORMATION_FORMAT": ["dwarf": "DWARF", "dwarf-with-dsym": "DWARF with dSYM File"],
        "SWIFT_COMPILATION_MODE": ["wholemodule": "Whole Module", "singlefile": "Incremental"],
        "SWIFT_DEFAULT_ACTOR_ISOLATION": ["MainActor": "MainActor", "nonisolated": "nonisolated"],
        "CODE_SIGN_IDENTITY": ["-": "Sign to Run Locally", "": "Don\u{2019}t Code Sign"],
    ]

    /// The text a value shows in the Values mode.
    public static func display(_ name: String, _ value: String) -> String {
        if let e = enumerations[name], let v = e[value] { return v }
        switch value {
        case "YES": return "Yes"
        case "NO": return "No"
        default: break
        }
        switch name {
        case "SWIFT_VERSION":
            guard !value.isEmpty else { return value }
            let v = value.hasSuffix(".0") ? String(value.dropLast(2)) : value
            return "Swift \(v)"
        case "TARGETED_DEVICE_FAMILY":
            let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            return parts.map { deviceFamilies[$0] ?? $0 }.joined(separator: ", ")
        case "SDKROOT":
            return sdks[value] ?? value
        case "SUPPORTED_PLATFORMS":
            return value.split(separator: " ").map { sdks[String($0)] ?? String($0) }.joined(separator: " ")
        default:
            return value
        }
    }
    /// The value to write for text typed in the Values mode: the current
    /// value when the text is its display, else the raw value a display
    /// stands for ("Yes" → YES, "Swift 6" → 6.0), else the text itself.
    public static func value(_ name: String, forDisplay text: String, current: String) -> String {
        if display(name, current) == text { return current }
        if let raw = enumerations[name]?.first(where: { $0.value == text })?.key { return raw }
        switch text {
        case "Yes": return "YES"
        case "No": return "NO"
        default: break
        }
        switch name {
        case "SWIFT_VERSION" where text.hasPrefix("Swift "):
            let v = String(text.dropFirst("Swift ".count))
            return v.contains(".") ? v : v + ".0"
        case "TARGETED_DEVICE_FAMILY":
            let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            return parts.map { p in deviceFamilies.first { $0.value == p }?.key ?? p }.joined(separator: ",")
        case "SDKROOT":
            return sdks.first { $0.value == text }?.key ?? text
        default:
            return text
        }
    }
}

/// Values the build system gives the Basic settings when no level assigns
/// them and the `ycode-swb` helper's defaults are not available (Ycode
/// on Linux, or before the helper answers): the build system's public
/// defaults (Apple's build settings reference, level 1). With the helper,
/// its exported values win.
extension ProjectEditorModel {
    /// A setting's resolved value, or its platform default
    /// (`BuildSettingDefaults`) when no level sets it: what the Resolved
    /// column shows in both IDEs.
    public func resolvedOrPlatformDefault(_ r: SettingRow, target: String?, configuration: String) -> String {
        guard r.resolved.isEmpty, r.providingLevel == nil else { return r.resolved }
        let platform = settingsPlatform(target: target, configuration: configuration)
        let type = target.flatMap { self.target(named: $0)?.string("productType") }
        return BuildSettingDefaults.value(r.name, platform: platform, productType: type) ?? ""
    }
}

public enum BuildSettingDefaults {
    public static func value(_ name: String, platform: String, productType: String?) -> String? {
        let type = productType ?? ""
        let isApp = type.hasSuffix(".application")
        switch name {
        case "INSTALL_PATH":
            if isApp { return "/Applications" }
            if type.contains("framework") { return platform == "macOS" ? "/Library/Frameworks" : "/Frameworks" }
            if type.contains("bundle") { return platform == "macOS" ? "/Library/Bundles" : "/Bundles" }
            if type.contains("tool") { return "/usr/local/bin" }
            if type.contains("library") { return "/usr/local/lib" }
            return nil
        case "STRIP_INSTALLED_PRODUCT": return "YES"
        case "GENERATE_INFOPLIST_FILE": return "NO"
        case "CODE_SIGN_IDENTITY": return platform == "macOS" ? "-" : "Apple Development"
        case "CODE_SIGN_STYLE": return "Automatic"
        case "ONLY_ACTIVE_ARCH": return "NO"
        case "SKIP_INSTALL": return "NO"
        case "ENABLE_TESTABILITY": return "NO"
        case "DEBUG_INFORMATION_FORMAT": return "dwarf"
        case "SWIFT_COMPILATION_MODE": return "wholemodule"
        case "SWIFT_OPTIMIZATION_LEVEL": return "-O"
        case "GCC_OPTIMIZATION_LEVEL": return "s"
        default: return nil
        }
    }
}

/// The Build Settings tab's rows as shown, in sections. Each section
/// repeats its own header row (P-101): "Setting" and the shown columns,
/// each level column with its glyph.
public struct BuildSettingsTable: Equatable, Sendable {
    public enum ColumnKind: String, Sendable, CaseIterable {
        case setting, value, resolved, target, targetXCConfig, project, projectXCConfig, defaults
    }

    public struct Column: Equatable, Sendable {
        public var kind: ColumnKind
        public var title: String
        /// The glyph drawn before the title: a target kind
        /// (`ProjectEditorChrome.targetGlyph`), "project", "xcconfig" or nil.
        public var glyph: String?
    }

    public struct ConfigurationRow: Equatable, Sendable {
        public var name: String
        public var cells: [ColumnKind: String]
        public var providing: ColumnKind?
    }

    public struct Row: Equatable, Sendable {
        /// The setting's name (`PRODUCT_NAME`).
        public var name: String
        /// The first column's text: the title in Titles mode, else the name.
        public var label: String
        public var cells: [ColumnKind: String]
        /// Defined at the shown level: drawn bold.
        public var isBold: Bool
        /// The level that supplies the resolved value (Levels view).
        public var providing: ColumnKind?
        /// Differs per configuration (Levels view): the row shows
        /// `<Multiple values>` and expands to `configurations`.
        public var configurations: [ConfigurationRow]
        public var hasMultipleValues: Bool { !configurations.isEmpty }
        /// Columns whose cell is edited by typing (target or project
        /// level; the value in the Combined view).
        public var editable: Set<ColumnKind>
    }

    public struct Section: Equatable, Sendable {
        public var title: String
        public var columns: [Column]
        public var rows: [Row]
    }

    public var sections: [Section]

    // MARK: Look (P-101)

    public static let rowHeight: Double = 15
    public static let fontSize: Double = 11
    /// Values are plain text, not bordered boxes.
    public static let valuesInBoxes = false
    /// The selected segment of the filter bars is grey, not the accent.
    public static let selectedSegmentIsGrey = true
    /// The Levels view shows Resolved, the target, the project (an xcconfig
    /// column only when one assigns a shown setting) and the platform
    /// defaults ("macOS Default"), B7-F14-SETTINGS item 2. Kept as one switch.
    public static let showsPlatformDefaultColumn = true
    /// The Levels view marks the level whose value wins with a green-tinted
    /// cell, not an outline box (B7-F14-SETTINGS item 2).
    /// Levels column widths (B7-F14-SETTINGS item 2): Setting, Resolved and
    /// each level column (target, xcconfigs, project, platform default).
    public static let levelsSettingColumnWidth = 190.0
    public static let levelsResolvedColumnWidth = 125.0
    public static let levelsLevelColumnWidth = 105.0
    public static let winningCellIsTinted = true
    public static let winningCellOutlined = false
    /// The winning cell's tint: the system green (#34C759 light, #30D158
    /// dark) at this opacity over the row.
    public static let winningCellTint: (light: UInt32, dark: UInt32) = (0x34C759, 0x30D158)
    public static let winningCellTintOpacity: Double = 0.22
    public static let winningCellCornerRadius: Double = 3
}

/// The Build Settings bar's state (`reference-ui-3.md` §1.8): defaults
/// Basic, Combined, Titles, Values.
public struct BuildSettingsOptions: Equatable, Sendable {
    public enum View: String, Sendable, CaseIterable { case combined = "Combined", levels = "Levels" }
    public var filter: ProjectEditorModel.Filter
    public var view: View
    public var showsTitles: Bool
    public var showsDefinitions: Bool
    public var search: String

    public init(filter: ProjectEditorModel.Filter = .basic, view: View = .combined, showsTitles: Bool = true,
                showsDefinitions: Bool = false, search: String = "") {
        self.filter = filter
        self.view = view
        self.showsTitles = showsTitles
        self.showsDefinitions = showsDefinitions
        self.search = search
    }
}

extension ProjectEditorModel {
    /// The platform whose Basic sections and defaults apply: the target's
    /// first destination's SDK (or the SDK root's).
    public func settingsPlatform(target: String?, configuration: String) -> String {
        if let target, let sdk = supportedDestinations(target: target, configuration: configuration).first?.sdk { return sdk }
        let root = resolve(target: target, configuration: configuration)?.settings["SDKROOT"] ?? ""
        return BuildSettingValueDisplay.sdks[root].map { $0.replacingOccurrences(of: " Simulator", with: "") } ?? "macOS"
    }

    /// The Build Settings tab: sections of rows for the bar's state.
    public func buildSettingsTable(target: String?, configuration: String, options: BuildSettingsOptions) -> BuildSettingsTable {
        let platform = settingsPlatform(target: target, configuration: configuration)
        let productType = target.flatMap { self.target(named: $0)?.string("productType") }
        let q = options.search.lowercased()
        func matches(_ n: String) -> Bool {
            q.isEmpty || n.lowercased().contains(q) || (BuildSettingsCatalog.titles[n]?.lowercased().contains(q) ?? false)
        }
        var grouped: [(String, [String])]
        if options.filter == .basic {
            grouped = BuildSettingsCatalog.basicSections(platform: platform).map { ($0.section, $0.settings.map(\.name)) }
            if let s = resolve(target: target, configuration: configuration)?.settings {
                let levels = target == nil ? Set(["project"]) : Set(["target", "project"])
                let known = Set(BuildSettingsCatalog.titles.keys).union(Self.knownSettingNames)
                let user = s.names.filter { s.isAssigned($0, inLevels: levels) && !known.contains($0) }.sorted()
                if !user.isEmpty { grouped.append(("User-Defined", user)) }
            }
        } else {
            var left = Set(settingRows(target: target, configuration: configuration, filter: options.filter).map(\.name))
            grouped = []
            for s in BuildSettingsCatalog.sections {
                let inSection = s.settings.map(\.name).filter(left.contains)
                if !inSection.isEmpty { grouped.append((s.title, inSection)); left.subtract(inSection) }
            }
            if !left.isEmpty { grouped.append(("User-Defined", left.sorted())) }
        }
        grouped = grouped.map { ($0.0, $0.1.filter(matches)) }.filter { !$0.1.isEmpty }
        let names = grouped.flatMap(\.1)
        let rows = settingRows(names: names, target: target, configuration: configuration)
        let byName = Dictionary(rows.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let configNames = configurations(of: target).names
        var perConfig: [String: [String: SettingRow]] = [:]
        if options.view == .levels {
            for c in configNames {
                perConfig[c] = Dictionary(settingRows(names: names, target: target, configuration: c).map { ($0.name, $0) },
                                          uniquingKeysWith: { a, _ in a })
            }
        }
        let columns = buildSettingsColumns(target: target, rows: rows, view: options.view)
        let ownLevel: BuildSettingsTable.ColumnKind = target == nil ? .project : .target
        func fallback(_ r: SettingRow) -> String {
            r.resolved.isEmpty && r.providingLevel == nil
                ? (BuildSettingDefaults.value(r.name, platform: platform, productType: productType) ?? "") : r.resolved
        }
        func text(_ name: String, _ raw: String?) -> String? {
            guard let raw else { return nil }
            return options.showsDefinitions ? raw : BuildSettingValueDisplay.display(name, raw)
        }
        func cells(_ r: SettingRow) -> [BuildSettingsTable.ColumnKind: String] {
            var c: [BuildSettingsTable.ColumnKind: String] = [:]
            let resolved: String? = options.showsDefinitions ? (definitionText(r) ?? fallback(r)) : BuildSettingValueDisplay.display(r.name, fallback(r))
            if options.view == .combined {
                c[.value] = resolved
            } else {
                c[.resolved] = resolved
                c[.target] = text(r.name, r.target)
                c[.targetXCConfig] = text(r.name, r.targetXCConfig)
                c[.project] = text(r.name, r.project)
                c[.projectXCConfig] = text(r.name, r.projectXCConfig)
                if BuildSettingsTable.showsPlatformDefaultColumn {
                    c[.defaults] = text(r.name, r.defaults ?? BuildSettingDefaults.value(r.name, platform: platform, productType: productType))
                }
            }
            return c
        }
        func providing(_ r: SettingRow) -> BuildSettingsTable.ColumnKind? {
            if let level = r.providingLevel.flatMap({ BuildSettingsTable.ColumnKind(rawValue: $0) }) { return level }
            // No level assigns it: the platform default wins, when shown.
            guard options.view == .levels, BuildSettingsTable.showsPlatformDefaultColumn,
                  BuildSettingDefaults.value(r.name, platform: platform, productType: productType) != nil else { return nil }
            return .defaults
        }
        let sections = grouped.map { title, names in
            BuildSettingsTable.Section(title: title, columns: columns, rows: names.compactMap { n -> BuildSettingsTable.Row? in
                guard let r = byName[n] else { return nil }
                var configs: [BuildSettingsTable.ConfigurationRow] = []
                if options.view == .levels, Set(configNames.map { perConfig[$0]?[n]?.resolved ?? "" }).count > 1 {
                    configs = configNames.compactMap { c in
                        perConfig[c]?[n].map { BuildSettingsTable.ConfigurationRow(name: c, cells: cells($0), providing: providing($0)) }
                    }
                }
                var rowCells = cells(r)
                if !configs.isEmpty {
                    rowCells[options.view == .combined ? .value : .resolved] = Self.multipleValues
                }
                let bold = target == nil ? (r.project != nil || r.projectXCConfig != nil) : (r.target != nil || r.targetXCConfig != nil)
                let label = options.showsTitles ? (BuildSettingsCatalog.titles[n] ?? n) : n
                let editable: Set<BuildSettingsTable.ColumnKind> = configs.isEmpty
                    ? (options.view == .combined ? [.value] : [ownLevel]) : []
                return BuildSettingsTable.Row(name: n, label: label, cells: rowCells, isBold: bold, providing: providing(r),
                                              configurations: configs, editable: editable)
            })
        }
        return BuildSettingsTable(sections: sections)
    }

    /// The platform-default column's raw value: the defaults level, else
    /// Ycode's table of platform defaults.
    public func platformDefault(_ r: SettingRow, target: String?, configuration: String) -> String? {
        r.defaults ?? BuildSettingDefaults.value(r.name, platform: settingsPlatform(target: target, configuration: configuration),
                                                 productType: target.flatMap { self.target(named: $0)?.string("productType") })
    }

    /// The Levels view's winning level (B7-F14-SETTINGS item 2): the level
    /// that assigns the value, else the platform default when there is one.
    public func winningLevel(_ r: SettingRow, target: String?, configuration: String) -> String? {
        if let level = r.providingLevel { return level }
        return BuildSettingsTable.showsPlatformDefaultColumn && platformDefault(r, target: target, configuration: configuration) != nil ? "defaults" : nil
    }

    /// The text that defines a setting's resolved value, unexpanded.
    func definitionText(_ r: SettingRow) -> String? {
        r.target ?? r.targetXCConfig ?? r.project ?? r.projectXCConfig ?? r.defaults
    }

    /// The columns every section's header repeats.
    public func buildSettingsColumns(target: String?, rows: [SettingRow], view: BuildSettingsOptions.View) -> [BuildSettingsTable.Column] {
        let glyph = ProjectEditorChrome.targetGlyph(productType: target.flatMap { self.target(named: $0)?.string("productType") })
        if view == .combined {
            return [.init(kind: .setting, title: "Setting", glyph: nil),
                    .init(kind: .value, title: target ?? projectName, glyph: target == nil ? "project" : glyph)]
        }
        var out: [BuildSettingsTable.Column] = [.init(kind: .setting, title: "Setting", glyph: nil), .init(kind: .resolved, title: "Resolved", glyph: nil)]
        if let t = target {
            out.append(.init(kind: .target, title: t, glyph: glyph))
            if rows.contains(where: { $0.targetXCConfig != nil }) { out.append(.init(kind: .targetXCConfig, title: "Target xcconfig", glyph: "xcconfig")) }
        }
        out.append(.init(kind: .project, title: projectName, glyph: "project"))
        if rows.contains(where: { $0.projectXCConfig != nil }) { out.append(.init(kind: .projectXCConfig, title: "Project xcconfig", glyph: "xcconfig")) }
        if BuildSettingsTable.showsPlatformDefaultColumn {
            out.append(.init(kind: .defaults, title: Self.platformDefaultTitle(proj: proj, target: target, model: self), glyph: nil))
        }
        return out
    }
}
