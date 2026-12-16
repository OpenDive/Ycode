import Foundation
import Testing
import YcodePlist
import YcodeProject
import YcodeSettings
@testable import YcodeIDECore

/// Beta 7, B7-PROJECT: the shared project-editor model (P-090, P-097,
/// P-099, P-101 … P-106). Every pbxproj edit is written, read back and
/// checked byte for byte where Ycode did not change a value.
@Suite struct B7ProjectModelTests {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("YcodeProjectTests/Fixtures/Hello.xcodeproj")

    /// The Hello fixture (a macOS app) copied into a scratch folder.
    static func hello() throws -> (ProjectEditorModel, String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7-project-\(UUID().uuidString)")
        let proj = dir.appendingPathComponent("Hello.xcodeproj")
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        let text = try String(contentsOf: fixture.appendingPathComponent("project.pbxproj"), encoding: .utf8)
        try text.write(to: proj.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)
        return (ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: proj), text)
    }

    /// Writes the model's project, reads it back and checks that the
    /// written text is stable. Returns the text.
    @discardableResult
    static func roundTrip(_ m: ProjectEditorModel) throws -> String {
        let text = m.proj.serialized(projectName: m.projectName)
        let again = try PBXProj(parsing: text).serialized(projectName: m.projectName)
        #expect(again == text, "\(firstDifference(text, again))")
        return text
    }

    /// A macOS app with a unit-test and a UI-test bundle.
    static let testsProject = """
    // !$*UTF8*$!
    { archiveVersion = 1; classes = {}; objectVersion = 77; objects = {
    P1 = { isa = PBXProject; buildConfigurationList = PL; mainGroup = G1; targets = (T1, T2, T3); knownRegions = (en, Base); developmentRegion = en; };
    G1 = { isa = PBXGroup; children = (); sourceTree = "<group>"; };
    PL = { isa = XCConfigurationList; buildConfigurations = (PD); defaultConfigurationName = Debug; };
    PD = { isa = XCBuildConfiguration; name = Debug; buildSettings = { SDKROOT = macosx; MACOSX_DEPLOYMENT_TARGET = 26.0; }; };
    T1 = { isa = PBXNativeTarget; name = Parity; productType = "com.apple.product-type.application"; buildConfigurationList = L1; buildPhases = (); buildRules = (); dependencies = (); };
    T2 = { isa = PBXNativeTarget; name = ParityTests; productType = "com.apple.product-type.bundle.unit-test"; buildConfigurationList = L2; buildPhases = (); buildRules = (); dependencies = (); };
    T3 = { isa = PBXNativeTarget; name = ParityUITests; productType = "com.apple.product-type.bundle.ui-testing"; buildConfigurationList = L3; buildPhases = (); buildRules = (); dependencies = (); };
    L1 = { isa = XCConfigurationList; buildConfigurations = (C1); defaultConfigurationName = Debug; };
    L2 = { isa = XCConfigurationList; buildConfigurations = (C2); defaultConfigurationName = Debug; };
    L3 = { isa = XCConfigurationList; buildConfigurations = (C3); defaultConfigurationName = Debug; };
    C1 = { isa = XCBuildConfiguration; name = Debug; buildSettings = { PRODUCT_NAME = Parity; GENERATE_INFOPLIST_FILE = YES; }; };
    C2 = { isa = XCBuildConfiguration; name = Debug; buildSettings = { PRODUCT_NAME = ParityTests; BUNDLE_LOADER = "$(TEST_HOST)";
           TEST_HOST = "$(BUILT_PRODUCTS_DIR)/Parity.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/Parity"; }; };
    C3 = { isa = XCBuildConfiguration; name = Debug; buildSettings = { PRODUCT_NAME = ParityUITests; TEST_TARGET_NAME = Parity; }; };
    }; rootObject = P1; }
    """

    static func testsModel() throws -> ProjectEditorModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7-tests-\(UUID().uuidString)")
        let proj = dir.appendingPathComponent("Parity.xcodeproj")
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        return ProjectEditorModel(proj: try PBXProj(parsing: testsProject), xcodeprojURL: proj)
    }

    // MARK: P-101 Build Settings

    @Test func basicSettingsOfAMacAppAreTitleCasedWithDefaults() throws {
        let (m, _) = try Self.hello()
        let table = m.buildSettingsTable(target: "Hello", configuration: "Debug", options: BuildSettingsOptions())
        #expect(table.sections.map(\.title) == ["Deployment", "Packaging", "Signing", "Swift Compiler - Language"])
        // Each section repeats its header: Setting | <target>.
        #expect(table.sections.allSatisfy { $0.columns.map(\.title) == ["Setting", "Hello"] })
        #expect(table.sections[0].columns[1].glyph == "application")
        func row(_ n: String) -> BuildSettingsTable.Row? { table.sections.flatMap(\.rows).first { $0.name == n } }
        #expect(row("INSTALL_PATH")?.label == "Installation Directory")
        #expect(row("INSTALL_PATH")?.cells[.value] == "/Applications")
        #expect(row("STRIP_INSTALLED_PRODUCT")?.cells[.value] == "Yes")
        #expect(row("SWIFT_VERSION")?.cells[.value] == "Swift 6")
        #expect(row("SWIFT_VERSION")?.isBold == true)
        #expect(row("CODE_SIGN_IDENTITY")?.label == "Code Signing Identity")
        #expect(row("CODE_SIGN_IDENTITY")?.cells[.value] == "Sign to Run Locally")
        #expect(row("CODE_SIGN_STYLE")?.cells[.value] == "Automatic")
        // Definitions show the raw text.
        let defs = m.buildSettingsTable(target: "Hello", configuration: "Debug", options: BuildSettingsOptions(showsTitles: false, showsDefinitions: true))
        let swift = defs.sections.flatMap(\.rows).first { $0.name == "SWIFT_VERSION" }
        #expect(swift?.label == "SWIFT_VERSION" && swift?.cells[.value] == "6.0")
    }

    @Test func levelsShowResolvedTargetProjectAndPlatformDefaults() throws {
        let (m, _) = try Self.hello()
        // B7-F14-SETTINGS item 2: Resolved, the target, the project and the
        // platform's defaults.
        let titles = m.levelsColumnTitles(target: "Hello")
        #expect(Array(titles.prefix(4)) == ["Setting", "Resolved", "Hello", "Hello"] && titles.count == 5 && titles[4].hasSuffix(" Default"))
        let table = m.buildSettingsTable(target: "Hello", configuration: "Debug", options: BuildSettingsOptions(filter: .all, view: .levels))
        let kinds = try #require(table.sections.first).columns.map(\.kind)
        #expect(kinds == [.setting, .resolved, .target, .project, .defaults])
        let gcc = table.sections.flatMap(\.rows).first { $0.name == "GCC_PREPROCESSOR_DEFINITIONS" }
        // Debug defines it, Release does not: multiple values, one row per configuration.
        #expect(gcc?.cells[.resolved] == ProjectEditorModel.multipleValues)
        #expect(gcc?.configurations.map(\.name) == ["Debug", "Release"])
        #expect(table.sections.flatMap(\.rows).first { $0.name == "SWIFT_VERSION" }?.providing == .target)
        #expect(BuildSettingsTable.showsPlatformDefaultColumn && BuildSettingsTable.winningCellIsTinted && !BuildSettingsTable.winningCellOutlined)
    }

    @Test func valueDisplay() {
        #expect(BuildSettingValueDisplay.display("ENABLE_HARDENED_RUNTIME", "YES") == "Yes")
        #expect(BuildSettingValueDisplay.display("TARGETED_DEVICE_FAMILY", "1,2") == "iPhone, iPad")
        #expect(BuildSettingValueDisplay.display("SWIFT_VERSION", "5.0") == "Swift 5")
        #expect(BuildSettingValueDisplay.display("SDKROOT", "macosx") == "macOS")
        #expect(BuildSettingValueDisplay.display("SWIFT_OPTIMIZATION_LEVEL", "-Onone") == "No Optimization [-Onone]")
        #expect(BuildSettingValueDisplay.display("PRODUCT_NAME", "YESMAN") == "YESMAN")
        // Typed display text maps back; an unchanged display keeps the value.
        #expect(BuildSettingValueDisplay.value("ENABLE_HARDENED_RUNTIME", forDisplay: "No", current: "YES") == "NO")
        #expect(BuildSettingValueDisplay.value("SWIFT_VERSION", forDisplay: "Swift 5", current: "6.0") == "5.0")
        #expect(BuildSettingValueDisplay.value("SWIFT_VERSION", forDisplay: "Swift 6", current: "6") == "6")
        #expect(BuildSettingValueDisplay.value("SDKROOT", forDisplay: "iOS", current: "macosx") == "iphoneos")
        #expect(BuildSettingValueDisplay.value("SWIFT_OPTIMIZATION_LEVEL", forDisplay: "Optimize for Size [-Osize]", current: "-O") == "-Osize")
        #expect(BuildSettingValueDisplay.value("PRODUCT_NAME", forDisplay: "Other", current: "App") == "Other")
    }

    // MARK: P-104 Build Phases

    @Test func buildPhasesHaveCountsGlyphsAndCompilerFlags() throws {
        let (m, _) = try Self.hello()
        let rows = m.buildPhaseRows(target: "Hello")
        #expect(rows.map(\.header).prefix(4) == ["Target Dependencies (0 items)", "Run Build Tool Plug-ins (0 items)",
                                                 "Compile Sources (2 items)", "Link Binary With Libraries (1 item)"])
        let sources = try #require(rows.first { $0.title == "Compile Sources" })
        #expect(sources.columns == ["Name", "Compiler Flags"] && sources.isRemovable)
        #expect(sources.items.map(\.glyph) == ["swift", "swift"])
        #expect(sources.items.map(\.compilerFlags) == ["", "-Onone"])
        #expect(rows.first { $0.title == "Link Binary With Libraries" }?.items.first?.glyph == "package")
        #expect(!rows[0].isRemovable && !rows[1].isRemovable)
        #expect(m.buildPhaseRows(target: "Hello", filter: "view").first { $0.title == "Compile Sources" }?.header == "Compile Sources (1 item)")
        #expect(ProjectEditorModel.buildPhasesStartCollapsed)
        // The "+" menu enables New Headers Phase for an app.
        #expect(m.addPhaseMenu(target: "Hello").first { $0.isa == "PBXHeadersBuildPhase" }?.enabled == true)
    }

    @Test func compilerFlagsRoundTrip() throws {
        var (m, original) = try Self.hello()
        let id = "0A0000000000000000000002"
        m.setCompilerFlags("-Onone", buildFile: id)
        #expect(try Self.roundTrip(m) == original)
        m.setCompilerFlags("", buildFile: id)
        let removed = try Self.roundTrip(m)
        #expect(!removed.contains("COMPILER_FLAGS"))
        m.setCompilerFlags("-Onone", buildFile: id)
        #expect(try Self.roundTrip(m) == original)
        m.setCompilerFlags("-DFOO", buildFile: "0A0000000000000000000001")
        let text = try Self.roundTrip(m)
        #expect(try PBXProj(parsing: text)["0A0000000000000000000001"]?["settings"]?.dictionary?["COMPILER_FLAGS"]?.string == "-DFOO")
    }

    // MARK: P-105 Build Rules

    @Test func systemRulesFollowTheTargetsOwn() throws {
        let (m, _) = try Self.hello()
        let all = m.buildRuleEntries(target: "Hello", scope: "All")
        #expect(all.allSatisfy { $0.isSystem })
        // The capture's 42 rules, in its order (workflows-observed.md §3).
        #expect(all.count == 42 && all.first?.title == "Compile Reality Assets" && all.last?.title == "System Assembler rule")
        #expect(all.contains { $0.title == "Swift Compiler" && $0.process == "Process: Swift source files" && $0.using == "Using: Swift Compiler" })
        #expect(all.contains { $0.process == "Process: PNG images" && $0.toolIdentifier == "com.apple.build-tasks.copy-png-file" })
        #expect(all.filter { $0.title == "Asset Catalog Compiler" }.count == 4)
        #expect(all.contains { $0.detail == "TIFF images, image.tiff, *.tiff *.tif" })
        #expect(!all.contains { $0.title == "Rez" })
        #expect(m.buildRuleEntries(target: "Hello", scope: "Custom").isEmpty)
        #expect(m.buildRuleEntries(target: "Hello", scope: "All", filter: "metal").map(\.title) == ["Metal Compiler", "Metal Linker"])
        // The same list for every target type and platform.
        let app = SystemBuildRules.rules(platform: "iOS", productType: "com.apple.product-type.application")
        #expect(app == SystemBuildRules.rules(platform: "macOS", productType: "com.apple.product-type.bundle.unit-test"))
        #expect(app == SystemBuildRules.rules(platform: "macOS", productType: "com.apple.product-type.framework"))
    }

    @Test func copyingASystemRuleRoundTrips() throws {
        var (m, original) = try Self.hello()
        let copied = m.copyRuleEntry("system:17", toTarget: "Hello")
        let id = try #require(copied)
        let text = try Self.roundTrip(m)
        let reread = ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: m.xcodeprojURL)
        let custom = reread.buildRuleEntries(target: "Hello", scope: "Custom")
        #expect(custom.map(\.title) == ["Metal Compiler"] && custom[0].using == "Using: com.apple.compilers.metal")
        #expect(reread.buildRuleEntries(target: "Hello", scope: "All").first?.isSystem == false)
        m.removeBuildRule(id)
        #expect(try Self.roundTrip(m) == original)
    }

    // MARK: P-103 Target context menu, duplicate

    @Test func targetMenuAndDuplicateRoundTrip() throws {
        #expect(ProjectEditorChrome.targetMenu(buildsInActiveScheme: true).map(\.title) == ["Duplicate", "Delete", "", "Build in Active Scheme"])
        #expect(ProjectEditorChrome.targetMenu(buildsInActiveScheme: true).last?.checked == true)
        var (m, original) = try Self.hello()
        let duplicated = m.duplicateTarget(named: "Hello")
        let copy = try #require(duplicated)
        #expect(copy == "Hello copy")
        let text = try Self.roundTrip(m)
        let reread = ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: m.xcodeprojURL)
        #expect(reread.targets.compactMap { $0.string("name") } == ["Hello", "Hello copy"])
        let a = reread.buildPhaseRows(target: "Hello"), b = reread.buildPhaseRows(target: "Hello copy")
        #expect(a.map(\.header) == b.map(\.header))
        #expect(Set(a.flatMap(\.items).compactMap(\.id)).isDisjoint(with: b.flatMap(\.items).compactMap(\.id)))
        #expect(reread.target(named: "Hello copy")?.string("productReference").flatMap { reread.proj[$0]?.string("path") } == "Hello copy.app")
        let second = m.duplicateTarget(named: "Hello")
        #expect(second == "Hello copy 2")
        m.removeTarget(named: "Hello copy 2")
        m.removeTarget(named: "Hello copy")
        #expect(try Self.roundTrip(m) == original)
        // workflows-observed.md §4: 163-pt list, 131-pt Signing tab, the
        // slide starts at +27 ms and moves for about 250 ms.
        #expect(ProjectEditorChrome.targetListWidth == 163 && ProjectEditorChrome.configurationFilterTabs.isEmpty)
        #expect(ProjectEditorChrome.signingTabWidth == 131 && ProjectEditorChrome.tabWidth("Package Dependencies") == 138)
        #expect(ProjectEditorChrome.targetTabWidths.map(\.title)
                == ["General", "Signing & Capabilities", "Resource Tags", "Info", "Build Settings", "Build Phases", "Build Rules"])
        #expect(ProjectEditorChrome.targetListSlideDelay == 0.027 && abs(ProjectEditorChrome.targetListHideDuration - 0.25) < 0.001)
        #expect(ProjectEditorChrome.targetListShowDuration == ProjectEditorChrome.targetListHideDuration)
    }

    // MARK: P-106 Info, project Info, test bundles

    @Test func macInfoTitleServicesAndKeyOrder() throws {
        let m = try Self.testsModel()
        #expect(m.infoTableTitle(target: "Parity", configuration: "Debug") == "Custom macOS Application Target Properties")
        #expect(m.infoTypeKeys(target: "Parity", configuration: "Debug").map(\.title).last == "Services")
        #expect(m.infoTypeSections(target: "Parity", configuration: "Debug").last == "Services (0)")
        let keys = m.infoItems(target: "Parity", configuration: "Debug").map(\.rawKey)
        #expect(keys.contains("LSMinimumSystemVersion") && !keys.contains("LSRequiresIPhoneOS"))
        // The capture's order (workflows-observed.md §4) for the keys present.
        let order = ["CFBundleShortVersionString", "CFBundleIdentifier", "CFBundleName", "CFBundleInfoDictionaryVersion",
                     "CFBundleDevelopmentRegion", "CFBundleExecutable", "CFBundlePackageType", "CFBundleVersion"]
        #expect(keys.filter { order.contains($0) } == order.filter { keys.contains($0) })
        #expect(keys.filter { order.contains($0) }.count >= 5)
    }

    @Test func localizationsListBaseAndCheckTheDefault() throws {
        var m = try Self.testsModel()
        let rows = m.localizationTable
        #expect(rows.map(\.name) == ["Base", "English"])
        #expect(rows.map(\.isDefault) == [false, true] && rows[1].resources == "0 Files Localized")
        #expect(!rows[0].canSetDefault && !rows[1].canRemove && rows[0].canRemove)
        #expect(ProjectEditorModel.localizationBarItems == ["+", "\u{2212}", "Set Default"])
        let before = try Self.roundTrip(m)
        m.removeLocalizationRow("Base")
        #expect(m.localizationTable.map(\.code) == ["en"])
        m.setUsesBaseInternationalization(true)
        #expect(try Self.roundTrip(m) == before)
    }

    @Test func testBundleGeneralAndHostRoundTrip() throws {
        var m = try Self.testsModel()
        #expect(m.generalSectionTitles(target: "ParityTests", configuration: "Debug")
                == ["Supported Destinations", "Deployment Info", "Testing", "Frameworks and Libraries"])
        #expect(!m.generalSectionTitles(target: "Parity", configuration: "Debug").contains("Testing"))
        let unit = try #require(m.testingSection(target: "ParityTests", configuration: "Debug"))
        #expect(unit.hostApplication == "Parity" && unit.allowsTestingHostAPIs && unit.choices == ["None", "Parity"])
        #expect(unit.canAllowTestingHostAPIs)
        let ui = try #require(m.testingSection(target: "ParityUITests", configuration: "Debug"))
        #expect(ui.hostApplication == "Parity" && !ui.showsAllowTestingHostAPIs)
        let before = try Self.roundTrip(m)
        m.setAllowsTestingHostAPIs(false, target: "ParityTests")
        #expect(m.testingSection(target: "ParityTests", configuration: "Debug")?.allowsTestingHostAPIs == false)
        m.setHostApplication("None", target: "ParityTests")
        #expect(m.testingSection(target: "ParityTests", configuration: "Debug")?.hostApplication == nil)
        #expect(m.testingSection(target: "ParityTests", configuration: "Debug")?.canAllowTestingHostAPIs == false)
        m.setHostApplication("Parity", target: "ParityTests")
        let text = try Self.roundTrip(m)
        let again = ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: m.xcodeprojURL)
        #expect(again.testingSection(target: "ParityTests", configuration: "Debug")?.hostApplication == "Parity")
        #expect(again.testingSection(target: "ParityTests", configuration: "Debug")?.allowsTestingHostAPIs == true)
        // Host and loader written back as they were: TEST_HOST and BUNDLE_LOADER keep their values (key order may move).
        let settings = again.resolve(target: "ParityTests", configuration: "Debug")?.settings
        #expect(settings?.assignedText("TEST_HOST", inLevel: "target") == ProjectEditorModel.testHostPath(host: "Parity"))
        #expect(settings?.assignedText("BUNDLE_LOADER", inLevel: "target") == "$(TEST_HOST)")
        _ = before
    }

    // MARK: P-099 Capabilities

    @Test func catalogFollowsTheCapturedListsAndIsSwitchable() {
        #expect(CapabilityCatalog.listing == .full)
        // workflows-observed.md §5: the macOS list, 80 names in order.
        let mac = CapabilityCatalog.library(platforms: ["macOS"])
        #expect(mac.map(\.name) == CapabilityCatalog.macOSNames && mac.count == 80)
        #expect(mac.first?.name == "Account Creation Requires Phone Number" && mac.last?.name == "WeatherKit")
        let ios = CapabilityCatalog.library(platforms: ["iOS"]).map(\.name)
        #expect(Array(ios.prefix(CapabilityCatalog.iOSNames.count)) == CapabilityCatalog.iOSNames)
        #expect(ios.first == "5G Network Slicing" && ios.contains("Wallet Identity") && ios.contains("WeatherKit"))
        #expect(!ios.contains("App Sandbox") && !ios.contains("In-App Purchase"))
        #expect(CapabilityCatalog.library(platforms: ["macOS"], filter: "iCloud").map(\.name) == ["iCloud", "iCloud Extended Share Access"])
        // Names without a known payload are listed but cannot be added
        // (B7-F15-CAPLIB: the first row now has its documented payload).
        #expect(CapabilityCatalog.definition(named: "Account Creation Requires Phone Number")?.canAdd == true)
        let pending = CapabilityCatalog.definition(named: "App Attest Opt-In")
        #expect(pending?.canAdd == false && pending?.serviceNote == CapabilityCatalog.notYetSupportedNote)
        // Each listed name has its own description (B7-F14-SETTINGS item 6).
        #expect(pending?.summary.isEmpty == false)
        #expect(CapabilityCatalog.definition(named: "Push Notifications")?.serviceNote == CapabilityCatalog.serviceNote)
        #expect(CapabilityCatalog.definition(named: "App Sandbox")?.serviceNote == nil)
        // Option (a) keeps only what needs no service and writes something.
        let optionA = CapabilityCatalog.everything.filter { !$0.requiresAppleService && $0.writesSomething }.map(\.name)
        #expect(optionA.contains("App Sandbox") && optionA.contains("Hardened Runtime") && !optionA.contains("iCloud"))
        #expect(!optionA.contains("Account Creation Requires Phone Number"))
        #expect(Set(CapabilityCatalog.everything.map(\.name)).count == CapabilityCatalog.everything.count)
        #expect(CapabilityCatalog.panelSize == (681, 504) && CapabilityCatalog.rowHeight == 48 && CapabilityCatalog.listWidth == 272)
    }

    @Test func hardenedRuntimeWritesYesAndRemovingWritesNo() throws {
        var (m, _) = try Self.hello()
        let hr = try #require(CapabilityCatalog.definition(named: "Hardened Runtime"))
        try m.addCapability(hr, target: "Hello", configuration: "Debug")
        for cfg in ["Debug", "Release"] {
            #expect(m.resolve(target: "Hello", configuration: cfg)?.settings.assignedText("ENABLE_HARDENED_RUNTIME", inLevel: "target") == "YES")
        }
        #expect(m.presentCapabilities(target: "Hello", configuration: "Debug").map(\.name) == ["Hardened Runtime"])
        try m.removeCapability(hr, target: "Hello", configuration: "Debug")
        let text = try Self.roundTrip(m)
        let again = ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: m.xcodeprojURL)
        for cfg in ["Debug", "Release"] {
            #expect(again.resolve(target: "Hello", configuration: cfg)?.settings.assignedText("ENABLE_HARDENED_RUNTIME", inLevel: "target") == "NO")
        }
        #expect(again.presentCapabilities(target: "Hello", configuration: "Debug").isEmpty)
    }

    @Test func newBuildRuleSavesTheReferencePayload() throws {
        var (m, original) = try Self.hello()
        let added = m.addBuildRule(target: "Hello")
        let id = try #require(added)
        let text = try Self.roundTrip(m)
        let again = ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: m.xcodeprojURL)
        let rule = try #require(again.proj[id])
        #expect(rule.string("compilerSpec") == "com.apple.compilers.proxy.script" && rule.string("fileType") == "pattern.proxy")
        #expect(rule.string("isEditable") == "1" && rule["inputFiles"]?.array?.isEmpty == true && rule["outputFiles"]?.array?.isEmpty == true)
        #expect(rule.string("script") == "# Type a script or drag a script file from your workspace to insert its path.\n")
        #expect(rule["filePatterns"] == nil)
        #expect(again.buildRuleEntries(target: "Hello", scope: "All").first?.title == "Files '' using Script")
        m.removeBuildRule(id)
        #expect(try Self.roundTrip(m) == original)
    }

    @Test func compatibilityMenuAndLinkBinaryTable() throws {
        let menu = ProjectDocumentInspectorModel.compatibilityMenu(current: "Xcode 16.0")
        #expect(menu.map(\.title) == ["Xcode 12.0", "Xcode 13.0", "Xcode 14.0", "Xcode 15.0", "Xcode 15.3", "Xcode 16.0",
                                       "Xcode 16.3", "Xcode 26.3", "Xcode 27.0"])
        #expect(menu.filter(\.checked).map(\.title) == ["Xcode 16.0"])
        #expect(menu.filter { !$0.enabled }.map(\.title) == ["Xcode 16.3", "Xcode 26.3", "Xcode 27.0"])
        #expect(ProjectDocumentInspectorModel.compatibilityMenu(current: "Xcode 11.4").first?.title == "Xcode 11.4")
        let (m, _) = try Self.hello()
        if let link = m.buildPhaseRows(target: "Hello").first(where: { $0.isa == "PBXFrameworksBuildPhase" }) {
            #expect(link.columns == ["Name", "Status"] && link.emptyText == "Add frameworks & libraries here")
            #expect(link.barNote == "Drag to reorder linked binaries")
        }
        let sources = try #require(m.buildPhaseRows(target: "Hello").first { $0.isa == "PBXSourcesBuildPhase" })
        #expect(sources.items.map(\.name) == sources.items.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    @Test func addingAServiceCapabilityWritesItsEntitlementsAndRoundTrips() throws {
        var (m, original) = try Self.hello()
        let icloud = try #require(CapabilityCatalog.definition(named: "iCloud"))
        try m.addCapability(icloud, target: "Hello", configuration: "Debug")
        #expect(m.presentCapabilities(target: "Hello", configuration: "Debug").map(\.name) == ["iCloud"])
        let url = try #require(m.entitlementsURL(target: "Hello", configuration: "Debug"))
        let doc = try PropertyListDocument(data: Data(contentsOf: url))
        guard case .dictionary(let d) = doc.root else { Issue.record("not a dictionary"); return }
        #expect(d.map(\.key) == ["com.apple.developer.icloud-container-identifiers", "com.apple.developer.icloud-services"])
        let text = try Self.roundTrip(m)
        #expect(text.contains("CODE_SIGN_ENTITLEMENTS = Hello/Hello.entitlements;"))
        try m.removeCapability(icloud, target: "Hello", configuration: "Debug")
        #expect(m.presentCapabilities(target: "Hello", configuration: "Debug").isEmpty)
        _ = original
        // Background Modes writes an empty INFOPLIST_KEY_UIBackgroundModes.
        var (ios, _) = try Self.hello()
        let modes = try #require(CapabilityCatalog.definition(named: "Background Modes"))
        try ios.addCapability(modes, target: "Hello", configuration: "Debug")
        #expect(try Self.roundTrip(ios).contains("INFOPLIST_KEY_UIBackgroundModes = \"\";"))
        #expect(ios.presentCapabilities(target: "Hello", configuration: "Debug").map(\.name) == ["Background Modes"])
    }

    // MARK: P-097 Signing

    @Test func macSigningWithTeamNoneUsesPopUps() throws {
        var (m, original) = try Self.hello()
        #expect(ProjectEditorModel.teamIsPopUp && ProjectEditorModel.certificateIsPopUp)
        #expect(m.teamChoices() == ["None"] && m.selectedTeam(target: "Hello", configuration: "Debug") == "None")
        #expect(ProjectEditorModel.certificateChoices(platform: "macOS").first?.title == "Sign to Run Locally")
        #expect(!ProjectEditorModel.certificateChoices(platform: "iOS").contains { $0.identity == "-" })
        let box = try #require(m.signingBoxes(target: "Hello", configuration: "Debug").first)
        #expect(box.provisioningProfile == "None Required" && box.certificate == "Sign to Run Locally" && box.status.isEmpty)
        m.setSigningCertificate("Developer ID Application", platform: "macOS", target: "Hello", configuration: nil)
        #expect(m.resolve(target: "Hello", configuration: "Release")?.settings["CODE_SIGN_IDENTITY"] == "Developer ID Application")
        m.setTeam("ABCDE12345", target: "Hello", configuration: "Debug")
        #expect(m.teamChoices() == ["None", "ABCDE12345"] && m.selectedTeam(target: "Hello", configuration: "Debug") == "ABCDE12345")
        #expect(m.selectedTeam(target: "Hello", configuration: "Release") == "None")
        m.setTeam("None", target: "Hello", configuration: "Debug")
        m.setSigningCertificate("", platform: "macOS", target: "Hello", configuration: nil)
        #expect(try Self.roundTrip(m) == original)
    }

    // MARK: P-090 Project document

    @Test func projectDocumentInspectorEditsRoundTrip() throws {
        var (m, original) = try Self.hello()
        #expect(ProjectDocumentInspectorModel.sectionTitles == ["Identity and Type", "Project Document", "Text Settings"])
        #expect(ProjectDocumentInspectorModel.projectDocumentRows.map(\.label) == ["Compatibility", "Encoding", "Decoding", "Organization", "Class Prefix"])
        m.setOrganization("Acme")
        m.setClassPrefix("AC")
        let text = try Self.roundTrip(m)
        let doc = ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: m.xcodeprojURL).projectDocumentSection
        #expect(doc.organization == "Acme" && doc.classPrefix == "AC")
        m.setOrganization("")
        m.setClassPrefix("")
        #expect(try Self.roundTrip(m) == original)
        // On disk through the inspector's edit.
        try ProjectDocumentInspectorModel.edit(m.xcodeprojURL) { $0.setOrganization("Beta Org") }
        #expect(ProjectDocumentInspectorModel.section(of: m.xcodeprojURL)?.organization == "Beta Org")
        try ProjectDocumentInspectorModel.edit(m.xcodeprojURL) { $0.setOrganization("") }
        #expect(try String(contentsOf: m.xcodeprojURL.appendingPathComponent("project.pbxproj"), encoding: .utf8) == original)
        // Identity: working copy and relative path inside a repository.
        let root = m.xcodeprojURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let id = ProjectDocumentInspectorModel.identity(of: m.xcodeprojURL)
        #expect(id.name == "Hello.xcodeproj" && id.location == "Absolute" && id.caption == "Containing directory")
        #expect(id.relativePath == "Hello.xcodeproj" && id.workingCopy == root.lastPathComponent)
    }
}
