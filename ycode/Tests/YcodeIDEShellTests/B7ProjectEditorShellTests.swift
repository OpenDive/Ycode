import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeIDEShell
import YcodePlist
import YcodeProject

/// A copy of the Hello fixture (a macOS app with a Run Script phase) in a
/// temporary folder, shown in a `ProjectEditorShellModel` whose edits are
/// written to the copy as the window writes them.
@MainActor
struct ProjectEditorSample {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("YcodeProjectTests/Fixtures/Hello.xcodeproj/project.pbxproj")
    let top: URL
    var xcodeproj: URL { top.appendingPathComponent("Hello.xcodeproj") }
    var pbxproj: URL { xcodeproj.appendingPathComponent("project.pbxproj") }
    let original: String
    let editor: ProjectEditorShellModel

    init() throws {
        top = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("ycode-b7pe-\(UUID().uuidString)")
        original = try String(contentsOf: Self.fixture, encoding: .utf8)
        try FileManager.default.createDirectory(at: top.appendingPathComponent("Hello.xcodeproj"), withIntermediateDirectories: true)
        try original.write(to: top.appendingPathComponent("Hello.xcodeproj/project.pbxproj"), atomically: true, encoding: .utf8)
        let path = top.appendingPathComponent("Hello.xcodeproj").path
        editor = ProjectEditorShellModel(path: path, proj: try PBXProj(contentsOf: top.appendingPathComponent("Hello.xcodeproj/project.pbxproj")))
        let file = top.appendingPathComponent("Hello.xcodeproj/project.pbxproj")
        editor.onChange = { proj in try? proj.serialized(projectName: "Hello").write(to: file, atomically: true, encoding: .utf8) }
    }

    func remove() { try? FileManager.default.removeItem(at: top) }

    var written: String { (try? String(contentsOf: pbxproj, encoding: .utf8)) ?? "" }

    /// The file read back has the editor's object graph, and writing what
    /// was read gives the same bytes.
    func roundTrips(_ loc: SourceLocation = #_sourceLocation) throws -> Bool {
        try roundTripProblem(written, editor.model.proj, name: "Hello").map { Issue.record(Comment(rawValue: $0), sourceLocation: loc); return false } ?? true
    }
}

/// Why a written project file doesn't round-trip, or nil: the objects read
/// back differ from the model's (the first differing object; the order of
/// a dictionary's keys doesn't count, as the writer sorts them), or
/// writing what was read changes the bytes (the first differing line).
func roundTripProblem(_ text: String, _ proj: PBXProj, name: String) throws -> String? {
    let reparsed = try PBXProj(parsing: text)
    let ids = Set(reparsed.objects.keys).union(proj.objects.keys).sorted()
    for id in ids {
        let read = reparsed.objects[id].map { sortedKeys(.dictionary($0.attributes)) }
        let model = proj.objects[id].map { sortedKeys(.dictionary($0.attributes)) }
        if read != model { return "object \(id) differs: read \(String(describing: read)) model \(String(describing: model))" }
    }
    let again = reparsed.serialized(projectName: name)
    if again != text {
        let a = text.components(separatedBy: "\n"), b = again.components(separatedBy: "\n")
        for i in 0..<max(a.count, b.count) where (i < a.count ? a[i] : nil) != (i < b.count ? b[i] : nil) {
            return "line \(i + 1) differs: written \(i < a.count ? a[i] : "-") rewritten \(i < b.count ? b[i] : "-")"
        }
    }
    return nil
}

/// A plist value with every dictionary's keys in sorted order.
func sortedKeys(_ v: PlistValue) -> PlistValue {
    switch v {
    case .array(let a): .array(a.map(sortedKeys))
    case .dictionary(let d): .dictionary(PlistDictionary(d.keys.sorted().compactMap { k in d[k].map { (k, sortedKeys($0)) } }))
    default: v
    }
}

/// B7-PROJECT-LINUX (1.0.0-beta.7): the Linux project editor's model
/// (P-107, L-150, L-152) and the File inspector's project document and
/// multiple selection (P-090, P-091). Every edit is written and read back.
@MainActor
@Suite(.serialized) struct B7ProjectEditorShellTests {
    typealias S = ProjectEditorSample

    // MARK: Selection, list and tabs (P-102, P-103)

    @Test func listTabsAndConfigurationPopUp() throws {
        let s = try S()
        defer { s.remove() }
        let e = s.editor
        // The first target on General.
        #expect(e.selectedTarget == "Hello" && e.tab == .general)
        #expect(e.availableTabs.map(\.rawValue) == ["General", "Signing & Capabilities", "Resource Tags", "Info", "Build Settings",
                                                    "Build Phases", "Build Rules"])
        #expect(e.sidebarRows.map(\.title) == ["PROJECT", "Hello", "TARGETS", "Hello"])
        #expect(e.sidebarRows[3].symbol == "square.grid.2x2" && e.sidebarRows[1].symbol == ProjectEditorMetrics.projectSymbol)
        // The project: Info, Build Settings, Package Dependencies; the shown
        // tab falls back to the first.
        e.select(target: nil)
        #expect(e.availableTabs == [.info, .buildSettings, .packageDependencies] && e.tab == .info)
        #expect(e.isSelected(e.sidebarRows[1]) && !e.isSelected(e.sidebarRows[3]))
        // Build Settings stays when a target is chosen again.
        e.select(tab: .buildSettings)
        e.select(target: "Hello")
        // No tab shows the configuration pop-up (`configurationFilterTabs`).
        #expect(e.tab == .buildSettings && !e.showsConfigurationPopUp)
        e.select(tab: .info)
        #expect(!e.showsConfigurationPopUp)
        // The configuration chosen stays across selections.
        e.chooseConfiguration("Release")
        e.select(target: nil)
        #expect(e.configuration == "Release")
        e.chooseConfiguration("Nope")
        #expect(e.configuration == "Release")
        // The list's filter keeps the project and matching targets.
        e.setSidebarFilter("zzz")
        #expect(e.sidebarRows.map(\.title) == ["PROJECT", "Hello", "TARGETS"])
        // The slide (P-103).
        e.toggleSidebar()
        #expect(e.isSidebarCollapsed)
        // workflows-observed.md §4: 163-pt list, 131-pt Signing tab, the
        // slide +27 ms then about 250 ms both ways.
        #expect(ProjectEditorMetrics.sidebarWidth == 163 && ProjectEditorMetrics.signingTabWidth == 131)
        #expect(ProjectEditorMetrics.sidebarRowHeight == 23 && ProjectEditorMetrics.sidebarHeaderHeight == 31)
        #expect(ProjectEditorMetrics.sidebarSlideDelay == 0.027)
        #expect(abs(ProjectEditorMetrics.sidebarHideDuration - 0.25) < 1e-9 && abs(ProjectEditorMetrics.sidebarShowDuration - 0.25) < 1e-9)
        #expect(ProjectEditorMetrics.tabWidth("Signing & Capabilities") == 131 && ProjectEditorMetrics.sidebarShowIsLinear)
        // The target's context menu: Duplicate, Delete, —, Build in Active
        // Scheme (an editor no window wired has no active scheme: unchecked
        // and disabled, as on macOS; B7FixWiringShellTests has the window's).
        let menu = e.targetMenu("Hello")
        #expect(menu.map(\.action) == [.duplicate, .delete, .separator, .buildInActiveScheme])
        #expect(!menu[3].checked && !menu[3].enabled && menu[0].enabled && menu[1].enabled)
        #expect(s.written == s.original)
        // Duplicate: "Hello copy", selected, written and read back.
        e.setSidebarFilter("")
        e.select(tab: .buildSettings)
        e.performTargetMenu(.duplicate, target: "Hello")
        #expect(e.selectedTarget == "Hello copy" && e.tab == .buildSettings)
        #expect(e.sidebarRows.map(\.title).suffix(2) == ["Hello", "Hello copy"])
        #expect(e.sidebarRows.last?.symbol == ProjectEditorMetrics.glyphSymbol("application"))
        #expect(try s.roundTrips())
    }

    // MARK: Build Settings

    @Test func buildSettingEditRoundTrips() throws {
        let s = try S()
        defer { s.remove() }
        let e = s.editor
        e.select(tab: .buildSettings)
        #expect(!e.settingsTable.lines.isEmpty)
        e.setSetting("PRODUCT_NAME", "Greeter")
        #expect(e.resolved("PRODUCT_NAME") == "Greeter")
        #expect(s.written.contains("PRODUCT_NAME = Greeter;"))
        #expect(try s.roundTrips())
        // Search narrows the table to the setting.
        e.setFilter(.all)
        e.setSearch("PRODUCT_NAME")
        let names = e.settingsTable.lines.compactMap { if case .setting(let n) = $0 { n } else { nil } }
        #expect(names.contains("PRODUCT_NAME"))
        // Levels view has a column per level and the platform default
        // (B7-F14-SETTINGS item 2).
        e.setSettingsView(.levels)
        let levels = e.settingsTable
        #expect(levels.columns.count > 1 && levels.columns.contains { $0.id == "defaults" })
        // Each section's row repeats the column titles (P-101).
        if let first = levels.lines.first {
            #expect(e.settingsCellText(first, column: "resolved", in: levels) == levels.columns[1].title)
        }
        // Values show title-cased; typing the display back writes nothing,
        // typing "Swift 5" writes 5.0 (P-101).
        e.setSettingsView(.combined)
        e.setSearch("SWIFT_VERSION")
        let t = e.settingsTable
        #expect(e.settingsCellText(.setting("SWIFT_VERSION"), column: "resolved", in: t) == "Swift 6")
        let before = s.written
        e.editSettingsCell(.setting("SWIFT_VERSION"), value: "Swift 6")
        #expect(s.written == before)
        e.editSettingsCell(.setting("SWIFT_VERSION"), value: "Swift 5")
        #expect(e.resolved("SWIFT_VERSION") == "5.0")
        #expect(try s.roundTrips())
        // An unset setting shows its platform default; typing it back
        // writes nothing.
        e.setShowsDefinitions(false)
        e.setFilter(.basic)
        e.setSearch("INSTALL_PATH")
        #expect(e.settingsTable.lines.contains(.setting("INSTALL_PATH")))
        let shownDefault = e.settingsCellText(.setting("INSTALL_PATH"), column: "resolved", in: e.settingsTable) ?? ""
        #expect(!shownDefault.isEmpty)
        let unchanged = s.written
        e.editSettingsCell(.setting("INSTALL_PATH"), value: shownDefault)
        #expect(s.written == unchanged)
        e.setSearch("SWIFT_VERSION")
        // Show Definitions shows the raw value.
        e.setShowsDefinitions(true)
        #expect(e.settingsCellText(.setting("SWIFT_VERSION"), column: "resolved", in: e.settingsTable) == "5.0")
    }

    // MARK: Build Phases (P-104)

    @Test func phasesStartCollapsedAndEditsRoundTrip() throws {
        let s = try S()
        defer { s.remove() }
        let e = s.editor
        e.select(tab: .buildPhases)
        let phases = e.phases
        #expect(phases.contains { $0.name == "Compile Sources" })
        let first = try #require(phases.first)
        #expect(e.isCollapsed(first.title))
        e.toggleSection(first.title)
        #expect(!e.isCollapsed(first.title))
        // "+": a new Copy Files phase, then removed.
        let item = try #require(e.addPhaseMenu.first { $0.enabled && $0.isa == "PBXCopyFilesBuildPhase" })
        let id = try #require(e.addBuildPhase(isa: item.isa))
        #expect(e.phases.contains { $0.phaseID == id })
        #expect(try s.roundTrips())
        e.removeBuildPhase(id)
        #expect(!e.phases.contains { $0.phaseID == id })
        #expect(try s.roundTrips())
        // A Run Script phase shows its script.
        #expect(e.phases.contains { $0.script != nil })
        // Compile Sources' Compiler Flags: written to the build file's
        // settings, then removed again (the bytes come back).
        let sources = try #require(e.phases.first { $0.name == "Compile Sources" })
        #expect(sources.hasCompilerFlags && sources.columns == ["Name", "Compiler Flags"])
        // Link Binary With Libraries (§4): Name / Status, its placeholder
        // and bar note, from the shared rows.
        if let link = e.phases.first(where: { $0.name == "Link Binary With Libraries" }) {
            #expect(link.columns == ["Name", "Status"] && link.emptyText == ProjectEditorModel.linkBinaryEmptyText)
            #expect(link.barNote == ProjectEditorModel.linkBinaryBarNote && link.items.allSatisfy { $0.status != nil })
        }
        let file = try #require(sources.items.first { !$0.id.isEmpty })
        #expect(file.compilerFlags == "" && file.symbol == ProjectEditorMetrics.fileGlyphSymbol("swift"))
        let before = s.written
        e.setCompilerFlags("-DWALK", buildFile: file.id)
        #expect(e.phases.first { $0.name == "Compile Sources" }?.items.first { $0.id == file.id }?.compilerFlags == "-DWALK")
        #expect(s.written.contains("COMPILER_FLAGS = \"-DWALK\";") || s.written.contains("COMPILER_FLAGS = -DWALK;"))
        #expect(try s.roundTrips())
        e.setCompilerFlags("", buildFile: file.id)
        #expect(s.written == before)
        // The filter keeps matching files, and the count follows it.
        e.setTabFilter("buildPhases", "zzz")
        #expect(e.phases.first { $0.name == "Compile Sources" }?.items.isEmpty == true)
    }

    // MARK: Build Rules (P-105)

    @Test func ruleAddCopyRemoveRestoresBytes() throws {
        let s = try S()
        defer { s.remove() }
        let e = s.editor
        e.select(tab: .buildRules)
        // All lists the system rules (P-105), without a trash button;
        // Custom lists only the target's own.
        let system = e.ruleEntries.filter(\.isSystem)
        #expect(!system.isEmpty && system.allSatisfy { !$0.isRemovable })
        e.setBuildRuleScope("Custom")
        #expect(e.ruleEntries.isEmpty)
        e.setBuildRuleScope("All")
        let id = try #require(e.addBuildRule())
        #expect(e.ruleEntries.contains { $0.id == id && $0.isRemovable })
        #expect(try s.roundTrips())
        // The custom rule's form (workflows-observed.md §3): patterns,
        // script and "Run once per architecture" are written and read back.
        let form = try #require(e.customRuleForm(id))
        #expect(form.runOncePerArchitecture)
        let afterAdd = s.written
        e.setRulePatterns(id, "*.fx")
        e.setRuleScript(id, "echo hi")
        e.setRuleRunsOncePerArchitecture(id, false)
        e.setRuleDependencyFile(id, "$(DERIVED_FILE_DIR)/x.d")
        let edited = try #require(e.customRuleForm(id))
        #expect(edited.patterns == "*.fx" && edited.script == "echo hi" && !edited.runOncePerArchitecture)
        #expect(edited.usesDependencyFile && edited.dependencyFile == "$(DERIVED_FILE_DIR)/x.d")
        #expect(try s.roundTrips())
        // Setting a value again writes nothing.
        let before = s.written
        e.setRuleScript(id, "echo hi")
        #expect(s.written == before)
        e.setRuleRunsOncePerArchitecture(id, true)
        e.setRuleDependencyFile(id, " ")
        #expect(try #require(e.customRuleForm(id)).runOncePerArchitecture && !(try #require(e.customRuleForm(id)).usesDependencyFile))
        #expect(try s.roundTrips())
        #expect(s.written != afterAdd)
        let copy = try #require(e.copyBuildRule(id))
        #expect(try s.roundTrips())
        // A system rule's Copy to Target makes an editable custom rule.
        let copiedSystem = try #require(e.copyBuildRule(system[0].id))
        #expect(e.ruleEntries.contains { $0.id == copiedSystem && !$0.isSystem && $0.title == system[0].title })
        #expect(try s.roundTrips())
        e.removeBuildRule(copiedSystem)
        e.removeBuildRule(copy)
        e.removeBuildRule(id)
        #expect(s.written == s.original)
    }

    // MARK: Resource Tags

    @Test func resourceTagAddRenameRemoveRoundTrips() throws {
        let s = try S()
        defer { s.remove() }
        let e = s.editor
        e.select(tab: .resourceTags)
        let tag = e.addResourceTag()
        #expect(e.resourceTags.contains(tag))
        #expect(try s.roundTrips())
        e.renameResourceTag(tag, to: "levels")
        #expect(e.resourceTags.contains("levels"))
        #expect(try s.roundTrips())
        e.removeResourceTag("levels")
        #expect(!e.hasResourceTags)
        #expect(s.written == s.original)
    }

    // MARK: Signing & Capabilities

    @Test func capabilityLibraryAddsAndTrashRemoves() throws {
        let s = try S()
        defer { s.remove() }
        let e = s.editor
        e.select(tab: .signing)
        let library = e.showCapabilityLibrary()
        #expect(e.capabilityLibrary != nil && !library.items.isEmpty)
        // The catalog for the target's platforms (a Mac app), alphabetical.
        #expect(library.platforms == ["macOS"])
        let names = library.items.map(\.name)
        #expect(names == names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        // A listed-only capability (nothing known to write) cannot be added.
        if let listed = CapabilityCatalog.listedOnly.first(where: { !$0.canAdd }) {
            library.selected = listed
            #expect(!library.canAdd && !library.add(listed))
            library.selected = library.items.first
        }
        // The first row is selected on open (workflows-observed.md §5).
        #expect(library.selected == library.items.first)
        library.setFilter("Hardened")
        #expect(library.items.map(\.name) == ["Hardened Runtime"])
        #expect(library.selected == library.items.first)
        #expect(library.canAdd)
        #expect(library.add())
        #expect(e.capabilities.map(\.name).contains("Hardened Runtime"))
        #expect(e.capabilityLibrary == nil)
        // The library keeps its filter text between openings (§5).
        let again = e.showCapabilityLibrary()
        #expect(again.filter == "Hardened" && again.items.map(\.name) == ["Hardened Runtime"])
        #expect(again.isPresent(again.items[0]) && !again.canAdd)
        again.setFilter("")
        e.closeCapabilityLibrary()
        #expect(try s.roundTrips())
        let hardened = try #require(e.capabilities.first { $0.name == "Hardened Runtime" })
        e.removeCapability(hardened)
        #expect(!e.capabilities.map(\.name).contains("Hardened Runtime"))
        #expect(try s.roundTrips())
        // App Sandbox: its four options as checkboxes.
        let sandbox = try #require(CapabilityCatalog.definition(named: Capability.appSandbox.rawValue))
        try e.addCapability(sandbox)
        #expect(e.capabilities.map(\.name).contains(sandbox.name))
        e.setSandboxOption(.outgoingNetwork, on: true)
        #expect(e.sandboxOptions.contains(.outgoingNetwork))
        e.setSandboxOption(.outgoingNetwork, on: false)
        #expect(!e.sandboxOptions.contains(.outgoingNetwork) && e.capabilities.map(\.name).contains(sandbox.name))
        #expect(try s.roundTrips())
        // A service-backed capability carries Ycode's note.
        let service = try #require(CapabilityCatalog.library(platforms: ["macOS"]).first { $0.requiresAppleService })
        #expect(service.serviceNote == CapabilityCatalog.serviceNote)
        // Team and Signing Certificate are pop-ups (P-097).
        #expect(e.teamChoices.first == ProjectEditorModel.noTeamTitle && e.selectedTeam == ProjectEditorModel.noTeamTitle)
        let mac = try #require(e.signingBoxes.first { $0.platform == "macOS" })
        #expect(ProjectEditorShellModel.certificateTitles(mac).contains("Sign to Run Locally") && e.certificateIsEditable(mac))
        e.setSigningCertificate("Apple Development", platform: "macOS")
        #expect(e.signingResolved("CODE_SIGN_IDENTITY") == "Apple Development")
        #expect(try s.roundTrips())
        e.setSigningScope("Debug")
        e.setTeam("ABCDE12345")
        #expect(e.selectedTeam == "ABCDE12345")
        e.setSigningScope("Release")
        #expect(e.selectedTeam == ProjectEditorModel.noTeamTitle)
        #expect(try s.roundTrips())
        e.setSigningScope("All")
        // Automatic signing writes CODE_SIGN_STYLE.
        e.setAutomaticSigning(false)
        #expect(!e.isAutomaticSigning && s.written.contains("CODE_SIGN_STYLE = Manual;"))
        #expect(try s.roundTrips())
    }

    // MARK: New Target sheet (L-152) and Delete

    @Test func newTargetSheetAddsATargetAndDeleteAsksFirst() throws {
        let s = try S()
        defer { s.remove() }
        let e = s.editor
        let sheet = e.showNewTargetSheet()
        #expect(e.newTarget != nil && sheet.heading == TargetTemplateCatalog.heading && !sheet.isOptionsStep)
        sheet.setPlatform("iOS")
        sheet.select("Framework")
        #expect(sheet.selected?.title == "Framework" && sheet.isNextEnabled && sheet.nextTitle == "Next")
        #expect(!sheet.next())
        #expect(sheet.isOptionsStep && sheet.nextTitle == "Finish" && !sheet.isNextEnabled)
        sheet.productName = "Kit"
        #expect(sheet.next())
        #expect(e.newTarget == nil && e.selectedTarget == "Kit" && e.tab == .general)
        #expect(e.sidebarRows.map(\.title).suffix(2) == ["Hello", "Kit"])
        #expect(try s.roundTrips())
        // − asks first; No keeps the target.
        e.requestDeleteTarget()
        #expect(e.pendingTargetDeletion == "Kit")
        e.answerDeleteTarget(false)
        #expect(e.model.target(named: "Kit") != nil)
        e.performTargetMenu(.delete, target: "Kit")
        e.answerDeleteTarget(true)
        #expect(e.model.target(named: "Kit") == nil && e.selectedTarget == "Hello")
        #expect(try s.roundTrips())
    }

    // MARK: A test bundle's General (P-106)

    @Test func testBundleGeneralHasTestingAndRoundTrips() throws {
        let s = try S()
        defer { s.remove() }
        let e = s.editor
        let name = try e.addTarget(template: "Unit Testing Bundle", platform: "macOS", name: "HelloTests", hostTarget: "Hello")
        #expect(e.selectedTarget == name)
        #expect(e.generalSections == ProjectEditorModel.testGeneralSectionTitles)
        #expect(e.sidebarRows.last?.symbol == ProjectEditorMetrics.glyphSymbol("unitTest"))
        let t = try #require(e.testingSection)
        #expect(t.choices.first == ProjectEditorModel.noHostApplication && t.choices.contains("Hello") && t.showsAllowTestingHostAPIs)
        #expect(try s.roundTrips())
        // None removes the host; the checkbox then can't be turned on.
        e.setHostApplication(ProjectEditorModel.noHostApplication)
        #expect(e.testingSection?.hostApplication == nil && e.testingSection?.allowsTestingHostAPIs == false)
        #expect(try s.roundTrips())
        let noHost = s.written
        e.setAllowsTestingHostAPIs(true)
        #expect(s.written == noHost)
        // Hello again, then the checkbox off and on.
        e.setHostApplication("Hello")
        #expect(e.testingSection?.hostApplication == "Hello" && e.testingSection?.allowsTestingHostAPIs == true)
        e.setAllowsTestingHostAPIs(false)
        #expect(e.testingSection?.allowsTestingHostAPIs == false)
        #expect(try s.roundTrips())
        e.setAllowsTestingHostAPIs(true)
        #expect(e.testingSection?.allowsTestingHostAPIs == true)
        #expect(try s.roundTrips())
    }

    // MARK: Project ▸ Info (P-106)

    @Test func projectInfoConfigurationsAndCommandLineRoundTrip() throws {
        let s = try S()
        defer { s.remove() }
        let e = s.editor
        e.select(target: nil, tab: .info)
        #expect(e.configurationLines.filter(\.isConfiguration).map(\.name) == ["Debug", "Release"])
        let copy = try #require(e.duplicateConfiguration("Debug"))
        #expect(e.configurationLines.contains { $0.name == copy })
        #expect(try s.roundTrips())
        e.removeConfiguration(copy)
        #expect(s.written == s.original)
        e.setCommandLineConfiguration("Debug")
        #expect(e.projectInfo.commandLineConfiguration == "Debug")
        // Parallelize's title and its grey suffix (workflows-observed.md §4).
        let parts = ProjectEditorShellModel.parallelizeParts
        #expect(!parts.title.isEmpty && (parts.suffix.isEmpty || parts.suffix.hasPrefix("(")))
        #expect(parts.suffix.isEmpty ? parts.title == ProjectEditorModel.parallelizeTitle : parts.title + " " + parts.suffix == ProjectEditorModel.parallelizeTitle)
        #expect(try s.roundTrips())
        // Localizations (P-106): ✓ marks the development region, which can
        // be neither removed nor made the default again.
        let rows = e.localizationRows
        let dev = try #require(rows.first { $0.isDefault })
        #expect(!dev.canRemove && !dev.canSetDefault && rows.allSatisfy { !$0.resources.isEmpty })
        e.selectTableRow("Localizations", dev.code)
        #expect(!e.canRemoveSelectedLocalization && !e.canSetSelectedLocalizationDefault)
        e.removeLocalization(dev.code)
        #expect(e.localizationRows == rows)
        e.addLocalization("fr")
        #expect(e.localizationRows.contains { $0.code == "fr" && $0.canSetDefault && $0.canRemove })
        #expect(try s.roundTrips())
        e.removeLocalization("fr")
        #expect(!e.localizationRows.contains { $0.code == "fr" })
        #expect(try s.roundTrips())
    }

    // MARK: Selecting the project opens the editor (L-150)

    @Test func selectingTheProjectRowOpensTheEditorAndSaves() throws {
        let s = try ShellNavigatorSample()
        defer { s.remove() }
        let m = s.model
        let id = try #require(Self.projectRowID(m, s.xcodeproj.path))
        m.selection = id
        let editor = try #require(m.shownProjectEditor)
        #expect(m.editorKind == .other && m.document?.path == s.xcodeproj.path)
        #expect(editor.sidebarRows.compactMap(\.target) == ["Nav", "NavTool"])
        // An edit is written through the workspace's pbxproj writer.
        editor.select(target: "Nav", tab: .buildSettings)
        editor.setSetting("PRODUCT_NAME", "Navigator")
        #expect(s.written.contains("PRODUCT_NAME = Navigator;"))
        #expect(try Self.navRoundTrips(s))
        // A file's row opens the source editor again; the project row the same editor.
        m.selection = try #require(s.row("Helpers.swift"))
        #expect(m.shownProjectEditor == nil)
        m.selection = id
        #expect(m.shownProjectEditor === editor && editor.tab == .buildSettings)
    }

    /// The navigator sample's project file round-trips (see `roundTripProblem`).
    static func navRoundTrips(_ s: ShellNavigatorSample, _ loc: SourceLocation = #_sourceLocation) throws -> Bool {
        guard let proj = s.model.session.model.projects[s.xcodeproj.path] else { return false }
        return try roundTripProblem(s.written, proj, name: "Nav").map { Issue.record(Comment(rawValue: $0), sourceLocation: loc); return false } ?? true
    }

    static func projectRowID(_ m: WorkspaceShellModel, _ path: String) -> String? {
        func walk(_ n: NavigatorItem) -> NavigatorItem? {
            if n.path == path { return n }
            for c in n.children ?? [] { if let f = walk(c) { return f } }
            return nil
        }
        return walk(m.root)?.id
    }

    // MARK: P-090: the project document in the File inspector

    @Test func fileInspectorShowsAndEditsTheProjectDocument() throws {
        let s = try ShellNavigatorSample()
        defer { s.remove() }
        let m = s.model
        m.selection = try #require(Self.projectRowID(m, s.xcodeproj.path))
        let editor = try #require(m.shownProjectEditor)
        let sections = m.fileInspector
        #expect(sections.map(\.title) == ["Identity and Type", "Project Document", "Text Settings"])
        let identity = sections[0].rows
        // workflows-observed.md §4: no Type row and no note; Text Settings
        // hold only the indentation.
        #expect(!identity.contains { $0.value == .text(WorkspaceShellModel.projectLocationNote) })
        #expect(!identity.contains { $0.key == "Type" })
        #expect(!sections[2].rows.contains { $0.key == "Text Encoding" || $0.key == "Line Endings" })
        #expect(sections[2].rows.contains { $0.key == "Indent Using" })
        #expect(identity.contains { $0.key == "Location" && $0.value == .popUp("Absolute", button: "folder", enabled: false) })
        #expect(sections[1].rows.map(\.key) == WorkspaceShellModel.projectDocumentKeys)
        #expect(sections[1].rows[0].value == .popUp("Xcode 16.0"))
        // The Compatibility menu (§4): Xcode 12.0 to 27.0; the versions whose
        // writes are not specified are listed but cannot be chosen.
        let menu = m.inspectorPopUpItems("Compatibility", title: "Xcode 16.0")
        #expect(menu.first == "Xcode 12.0" && menu.last == "Xcode 27.0")
        let later = try #require(menu.firstIndex(of: "Xcode 27.0"))
        #expect(!m.inspectorPopUpItemEnabled("Compatibility", title: "Xcode 16.0", index: later))
        let unchanged = s.written
        m.chooseInspectorPopUp("Compatibility", title: "Xcode 16.0", index: later)
        #expect(s.written == unchanged)
        // Compatibility ▸ Xcode 15.0 writes objectVersion 60 and the attribute.
        let items = m.inspectorPopUpItems("Compatibility", title: "Xcode 16.0")
        let i = try #require(items.firstIndex(of: "Xcode 15.0"))
        m.chooseInspectorPopUp("Compatibility", title: "Xcode 16.0", index: i)
        #expect(s.written.contains("objectVersion = 60;") && s.written.contains("compatibilityVersion = \"Xcode 15.0\";"))
        #expect(try Self.navRoundTrips(s))
        #expect(m.fileInspector[1].rows[0].value == .popUp("Xcode 15.0"))
        // The open editor shows the change.
        #expect(editor.model.proj.objectVersion == "60")
        // Encoding ▸ Minimize Project References (on in the fixture).
        #expect(m.fileInspector[1].rows[1].value == .checkbox(WorkspaceShellModel.minimizeReferencesTitle, on: true, enabled: true))
        m.toggleInspectorCheckbox("Encoding", on: false)
        #expect(!s.written.contains("minimizedProjectReferenceProxies"))
        #expect(m.fileInspector[1].rows[1].value == .checkbox(WorkspaceShellModel.minimizeReferencesTitle, on: false, enabled: true))
        #expect(try Self.navRoundTrips(s))
        m.toggleInspectorCheckbox("Encoding", on: true)
        #expect(s.written.contains("minimizedProjectReferenceProxies = 1;"))
        // Back to Xcode 16.0: the original bytes.
        let back = try #require(m.inspectorPopUpItems("Compatibility", title: "Xcode 15.0").firstIndex(of: "Xcode 16.0"))
        m.chooseInspectorPopUp("Compatibility", title: "Xcode 15.0", index: back)
        #expect(s.written == s.base)
        // Organization and Class Prefix are written when editing ends; the
        // old values give the original bytes back.
        func field(_ key: String) -> String? {
            guard case .textField(let v)? = m.fileInspector.first(where: { $0.title == "Project Document" })?.rows.first(where: { $0.key == key })?.value
            else { return nil }
            return v
        }
        let org = try #require(field("Organization")), prefix = try #require(field("Class Prefix"))
        #expect(m.setInspectorTextField("Organization", to: "Walk Org"))
        #expect(s.written.contains("ORGANIZATIONNAME = \"Walk Org\";") && field("Organization") == "Walk Org")
        #expect(m.setInspectorTextField("Class Prefix", to: "WK"))
        #expect(s.written.contains("CLASSPREFIX = WK;") && field("Class Prefix") == "WK")
        #expect(!m.setInspectorTextField("Class Prefix", to: "WK"))
        #expect(try Self.navRoundTrips(s))
        m.setInspectorTextField("Organization", to: org)
        m.setInspectorTextField("Class Prefix", to: prefix)
        #expect(s.written == s.base)
    }

    // MARK: P-091: several files in the File inspector

    @Test func fileInspectorForSeveralFilesEditsMembershipForAll() throws {
        let s = try ShellNavigatorSample()
        defer { s.remove() }
        let m = s.model
        let helpers = try #require(s.row("Helpers.swift")), model = try #require(s.row("Model.swift"))
        m.clickProjectRow(helpers, rows: m.projectRows)
        m.clickProjectRow(model, rows: m.projectRows, toggle: true)
        #expect(m.inspectedFiles.count == 2)
        let sections = m.fileInspector
        #expect(sections.map(\.title) == ["Identity and Type", "On Demand Resource Tags", "Target Membership", "Text Settings"])
        // workflows-observed.md §4: Name empty (drawn with the "Multiple
        // Values" placeholder), the shared Type, Location disabled, Full
        // Path "Multiple Values"; Name doesn't rename.
        let identity = sections[0].rows
        #expect(identity[0].value == .field(""))
        #expect(identity.contains { $0.key == "Type" && $0.value == .popUp("Default - Swift Source") })
        #expect(identity.contains { $0.key == "Location" && $0.value == .popUp("Relative to Group", button: "folder", enabled: false) })
        #expect(identity.contains { $0.key == "Full Path" && $0.value == .text(WorkspaceShellModel.multipleValuesText) })
        #expect(sections[1].rows[0].value == .tags(placeholder: "Only resources are taggable", enabled: false))
        #expect(sections[3].rows.first?.value == .popUp("No Explicit Encoding", dimmed: true))
        #expect(WorkspaceShellModel.membershipButtons.map(\.0) == ["Add", "Remove", "Edit"])
        #expect(!m.renameInspectedFile(to: "Other.swift"))
        guard case .checkboxes(let checks, let help) = sections[2].rows[0].value else {
            Issue.record("no checkboxes")
            return
        }
        #expect(help == WorkspaceShellModel.membershipHelpForFiles)
        #expect(checks.map(\.title).sorted() == ["Nav", "NavTool"])
        // Model.swift is in both targets, Helpers.swift in one: that one is
        // checked, the other mixed.
        let mixed = try #require(checks.first { $0.state == .mixed })
        // Each row draws its target's glyph (both targets are tools).
        #expect(checks.allSatisfy { $0.symbol == ProjectEditorMetrics.glyphSymbol(ProjectEditorChrome.targetGlyph(productType: "com.apple.product-type.tool")) })
        #expect(checks.contains { $0.state == .on })
        // A mixed box puts every file in the target; a checked one takes them out.
        #expect(m.toggleFilesMembership(mixed.id))
        #expect(m.inspectedFilesMemberships.first { $0.id == mixed.id }?.state == .on)
        #expect(s.written.components(separatedBy: "Helpers.swift in Sources */ = {").count == 3)
        #expect(try Self.navRoundTrips(s))
        #expect(m.toggleFilesMembership(mixed.id))
        #expect(m.inspectedFilesMemberships.first { $0.id == mixed.id }?.state == .off)
        #expect(try Self.navRoundTrips(s))
        // One file again: its own inspector.
        m.clickProjectRow(helpers, rows: m.projectRows)
        #expect(m.inspectedFiles.isEmpty && m.fileInspector.first?.rows.first?.value == .field("Helpers.swift"))
    }
}
