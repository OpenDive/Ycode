import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeIDECore
import YcodePlist
import YcodeProject
@testable import YcodeUI

/// Beta 7, B7-PROJECT: the macOS project editor drawn from the shared model
/// (P-090, P-097, P-099, P-101 … P-106). Offscreen: no window is shown.
/// Screenshots go to `.build-ide/b7-shots/`.
@MainActor
@Suite(.serialized) struct B7ProjectEditorUITests {
    static let ycode = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let shots = ycode.appendingPathComponent(".build-ide/b7-shots")

    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func texts(_ v: NSView) -> [String] {
        all(v).compactMap { ($0 as? NSTextField)?.stringValue } + all(v).compactMap { ($0 as? NSButton)?.title }
    }

    /// The Hello fixture (a macOS app) copied into a scratch folder.
    func hello() throws -> ProjectEditorController {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7-ui-\(UUID().uuidString)")
        let proj = dir.appendingPathComponent("Hello.xcodeproj")
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        let src = Self.ycode.appendingPathComponent("Tests/YcodeProjectTests/Fixtures/Hello.xcodeproj/project.pbxproj")
        try FileManager.default.copyItem(at: src, to: proj.appendingPathComponent("project.pbxproj"))
        let text = try String(contentsOf: proj.appendingPathComponent("project.pbxproj"), encoding: .utf8)
        return host(ProjectEditorController(model: ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: proj)))
    }

    /// Windows that host the editors (never ordered in), kept alive.
    nonisolated(unsafe) static var windows: [NSWindow] = []

    /// Hosts `pe` in a window that is never shown, so Auto Layout has a
    /// fixed 1000 × 680 root (a bare view lays out against no size).
    func host(_ pe: ProjectEditorController) -> ProjectEditorController {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.contentViewController = pe
        w.setContentSize(NSSize(width: 1000, height: 680))
        Self.windows.append(w)
        return pe
    }

    func testsEditor() throws -> ProjectEditorController {
        _ = NSApplication.shared
        return host(ProjectEditorController(model: try B7ProjectModelFixture.testsModel()))
    }

    @discardableResult
    func shot(_ view: NSView, _ name: String, dark: Bool = false) -> URL? {
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return nil }
        try? FileManager.default.createDirectory(at: Self.shots, withIntermediateDirectories: true)
        let url = Self.shots.appendingPathComponent("mac-" + name + ".png")
        try? data.write(to: url)
        return url
    }

    // MARK: P-102, P-103

    @Test func tabsTargetListAndContextMenu() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let pe = try hello()
        // Small text buttons, centred; no configuration pop-up on any tab.
        #expect(pe.tabTitles == ProjectEditorController.tabs(forTarget: true).map(\.rawValue))
        #expect(pe.tabButtons.allSatisfy { $0.font?.pointSize == 11 })
        #expect(pe.tabButtons.first { $0.title == "Signing & Capabilities" }?.constraints.contains { $0.constant == 131 } == true)
        // workflows-observed.md §4: every tab's measured width.
        for (title, width) in ProjectEditorChrome.targetTabWidths {
            #expect(pe.tabButtons.first { $0.title == title }?.constraints.contains { $0.constant == CGFloat(width) } == true, "\(title)")
        }
        for t in ProjectEditorController.tabs(forTarget: true) {
            pe.select(tab: t)
            #expect(pe.configPopUp.isHidden, "\(t)")
            #expect(pe.tabButtons.filter { $0.state == .on }.map(\.title) == [t.rawValue])
        }
        pe.select(tab: .general)
        #expect(pe.sidebarWidth.constant == 163 && pe.sidebar.rowHeight == 23)
        #expect(pe.tableView(pe.sidebar, heightOfRow: 0) == 31 && pe.tableView(pe.sidebar, heightOfRow: 1) == 23)
        // Cells are made when drawn; ask for each row's cell.
        let glyphs = (0..<pe.sidebarRowCount).flatMap { all(pe.sidebarCell($0)) }.compactMap { $0.identifier?.rawValue }
            .filter { $0.hasPrefix("glyph:") }
        #expect(glyphs.contains("glyph:project") && glyphs.contains("glyph:application"))
        shot(pe.view, "p102-general")
        shot(pe.view, "p102-general-dark", dark: true)
        // The context menu.
        pe.buildsInActiveScheme = { _ in true }
        var toggled: (String, Bool)?
        pe.setBuildsInActiveScheme = { toggled = ($0, $1) }
        let items = pe.targetMenuItems(for: "Hello")
        #expect(items.map(\.title) == ["Duplicate", "Delete", "", "Build in Active Scheme"])
        #expect(items.last?.state == .on && items.last?.isEnabled == true)
        _ = items.last.flatMap { i in (i.target as? NSObject)?.perform(i.action, with: i) }
        #expect(toggled?.0 == "Hello" && toggled?.1 == false)
        pe.setBuildsInActiveScheme = nil
        #expect(pe.targetMenuItems(for: "Hello").last?.isEnabled == false)
        // Duplicate selects the copy and writes it.
        var written: PBXProj?
        pe.onChange = { written = $0 }
        #expect(pe.duplicateTarget("Hello") == "Hello copy")
        #expect(pe.selectedTarget == "Hello copy" && pe.sidebarRows.map(\.title).contains("Hello copy"))
        #expect(written?.targets.compactMap { $0.string("name") } == ["Hello", "Hello copy"])
        // Hiding the list (no window: not animated).
        pe.setSidebarCollapsed(true, animated: true)
        #expect(pe.sidebarWidth.constant == 0 && pe.sidebarFooter.isHidden)
        pe.setSidebarCollapsed(false)
        #expect(ProjectEditorChrome.targetListSlideDelay == 0.027 && abs(ProjectEditorChrome.targetListHideDuration - 0.25) < 0.001)
    }

    // MARK: P-101

    @Test func buildSettingsTitleCasedRowsAndLevels() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let pe = try hello()
        pe.select(tab: .buildSettings)
        pe.filter = .basic
        let sections = pe.settingsLines.compactMap { if case .section(let s) = $0 { s } else { nil } }
        #expect(sections == ["Deployment", "Packaging", "Signing", "Swift Compiler - Language"])
        let swift = try #require(pe.settingsLines.firstIndex(of: .setting("SWIFT_VERSION")))
        #expect(pe.settingsCellText(row: swift, column: "resolved") == "Swift 6")
        let sign = try #require(pe.settingsLines.firstIndex(of: .setting("CODE_SIGN_IDENTITY")))
        #expect(pe.settingsCellText(row: sign, column: "name") == "Code Signing Identity")
        // An unset setting shows its platform default (BuildSettingDefaults), as on Linux.
        let install = try #require(pe.settingsLines.firstIndex(of: .setting("INSTALL_PATH")))
        #expect(pe.settingsCellText(row: install, column: "resolved") == "/Applications")
        #expect(pe.settingsTable.rowHeight == 15 && pe.settingsTable.headerView == nil)
        // A section row repeats the column titles.
        let header = pe.tableView(pe.settingsTable, viewFor: pe.settingsTable.tableColumns[1], row: 0) as? NSTextField
        #expect(header?.stringValue == pe.settingsTable.tableColumns[1].title)
        shot(pe.view, "p101-build-settings-basic")
        // Editing a title-cased cell without a change writes nothing.
        var written = 0
        pe.onChange = { _ in written += 1 }
        let field = NSTextField(string: "Swift 6")
        field.identifier = .init("SWIFT_VERSION")
        pe.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        #expect(written == 0)
        field.stringValue = "Swift 5"
        pe.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        #expect(pe.model.resolve(target: "Hello", configuration: "Debug")?.settings["SWIFT_VERSION"] == "5.0")
        // Levels: Setting | Resolved | target | project | platform default (B7-F14-SETTINGS item 2).
        pe.filter = .all
        pe.settingsView = .levels
        #expect(pe.settingsTable.tableColumns.map(\.title) == ["Setting", "Resolved", "Hello", "Hello", "macOS Default"])
        shot(pe.view, "p101-build-settings-levels")
        shot(pe.view, "p101-build-settings-levels-dark", dark: true)
    }

    // MARK: P-104, P-105

    @Test func buildPhasesCollapsedWithFlagsAndSystemRules() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let pe = try hello()
        pe.select(tab: .buildPhases)
        let compile = try #require(pe.sectionViews["Compile Sources"])
        #expect(compile.isCollapsed && compile.title == "Compile Sources (2 items)")
        let menu = try #require(all(pe.content).compactMap { $0 as? NSPopUpButton }.first { $0.identifier?.rawValue == "addPhaseMenu" })
        #expect(menu.itemArray.first?.title == "+" && !menu.isBordered)
        #expect(menu.item(withTitle: "New Headers Phase")?.isEnabled == true)
        shot(pe.view, "p104-build-phases-collapsed")
        pe.toggleSection("Compile Sources")
        // The table's rows hold the cells (they enter the view tree when drawn).
        let flags = pe.tables.values.flatMap(\.rows).flatMap { $0 }.compactMap { $0 as? NSTextField }
            .filter { $0.identifier?.rawValue.hasPrefix("flags:") == true }
        #expect(flags.map(\.stringValue).sorted() == ["", "-Onone"])
        shot(pe.view, "p104-build-phases-expanded")
        var written: PBXProj?
        pe.onChange = { written = $0 }
        let f = try #require(flags.first)
        f.stringValue = "-DDEBUG"
        pe.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: f))
        let id = String((f.identifier?.rawValue ?? "").dropFirst("flags:".count))
        #expect(written?[id]?["settings"]?.dictionary?["COMPILER_FLAGS"]?.string == "-DDEBUG")
        // Build Rules: the system rules follow the target's own.
        pe.select(tab: .buildRules)
        // The capture's 42 system rules (workflows-observed.md §3).
        let systemRules = all(pe.content).compactMap { $0.identifier?.rawValue }.filter { $0.hasPrefix("systemRule:") }
        #expect(systemRules.count == 42 && systemRules.contains("systemRule:39"))
        // B7-F14-SETTINGS item 5: Process is a pop-up of file type names; Using its tool.
        let processTitles = all(pe.content).compactMap { ($0 as? NSPopUpButton)?.titleOfSelectedItem }
        #expect(processTitles.contains("Swift source files") && texts(pe.content).contains("Swift Compiler"))
        // A new rule: "Files '' using Script" with the reference's payload.
        let newRule = try #require(pe.addBuildRule())
        #expect(written?[newRule]?.string("script") == ProjectEditorModel.newBuildRuleScript)
        #expect(texts(pe.content).contains("Files '' using Script"))
        shot(pe.view, "p105-build-rules-new-rule")
        pe.removeBuildRule(newRule)
        shot(pe.view, "p105-build-rules")
        let copy = try #require(pe.copyBuildRule("system:17"))
        #expect(written?[copy]?.string("compilerSpec") == "com.apple.compilers.metal")
        #expect(all(pe.content).contains { $0.identifier?.rawValue == "rule:" + copy })
    }

    // MARK: P-097, P-099

    @Test func macSigningPopUpsAndCapabilityLibrary() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let pe = try hello()
        pe.select(tab: .signing)
        let pops = all(pe.content).compactMap { $0 as? NSPopUpButton }
        let team = try #require(pops.first { $0.identifier?.rawValue == "DEVELOPMENT_TEAM" })
        #expect(team.titleOfSelectedItem == "None")
        let cert = try #require(pops.first { $0.identifier?.rawValue == "signingCertificate:macOS" })
        #expect(cert.titleOfSelectedItem == "Sign to Run Locally")
        #expect(texts(pe.content).contains("None Required"))
        #expect(!texts(pe.content).contains { $0.contains("requires a development team") })
        #expect(!all(pe.content).contains { $0 is NSComboBox })
        shot(pe.view, "p097-signing-mac-team-none")
        // The library: the full catalog with service notes (option b).
        let lib = pe.capabilityLibrary()
        // The library window (681 x 504), never ordered in.
        let libWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 681, height: 504), styleMask: [.borderless],
                                 backing: .buffered, defer: true)
        libWindow.isReleasedWhenClosed = false
        libWindow.contentViewController = lib
        libWindow.setContentSize(NSSize(width: 681, height: 504))
        Self.windows.append(libWindow)
        #expect(lib.view.frame.size == NSSize(width: 681, height: 504))
        #expect(lib.selected?.name == lib.items.first?.name, "the first row is selected on open")
        shot(lib.view, "p099-capability-library-first-row")
        lib.select(named: "App Sandbox")
        #expect(lib.detailNote.isHidden)
        shot(lib.view, "p099-capability-library")
        lib.select(named: "Push Notifications")
        #expect(lib.detailNote.stringValue == CapabilityCatalog.serviceNote)
        shot(lib.view, "p099-capability-library-service-note")
        shot(lib.view, "p099-capability-library-dark", dark: true)
        // Adding App Sandbox shows its options.
        try pe.addCapability(try #require(CapabilityCatalog.definition(named: "App Sandbox")))
        let boxes = all(pe.content).compactMap { $0.identifier?.rawValue }.filter { $0.hasPrefix("sandboxOption:") }
        #expect(boxes.count == 4)
        try pe.addCapability(try #require(CapabilityCatalog.definition(named: "Push Notifications")))
        #expect(all(pe.content).contains { $0.identifier?.rawValue == "capabilityServiceNote" })
        shot(pe.view, "p099-signing-capabilities")
    }

    // MARK: P-106

    @Test func testBundleGeneralAndMacInfo() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let pe = try testsEditor()
        pe.select(target: "ParityTests", tab: .general)
        #expect(ProjectEditorModel.testGeneralSectionTitles.allSatisfy { pe.sectionViews[$0] != nil })
        #expect(pe.sectionViews["Identity"] == nil)
        let host = try #require(all(pe.content).compactMap { $0 as? NSPopUpButton }.first { $0.identifier?.rawValue == "hostApplication" })
        #expect(host.titleOfSelectedItem == "Parity")
        #expect(texts(pe.content).contains(ProjectEditorModel.allowTestingHostAPIsTitle))
        shot(pe.view, "p106-test-target-general")
        pe.setHostApplication("None")
        #expect(pe.model.testingSection(target: "ParityTests", configuration: "Debug")?.hostApplication == nil)
        pe.select(target: "Parity", tab: .info)
        #expect(pe.sectionViews["Custom macOS Application Target Properties"] != nil && pe.sectionViews["Services"] != nil)
        shot(pe.view, "p106-target-info")
        pe.select(target: nil, tab: .info)
        #expect(pe.tables["Localizations"]?.texts.map(\.[0]) == ["Base", "English"])
        #expect(all(pe.content).contains { $0.identifier?.rawValue == "setDefaultLocalization" })
        shot(pe.view, "p106-project-info")
    }

    // MARK: P-090

    @Test func projectDocumentInspectorWritesThroughTheHook() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let pe = try hello()
        let url = pe.model.xcodeprojURL
        var controls: [String: NSView] = [:]
        var applied: ProjectEditorModel?
        let rows = ProjectDocumentInspector.rows(for: url, controls: &controls) { u, change in
            var m = ProjectEditorModel(proj: pe.model.proj, xcodeprojURL: u)
            change(&m)
            applied = m
        }
        #expect(rows.map(\.0) == ProjectDocumentInspectorModel.projectDocumentRows.map(\.label))
        let org = try #require(controls["Organization"] as? NSTextField)
        org.stringValue = "Acme"
        org.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification, object: org))
        #expect(applied?.projectDocumentSection.organization == "Acme")
    }
}

/// The project with a unit-test and a UI-test bundle (shared with the model tests).
enum B7ProjectModelFixture {
    static func testsModel() throws -> ProjectEditorModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7-ui-tests-\(UUID().uuidString)")
        let proj = dir.appendingPathComponent("Parity.xcodeproj")
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        let text = """
        // !$*UTF8*$!
        { archiveVersion = 1; classes = {}; objectVersion = 77; objects = {
        P1 = { isa = PBXProject; buildConfigurationList = PL; mainGroup = G1; targets = (T1, T2); knownRegions = (en, Base); developmentRegion = en; };
        G1 = { isa = PBXGroup; children = (); sourceTree = "<group>"; };
        PL = { isa = XCConfigurationList; buildConfigurations = (PD); defaultConfigurationName = Debug; };
        PD = { isa = XCBuildConfiguration; name = Debug; buildSettings = { SDKROOT = macosx; MACOSX_DEPLOYMENT_TARGET = 26.0; }; };
        T1 = { isa = PBXNativeTarget; name = Parity; productType = "com.apple.product-type.application"; buildConfigurationList = L1; buildPhases = (); buildRules = (); dependencies = (); };
        T2 = { isa = PBXNativeTarget; name = ParityTests; productType = "com.apple.product-type.bundle.unit-test"; buildConfigurationList = L2; buildPhases = (); buildRules = (); dependencies = (); };
        L1 = { isa = XCConfigurationList; buildConfigurations = (C1); defaultConfigurationName = Debug; };
        L2 = { isa = XCConfigurationList; buildConfigurations = (C2); defaultConfigurationName = Debug; };
        C1 = { isa = XCBuildConfiguration; name = Debug; buildSettings = { PRODUCT_NAME = Parity; GENERATE_INFOPLIST_FILE = YES; }; };
        C2 = { isa = XCBuildConfiguration; name = Debug; buildSettings = { PRODUCT_NAME = ParityTests; BUNDLE_LOADER = "$(TEST_HOST)";
               TEST_HOST = "$(BUILT_PRODUCTS_DIR)/Parity.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/Parity"; }; };
        }; rootObject = P1; }
        """
        return ProjectEditorModel(proj: try PBXProj(parsing: text), xcodeprojURL: proj)
    }
}
