import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7F15DEBUGSCM=<prefix>: the B7-F15-DEBUGSCM items
// (`docs/beta7/b7-f15-debugscm.md`) on the Linux IDE. Open a package that
// is a git repository whose YCODE_IDE_DEBUG_FILE (main.swift) has commits
// with short and long messages, and whose YCODE_IDE_DEBUG_LINE follows a
// struct variable `origin` (and starts threads):
//
//   history               item 5: the History inspector, messages wrapped
//   debug-navigator       items 1, 2, 6: every thread at the first stop,
//                         expanded, the filter field empty
//   collapsed-after-step  item 6: a thread collapsed by the user stays
//                         collapsed after Step Over
//   condition-completion  item 4: the editor opened at the stop offers the
//                         frame's variables as the letters are typed
//   datatip               item 3: the struct's summary next to the triangle
//
// Each state writes <prefix>-<state>.png.
#if os(Linux)
extension ShellDriver {
    static func b7F15DebugSCMWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else { say("f15: no workspace"); return }
        let d = w.debug
        func shot(_ state: String, settle: Double = 0.8, popups: Bool = false) async {
            await pause(settle)
            let path = "\(prefix)-\(state).png"
            say("f15 \(state): " + (popups ? OpenViewsAutomation.screenshotWithPopups(0, to: path) : OpenViewsAutomation.screenshot(0, to: path)))
        }
        let name = env["YCODE_IDE_DEBUG_FILE"] ?? "main.swift"
        let line = Int(env["YCODE_IDE_DEBUG_LINE"] ?? "") ?? 9
        guard let file = w.root.allFiles.first(where: { $0.name == name }), let path = file.path else { say("f15: no file \(name)"); return }
        w.showNavigator(.project)
        w.open(path)
        await pause(2.0)

        // Item 5: the History inspector.
        w.isInspectorShown = true
        w.showInspector(.history)
        await w.sourceControl.idle()
        for _ in 0..<40 where w.sourceControl.fileHistory.isEmpty { await pause(0.1) }
        await pause(0.8)
        for c in w.sourceControl.fileHistory {
            say("f15 history \(c.shortHash): '\(c.subject)' frame=\(frame("history avatar \(c.shortHash)").map { "\($0)" } ?? "-")")
        }
        say("f15 history texts: " + OpenViewsAutomation.texts().map(\.text).filter { t in w.sourceControl.fileHistory.contains { $0.subject.hasPrefix(t) && t.count > 3 } }
            .joined(separator: " | "))
        await shot("history")
        w.isInspectorShown = false

        // Items 1 and 2: run to the breakpoint; every thread at the first
        // stop, the filter field empty.
        w.perform(.deleteAllBreakpoints)
        d.gutterClick(file: path, line: line)
        var firstStop: Int?
        w.session.observe { change in
            if change == .debugState, firstStop == nil, w.session.stoppedThread != nil, !w.session.threads.isEmpty { firstStop = w.session.threads.count }
        }
        w.perform(.run)
        let paused = await DebugEditingDriver.wait(300) { d.isPaused && !d.frames.isEmpty || (!w.isBusy && !d.isDebugging && w.activityText.contains("Failed")) }
        _ = await DebugEditingDriver.wait(5) { d.threadStacks.count > 1 }
        await pause(1.0)
        let threads = d.debugRows.filter { $0.kind == .thread }.map(\.title)
        say("f15 debug navigator: paused=\(paused) first stop=\(firstStop.map(String.init) ?? "-") threads now=\(threads.count) \(threads) "
            + "filter='\(w.filterText(ShellNavigator.debug.selectorIndex))'")
        say("f15 expanded: " + d.debugRows.filter { $0.kind == .thread }.map { "\($0.title)\($0.isExpanded ? "▾" : "▸")" }.joined(separator: ", "))
        await shot("debug-navigator")

        // Item 6: a collapsed thread stays collapsed across a step.
        if let other = d.debugRows.first(where: { $0.kind == .thread && $0.id.hasPrefix("thread:") && $0.id != "thread:\(d.stoppedThread ?? -1)" }) {
            d.setDebugRowExpanded(other.id, false)
            let stops = w.session.stopCount
            w.perform(.stepOver)
            _ = await DebugEditingDriver.wait(30) { w.session.stopCount > stops && d.isPaused }
            _ = await DebugEditingDriver.wait(5) { d.threadStacks.count > 1 }
            await pause(1.0)
            say("f15 after step: " + d.debugRows.filter { $0.kind == .thread }.map { "\($0.title)\($0.isExpanded ? "▾" : "▸")" }.joined(separator: ", "))
            await shot("collapsed-after-step")
            d.setDebugRowExpanded(other.id, true)
        }

        // Item 4: the editor opened at the stop offers the frame's names.
        say("f15 frame variables: \(d.variables.map(\.name))")
        if let g = b7GutterPoint(w, line: line) {
            await DebugEditingDriver.doubleClick(g)
            _ = await DebugEditingDriver.wait(3) { d.breakpointEditor != nil }
            await pause(0.4)
            if frame("breakpoint condition") != nil {
                await DebugEditingDriver.type(into: "breakpoint condition", "or")
                await pause(0.4)
                say("f15 condition completion: shown=\(d.conditionCompletion.isShown) names=\(d.conditionCompletion.visible) "
                    + "list=\(frame("condition completions").map { "\($0)" } ?? "-")")
                await shot("condition-completion", popups: true)
                d.editorCondition = ""
            }
            OpenViewsAutomation.press(.escape)
            await pause(0.4)
            if d.breakpointEditor != nil { d.closeBreakpointEditor() }
        }

        // Item 3: the struct's summary in the data tip.
        await tipsHover(w, "origin", plus: 2, prefix, "datatip")
        say("f15 datatip rows: \(d.dataTips.rows.map(\.text))")
        w.perform(.stop)
        await pause(1.0)
    }
}
#endif
