import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7DEBUGGAUGE=<prefix>  P-130's Linux halves (B7-DEBUG-GAUGE):
//   1. with a workspace: a breakpoint at YCODE_IDE_DEBUG_LINE of
//      YCODE_IDE_DEBUG_FILE (main.swift), Run, then Debug ▸ Debug Workflow ▸
//      Always Show Disassembly: the disassembly in the source editor itself
//      (L-171); off again: the source; Stop;
//   2. YCODE_IDE_GAUGE_TRACE=<file.gaugetrace>: the trace in the Gauge
//      window (L-158): the call tree, a row clicked, the Flame Graph, Source
//      and a time range.
//   3. YCODE_IDE_GAUGE_PROFILE=1 (with a workspace): Product ▸ Profile on
//      My Computer, the recorded trace in the window.
//   Writes <prefix>-<state>.png after each and prints "gauge: …" lines.

#if os(Linux)
extension ShellDriver {
    static func b7DebugGaugeWalk(_ app: ShellAppModel, prefix: String) async {
        if let w = app.workspace { await b7DisassemblyWalk(w, prefix: prefix) }
        if let trace = env["YCODE_IDE_GAUGE_TRACE"] { await b7GaugeWalk(app, trace: trace, prefix: prefix) }
        if env["YCODE_IDE_GAUGE_PROFILE"] == "1", app.workspace != nil { await b7ProfileWalk(app, prefix: prefix) }
    }

    /// Product ▸ Profile on My Computer: build, record under LinuxRecorder,
    /// the trace in the window.
    static func b7ProfileWalk(_ app: ShellAppModel, prefix: String) async {
        let g = app.gauge
        app.performMenuCoverage("profileProduct:", tag: 0)
        await pause(1.0)
        say("gauge: profiling recording=\(g.isRecording) target=\"\(g.targetText)\" time=\(g.timeText)")
        var phase = "recording"
        for _ in 0..<600 {
            switch g.core.phase {
            case .recording: phase = "recording"
            case .loaded: phase = "loaded"
            case .failed(let m): phase = "failed: \(m)"
            }
            if phase != "recording" { break }
            await pause(0.5)
        }
        say("gauge: profiled \(phase) title=\"\(g.title)\" rate=\"\(g.rateText)\" rows=\(g.treeRows.prefix(5).map(\.name))")
        guard let window = OpenViewsAutomation.windowIndex(sceneID: ShellAppModel.gaugeWindowID) else { return }
        await pause(1.0)
        say("gauge 9-profiled: " + OpenViewsAutomation.screenshot(window, to: "\(prefix)-9-profiled.png"))
    }

    static func b7DisassemblyWalk(_ w: WorkspaceShellModel, prefix: String) async {
        let d = w.debug
        let name = env["YCODE_IDE_DEBUG_FILE"] ?? "main.swift"
        let line = Int(env["YCODE_IDE_DEBUG_LINE"] ?? "") ?? 3
        guard let file = w.root.allFiles.first(where: { $0.name == name }), let path = file.path else {
            say("gauge: no file \(name)")
            return
        }
        func shot(_ state: String) async {
            await pause(0.8)
            say("gauge \(state): " + OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png"))
        }
        w.isInspectorShown = false
        w.perform(.deleteAllBreakpoints)
        w.open(path)
        await pause(1.0)
        d.gutterClick(file: path, line: line)
        let stopped = await DebugEditingDriver.runAndWait(w, paused: true)
        say("gauge: stopped=\(stopped) frames=\(d.frames.map(\.name).prefix(3))")
        guard stopped else { return }
        w.perform(.toggleAlwaysShowDisassembly)
        _ = await DebugEditingDriver.wait(10) { d.showsDisassembly }
        await pause(1.0)
        let tab = w.editorTabs.tabs.indices.contains(w.editorTabs.selected) ? w.editorTabDescriptor(w.editorTabs.tabs[w.editorTabs.selected]).title : "-"
        say("gauge: disassembly shown=\(d.showsDisassembly) lines=\(d.disassemblyLines.count) pc=\(d.disassemblyPCIndex.map { $0 + 1 } ?? 0) "
            + "title=\"\(d.disassemblyTitle)\" tab=\"\(tab)\" editor=\(frame("disassembly") != nil) jumpbar=\(frame("jump bar disassembly") != nil) "
            + "window document=\(w.editor?.name ?? "-") breakpoints=\(d.breakpoints.all.count)")
        await shot("1-disassembly")
        w.perform(.toggleAlwaysShowDisassembly)
        _ = await DebugEditingDriver.wait(10) { !d.showsDisassembly }
        await pause(0.8)
        say("gauge: source again shown=\(d.showsDisassembly) editor=\(w.editor?.name ?? "-") disassembly view=\(frame("disassembly") != nil)")
        await shot("2-source-again")
        await DebugEditingDriver.stop(w)
    }

    static func b7GaugeWalk(_ app: ShellAppModel, trace: String, prefix: String) async {
        let g = app.gauge
        let ok = app.openGaugeTrace(trace)
        await pause(2.0)
        guard let window = OpenViewsAutomation.windowIndex(sceneID: ShellAppModel.gaugeWindowID) else {
            say("gauge: no Gauge window (opened=\(ok))")
            return
        }
        func shot(_ state: String, popups: Bool = false) async {
            await pause(0.8)
            let path = "\(prefix)-\(state).png"
            say("gauge \(state): " + (popups ? OpenViewsAutomation.screenshotWithPopups(window, to: path) : OpenViewsAutomation.screenshot(window, to: path)))
        }
        func click(_ target: String) async -> Bool {
            guard let f = OpenViewsAutomation.identifiedFrames(window)[target] else { say("gauge: no target \(target)"); return false }
            await OpenViewsAutomation.click(at: CGPoint(x: f.midX, y: f.midY), window: window)
            await pause(0.5)
            return true
        }
        say("gauge: opened=\(ok) title=\"\(g.title)\" target=\"\(g.targetText)\" time=\(g.timeText) rate=\"\(g.rateText)\" rows=\(g.treeRows.prefix(4).map(\.name))")
        await shot("3-gauge-call-tree")
        // A row of the heaviest path, with the pointer.
        let row = min(2, max(0, g.treeRows.count - 1))
        if await click("gauge row \(row)") {
            say("gauge: selected \(g.core.selectedNode?.name ?? "-") summary=\"\(g.core.selectionSummary)\"")
        }
        await shot("4-gauge-selection")
        g.content = .flameGraph
        await shot("5-gauge-flame-graph")
        // The heaviest app function's source.
        if let app = g.treeRows.last(where: { $0.isApp && $0.isExpandable == false }) ?? g.treeRows.last(where: \.isApp) { g.openSource(app.id) }
        await pause(0.5)
        if case .lines(let header, let rows) = g.sourceContent { say("gauge: source \(header) lines=\(rows.count)") } else { say("gauge: source \(g.sourceContent)") }
        await shot("6-gauge-source")
        // A time range over the first half.
        g.content = .callTree
        g.selectRange(from: 0, to: 500, plotWidth: 1000)
        say("gauge: range status=\"\(g.statusText)\"")
        await shot("7-gauge-range")
        _ = await click("gauge options")
        await shot("8-gauge-options-menu", popups: true)
        OpenViewsAutomation.press(.escape)
    }
}
#endif
