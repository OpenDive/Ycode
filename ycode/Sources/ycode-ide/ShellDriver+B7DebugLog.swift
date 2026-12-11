import Foundation
import SwiftUI
import YcodeBuild
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7DEBUGLOG=<prefix>: B7-DEBUG-LOG (1.0.0-beta.7, P-122) on the
// Linux IDE, as measured (`workflows-observed.md` §7). Open a workspace whose
// `YCODE_IDE_B7DEBUGLOG_FILE` (default `Sources/App/main.swift`) builds; the
// walk builds it and shows the build's Log page (Recent, All Issues: the
// summary row), picks All Messages, opens a transcript and types "Link" in
// the filter field; then writes an error and a warning into the file, builds
// again and shows the failed build's log (the target, step, task and message
// rows, the counters, the footer); in dark, then in light. The file is
// restored at the end.
//
//   succeeded-<a>    Recent + All Issues: one 42-pt summary row
//   messages-<a>     All Messages: Prepare build and every step
//   transcript-<a>   a step's transcript open in its bordered box
//   filtered-<a>     the filter field's text narrows the rows
//   failed-<a>       a failed build's tree and footer, the navigator's error image
//
// Each state writes <prefix>-<state>.png and prints a "b7log …" line with the
// rows as `BuildLogPage.text` gives them.
extension ShellDriver {
    #if os(Linux)
    static func b7DebugLogWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else { say("b7log: no workspace"); return }
        let t = w.testing
        let model = w.session.model
        let dir = model.kind == .package ? model.url : model.url.deletingLastPathComponent()
        let file = dir.appendingPathComponent(env["YCODE_IDE_B7DEBUGLOG_FILE"] ?? "Sources/App/main.swift")
        let original = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        defer { try? original.write(to: file, atomically: true, encoding: .utf8) }
        func shot(_ state: String) async {
            await pause(0.6)
            say("b7log \(state): " + OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png"))
        }
        func frame(_ name: String) -> CGRect? {
            let all = OpenViewsAutomation.identifiedFrames()
            return all[name] ?? all[name.replacingOccurrences(of: " ", with: "_")]
        }
        func clickTarget(_ name: String) async -> Bool {
            guard let f = frame(name) else { say("b7log: no \(name)"); return false }
            await OpenViewsAutomation.click(at: CGPoint(x: f.midX, y: f.midY))
            await pause(0.3)
            return true
        }
        func build() async {
            w.perform(.build)
            await pause(0.5)
            for _ in 0..<2400 where w.isBusy { await pause(0.25) }
            await pause(0.5)
            for _ in 0..<40 where w.notifier.bezel != nil { await pause(0.1) }
        }
        // Shows the newest build's Log page; prints its rows.
        func showLog(_ state: String) async {
            w.showNavigator(.reports)
            await pause(0.4)
            guard let row = t.reportRows.first(where: { $0.id.hasPrefix("report:") }) else { say("b7log: no report row"); return }
            t.selectReport(row.id)
            await pause(0.4)
            if let r = t.report {
                say("b7log \(state) page=\(t.shownReport?.page ?? "-") succeeded=\(r.succeeded) title=\(w.windowTitle) jump=\(BuildLogChrome.jumpBar(r))")
                say("b7log \(state) navigator: \(t.reportRows.filter { $0.id.hasPrefix("report:") }.map { "\($0.title) \($0.detail ?? "") \($0.trailingSymbol ?? "-")" })")
                for line in BuildLogPage.text(BuildLogPage().rows(r)) { say("b7log   \(line)") }
            }
        }
        for dark in [true, false] {
            let a = dark ? "dark" : "light"
            Preferences.shared.appearance = dark ? .dark : .light
            try? original.write(to: file, atomically: true, encoding: .utf8)
            await build()
            await showLog("succeeded-\(a)")
            // (OpenViews exports no frame for a container's identifier: the
            // filter's target is its magnifier, which the click below uses.)
            say("b7log filter: \(frame("build log filter").map { "\($0)" } ?? "none")")
            await shot("succeeded-\(a)")
            // All Messages: Prepare build and every step.
            _ = await clickTarget("build log messages All Messages")
            await shot("messages-\(a)")
            // The first step with a transcript: its button opens the box.
            var all = BuildLogPage()
            all.messages = .all
            if let r = t.report, let step = all.rows(r).first(where: { $0.hasTranscript }) {
                if await clickTarget("build log transcript \(step.title)") {
                    say("b7log transcript box: \(frame("build log transcript box").map { "\($0)" } ?? "none")")
                }
            }
            await shot("transcript-\(a)")
            // Into the field's text (right of its magnifier), then "Link".
            if let f = frame("build log filter") {
                await OpenViewsAutomation.click(at: CGPoint(x: f.minX + 40, y: f.midY))
                await pause(0.4)
                OpenViewsAutomation.type("Link")
                await pause(0.5)
            }
            await shot("filtered-\(a)")
            try? (original + "\nfunc unusedWarning() { var v = 1 }\nlet broken: Int = missingName\n").write(to: file, atomically: true, encoding: .utf8)
            await build()
            await showLog("failed-\(a)")
            say("b7log summary: \(frame("build log summary").map { "\($0)" } ?? "none")")
            await shot("failed-\(a)")
        }
        Preferences.shared.appearance = .dark
    }
    #endif
}
