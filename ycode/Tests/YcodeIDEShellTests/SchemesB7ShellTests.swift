import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore
@testable import YcodeIDEShell
import YcodeWorkspace

/// The Linux scheme editor and Manage Schemes (L-155, P-114 – P-116), and
/// the Test navigator's row menu, Run Repeatedly and count text (P-117,
/// P-118), over the shell models the SwiftUI views draw.
@MainActor
@Suite(.serialized) struct SchemesB7ShellTests {
    func project() throws -> (URL, URL, WorkspaceShellModel) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7schemes-shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var o = ProjectOptions()
        o.productName = "Parity"
        o.organizationIdentifier = "org.ycode.tests"
        o.testing = .xctest
        o.setStorage(.none)
        let url = try ProjectTemplate.app.create(platform: "iOS", options: o, in: dir)
        return (dir, url, try WorkspaceShellModel(url: url, engine: ScriptedEngine(lines: [], issues: [])))
    }

    @Test func schemeEditorOpensFromTheChooserWithMacOSActionsAndTabs() throws {
        let (dir, _, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        // The chooser's Edit Scheme… and Manage Schemes… are enabled (L-155).
        m.showSchemeChooser()
        let rows = m.popovers.list.rows
        let edit = try #require(rows.firstIndex { SchemeChooser.command($0) == .edit })
        #expect(rows[edit].isEnabled && rows.last?.isEnabled == true)
        #expect(m.chooseChooserRow(edit) == .editScheme)
        let e = try #require(m.showSchemeEditor())
        #expect(m.schemeSheets.editor === e)
        #expect(e.actions.map(\.title) == ["Build", "Run", "Test", "Profile", "Analyze", "Archive"])
        #expect(e.action == 1 && e.tabs == ["Info", "Arguments", "Options", "Diagnostics"])
        // P-114: Build lists the app and its hosted test bundles (the
        // template makes unit and UI tests: 3; the reference's had one: 2).
        #expect(e.subtitle(0) == "3 targets")
        e.select(action: 2)
        #expect(e.tabs == ["Info", "Arguments", "Options", "Diagnostics"])
        e.select(action: 3)
        #expect(e.tabs == ["Info", "Arguments", "Options"])
        // The editor reopens on the last section.
        e.close()
        #expect(m.schemeSheets.editor == nil)
        let again = try #require(m.showSchemeEditor())
        #expect(again.action == 3)
    }

    @Test func rowsMatchTheMacOSPanes() throws {
        let (dir, _, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = try #require(m.showSchemeEditor(action: 0))
        let build = e.rows.map(\.label)
        #expect(build.prefix(3) == ["Build Order", "Build Options", "Override Architectures"])
        e.select(action: 1, tab: 2)
        let options = e.rows.map(\.label).filter { !$0.isEmpty }
        #expect(options.contains(SchemeEditorSpec.viewDebuggingLabel))
        e.select(action: 1, tab: 3)
        let metal = try #require(e.rows.first { $0.id == "LaunchAction.metalValidation" })
        #expect(metal.control == .radios(SchemeEditorSpec.metalValidation, selected: 0) && !metal.isEnabled)
        e.select(action: 2, tab: 0)
        #expect(e.rows.contains { $0.id == "TestAction.testables" })
        e.select(action: 3, tab: 0)
        #expect(e.rows.map(\.label) == ["Build Configuration", "Executable", "Instrument"])
        e.select(action: 3, tab: 2)
        #expect(e.rows.map(\.label) == ["Testability", "Persistent State", "Document Versions", "Working Directory"])
    }

    @Test func editsWriteTheSchemeOnClose() throws {
        let (dir, url, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = try #require(m.showSchemeEditor())
        e.select(action: 1, tab: 3)
        e.setCheck("LaunchAction.enableGPUShaderValidationMode", true)
        e.select(action: 2, tab: 1)
        e.setCheck("TestAction.shouldUseLaunchSchemeArgsEnv", false)
        e.setListRows("arguments", [.init(enabled: true, fields: ["-UITests"])])
        e.select(action: 2, tab: 2)
        e.setCheck("TestAction.codeCoverageEnabled", true)
        e.choose("TestAction.preferredScreenCaptureFormat", 1)
        e.select(action: 3, tab: 2)
        e.setCheck("ProfileAction.enableTestabilityWhenProfilingTests", false)
        e.close()
        let s = try #require(Scheme.discover(in: url, user: NSUserName()).first { $0.name == "Parity" })
        #expect(s.attribute("enableGPUShaderValidationMode", of: "LaunchAction") == "2")
        #expect(!s.usesLaunchArguments("TestAction"))
        #expect(s.arguments(of: "TestAction").map(\.value) == ["-UITests"])
        #expect(s.gathersCoverage && s.capturesScreenshots)
        #expect(s.attribute("enableTestabilityWhenProfilingTests", of: "ProfileAction") == "No")
        // Byte-stable: reading and writing again changes nothing.
        let text = s.serialized()
        #expect(try Scheme(parsing: text, name: s.name).serialized() == text)
    }

    @Test func unchangedAutocreatedSchemeIsNotWritten() throws {
        let (dir, url, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = try #require(m.showSchemeEditor())
        #expect(e.isAutocreated)
        e.close()
        #expect(Scheme.discover(in: url, user: NSUserName()).isEmpty)
    }

    @Test func manageSchemesFromTheEditor() throws {
        let (dir, _, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = try #require(m.showSchemeEditor())
        e.onManage?()
        let manage = try #require(m.schemeSheets.manage)
        #expect(manage.rows.contains { $0.name == "Parity" })
        try manage.setShown(false, name: "Parity")
        m.closeManageSchemes()
        #expect(!m.schemes.contains("Parity"))
        #expect(m.schemeSheets.manage == nil)
    }

    @Test func testRowMenuAndRepetitionRequest() throws {
        let (dir, _, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.testing.discover()
        let rows = m.testing.rows
        guard let leaf = rows.first(where: { $0.id.hasPrefix("test:") }) else { return }
        let menu = m.testRowMenu(leaf.id)
        #expect(menu.compactMap(\.command) == TestRowMenu.groups.flatMap { $0 })
        m.performTestRowCommand(.runRepeatedlyWithoutBuilding, row: leaf.id)
        let r = try #require(m.testing.repetitionRequest)
        #expect(r.withoutBuilding && r.sheetTitle == "Run \u{2018}\(leaf.title)\u{2019} Repeatedly")
        #expect(r.choice == RepeatTestsSheet.Choice() && r.mode == .untilFailure && r.maximum == 100)
        m.testing.repetitionRequest = nil
        m.performTestRowCommand(.copyLink, row: leaf.id)
        #expect(ShellPasteboard.lastCopied?.hasSuffix(leaf.title) == true)
        #expect(TestShellModel.countText(2, failing: 1) == "2 Tests, 1 Failing")
    }
    // MARK: workflows-observed.md §1 (P-114, P-115)

    @Test func editorReopensOnTheLastSectionAndTabAlsoAfterARelaunch() throws {
        let (dir, _, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Within a window: the next open starts where the last one ended.
        let e = try #require(m.showSchemeEditor())
        e.select(action: 2, tab: 2)
        e.close()
        let again = try #require(m.showSchemeEditor())
        #expect(again.action == 2 && again.tab == 2)
        again.close()
        // Across a relaunch: the preferences keep it.
        let name = "ycode-b7schemes-shell-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let first = SchemeSheetsShellModel(defaults: d)
        #expect(first.lastSelection.action == 1 && first.lastSelection.tab == 0)
        first.lastSelection = (3, 1)
        let relaunched = SchemeSheetsShellModel(defaults: try #require(UserDefaults(suiteName: name)))
        #expect(relaunched.lastSelection.action == 3 && relaunched.lastSelection.tab == 1)
        // The window's own model in a test run keeps nothing in preferences.
        #expect(m.schemeSheets.defaults == nil)
    }

    @Test func plusAddsARowInEditingAndASecondPlusCommitsIt() throws {
        let (dir, url, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = try #require(m.showSchemeEditor())
        e.select(action: 1, tab: 1)
        #expect(e.listRows("arguments").isEmpty)
        #expect(SchemeEditorShellModel.listRowHeight == 19)
        e.addListRow("arguments")
        #expect(e.listRows("arguments") == [.init(enabled: true, fields: [""])])
        #expect(e.listEdit == .init(list: "arguments", row: 0, field: 0, text: ""))
        #expect(e.listSelection["arguments"] == 0)
        e.updateListEdit("-first")
        e.addListRow("arguments")
        #expect(e.listRows("arguments").map(\.fields) == [["-first"], [""]])
        #expect(e.listEdit?.row == 1 && e.listSelection["arguments"] == 1)
        // Environment: a Name and a Value; the Name is edited first.
        e.addListRow("environment")
        #expect(e.listRows("arguments").map(\.fields) == [["-first"], [""]])
        #expect(e.listRows("environment").map(\.fields) == [["", ""]])
        #expect(e.listEdit == .init(list: "environment", row: 0, field: 0, text: ""))
        e.updateListEdit("MODE")
        e.beginListEdit("environment", row: 0, field: 1)
        e.updateListEdit("fast")
        e.commitListEdit()
        #expect(e.listRows("environment").map(\.fields) == [["MODE", "fast"]])
        // "−" removes the selected row.
        e.addListRow("environment")
        e.removeSelectedListRow("environment")
        #expect(e.listRows("environment").count == 1)
        e.close()
        let s = try #require(Scheme.discover(in: url, user: NSUserName()).first { $0.name == "Parity" })
        #expect(s.launchArguments.map(\.value) == ["-first", ""])
        #expect(s.launchEnvironment.map { [$0.key, $0.value] } == [["MODE", "fast"]])
        let text = s.serialized()
        #expect(try Scheme(parsing: text, name: s.name).serialized() == text)
    }

    @Test func escapeEndsTheEditThenClosesAndDropsAnEmptyNewRow() throws {
        let (dir, url, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = try #require(m.showSchemeEditor())
        e.select(action: 1, tab: 1)
        e.setListRows("arguments", [.init(enabled: true, fields: ["-keep"])])
        // The first Escape (or ⌘.) discards the typed text, the sheet stays.
        e.beginListEdit("arguments", row: 0, field: 0)
        e.updateListEdit("-typed")
        e.escapePressed()
        #expect(e.listEdit == nil && m.schemeSheets.editor === e)
        #expect(e.listRows("arguments").map(\.fields) == [["-keep"]])
        // An empty row, then Escape twice: the first drops the row
        // (B7-F15-SCHEME), the second closes, as Close.
        e.addListRow("arguments")
        e.escapePressed()
        #expect(m.schemeSheets.editor === e)
        #expect(e.listRows("arguments").map(\.fields) == [["-keep"]])
        e.escapePressed()
        #expect(m.schemeSheets.editor == nil)
        let s = try #require(Scheme.discover(in: url, user: NSUserName()).first { $0.name == "Parity" })
        #expect(s.launchArguments.map(\.value) == ["-keep"])
        let text = s.serialized()
        #expect(try Scheme(parsing: text, name: s.name).serialized() == text)
    }

    @Test func closeKeepsTheRowInEditing() throws {
        let (dir, url, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = try #require(m.showSchemeEditor())
        e.select(action: 1, tab: 1)
        e.addListRow("arguments")
        e.updateListEdit("-typed")
        e.close()
        let s = try #require(Scheme.discover(in: url, user: NSUserName()).first { $0.name == "Parity" })
        #expect(s.launchArguments.map(\.value) == ["-typed"])
    }

    // MARK: Failed-test lines (P-118)

    @Test func failedTestLinesKeepTheirFlagWhereTheTextMovesThem() {
        #expect(EditorLineIssue(isError: true, message: "x").isTestFailure == false)
        var tracker = IssueLineTracker<EditorIssueKey>()
        let placed = EditorIssueKey.place([4: EditorLineIssue(isError: true, message: "XCTAssertTrue failed", isTestFailure: true),
                                           7: EditorLineIssue(isError: true, message: "bad")], in: &tracker)
        #expect(placed[4]?.isTestFailure == true && placed[7]?.isTestFailure == false)
    }
}
