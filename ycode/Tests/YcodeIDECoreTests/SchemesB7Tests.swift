import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore
import YcodeWorkspace

/// Beta 7's scheme models (B7-SCHEMES): Manage Schemes (P-116), the
/// scheme editor's Test table (P-115), the test row menu (P-117) and the
/// navigator's count text (P-118). Both IDEs draw these.
@MainActor
@Suite struct SchemesB7Tests {
    /// An iOS app with a test target in a fresh folder, without scheme files.
    func project(testing: ProjectOptions.Testing = .xctest) throws -> (dir: URL, url: URL, model: WorkspaceModel) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7schemes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var o = ProjectOptions()
        o.productName = "Parity"
        o.organizationIdentifier = "org.ycode.tests"
        o.testing = testing
        o.setStorage(.none)
        let url = try ProjectTemplate.app.create(platform: "iOS", options: o, in: dir)
        return (dir, url, try WorkspaceModel(url: url))
    }

    // MARK: Manage Schemes (P-116)

    @Test func manageSchemesListsAutocreatedSchemesWithColumns() throws {
        let (dir, _, ws) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = ManageSchemesModel(model: ws, user: "tester")
        #expect(ManageSchemesModel.columns == ["Show", "Scheme", "Container", "Shared"])
        #expect(m.rows.map(\.name).contains("Parity"))
        let row = try #require(m.rows.first { $0.name == "Parity" })
        // Autocreated schemes are listed shared (B7-F15-SCHEME).
        #expect(row.isShown && row.isShared && row.isAutocreated && row.container == "Parity.xcodeproj")
        m.filter = "zzz"
        #expect(m.rows.isEmpty)
        m.filter = "par"
        #expect(!m.rows.isEmpty)
    }

    @Test func showSharedAndOrderWriteTheManagementFiles() throws {
        let (dir, url, ws) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = ManageSchemesModel(model: ws, user: "tester")
        // The automatic scheme is shared; Show writes only the plist.
        try m.setShown(false, name: "Parity")
        let plist = SchemeManagementFile.url(container: url, user: "tester")
        #expect(SchemeManagementFile.state(SchemeManagementFile.read(plist), name: "Parity", shared: true).isShown == false)
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathComponent("xcshareddata/xcschemes/Parity.xcscheme").path))
        #expect(!m.visibleNames().contains("Parity"))
        // Un-sharing writes the user's file and keeps Show off under its key.
        try m.setShared(false, name: "Parity")
        #expect(FileManager.default.fileExists(atPath: Scheme.fileURL(container: url, name: "Parity", shared: false, user: "tester").path))
        #expect(SchemeManagementFile.state(SchemeManagementFile.read(plist), name: "Parity", shared: false).isShown == false)
        // Shared moves it back.
        try m.setShared(true, name: "Parity")
        #expect(FileManager.default.fileExists(atPath: url.appendingPathComponent("xcshareddata/xcschemes/Parity.xcscheme").path))
        #expect(SchemeManagementFile.state(SchemeManagementFile.read(plist), name: "Parity", shared: true).isShown == false)
        try m.setShown(true, name: "Parity")
        m.reload()
        #expect(m.visibleNames().contains("Parity"))
        // Sort by name writes order hints in name order.
        try m.sortByName()
        let names = m.schemes.map(\.name)
        #expect(names == names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    @Test func actionMenuAndImport() throws {
        let (dir, url, ws) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = ManageSchemesModel(model: ws, user: "tester")
        #expect(ManageSchemesModel.actionGroups.map { $0.map(\.rawValue) } == [
            ["Show Schemes", "Hide Schemes"], ["Share Schemes", "Un-share Schemes"],
            ["Duplicate", "Import...", "Export...", "Convert to use Test Plans\u{2026}"]])
        // No selection: only Import... (observed).
        #expect(ManageSchemesModel.Action.allCases.filter(m.isEnabled) == [.importScheme])
        m.selection = m.rows.firstIndex { $0.name == "Parity" }
        #expect(Set(ManageSchemesModel.Action.allCases.filter(m.isEnabled)) == [.hide, .unshare, .duplicate, .importScheme])
        try m.perform(.hide)
        #expect(!m.visibleNames().contains("Parity"))
        m.selection = m.rows.firstIndex { $0.name == "Parity" }
        #expect(m.isEnabled(.show) && !m.isEnabled(.hide))
        try m.perform(.show)
        #expect(m.visibleNames().contains("Parity"))
        #expect(ManageSchemesModel.containerTitle("Parity.xcodeproj") == "Parity project")
        #expect(ManageSchemesModel.containerTitle("All.xcworkspace") == "All workspace")
        // Import...: a copy under a free name, byte for byte the source
        // (the automatic scheme, saved elsewhere).
        var exported = try #require(m.selectedScheme)
        let source = dir.appendingPathComponent("export/Parity.xcscheme")
        exported.url = source
        try exported.save()
        let bytes = try String(contentsOf: source, encoding: .utf8)
        let imported = try #require(try m.importScheme(from: source))
        #expect(imported.name == "Parity 2" && m.selectedScheme?.name == "Parity 2")
        let written = try String(contentsOf: Scheme.fileURL(container: url, name: "Parity 2", shared: false, user: "tester"), encoding: .utf8)
        #expect(written == bytes)
    }

    @Test func duplicateAndRemove() throws {
        let (dir, _, ws) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = ManageSchemesModel(model: ws, user: "tester")
        m.selection = m.rows.firstIndex { $0.name == "Parity" }
        let copy = try #require(try m.duplicateSelected())
        #expect(copy.name == "Parity Copy" && FileManager.default.fileExists(atPath: copy.url!.path))
        #expect(m.selectedScheme?.name == "Parity Copy")
        try m.removeSelected()
        #expect(!m.rows.contains { $0.name == "Parity Copy" })
        #expect(!FileManager.default.fileExists(atPath: copy.url!.path))
    }

    @Test func autocreateSettingHidesAutocreatedSchemesAndNowWritesThem() throws {
        let (dir, _, ws) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = ManageSchemesModel(model: ws, user: "tester")
        #expect(m.autocreates)
        try m.setAutocreates(false)
        #expect(!m.autocreates && ws.autocreatedSchemes(user: "tester").isEmpty)
        #expect(SchemeManagementFile.read(WorkspaceSchemeSettings.url(ws))[WorkspaceSchemeSettings.key] as? Bool == false)
        m.reload()
        #expect(m.rows.isEmpty)
        let written = m.autocreateNow()
        #expect(written.contains("Parity"))
        #expect(m.rows.contains { $0.name == "Parity" && !$0.isAutocreated })
    }

    // MARK: Test table (P-115)

    @Test func testTableRowsIncludedAndConvert() throws {
        let (dir, url, ws) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        var s = try #require(ws.schemeForEditing(named: "Parity"))
        let target = try #require(s.testableEntries.first?.reference.blueprintName)
        let tests = [DiscoveredTest(file: "/x/A.swift", suite: "ParityTests", name: "testA", line: 3, kind: .xctest, suiteLine: 1),
                     DiscoveredTest(file: "/x/A.swift", suite: "ParityTests", name: "testB", line: 5, kind: .xctest, suiteLine: 1)]
        let tid = "target:" + s.testableEntries[0].reference.blueprintIdentifier
        var rows = SchemeTestTable.rows(s, tests: tests, targetOf: { _ in target }, expanded: [tid, "\(tid)/ParityTests"])
        // The unit tests expanded; the UI test target stays collapsed.
        #expect(rows.map(\.kind) == [.target, .suite, .test, .test, .target])
        #expect(rows[2].identifier == "ParityTests/testA()")
        SchemeTestTable.setIncluded(false, row: rows[2], in: &s)
        #expect(s.testableEntries[0].skippedTests == ["ParityTests/testA()"])
        rows = SchemeTestTable.rows(s, tests: tests, targetOf: { _ in target }, expanded: [tid, "\(tid)/ParityTests"])
        #expect(!rows[2].included && rows[3].included)
        // The filter keeps matches with their parents.
        #expect(SchemeTestTable.rows(s, tests: tests, targetOf: { _ in target }, expanded: [], filter: "testB").map(\.title).last == "testB()")
        // Convert writes the plan and points the scheme at it.
        let plan = try #require(try SchemeTestTable.convertToTestPlan(&s, containerDirectory: url.deletingLastPathComponent(), containerName: "Parity.xcodeproj"))
        #expect(FileManager.default.fileExists(atPath: plan.path))
        #expect(s.testPlans.count == 1 && s.testPlans[0].isDefault)
        let back = try Scheme(parsing: s.serialized(), name: s.name)
        #expect(back.serialized() == s.serialized())
    }

    // MARK: Row menu and counts (P-117, P-118)

    @Test func testRowMenuItemsAndLink() {
        let items = TestRowMenu.items(row: "testA()", hasReport: false, hasSource: true, canExclude: true)
        let titles = items.filter { !$0.isSeparator }.map(\.title)
        #expect(titles == ["Run \u{2018}testA()\u{2019}", "Run \u{2018}testA()\u{2019} Without Building", "Run \u{2018}testA()\u{2019} Repeatedly…",
                           "Run \u{2018}testA()\u{2019} Repeatedly Without Building…", "Profile \u{2018}testA()\u{2019}", "Copy Test Link",
                           "Exclude \u{2018}testA()\u{2019}", "Jump to Report", "Reveal in Project Navigator", "Test Navigator Help"])
        #expect(items.first { $0.command == .jumpToReport }?.isEnabled == false)
        #expect(items.filter(\.isSeparator).count == TestRowMenu.groups.count - 1)
        #expect(TestRowMenu.link(target: "ParityTests", suite: "ParityTests", test: "testA") == "ParityTests/ParityTests/testA()")
        #expect(TestRowMenu.link(target: "ParityTests", suite: nil, test: nil) == "ParityTests")
        #expect(TestCountText.text(2) == "2 Tests" && TestCountText.text(1) == "1 Test")
        #expect(TestCountText.text(2, failing: 1) == "2 Tests, 1 Failing")
    }

    @Test func excludeWritesSkippedTests() async throws {
        let (dir, url, ws) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = WorkspaceSession(model: ws)
        session.scheme = "Parity"
        let s = try #require(ws.schemeForEditing(named: "Parity"))
        let entry = try #require(s.testableEntries.first)
        // A test file the test target compiles.
        let file = try #require(FileManager.default.enumerator(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.first { $0.lastPathComponent == "\(entry.reference.blueprintName).swift" })
        let t = DiscoveredTest(file: file.path, suite: entry.reference.blueprintName, name: "testExample", line: 10, kind: .xctest, suiteLine: 3)
        #expect(session.canExclude([t]))
        #expect(session.testLink([t]) == "\(entry.reference.blueprintName)/\(entry.reference.blueprintName)/testExample()")
        #expect(session.excludeTests([t], wholeTarget: false))
        let written = try #require(ws.loadSchemes().first { $0.name == "Parity" })
        #expect(written.testableEntries.first?.skippedTests == ["\(entry.reference.blueprintName)/testExample()"])
    }

    @Test func testMarkGeometry() {
        let p = TestMarkStyle.point((x: 1, y: 1), center: (x: 10, y: 10))
        #expect(p.x == 10 + TestMarkStyle.radius && p.y == 10 + TestMarkStyle.radius)
        #expect(TestMarkStyle.point((x: 0, y: 1), center: (x: 0, y: 0), flipped: false).y == -TestMarkStyle.radius)
        // A 17 × 18 diamond; the glyph stays inside it.
        let d = TestMarkStyle.diamond(center: (x: 0, y: 0))
        #expect(d.map(\.x).max()! - d.map(\.x).min()! == 17 && d.map(\.y).max()! - d.map(\.y).min()! == 18)
        for q in TestMarkStyle.check + TestMarkStyle.cross.flatMap({ [$0.0, $0.1] }) {
            let v = TestMarkStyle.point(q, center: (x: 0, y: 0))
            #expect(abs(v.x) / 8.5 + abs(v.y) / 9 < 1)
        }
        #expect(TestMarkStyle.passedRGB == (52 / 255.0, 199 / 255.0, 89 / 255.0))
        #expect(TestMarkStyle.failedRGB == (1, 56 / 255.0, 60 / 255.0))
        #expect(TestMarkStyle.accessibilityText(passed: false, isClass: true) == "Subset ran with one or more failures")
    }

    @Test func repeatSheetChoices() {
        #expect(RepeatTestsSheet.title("test()") == "Run \u{2018}test()\u{2019} Repeatedly")
        #expect(RepeatTestsSheet.size == (482, 265))
        let c = RepeatTestsSheet.Choice()
        #expect(c.stopAfter == .failure && c.maximum == 100 && c.pausesOnFailure && !c.relaunchesEachRepetition)
        #expect(RepeatTestsSheet.StopAfter.allCases.map(\.rawValue) == ["Failure", "Success", "Maximum Repetitions"])
        #expect(RepeatTestsSheet.StopAfter.allCases.map(\.mode) == [.untilFailure, .retryOnFailure, .fixed])
        for m in TestRepetition.Mode.allCases { #expect(RepeatTestsSheet.StopAfter(m).mode == m) }
    }
    // MARK: The editor's last section and tab (P-114, workflows-observed §1)

    @Test func schemeEditorMemoryKeepsTheSectionAndTabAcrossARelaunch() throws {
        let name = "ycode-b7schemes-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        #expect(SchemeEditorMemory.load(from: d) == nil)
        #expect(SchemeEditorMemory.initial.action == 1 && SchemeEditorMemory.initial.tab == 0)
        SchemeEditorMemory.save(action: 2, tab: 3, to: d)
        // A relaunch: a new defaults object over the same domain.
        let again = try #require(UserDefaults(suiteName: name))
        let kept = try #require(SchemeEditorMemory.load(from: again))
        #expect(kept.action == 2 && kept.tab == 3)
        // Out of range: the tab is clamped, an unknown action is dropped.
        again.set("3,9", forKey: SchemeEditorMemory.key)
        let clamped = try #require(SchemeEditorMemory.load(from: again))
        #expect(clamped.action == 3 && clamped.tab == 2)
        again.set("0,2", forKey: SchemeEditorMemory.key) // Build has no tabs
        #expect(SchemeEditorMemory.load(from: again)?.tab == 0)
        again.set("42,0", forKey: SchemeEditorMemory.key)
        #expect(SchemeEditorMemory.load(from: again) == nil)
        again.set("junk", forKey: SchemeEditorMemory.key)
        #expect(SchemeEditorMemory.load(from: again) == nil)
        // No defaults (test runs): nothing is kept or read.
        SchemeEditorMemory.save(action: 3, tab: 1, to: nil)
        #expect(SchemeEditorMemory.load(from: nil) == nil)
        #expect(SchemeEditorMemory.appDefaults == nil)
    }

    // MARK: Failed-test lines (P-118)

    @Test func failedTestAnnotationColours() {
        #expect(EditorAnnotationLook.testFailureTint(dark: true) == 0x4E2825)
        #expect(EditorAnnotationLook.testFailureBand(dark: true) == 0x723A35)
        #expect(EditorAnnotationLook.testFailureTint(dark: false) == 0xFDF2F0)
        #expect(EditorAnnotationLook.testFailureBand(dark: false) == 0xF8D2CC)
        #expect(EditorAnnotationLook.testFailureDivider(dark: true) == 0x6C3732)
        #expect(EditorAnnotationLook.testFailureDivider(dark: false) == nil)
        #expect(EditorAnnotationLook.testFailureText(dark: true) == 0xF9F1F0)
        #expect(EditorAnnotationLook.testFailureIconSize == 15)
        // The ordinary error band is unchanged.
        #expect(EditorAnnotationLook.band(error: true, dark: true) != EditorAnnotationLook.testFailureBand(dark: true))
    }

    @Test func testFailureMessagesComeFromTheNewestTestReport() throws {
        let (dir, _, ws) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = WorkspaceSession(model: ws)
        #expect(session.testFailureMessages.isEmpty)
        var r = BuildReport(title: "Test Parity", date: Date(), succeeded: false, log: [], errorCount: 1, warningCount: 0)
        r.context.action = "Test"
        r.context.tests = [TestOutcome(suite: "ParityTests", name: "testBroken", status: .failed,
                                       failures: [Diagnostic(severity: .error, message: "XCTAssertTrue failed",
                                                             location: .init(file: "/p/ParityTests.swift", line: 9, column: 1))]),
                           TestOutcome(suite: "ParityTests", name: "testFine", status: .passed, failures: [])]
        session.recordReport(r)
        session.recordReport(BuildReport(title: "Build Parity", date: Date(), succeeded: true, log: [], errorCount: 0, warningCount: 0))
        #expect(session.testFailureMessages == ["XCTAssertTrue failed"])
    }
}
