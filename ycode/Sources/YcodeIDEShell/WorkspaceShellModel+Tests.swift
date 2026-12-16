import Foundation
import YcodeBuild
import YcodeIDECore
import YcodeSubprocess

/// Running tests from the window (`specs/ide/testing.md`): Product ▸ Test,
/// Test Again, a Test navigator row and a gutter diamond.
extension WorkspaceShellModel {
    /// Runs every test (`only` empty) or the given ones; results go to the
    /// Test navigator and the gutter, failures to the Issue navigator and
    /// the editor, and the run to the Report navigator.
    @discardableResult
    public func runTests(_ only: [DiscoveredTest] = [], withoutBuilding: Bool = false) async -> [TestOutcome] {
        guard saveAllBeforeBuilding() else { return [] }
        #if os(Linux)
        // No toolchain: the build engine says what to install, as Build does.
        if session.model.kind == .package, session.testRunner.swift == TestRunner().swift, !HostTool.isInFlatpak(),
           ShellToolchain.locate("swift") == nil {
            session.testActivityProgress = nil   // ⌘U's early "Test" (P-209): this is a build
            await build(.test)
            return []
        }
        #endif
        isDebugAreaShown = true
        debugPane = .buildLog
        // Product ▸ Test (⌘U) brings the Test navigator up (P-118).
        if only.isEmpty {
            navigator = .tests
            isNavigatorShown = true
        }
        testing.noteRunning(only)
        let outcomes = await session.runTests(only: only, withoutBuilding: withoutBuilding)
        testing.noteFinished()
        return outcomes
    }

    /// Product ▸ Perform Action ▸ Test Again: the last run's tests.
    public func testAgain() async {
        guard let last = session.lastTestRun else { return }
        await runTests(last.tests)
    }

    /// A Test navigator row's run button.
    public func runTests(forRow id: String) {
        let list = testing.tests(forRow: id)
        guard !list.isEmpty, !isBusy else { return }
        Task { await runTests(id == "tests:root" ? [] : list) }
    }

    /// A gutter diamond at `line` of the open file: that test, or the
    /// suite declared there.
    public func runTests(atLine line: Int) {
        guard let path = document?.path, !isBusy else { return }
        let list = session.testsForDiamond(file: path, line: line)
        guard !list.isEmpty else { return }
        Task { await runTests(list) }
    }

    /// The open file's diamonds by line (the gutter).
    public var testDiamonds: [Int: TestOutcome.Status?] {
        guard let path = document?.path else { return [:] }
        return testing.diamonds(in: path)
    }

    // MARK: Row menu (P-117)

    /// The row menu of a Test navigator row (`TestRowMenu`, as macOS).
    public func testRowMenu(_ id: String) -> [TestRowMenuItem] {
        let list = testing.tests(forRow: id)
        guard !list.isEmpty, let row = testing.rows.first(where: { $0.id == id }) else { return [] }
        return TestRowMenu.items(row: row.title, hasReport: session.lastTestReportIndex != nil,
                                 hasSource: testing.location(ofRow: id) != nil || id.hasPrefix("target:"),
                                 canExclude: session.canExclude(list)).map { item in
            var item = item
            // Nothing starts while a build or run is busy.
            if [.run, .runWithoutBuilding, .runRepeatedly, .runRepeatedlyWithoutBuilding].contains(item.command), isBusy { item.isEnabled = false }
            return item
        }
    }

    /// One row menu command on row `id`.
    public func performTestRowCommand(_ c: TestRowCommand, row id: String) {
        let list = testing.tests(forRow: id)
        guard !list.isEmpty else { return }
        let only = id == "tests:root" ? [] : list
        switch c {
        case .run: Task { await runTests(only) }
        case .runWithoutBuilding: Task { await runTests(only, withoutBuilding: true) }
        case .runRepeatedly, .runRepeatedlyWithoutBuilding:
            let title = testing.rows.first { $0.id == id }?.title ?? "Tests"
            testing.repetitionRequest = .init(row: id, title: title, withoutBuilding: c == .runRepeatedlyWithoutBuilding)
        case .copyLink:
            if let link = session.testLink(list) { ShellPasteboard.copy(link) }
        case .exclude:
            session.excludeTests(list, wholeTarget: id.hasPrefix("target:"))
        case .jumpToReport:
            guard let i = session.lastTestReportIndex else { return }
            navigator = .reports
            isNavigatorShown = true
            testing.selectReport("report:\(i)/Tests")
        case .revealInProjectNavigator:
            let loc = testing.location(ofRow: id) ?? list.first.map { ($0.file, $0.line) }
            guard let loc else { return }
            open(loc.file, line: loc.line)
            revealInProjectNavigator()
        case .profile, .help: break
        }
    }

    /// The Run Repeatedly sheet's Run: the iterations of its row's tests.
    public func runRepeatedly(_ request: TestShellModel.RepetitionRequest) async {
        testing.repetitionRequest = nil
        let list = testing.tests(forRow: request.row)
        guard !list.isEmpty, saveAllBeforeBuilding() else { return }
        let only = request.row == "tests:root" ? [] : list
        isDebugAreaShown = true
        debugPane = .buildLog
        testing.noteRunning(only)
        await session.runTestsRepeatedly(only: only, repetition: request.repetition, withoutBuilding: request.withoutBuilding)
        testing.noteFinished()
    }
}
