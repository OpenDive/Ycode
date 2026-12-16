import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// P-046 (`reference-ui-6.md` §5.1; L-117, L-120): the Linux Issue
/// navigator's rows and filters, as the macOS IDE's.
@MainActor
@Suite struct B7IssueNavigatorShellTests {
    let file = "/p/Sources/App/Model.swift"

    func groups() -> [IssueGroupRow] {
        let i1 = IssueRow(id: "p#1", severity: .warning, message: "Update to recommended settings", file: nil, line: nil, column: nil, isStale: false)
        let i2 = IssueRow(id: "f#2", severity: .warning, message: "Variable was never mutated", file: file, line: 3, column: 1, isStale: false)
        return [IssueGroupRow(id: "project:Parity", title: "Parity", countText: "2 issues", issues: [i1],
                              files: [IssueFileRow(id: "project:Parity|" + file, title: "Model", issues: [i2])]),
                IssueGroupRow(id: "target:App", title: "App", countText: "1 issue", issues: [],
                              files: [IssueFileRow(id: "target:App|" + file, title: "Model", issues: [i2])])]
    }

    /// The group's own issues come before its files (L-117); the project row
    /// shows the Ycode mark, a target row the target glyph, file rows their
    /// language logo and are not bold (L-120); issues wrap to the setting.
    @Test func rowsMatchTheMacIDE() {
        let rows = OutlineRows.issues(groups(), collapsed: [], lineLimit: 3)
        #expect(rows.map(\.title) == ["Parity", "Update to recommended settings", "Model", "Variable was never mutated",
                                      "App", "Model", "Variable was never mutated"])
        #expect(rows.map(\.level) == [0, 1, 1, 2, 0, 1, 2])
        #expect(rows[0].icon == .ycodeMark && rows[0].isBold && rows[0].detail == "2 issues")
        #expect(rows[4].icon == nil && rows[4].symbol == IssueNavigatorRowIcons.targetSymbol)
        #expect(rows[2].icon == .logo("swift") && !rows[2].isBold && rows[2].isExpandable)
        #expect(rows[3].lineLimit == 3 && rows[1].lineLimit == 8)
        // ⌘' follows the navigator's order.
        #expect(IssueRows.flattened(groups()).map(\.id) == ["p#1", "f#2", "f#2"])
    }

    /// The options menu is the macOS IDE's; Deprecation filters, tokens set
    /// the placeholder, Clear Recents clears them.
    @Test func filterOptionsMenu() {
        var m = IssueNavigatorModel()
        #expect(m.menuEntries == [.header("Additional Filtering"), .item(title: "Deprecation", tag: 0, checked: false), .separator,
                                  .header("Add Filter"), .item(title: "Kind = Build", tag: 10, checked: false),
                                  .item(title: "≠ Deprecation", tag: 11, checked: false), .separator,
                                  .item(title: "Clear Recents", tag: 20, checked: false)])
        var ok = m.choose(tag: 0)
        #expect(ok && m.deprecationOnly)
        ok = m.choose(tag: 11)
        #expect(ok && m.filterPlaceholder == "≠ Deprecation")
        #expect(m.menuEntries.contains(.item(title: "≠ Deprecation", tag: 11, checked: true)))
        let dep = Diagnostic(severity: .warning, message: "'x' was deprecated in macOS 14")
        let other = Diagnostic(severity: .error, message: "Cannot find 'y' in scope")
        #expect(m.entries(fresh: [dep, other]).isEmpty)   // Deprecation only, then ≠ Deprecation
        ok = m.choose(tag: 20)
        #expect(ok && m.tokens.isEmpty && m.filterPlaceholder == "Filter")
        #expect(m.entries(fresh: [dep, other]).map(\.diagnostic) == [dep])
        ok = m.choose(tag: 99)
        #expect(!ok)
    }

    /// workflows-observed.md §9: no "+" (the wider filter), the field's
    /// help and toggles, three lines a message, Clear Recents disabled
    /// without recents.
    @Test func barAndMenuAsMeasured() {
        let spec = NavigatorBars.specs[4]
        #expect(spec.left == .none)
        #expect(spec.filterHelp == "Show issues with matching name")
        #expect(spec.toggles.map(\.title) == ["Show only latest issues", "Only errors"])
        #expect(spec.toggles.map(\.toolTip) == ["Show only issues from open documents and recently built sources", "Show only errors"])
        #expect(Preferences(defaults: UserDefaults(suiteName: "b7-issues-\(UUID().uuidString)")!).issueNavigatorDetail == 3)
        var m = IssueNavigatorModel()
        #expect(!m.isEnabled(tag: 20) && m.isEnabled(tag: 0))
        _ = m.choose(tag: 10)
        #expect(m.isEnabled(tag: 20))
    }

    /// The field's toggles filter on Linux too: Show only errors.
    @Test func togglesFilterTheNavigator() async throws {
        let pkg = try TempPackage(error: true)
        defer { pkg.remove() }
        let main = pkg.path("Sources/Demo/main.swift"), greeting = pkg.path("Sources/DemoCore/Greeting.swift")
        let engine = ScriptedEngine(lines: ["error: build failed"], issues: [
            Diagnostic(severity: .error, message: "cannot find 'missing' in scope", location: .init(file: main, line: 2, column: 36)),
            Diagnostic(severity: .warning, message: "variable was never used", location: .init(file: greeting, line: 4, column: 5)),
        ])
        let m = try WorkspaceShellModel(url: pkg.url, engine: engine)
        _ = await m.build()
        #expect(m.allIssues.count == 2)
        let nav = ShellNavigator.issues.selectorIndex
        m.setFilterToggle(1, on: true, navigator: nav)
        #expect(m.allIssues.map(\.message) == ["Cannot find 'missing' in scope"])
        m.setFilterToggle(1, on: false, navigator: nav)
        // Recent only: no file opened in this window yet, so nothing with a file.
        m.setFilterToggle(0, on: true, navigator: nav)
        #expect(m.allIssues.isEmpty)
        m.open(main)
        m.setFilterToggle(0, on: true, navigator: nav)
        #expect(m.allIssues.map(\.message) == ["Cannot find 'missing' in scope"])
        m.setFilterToggle(0, on: false, navigator: nav)
        m.chooseIssueFilter(tag: 0)
        #expect(m.allIssues.isEmpty && m.issueFilterMenu.contains(.item(title: "Deprecation", tag: 0, checked: true)))
    }
}
