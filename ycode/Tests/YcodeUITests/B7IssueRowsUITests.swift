import AppKit
import Testing
import YcodeBuild
@testable import YcodeIDECore
@testable import YcodeUI

/// P-046 (`reference-ui-6.md` §5.1): the Issue navigator's project row
/// shows the project's icon, target rows the target glyph, file rows their
/// file-type icon in the Project navigator's tint.
@MainActor
@Suite struct B7IssueRowsUITests {
    @Test func rowIcons() {
        let nav = NavigatorAreaController()
        _ = nav.view
        nav.workspaceName = "Parity"
        nav.issueGrouping = { IssueGrouping(projectName: "Parity", targetOrder: ["App"]) { $0.hasSuffix("Model.swift") ? ["App"] : [] } }
        nav.select(4)
        nav.setIssues([Diagnostic(severity: .warning, message: "Update to recommended settings"),
                       Diagnostic(severity: .warning, message: "Variable 'x' was never mutated", location: .init(file: "/p/Model.swift", line: 3))])
        let roots = nav.roots[4]
        #expect(roots.map(\.title) == ["Parity", "App"])
        #expect(roots[0].rowIcon == .ycodeMark && roots[0].detail == "1 issue")
        #expect(roots[1].rowIcon == nil && roots[1].symbol == IssueNavigatorRowIcons.targetSymbol)
        let file = roots[1].children.first
        #expect(file?.title == "Model" && file?.rowIcon == .logo("swift") && file?.tint != nil)
        #expect(file?.children.first?.title == "Variable 'x' was never mutated")
        // The options menu is the shared model's.
        nav.chooseIssueFilter(tag: 10)
        #expect(nav.issueModel.filterPlaceholder == "Kind = Build")
    }
}
