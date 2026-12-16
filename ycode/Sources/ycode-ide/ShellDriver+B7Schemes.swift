import Foundation
import SwiftUI
import YcodeBuild
import YcodeIDECore
import YcodeIDEShell

// YCODE_IDE_B7SCHEMES=<prefix>: beta 7's scheme and test walk (B7-SCHEMES,
// L-155, P-114 – P-119), with a project open:
//
//   1. Edit Scheme… from the scheme chooser: the sheet on each action and
//      tab (P-114, P-115)
//   2. Manage Schemes… from the sheet (P-116); Close
//   3. the Test navigator's row menu (P-117) and Run Repeatedly's sheet
//
// Each state writes <prefix>-<state>.png; each step prints
// "b7schemes <state>: …" with the frames the IDE reports.
extension ShellDriver {
    #if os(Linux)
    static func b7SchemesWalk(_ app: ShellAppModel, prefix: String) async {
        // Without a project: make the reference's kind (an iOS app named
        // Parity with XCTest targets, no scheme files) next to the shots.
        if app.workspace == nil {
            let dir = URL(fileURLWithPath: prefix).deletingLastPathComponent().appendingPathComponent("b7schemes-project")
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var o = ProjectOptions()
            o.productName = "Parity"
            o.organizationIdentifier = "org.ycode.tests"
            o.testing = .xctest
            o.setStorage(.none)
            if let url = try? ProjectTemplate.app.create(platform: "iOS", options: o, in: dir) { _ = app.open(path: url.path) }
            await pause(1.5)
        }
        guard let w = app.workspace else {
            say("b7schemes: no project")
            return
        }
        func shot(_ state: String) async {
            await pause(0.6)
            say("b7schemes \(state): " + OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png"))
        }
        func frames(_ names: [String]) -> String {
            names.map { n in frame(n).map { String(format: "%@ %.0f,%.0f %.0fx%.0f", n, $0.minX, $0.minY, $0.width, $0.height) } ?? "\(n) none" }
                .joined(separator: "; ")
        }
        await shot("workspace")

        // 1. Edit Scheme… from the chooser.
        _ = await click("tb scheme")
        await pause(0.6)
        let rows = w.popovers.list.rows
        say("b7schemes chooser: \(rows.map(\.title))")
        if let i = rows.firstIndex(where: { SchemeChooser.command($0) == .edit }) {
            say("b7schemes chooser-edit: " + frames(["chooser row \(i)", "tb scheme"]))
            await shot("chooser")
            _ = await click("chooser row \(i)")
        }
        await pause(0.8)
        if w.schemeSheets.editor == nil {
            say("b7schemes editor: the chooser row did not open it; opening directly")
            w.popovers.closeChooser()
            _ = w.showSchemeEditor()
            await pause(0.8)
        }
        guard let e = w.schemeSheets.editor else {
            say("b7schemes editor: closed")
            return
        }
        say("b7schemes editor: \(e.scheme.name) " + frames(["scheme editor sheet", "scheme editor tabs", "scheme editor close"]))
        for (a, info) in e.actions.enumerated() {
            let tabs = SchemeEditorSpec.tabs(forAction: a)
            for t in 0..<max(1, tabs.count) {
                e.select(action: a, tab: t)
                let name = info.title.lowercased() + (tabs.isEmpty ? "" : "-" + tabs[t].lowercased())
                say("b7schemes \(name): \(e.subtitle(a)) rows \(e.rows.map(\.label).filter { !$0.isEmpty })")
                await shot("editor-\(name)")
            }
        }
        // "+" under Arguments: a row in editing; a second "+" keeps it and
        // adds the next one; the first Escape ends the edit only.
        e.select(action: 1, tab: 1)
        e.addListRow("arguments")
        e.updateListEdit("-first")
        await pause(0.4)
        await shot("editor-run-arguments-editing")
        e.addListRow("arguments")
        await pause(0.4)
        await shot("editor-run-arguments-second")
        OpenViewsAutomation.press(.escape)
        await pause(0.4)
        say("b7schemes lists: \(e.listRows("arguments").map(\.fields)) editing \(e.listEdit == nil ? "ended" : "on") "
            + "editor \(w.schemeSheets.editor == nil ? "closed" : "open")")

        // 2. Manage Schemes… from the sheet.
        _ = await click("scheme editor manage")
        await pause(0.6)
        say("b7schemes manage: \(w.schemeSheets.manage?.rows.map(\.name) ?? []) "
            + frames(["manage schemes sheet", "manage schemes filter", "manage schemes close"]))
        await shot("manage-schemes")
        if let m = w.schemeSheets.manage {
            say("b7schemes manage-actions: " + ManageSchemesModel.Action.allCases.map { "\($0.rawValue)=\(m.isEnabled($0) ? "on" : "off")" }.joined(separator: " "))
        }
        _ = await click("manage schemes actions")
        await pause(0.5)
        await shot("manage-schemes-actions")
        OpenViewsAutomation.press(.escape)
        await pause(0.3)
        _ = await click("manage schemes close")
        await pause(0.5)
        say("b7schemes manage-closed: manage \(w.schemeSheets.manage == nil ? "closed" : "open") editor \(w.schemeSheets.editor == nil ? "closed" : "open")")
        // Escape now closes the sheet, as Close does.
        OpenViewsAutomation.press(.escape)
        await pause(0.5)
        say("b7schemes escape-close: editor \(w.schemeSheets.editor == nil ? "closed" : "open")")
        w.schemeSheets.editor?.close()
        await pause(0.4)

        // 3. The Test navigator's row menu and Run Repeatedly.
        w.navigator = .tests
        w.isNavigatorShown = true
        w.testing.discover()
        await w.testing.discovered()
        await pause(0.6)
        if let leaf = w.testing.rows.first(where: { $0.id.hasPrefix("test:") }) {
            w.testing.select(leaf.id)
            say("b7schemes row-menu: \(w.testRowMenu(leaf.id).map { $0.isSeparator ? "—" : $0.title })")
            if let f = frame("test row \(leaf.title)") {
                let p = CGPoint(x: f.minX + 40, y: f.midY)
                OpenViewsAutomation.move(to: p)
                await pause(0.3)
                await OpenViewsAutomation.click(at: p, button: 3)
                await pause(0.5)
            }
            await shot("test-row-menu")
            OpenViewsAutomation.press(.escape)
            await pause(0.3)
            w.performTestRowCommand(.runRepeatedly, row: leaf.id)
            await pause(0.5)
            say("b7schemes repetition: \(w.testing.repetitionRequest?.sheetTitle ?? "none") " + frames(["repetition sheet", "repetition run"]))
            await shot("run-repeatedly")
            _ = await click("repetition cancel")
        }
        say("b7schemes navigator: \(w.testing.rows.first.map { "\($0.title) \($0.detail ?? "")" } ?? "none")")
        await shot("test-navigator")

        // 4. A test run's report (P-119): a recorded run with one passing
        // and one failing test opens on Failed Tests.
        var r = BuildReport(title: "Test Parity", date: Date(), succeeded: false, log: [], errorCount: 1, warningCount: 0)
        r.context.action = "Test"
        r.context.scheme = "Parity"
        r.context.plan = "Parity (Autocreated)"
        r.context.tests = [TestOutcome(suite: "ParityTests", name: "testAdds", status: .passed, duration: 0.0008),
                           TestOutcome(suite: "ParityTests", name: "testRounds", status: .failed,
                                       failures: [Diagnostic(severity: .error, message: "XCTAssertEqual failed: (\"2\") is not equal to (\"3\")",
                                                             location: .init(file: "ParityTests.swift", line: 18))],
                                       duration: 0.0011)]
        w.session.recordReport(r)
        await pause(0.5)
        w.navigator = .reports
        w.testing.selectReport("report:0/Tests")
        await pause(0.6)
        say("b7schemes report: \(TestReportModel.title(r)) " + frames(["test report filter 0", "test report text filter", "test report row testRounds()", "test report row testAdds()"]))
        await shot("test-report")
    }
    #else
    static func b7SchemesWalk(_ app: ShellAppModel, prefix: String) async {}
    #endif
}
