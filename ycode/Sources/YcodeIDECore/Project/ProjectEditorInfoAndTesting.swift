import Foundation
import YcodePlist
import YcodeProject

// P-106: project Info's Localizations table, the target Info tab's title,
// key order and Services section, and a test bundle's General tab
// (Supported Destinations, Deployment Info, Testing, Frameworks and
// Libraries). UI-free; both IDEs draw these.

extension ProjectEditorModel {
    // MARK: Target kind

    /// A unit-test or UI-test bundle target.
    public func isTestTarget(_ name: String) -> Bool {
        let type = target(named: name)?.string("productType") ?? ""
        return type.contains("bundle.unit-test") || type.contains("bundle.ui-testing")
    }

    public func isUITestTarget(_ name: String) -> Bool {
        (target(named: name)?.string("productType") ?? "").contains("bundle.ui-testing")
    }

    // MARK: General for a test bundle

    /// The General sections of a test bundle (P-106), in display order.
    public static let testGeneralSectionTitles = ["Supported Destinations", "Deployment Info", "Testing", "Frameworks and Libraries"]
    public static let frameworksAndLibrariesEmptyText = "Add frameworks and libraries here"
    public static let allowTestingHostAPIsTitle = "Allow testing Host Application APIs"
    public static let noHostApplication = "None"

    /// General's sections for any target: a test bundle's own four, else
    /// the application sections (`generalSections`).
    public func generalSectionTitles(target: String, configuration: String) -> [String] {
        isTestTarget(target) ? Self.testGeneralSectionTitles : generalSections(target: target, configuration: configuration)
    }

    /// The Testing section of a test bundle.
    public struct TestingSection: Equatable, Sendable {
        /// The host application's target name, or nil (None).
        public var hostApplication: String?
        /// The pop-up's titles: None, then every application target.
        public var choices: [String]
        /// "Allow testing Host Application APIs": the bundle links against
        /// the host (`BUNDLE_LOADER`). UI-test bundles have no such option.
        public var allowsTestingHostAPIs: Bool
        public var showsAllowTestingHostAPIs: Bool
        /// The checkbox is disabled while Host Application is None
        /// (`workflows-observed.md` §4: off and disabled).
        public var canAllowTestingHostAPIs: Bool { hostApplication != nil }
    }

    public func testingSection(target name: String, configuration: String) -> TestingSection? {
        guard isTestTarget(name), let s = resolve(target: name, configuration: configuration)?.settings else { return nil }
        let apps = proj.targets.filter { ($0.string("productType") ?? "").hasSuffix(".application") }.compactMap { $0.string("name") }
        let ui = isUITestTarget(name)
        var host: String?
        if ui {
            host = s["TEST_TARGET_NAME"].isEmpty ? nil : s["TEST_TARGET_NAME"]
        } else if let r = s["TEST_HOST"].range(of: ".app/") ?? s["TEST_HOST"].range(of: ".app", options: .backwards) {
            let head = s["TEST_HOST"][..<r.lowerBound]
            host = head.split(separator: "/").last.map(String.init)
        }
        return TestingSection(hostApplication: host, choices: [Self.noHostApplication] + apps,
                              allowsTestingHostAPIs: !ui && !s["BUNDLE_LOADER"].isEmpty, showsAllowTestingHostAPIs: !ui)
    }

    /// The `TEST_HOST` path of a host application.
    public static func testHostPath(host: String) -> String {
        "$(BUILT_PRODUCTS_DIR)/\(host).app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/\(host)"
    }

    /// Chooses the host application (nil or "None" removes it). A unit-test
    /// bundle writes `TEST_HOST` (and keeps `BUNDLE_LOADER` = `$(TEST_HOST)`
    /// when it allowed testing the host's APIs, or when it had no host
    /// before); a UI-test bundle writes `TEST_TARGET_NAME`.
    public mutating func setHostApplication(_ host: String?, target name: String) {
        guard isTestTarget(name) else { return }
        let h = host == Self.noHostApplication ? nil : host
        if isUITestTarget(name) {
            setSetting("TEST_TARGET_NAME", h ?? "", target: name)
            return
        }
        let cfg = configurations(of: name).defaultName ?? "Debug"
        let hadHost = testingSection(target: name, configuration: cfg)?.hostApplication != nil
        let allowed = testingSection(target: name, configuration: cfg)?.allowsTestingHostAPIs ?? false
        setSetting("TEST_HOST", h.map(Self.testHostPath) ?? "", target: name)
        if h == nil {
            setSetting("BUNDLE_LOADER", "", target: name)
        } else if allowed || !hadHost {
            setSetting("BUNDLE_LOADER", "$(TEST_HOST)", target: name)
        }
    }

    /// "Allow testing Host Application APIs": `BUNDLE_LOADER` = `$(TEST_HOST)`
    /// (on) or removed (off). Needs a host.
    public mutating func setAllowsTestingHostAPIs(_ on: Bool, target name: String) {
        guard isTestTarget(name), !isUITestTarget(name) else { return }
        let cfg = configurations(of: name).defaultName ?? "Debug"
        guard testingSection(target: name, configuration: cfg)?.hostApplication != nil || !on else { return }
        setSetting("BUNDLE_LOADER", on ? "$(TEST_HOST)" : "", target: name)
    }

    // MARK: Target Info

    /// "Custom macOS Application Target Properties" for a Mac app (P-106);
    /// other targets keep "Custom <platform> Target Properties"
    /// (`reference-ui-3.md` §1.7 for an iOS app).
    public func infoTableTitle(target: String, configuration: String) -> String {
        let platform = supportedDestinations(target: target, configuration: configuration).first?.sdk ?? "macOS"
        let type = self.target(named: target)?.string("productType") ?? ""
        if platform == "macOS", let kind = Self.infoTitleKinds.first(where: { type.hasSuffix($0.key) })?.value {
            return "Custom \(platform) \(kind) Target Properties"
        }
        return "Custom \(platform) Target Properties"
    }

    /// Product kinds named in a Mac target's Info title.
    static let infoTitleKinds = [".application": "Application"]

    /// The type sections under the Info table: the four of
    /// `infoTypeKeys`, plus Services on a Mac target (P-106).
    public func infoTypeKeys(target: String, configuration: String) -> [(title: String, key: String)] {
        let mac = supportedDestinations(target: target, configuration: configuration).contains { $0.sdk == "macOS" }
        return Self.infoTypeKeys + (mac ? [("Services", "NSServices")] : [])
    }

    /// Key order of a generated Info.plist per platform. iOS: the
    /// reference's order (`reference-ui-3.md` §1.7). macOS: the capture's
    /// order for a Mac app (`workflows-observed.md` §4: Bundle version
    /// string (short), Bundle identifier, Bundle name, InfoDictionary
    /// version, Default localization, Executable file, Bundle OS Type code,
    /// Bundle version); keys the capture's app did not have follow.
    public static let infoKeyOrderByPlatform: [String: [String]] = [
        "iOS": infoKeyOrder,
        "macOS": ["CFBundleShortVersionString", "CFBundleIdentifier", "CFBundleName", "CFBundleInfoDictionaryVersion",
                  "CFBundleDevelopmentRegion", "CFBundleExecutable", "CFBundlePackageType", "CFBundleVersion",
                  "LSMinimumSystemVersion", "LSApplicationCategoryType", "NSHumanReadableCopyright", "NSPrincipalClass", "NSMainStoryboardFile"],
    ]
    public static let macInfoKeyOrderIsPendingCapture = false

    // MARK: Project ▸ Info ▸ Localizations

    public struct LocalizationRow: Equatable, Sendable {
        /// The region code ("en", "Base").
        public var code: String
        /// "English", "Base".
        public var name: String
        /// The development region: a check mark in the Default column.
        public var isDefault: Bool
        /// "0 Files Localized".
        public var resources: String
        public var canSetDefault: Bool
        public var canRemove: Bool
    }

    /// The Localizations table (P-106): Base (when the project uses Base
    /// Internationalization), then every region; the development region
    /// checked in the Default column; "N Files Localized" per row.
    public var localizationTable: [LocalizationRow] {
        let dev = proj.project?.string("developmentRegion") ?? "en"
        let names = Locale(identifier: "en")
        var counts: [String: Int] = [:]
        for g in proj.objects.values where g.isa == "PBXVariantGroup" {
            for c in g.references("children") { if let n = proj[c]?.string("name") { counts[n, default: 0] += 1 } }
        }
        let regions = knownRegions
        let ordered = (regions.contains("Base") ? ["Base"] : []) + regions.filter { $0 != "Base" }
        return ordered.map { r in
            LocalizationRow(code: r, name: r == "Base" ? "Base" : (names.localizedString(forIdentifier: r) ?? r), isDefault: r == dev,
                            resources: Self.filesLocalizedText(counts[r] ?? 0), canSetDefault: r != "Base" && r != dev, canRemove: r != dev)
        }
    }

    /// The Default column's mark.
    public static let defaultLocalizationMark = "\u{2713}"
    /// Localizations' bar: "+", "−" and Set Default together, under the
    /// table (P-106).
    public static let localizationBarItems = ["+", "\u{2212}", "Set Default"]

    /// "−" on a Localizations row: Base turns Base Internationalization
    /// off; the development region stays.
    public mutating func removeLocalizationRow(_ code: String) {
        if code == "Base" { setUsesBaseInternationalization(false) } else { removeLocalization(code) }
    }
}
