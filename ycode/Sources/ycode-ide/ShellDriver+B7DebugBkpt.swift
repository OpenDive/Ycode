import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7DEBUGBKPT=<prefix>  the breakpoint menu, the edit popover and
//                                 the Debug navigator (P-125, P-126, P-128)
//                                 with the pointer and keys, on a package
//                                 whose YCODE_IDE_DEBUG_FILE (main.swift) has
//                                 a statement at YCODE_IDE_DEBUG_LINE and
//                                 the next line, and starts threads before it:
//                                 1. two breakpoints; the gutter's context menu;
//                                 2. Edit Breakpoint… from it: the popover below
//                                    the line at the arrow; Name, the stepper;
//                                    Tab four times; Escape (frames to close);
//                                 3. a double-click on the breakpoint (L-079);
//                                 4. the Breakpoint navigator's row menu and
//                                    its "+" menu;
//                                 5. Run: the Debug navigator at the pause
//                                    (threads, compressed frames, gauges), the
//                                    View Process pop-up.
//                                 Writes <prefix>-<state>.png after each.

#if os(Linux)
extension ShellDriver {
    static func b7DebugBkptWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else { say("b7bkpt: no workspace"); return }
        let d = w.debug
        let name = env["YCODE_IDE_DEBUG_FILE"] ?? "main.swift"
        let line = Int(env["YCODE_IDE_DEBUG_LINE"] ?? "") ?? 9
        guard let file = w.root.allFiles.first(where: { $0.name == name }), let path = file.path else {
            say("b7bkpt: no file \(name)")
            return
        }
        func shot(_ state: String, popups: Bool = false) async {
            await pause(0.8)
            let out = popups ? OpenViewsAutomation.screenshotWithPopups(to: "\(prefix)-\(state).png")
                             : OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png")
            say("b7bkpt \(state): " + out)
        }
        w.isInspectorShown = false
        w.perform(.deleteAllBreakpoints)
        w.open(path)
        await pause(2.0)

        // 1. Two breakpoints; the gutter's context menu.
        guard let g = b7GutterPoint(w, line: line), let g2 = b7GutterPoint(w, line: line + 1) else {
            say("b7bkpt: no source editor")
            return
        }
        for p in [g, g2] {
            await OpenViewsAutomation.click(at: p)
            await pause(0.6)
        }
        say("b7bkpt: breakpoints \(d.breakpoints.all.map(\.line))")
        await DebugEditingDriver.rightClick(g)
        let gutterMenu = OpenViewsAutomation.texts().filter(\.inPopup).map(\.text)
        say("b7bkpt: gutter menu \(gutterMenu)")
        await shot("1-gutter-menu", popups: true)

        // 2. Edit Breakpoint…: below the line, at the arrow.
        await clickText("Edit Breakpoint…", inPopup: true)
        _ = await DebugEditingDriver.wait(5) { d.breakpointEditor != nil }
        await pause(0.5)
        if let field = frame("breakpoint name"), let a = d.breakpointEditor?.anchor {
            say("b7bkpt: popover name field=\(field) anchor=\(a) below=\(field.minY >= a.maxY) arrowX=\(a.midX)")
        } else {
            say("b7bkpt: popover not found editor=\(d.breakpointEditor != nil)")
        }
        say("b7bkpt: header '\(d.editorHeaderTitle)'")
        // Type only into the popover (never into the source).
        guard frame("breakpoint name") != nil else {
            say("b7bkpt: no popover, stopping")
            return
        }
        await DebugEditingDriver.type(into: "breakpoint name", "loop_end")
        if let st = frame("breakpoint ignore stepper") {   // the stepper's upper half
            await OpenViewsAutomation.click(at: CGPoint(x: st.midX, y: st.minY + st.height / 4))
            await pause(0.35)
        }
        say("b7bkpt: name='\(d.editorName)' ignore=\(d.editorIgnoreCount)")
        await shot("2-popover")
        // Tab: which field has the keyboard after each press.
        await click("breakpoint ignore")
        var order: [String] = [focusedField()]
        for _ in 0..<4 {
            OpenViewsAutomation.press(.tab)
            await pause(0.3)
            order.append(focusedField())
        }
        say("b7bkpt: tab order \(order)")
        // Escape: the frames until the card is gone.
        let before = OpenViewsAutomation.presentedFrames()
        OpenViewsAutomation.press(.escape)
        var frames = 0
        while frame("breakpoint editor") != nil, frames < 60 {
            await pause(1.0 / 60)
            frames = OpenViewsAutomation.presentedFrames() - before
        }
        say("b7bkpt: closed after \(frames) frame(s) editor=\(d.breakpointEditor != nil)")

        // 3. L-079: a double-click on the breakpoint opens the popover.
        await DebugEditingDriver.doubleClick(g)
        let opened = await DebugEditingDriver.wait(3) { d.breakpointEditor != nil }
        say("b7bkpt: double-click opens=\(opened) enabled=\(d.breakpoints.breakpoint(file: path, line: line)?.isEnabled ?? false)")
        OpenViewsAutomation.press(.escape)
        await pause(0.4)

        // 4. The Breakpoint navigator's row menu and "+" menu.
        w.perform(.showBreakpointNavigator)
        await pause(0.6)
        if let row = d.breakpointRows.first(where: { $0.location?.line == line }) {
            await DebugEditingDriver.rightClick(target: "row \(row.title)")
            say("b7bkpt: row '\(row.title)' menu \(OpenViewsAutomation.texts().filter(\.inPopup).map(\.text))")
            await shot("4-row-menu", popups: true)
            OpenViewsAutomation.press(.escape)
            await pause(0.4)
        } else {
            say("b7bkpt: no breakpoint row")
        }
        await click("navigator add")
        say("b7bkpt: + menu \(OpenViewsAutomation.texts().filter(\.inPopup).map(\.text))")
        await shot("4-plus-menu", popups: true)
        OpenViewsAutomation.press(.escape)
        await pause(0.4)

        // 5. Run to the first pause: the Debug navigator.
        let paused = await DebugEditingDriver.runAndWait(w, paused: true)
        await pause(1.5)
        let rows = d.debugRows
        say("b7bkpt: paused=\(paused) threads=\(rows.filter { $0.kind == .thread }.count) frames=\(rows.filter { $0.kind == .frame }.map(\.title)) "
            + "selected=\(d.debugSelection ?? "-") gauges=\(rows.filter { $0.kind == .gauge }.map { "\($0.title)=\($0.trailing ?? "")@\($0.height ?? 0)" })")
        await shot("5-debug-navigator")
        await click("debug process view")
        say("b7bkpt: process view menu \(OpenViewsAutomation.texts().filter(\.inPopup).map(\.text))")
        await shot("5-process-view-menu", popups: true)
        OpenViewsAutomation.press(.escape)
        await pause(0.3)
        await click("debug gauges toggle")
        say("b7bkpt: gauges after toggle=\(d.debugRows.filter { $0.kind == .gauge }.count)")
        await shot("5-gauges-hidden")
        await click("debug gauges toggle")
        await DebugEditingDriver.stop(w)
        say("b7bkpt: done")
    }

    /// The middle of a line's breakpoint tag, from the geometry the gutter
    /// draws with (`DebugGutter.anchor`).
    static func b7GutterPoint(_ w: WorkspaceShellModel, line: Int) -> CGPoint? {
        guard let editor = w.editor else { return nil }
        let c = SourceEditorController.of(editor)
        let a = DebugGutter.anchor(c, line: line)
        say("b7bkpt: line \(line) arrow tip at \(a.midX), \(a.midY); origin \(c.windowOrigin) source \(frame("source").map { "\($0)" } ?? "-") "
            + "top \(c.top) lh \(c.lineHeight) lineTop \(c.lineTop(line - 1)) inset \(SourceEditorController.topInset)")
        return CGPoint(x: a.midX - 12, y: a.midY)
    }

    /// The popover's field that has the keyboard: the text field under
    /// the text input's area, else "other" (the Add Action button).
    static func focusedField() -> String {
        let input = OpenViewsAutomation.textInput()
        guard input.active, let area = input.area else { return "other" }
        let frames = OpenViewsAutomation.identifiedFrames()
        for (target, name) in [("breakpoint name", "name"), ("breakpoint condition", "condition"), ("breakpoint ignore", "ignore")] {
            if let f = frames[target], f.insetBy(dx: -2, dy: -2).intersects(area) { return name }
        }
        return "text@\(area)"
    }
}
#endif
