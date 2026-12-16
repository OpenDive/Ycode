import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore
import YcodeWorkspace
@testable import YcodeUI

private let ycodeDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// Beta 7's scheme editor, Manage Schemes and test results (B7-SCHEMES,
/// parity inventory P-114 – P-119). Offscreen: no window reaches a display.
@MainActor
@Suite(.serialized) struct B7SchemesUITests {
    static let shots = ycodeDir.appendingPathComponent(".build-ide/b7-shots")

    /// An iOS app with XCTest targets, without scheme files.
    func project(_ name: String) throws -> URL {
        let dir = ycodeDir.appendingPathComponent(".build-ide/b7-schemes-\(name)")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var o = ProjectOptions()
        o.productName = "Parity"
        o.organizationIdentifier = "org.ycode.tests"
        o.testing = .xctest
        o.setStorage(.none)
        return try ProjectTemplate.app.create(platform: "iOS", options: o, in: dir)
    }

    func window(_ proj: URL) throws -> WorkspaceWindowController {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        _ = NSApplication.shared
        return WorkspaceWindowController(session: WorkspaceSession(model: try WorkspaceModel(url: proj)), loadDestinations: false,
                                         startLanguageService: false, openFirstFile: false, userStateURL: nil)
    }

    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    func control<T: NSView>(_ root: NSView, _ id: String, as: T.Type = NSView.self) -> T? {
        all(root).first { $0.accessibilityIdentifier() == id } as? T
    }

    func shot(_ view: NSView, _ name: String, dark: Bool = true) {
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? FileManager.default.createDirectory(at: Self.shots, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: Self.shots.appendingPathComponent(name))
    }

    // MARK: P-114

    @Test func editorSizeColumnGlyphsAndBuildTargets() throws {
        let wc = try window(try project("p114"))
        let e = try #require(wc.editScheme(nil))
        _ = e.view
        #expect(e.view.frame.size == NSSize(width: SchemeEditorLayout.width, height: SchemeEditorLayout.height))
        #expect(e.view.frame.size == NSSize(width: 1029, height: 504))
        // The scheme pop-up in the sheet; Build lists the app and its two
        // hosted test bundles (the reference's project had one: "2 targets").
        #expect(e.schemePopUp.titleOfSelectedItem == e.scheme.name)
        #expect(e.subtitle(forAction: 0) == "3 targets")
        #expect(SchemeEditorSpec.actions.map(\.tint).allSatisfy { $0.hasPrefix("system") })
        e.select(action: 0)
        #expect(control(e.view, "BuildAction.moreInfo") != nil)
        #expect(e.buildTargetsTable?.table.tableColumns.map(\.title) == SchemeEditorSpec.buildColumns)
        shot(e.view, "p114-build.png")
        e.select(action: 1, tab: 0)
        shot(e.view, "p114-run-info.png")
        shot(e.view, "p114-run-info-light.png", dark: false)
        // Reopens on the last section.
        e.select(action: 3, tab: 0)
        e.closeSheet()
        let again = try #require(wc.editScheme(nil))
        _ = again.view
        #expect(again.selectedAction == 3)
    }

    // MARK: P-115

    @Test func testTabsWriteTheScheme() throws {
        let proj = try project("p115")
        let wc = try window(proj)
        let e = try #require(wc.editScheme(nil))
        _ = e.view
        e.select(action: 2, tab: 0)
        #expect(SchemeEditorController.tabs(forAction: 2) == ["Info", "Arguments", "Options", "Diagnostics"])
        let table = try #require(e.testablesTable)
        #expect(table.table.tableColumns.map(\.title) == SchemeEditorSpec.testColumns)
        #expect(control(e.view, "TestAction.convertToTestPlans", as: NSButton.self) != nil)
        shot(e.view, "p115-test-info.png")
        // Included off for the target writes skipped = YES.
        let first = try #require(e.scheme.testableEntries.first)
        let included = try #require(control(e.view, "TestAction.included.target:\(first.reference.blueprintIdentifier)", as: NSButton.self))
        included.performClick(nil)
        #expect(e.scheme.testableEntries.first?.skipped == true)
        // Arguments: the Run action's are used until unchecked.
        e.select(action: 2, tab: 1)
        let uses = try #require(control(e.view, "TestAction.shouldUseLaunchSchemeArgsEnv", as: NSButton.self))
        #expect(uses.state == .on)
        uses.performClick(nil)
        #expect(!e.scheme.usesLaunchArguments("TestAction"))
        shot(e.view, "p115-test-arguments.png")
        // Options: code coverage.
        e.select(action: 2, tab: 2)
        try #require(control(e.view, "TestAction.codeCoverageEnabled", as: NSButton.self)).performClick(nil)
        #expect(e.scheme.gathersCoverage)
        shot(e.view, "p115-test-options.png")
        // Run ▸ Options ▸ View Debugging; Diagnostics ▸ Shader Validation, and
        // the Validation radios shown disabled.
        e.select(action: 1, tab: 2)
        #expect(SchemeEditorController.runOptionRows.contains { $0.0 == "View Debugging" })
        e.select(action: 1, tab: 3)
        #expect(control(e.view, "LaunchAction.metalValidation.0", as: NSButton.self)?.isEnabled == false)
        let shader = try #require(control(e.view, "LaunchAction.enableGPUShaderValidationMode", as: NSButton.self))
        shader.performClick(nil)
        #expect(e.scheme.attribute("enableGPUShaderValidationMode", of: "LaunchAction") == "2")
        #expect(control(e.view, "LaunchAction.metalSetBreakpoint", as: NSButton.self)?.isEnabled == false)
        shot(e.view, "p115-run-diagnostics.png")
        // Profile: Executable pop-up and the three options.
        e.select(action: 3, tab: 0)
        #expect(control(e.view, "ProfileAction.executable", as: NSPopUpButton.self) != nil)
        e.select(action: 3, tab: 2)
        let testability = try #require(control(e.view, "ProfileAction.enableTestabilityWhenProfilingTests", as: NSButton.self))
        #expect(testability.state == .on)
        testability.performClick(nil)
        #expect(e.scheme.attribute("enableTestabilityWhenProfilingTests", of: "ProfileAction") == "No")
        shot(e.view, "p115-profile-options.png")
        e.closeSheet()
        // Written once, and reading it back gives the same bytes.
        let file = Scheme.fileURL(container: proj, name: e.scheme.name, shared: true)
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(try Scheme(parsing: text, name: e.scheme.name).serialized() == text)
    }

    // MARK: P-116

    @Test func manageSchemesControls() throws {
        let wc = try window(try project("p116"))
        let m = wc.manageSchemesController()
        _ = m.view
        #expect(m.table.tableColumns.map(\.title) == ["Show", "Scheme", "Container", "Shared"])
        #expect(m.filterField.nextKeyView === m.table && m.table.nextKeyView === m.filterField)
        #expect(m.autocreateCheck.state == .on && !m.autocreateNowButton.isEnabled)
        #expect(!m.minusButton.isEnabled && !m.editButton.isEnabled)
        #expect(m.view.frame.size == NSSize(width: 768, height: 429) && m.table.rowHeight == 24)
        #expect(m.table.tableColumns.map(\.width) == [58, 343, 290, 57])
        // The action menu with no row selected: only Import... is enabled.
        let actions = (m.actionButton.menu?.items ?? []).filter { !$0.isSeparatorItem && !$0.title.isEmpty }
        #expect(actions.map(\.title) == ManageSchemesModel.actionGroups.flatMap { $0 }.map(\.rawValue))
        #expect(actions.filter(\.isEnabled).map(\.title) == ["Import..."])
        #expect((m.actionButton.menu?.items ?? []).filter(\.isSeparatorItem).count == 2)
        let i = try #require(m.schemes.firstIndex { $0.name == "Parity" })
        m.table.selectRowIndexes([i], byExtendingSelection: false)
        #expect(m.minusButton.isEnabled && m.editButton.isEnabled)
        #expect(m.actionButton.menu?.items.first { $0.title == "Hide Schemes" }?.isEnabled == true)
        try m.setShown(false, at: i)
        m.filterField.stringValue = "zzz"
        m.filterChanged()
        #expect(m.table.numberOfRows == 0)
        m.filterField.stringValue = ""
        m.filterChanged()
        shot(m.view, "p116-manage-schemes.png")
        m.closeSheet()
        #expect(!wc.session.model.schemeNames.contains("Parity"))
    }

    // MARK: P-117, P-118

    @Test func testRowMenuNavigatorCountsAndMarks() throws {
        let items = TestRowMenu.items(row: "testExample()", hasReport: true, hasSource: true, canExclude: true)
        #expect(items.compactMap(\.command) == TestRowMenu.groups.flatMap { $0 })
        #expect(items.first { $0.command == .runRepeatedlyWithoutBuilding }?.title == "Run \u{2018}testExample()\u{2019} Repeatedly Without Building…")
        #expect(NavigatorAreaController.testCountText(2) == "2 Tests")
        #expect(TestCountText.text(2, failing: 1) == "2 Tests, 1 Failing")
        #expect(IssueSummary.Kind.testFailure.title == "Failed Tests")
        // ⌘U brings the Test navigator up.
        let wc = try window(try project("p118"))
        wc.navigator.select(0)
        wc.showTestNavigatorForRun()
        #expect(wc.navigator.selectedIndex == 5)
        // A click anywhere on a test line's mark runs it (never a breakpoint).
        let scroll = NSScrollView()
        let g = GutterView(textView: NSTextView(), scrollView: scroll)
        #expect(g.isOnTestDiamond(x: g.lineNumberEnd - 7) && g.isOnTestDiamond(x: g.lineNumberEnd - 20))
    }

    // MARK: P-119

    @Test func reportTitleDeviceFilterAndCoverageRow() {
        var r = BuildReport(title: "Test Parity", date: Date(), succeeded: false, log: [], errorCount: 1, warningCount: 0)
        r.context.action = "Test"
        r.context.scheme = "Parity"
        r.context.plan = "Parity (Autocreated)"
        r.context.destination = "My Mac"
        r.context.tests = [TestOutcome(suite: "ParityTests", name: "testA", status: .passed),
                           TestOutcome(suite: "ParityTests", name: "testB", status: .failed,
                                       failures: [Diagnostic(severity: .error, message: "XCTAssertEqual failed", location: .init(file: "/x/T.swift", line: 9))])]
        #expect(TestReportModel.title(r) == "Parity/Parity")
        let saved = TestReportModel.hostName
        TestReportModel.hostName = "MacBook Pro macOS 27.2"
        defer { TestReportModel.hostName = saved }
        #expect(TestReportModel.filterTitles(r)[2] == "MacBook Pro macOS 27.2")
        let rows = ReportNavigatorModel.groups([r], dayAndTime: { _ in "" })
        #expect(rows.first?.rows.first?.children.map(\.title) == ["Insights", "Tests", "Log", "Build"])
        let v = TestReportView(report: r, page: .tests)
        #expect(v.failedOnly)
        #expect(v.lines.filter { $0.hasSuffix("()") }.map { $0.trimmingCharacters(in: .whitespaces) } == ["testB()"])
        v.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        shot(v, "p119-test-report.png")
    }
    // MARK: workflows-observed.md §1 (P-114, P-115)

    @Test func editorReopensOnTheLastSectionAndTabAlsoAfterARelaunch() throws {
        let wc = try window(try project("reopen"))
        #expect(wc.schemeEditorState.defaults == nil) // a test run keeps no preferences
        let e = try #require(wc.editScheme(nil))
        _ = e.view
        e.select(action: 2, tab: 3)
        e.closeSheet()
        let again = try #require(wc.editScheme(nil))
        _ = again.view
        #expect(again.selectedAction == 2 && again.selectedRunTab == 3)
        again.closeSheet()
        // A relaunch: a new state over the same preferences.
        let name = "ycode-b7schemes-ui-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let first = WorkspaceWindowController.SchemeEditorState(defaults: d)
        #expect(first.selection.0 == 1 && first.selection.1 == 0)
        first.selection = (4, 0)
        let relaunched = WorkspaceWindowController.SchemeEditorState(defaults: UserDefaults(suiteName: name))
        #expect(relaunched.selection.0 == 4 && relaunched.selection.1 == 0)
    }

    @Test func plusAddsARowInEditingEscapeDropsItsEmptyRow() throws {
        let proj = try project("lists")
        let wc = try window(proj)
        let e = try #require(wc.editScheme(nil))
        let host = NSWindow(contentRect: NSRect(origin: .zero, size: e.view.frame.size), styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = e.view
        e.select(action: 1, tab: 1)
        let list = e.arguments
        #expect(list.table.rowHeight == 19 && EditableListView.rowHeight == 19)
        #expect(!list.removeButton.isEnabled && list.rows.isEmpty)
        // "+": a row, selected and in editing.
        list.addButton.performClick(nil)
        #expect(list.rows == [.init(enabled: true, fields: [""])])
        #expect(list.table.selectedRow == 0 && list.removeButton.isEnabled)
        let field = try #require(list.editingField)
        field.currentEditor()?.string = "-first"
        field.stringValue = "-first"
        // A second "+" keeps the typed text and adds the next row below.
        list.addButton.performClick(nil)
        #expect(list.rows.map(\.fields) == [["-first"], [""]])
        #expect(list.table.selectedRow == 1 && list.editingField != nil)
        #expect(e.scheme.launchArguments.map(\.value) == ["-first", ""])
        // Escape (and ⌘.) ends the edit first, discarding the typed text;
        // the row "+" added, still empty, goes with it (B7-F15-SCHEME).
        list.editingField?.stringValue = "-dropped"
        e.escapePressed()
        #expect(list.editingField == nil)
        #expect(list.rows.map(\.fields) == [["-first"]])
        let cmdPeriod = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                                                      context: nil, characters: ".", charactersIgnoringModifiers: ".", isARepeat: false, keyCode: 47))
        #expect(SchemeEditorEscapeView.isEscape(cmdPeriod))
        // Then it closes as Close does.
        e.escapePressed()
        let file = Scheme.fileURL(container: proj, name: e.scheme.name, shared: true)
        let text = try String(contentsOf: file, encoding: .utf8)
        let s = try Scheme(parsing: text, name: e.scheme.name)
        #expect(s.launchArguments.map(\.value) == ["-first"])
        #expect(s.serialized() == text)
    }

    @Test func closeKeepsTheRowInEditing() throws {
        let proj = try project("close-edit")
        let wc = try window(proj)
        let e = try #require(wc.editScheme(nil))
        let host = NSWindow(contentRect: NSRect(origin: .zero, size: e.view.frame.size), styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = e.view
        e.select(action: 1, tab: 1)
        e.environment.addButton.performClick(nil)
        e.environment.editingField?.stringValue = "MODE"
        e.closeSheet()
        let file = Scheme.fileURL(container: proj, name: e.scheme.name, shared: true)
        let s = try Scheme(parsing: try String(contentsOf: file, encoding: .utf8), name: e.scheme.name)
        #expect(s.launchEnvironment.map(\.key) == ["MODE"])
    }

    // MARK: P-118 failed-test lines

    @Test func failedTestLinesUseTheFailureBand() throws {
        let proj = try project("failure-band")
        let wc = try window(proj)
        let dir = proj.deletingLastPathComponent()
        let files = FileManager.default.enumerator(atPath: dir.path)?.compactMap { $0 as? String } ?? []
        let rel = try #require(files.first { $0.hasSuffix("Tests.swift") && !$0.contains("UITests") })
        let path = dir.appendingPathComponent(rel).path
        wc.open(path: path, line: nil)
        let e = wc.editor
        e.setIssues([Diagnostic(severity: .error, message: "XCTAssertTrue failed", location: .init(file: path, line: 3, column: 1)),
                     Diagnostic(severity: .error, message: "Cannot find 'x' in scope", location: .init(file: path, line: 5, column: 1))])
        e.setTestFailureMessages(["XCTAssertTrue failed"])
        #expect(e.gutter.marks.testFailureLines == [3])
        #expect(InlineIssueLayout.band(.error, stale: false, dark: true, testFailure: true) == NSColor(editorHex: 0x723A35))
        #expect(InlineIssueLayout.band(.error, stale: false, dark: false, testFailure: true) == NSColor(editorHex: 0xF8D2CC))
        #expect(InlineIssueLayout.tint(.error, stale: false, dark: true, testFailure: true) == NSColor(editorHex: 0x4E2825))
        #expect(InlineIssueLayout.tint(.error, stale: false, dark: false, testFailure: true) == NSColor(editorHex: 0xFDF2F0))
        e.setTestFailureMessages([])
        #expect(e.gutter.marks.testFailureLines.isEmpty)
    }
}
