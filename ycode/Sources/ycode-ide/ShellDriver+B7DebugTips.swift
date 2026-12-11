import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7TIPS=<prefix>: P-124's data tips (B7-DEBUG-TIPS, beta 7) on
// the Linux IDE, with the pointer, on a package whose YCODE_IDE_DEBUG_FILE
// (main.swift) has, at YCODE_IDE_DEBUG_LINE, a line inside
// `report(_ value: Int, stats: inout Stats)` after `let doubled = value * 2`
// (the walk's breakpoint), `stats` having `total` and `round`:
//
//   scalar-<dark|light>     the pointer resting on `value`: its tip
//   aggregate-<dark|light>  on `stats`: its tip, then the triangle clicked
//   expanded-<dark|light>   `stats` expanded: total and round under it
//
// Each state writes <prefix>-<state>.png and prints a "tips …" line with
// the rows and when the tip first showed and became opaque (from the
// pointer's arrival; the reference, `specs/ide/workflows-observed.md` §8:
// the first change at +535–547 ms, fully shown at +752 ms), whether the
// word's dashed outline is up, and the popover's edge (below the word).
extension ShellDriver {
    static func b7DebugTipsWalk(_ app: ShellAppModel, prefix: String) async {
        #if os(Linux)
        if env["YCODE_IDE_B7FIX"] != nil { return await b7FixDebugWalk(app, prefix: prefix) }   // ShellDriver+B7FixDebug.swift
        guard let w = app.workspace else { say("tips: no workspace"); return }
        let name = env["YCODE_IDE_DEBUG_FILE"] ?? "main.swift"
        let line = Int(env["YCODE_IDE_DEBUG_LINE"] ?? "") ?? 9
        guard let file = w.root.allFiles.first(where: { $0.name == name }), let path = file.path else {
            say("tips: no file \(name)")
            return
        }
        w.isInspectorShown = false
        w.perform(.deleteAllBreakpoints)
        w.open(path)
        await pause(0.8)
        w.debug.gutterClick(file: path, line: line)
        var stopped = await DebugEditingDriver.runAndWait(w, paused: true)
        stopped = await DebugDriver.wait(15) { !w.debug.variables.isEmpty } && stopped
        say("tips: stopped=\(stopped) variables=\(w.debug.variables.map(\.name))")
        guard stopped else { OpenViewsAutomation.terminate(); return }
        w.open(path)
        await pause(1.0)
        for (look, appearance) in [("dark", Preferences.Appearance.dark), ("light", .light)] {
            Preferences.shared.appearance = appearance
            await pause(0.8)
            await tipsHover(w, "value * 2", plus: 1, prefix, "scalar-\(look)")
            await tipsHover(w, "stats.total +=", plus: 1, prefix, "aggregate-\(look)")
            await click("datatip disclosure stats")
            _ = await DebugDriver.wait(3) { w.debug.dataTips.rows.count > 1 }
            await pause(0.4)
            say("tips expanded-\(look): rows=\(w.debug.dataTips.rows.map(\.text)) "
                + OpenViewsAutomation.screenshot(to: "\(prefix)-expanded-\(look).png"))
            // Away from the word and the tip: it closes.
            if let source = frame("source") { OpenViewsAutomation.move(to: CGPoint(x: source.maxX - 40, y: source.maxY - 40)) }
            _ = await DebugDriver.wait(2) { !w.debug.dataTips.isPresented }
            say("tips closed-\(look): presented=\(w.debug.dataTips.isPresented) reason=\(String(describing: w.debug.dataTips.controller.lastCloseReason))")
        }
        Preferences.shared.appearance = .dark
        await DebugEditingDriver.stop(w)
        OpenViewsAutomation.terminate()
        #endif
    }

    #if os(Linux)
    /// Moves the pointer onto the `k`-th character of `needle` in the open
    /// file, samples the tip's opacity every few milliseconds for a second,
    /// and writes the shot.
    static func tipsHover(_ w: WorkspaceShellModel, _ needle: String, plus k: Int, _ prefix: String, _ state: String) async {
        guard let before = frame("source"), let editor = w.editor else { say("tips: no source editor"); return }
        // Off the text first, then read the editor's frame: after a menu
        // command (Product ▸ Run) the window's menu bar stays out until the
        // pointer's first move, which hides it and moves the editor up
        // (26 pt); a frame read before that move puts the pointer a line
        // and a half low (B7-FIX-DEBUG: the "lost" first hover).
        OpenViewsAutomation.move(to: CGPoint(x: before.maxX - 40, y: before.maxY - 40))
        await pause(0.3)
        guard let source = frame("source") else { say("tips: no source editor"); return }
        let c = SourceEditorController.of(editor)
        let r = (editor.buffer.text as NSString).range(of: needle)
        guard r.location != NSNotFound else { say("tips: no \(needle)"); return }
        let a = c.symbolAnchor(r.location + k)
        let start = Date()
        let on = CGPoint(x: source.minX + a.x + 3, y: source.minY + a.y + c.lineHeight / 2)
        OpenViewsAutomation.move(to: on)
        // A hand never rests at once: a second motion 1 pt on (the first
        // walk's first move into the window gave no hover).
        await pause(0.02)
        OpenViewsAutomation.move(to: CGPoint(x: on.x + 1, y: on.y))
        let tips = w.debug.dataTips
        var shown: Double?, opaque: Double?
        while Date().timeIntervalSince(start) < 1.3 {
            let t = Date().timeIntervalSince(start) * 1000
            if shown == nil, tips.isPresented { shown = t }
            if opaque == nil, tips.opacity >= 1 { opaque = t }
            await pause(0.004)
        }
        func ms(_ v: Double?) -> String { v.map { String(format: "%.0f", $0) } ?? "-" }
        // The outline is drawn around the word (`DataTipLayout.wordOutline`);
        // the popover below it.
        let outline = DataTipLayout.wordOutline(tips.wordRect), pop = frame("datatip popover")
        let below = pop.map { $0.minY >= source.minY + tips.wordRect.maxY } ?? false
        say("tips \(state): rows=\(tips.rows.map(\.text)) shown=+\(ms(shown)) opaque=+\(ms(opaque)) phase=\(tips.controller.phase) "
            + "outline=\(Int(outline.width))x\(Int(outline.height)) popover=\(pop.map { "\(Int($0.width))x\(Int($0.height))" } ?? "-") "
            + "below=\(below) closed=\(String(describing: tips.controller.lastCloseReason)) "
            + OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png"))
    }
    #endif
}
