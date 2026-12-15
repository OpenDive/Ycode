import Foundation
import SwiftUI
import YcodeBuild
import YcodeIDECore
import YcodeIDEShell

// YCODE_IDE_B7F14TESTS=<prefix>: B7-F14-TESTS (docs/beta7/b7-f14-tests.md)
// with a project or package open whose tests include a failing one:
//
//   1. Product ▸ Test (Ctrl+U), to the end
//   2. the Issue navigator: the failure under its test target, grouped by
//      file, with the assertion's message
//   3. the failing file at the failing line: the red test-failure band
//   4. the report's Insights page: "Ran for …", the results card, the
//      72-point ring, each destination once
//
// Each state writes <prefix>-<state>.png; each step prints
// "b7f14tests <state>: …".
extension ShellDriver {
    #if os(Linux)
    static func b7F14TestsWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else {
            say("b7f14tests: no workspace")
            return
        }
        func shot(_ state: String) async {
            await pause(0.6)
            say("b7f14tests \(state): " + OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png"))
        }
        func frame(_ name: String) -> String {
            guard let f = OpenViewsAutomation.identifiedFrames(0)[name] ?? OpenViewsAutomation.identifiedFrames(1)[name] else { return "none" }
            return String(format: "%.0f×%.0f at %.0f,%.0f", f.width, f.height, f.minX, f.minY)
        }
        // 1. Ctrl+U.
        let started = Date()
        OpenViewsAutomation.press(.character("u"), modifiers: [.control])
        await pause(2)
        while w.session.isBusy, Date().timeIntervalSince(started) < 900 { await pause(2) }
        say(String(format: "b7f14tests ran in %.0f s: %d failing; activity %@", Date().timeIntervalSince(started),
                   w.session.failedTestCount, String(describing: w.session.activity)))

        // 2. The Issue navigator.
        w.showNavigator(.issues)
        await pause(0.8)
        say("b7f14tests issues: " + w.issueGroups.map { "\($0.title) \($0.countText) \($0.issues.map(\.message))" }.joined(separator: " | "))
        let failure = w.session.displayedIssues.first { w.session.testFailureMessages.contains($0.message) }
        say("b7f14tests failure: \(failure.map { "\($0.location?.file ?? "-"):\($0.location?.line ?? 0) \($0.message)" } ?? "none")")
        await shot("issues")

        // 3. The failing line.
        if let f = failure, let loc = f.location {
            w.open(loc.file, line: loc.line)
            await pause(1)
            say("b7f14tests editor: " + w.editorIssues.sorted { $0.key < $1.key }
                .map { "line \($0.key) error \($0.value.isError) test \($0.value.isTestFailure) \($0.value.message)" }.joined(separator: " | "))
            await shot("editor")
        }

        // 4. Insights.
        if let i = w.session.lastTestReportIndex {
            w.showNavigator(.reports)
            w.testing.selectReport("report:\(i)/Insights")
            await pause(1)
            say("b7f14tests insights: \(TestReportModel.summary(w.session.reports[i]).ranFor); ring \(frame("test insights ring")); card \(frame("test insights card"))")
            say("b7f14tests destinations: " + TestReportModel.summary(w.session.reports[i]).configurations.map(\.name).joined(separator: " | "))
            await shot("insights")
        }
    }
    #endif
}
