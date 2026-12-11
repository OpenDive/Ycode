import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7DEBUGALIGN=<prefix>: P-125..P-129 aligned with
// `workflows-observed.md` §8, on a package whose YCODE_IDE_DEBUG_FILE
// (main.swift) has a statement at YCODE_IDE_DEBUG_LINE and the next line:
//   1. two breakpoints; the gutter's own menu;
//   2. Edit Breakpoint…: the popover, its first focus and Tab order; Escape;
//   3. the Breakpoint navigator's row menu and its upward "+" menu;
//   4. Run to the pause: the PC line and annotation, the debug bar, the
//      Debug navigator; the thread path menu; a console command (history);
//      Debug View Hierarchy's note; the same pause in light;
//   5. Stop: "No Debug Session", the session's end line, the bar collapsed.
// Writes <prefix>-<state>.png after each.

#if os(Linux)
extension ShellDriver {
    static func b7DebugAlignWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else { say("b7align: no workspace"); return }
        let d = w.debug
        let name = env["YCODE_IDE_DEBUG_FILE"] ?? "main.swift"
        let line = Int(env["YCODE_IDE_DEBUG_LINE"] ?? "") ?? 9
        guard let file = w.root.allFiles.first(where: { $0.name == name }), let path = file.path else {
            say("b7align: no file \(name)")
            return
        }
        func shot(_ state: String, popups: Bool = false) async {
            await pause(0.8)
            let out = popups ? OpenViewsAutomation.screenshotWithPopups(to: "\(prefix)-\(state).png")
                             : OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png")
            say("b7align \(state): " + out)
        }
        func popupTexts() -> [String] { OpenViewsAutomation.texts().filter(\.inPopup).map(\.text) }
        Preferences.shared.appearance = .dark
        w.isInspectorShown = false
        w.perform(.deleteAllBreakpoints)
        w.open(path)
        await pause(2.0)

        // 1. The gutter's own menu.
        guard let g = b7GutterPoint(w, line: line), let g2 = b7GutterPoint(w, line: line + 1) else {
            say("b7align: no source editor")
            return
        }
        for p in [g, g2] {
            await OpenViewsAutomation.click(at: p)
            await pause(0.6)
        }
        await DebugEditingDriver.rightClick(g)
        say("b7align: gutter menu \(popupTexts())")
        await shot("1-gutter-menu", popups: true)

        // 2. The popover: first focus, Tab order, Escape.
        await clickText("Edit Breakpoint…", inPopup: true)
        _ = await DebugEditingDriver.wait(5) { d.breakpointEditor != nil }
        await pause(0.6)
        if let card = frame("breakpoint editor"), let a = d.breakpointEditor?.anchor {
            say("b7align: popover \(card.width)x\(card.height) anchorMidX=\(a.midX) cardMidX=\(card.midX) below=\(card.minY >= a.maxY - 1)")
        }
        say("b7align: first focus \(focusedField()) hint=\(frame("breakpoint name hint") != nil)")
        await shot("2-popover")
        var order: [String] = [focusedField()]
        for _ in 0..<4 {
            OpenViewsAutomation.press(.tab)
            await pause(0.3)
            order.append(focusedField())
        }
        say("b7align: tab order \(order)")
        OpenViewsAutomation.press(.escape)
        _ = await DebugEditingDriver.wait(2) { d.breakpointEditor == nil }
        say("b7align: escape closes=\(d.breakpointEditor == nil)")

        // 3. The row menu and the "+" menu (upward).
        w.perform(.showBreakpointNavigator)
        await pause(0.6)
        if let row = d.breakpointRows.first(where: { $0.location?.line == line }) {
            await DebugEditingDriver.rightClick(target: "row \(row.title)")
            say("b7align: row menu \(popupTexts())")
            await shot("3-row-menu", popups: true)
            await clickText(BreakpointMenu.titles[.moveTo]?.one ?? "", inPopup: true)
            await pause(0.4)
            say("b7align: move to \(popupTexts())")
            await shot("3-move-to", popups: true)
            OpenViewsAutomation.press(.escape)
            OpenViewsAutomation.press(.escape)
            await pause(0.4)
        }
        let plus = frame("navigator add")
        await click("navigator add")
        await pause(0.4)
        let items = OpenViewsAutomation.texts().filter(\.inPopup)
        let menuMaxY = items.map(\.frame.maxY).max() ?? 0
        say("b7align: + menu \(items.map(\.text)) upward=\(plus.map { menuMaxY <= $0.minY + 1 } ?? false) button=\(plus.map { "\($0)" } ?? "-") menuMaxY=\(menuMaxY)")
        await shot("3-plus-menu", popups: true)
        OpenViewsAutomation.press(.escape)
        await pause(0.4)

        // 4. The pause.
        let paused = await DebugEditingDriver.runAndWait(w, paused: true)
        await pause(1.5)
        // Typing below goes to the console's field, which shows only during
        // a session: without the pause, stop rather than type into the source.
        guard paused else {
            say("b7align: no pause, stopping")
            return
        }
        let rows = d.debugRows
        say("b7align: paused=\(paused) annotation='\(d.marks(for: path).annotation ?? "-")' path='\(d.barPath)'")
        say("b7align: rows " + rows.map { "\($0.kind):\($0.title)@\($0.height ?? 0)\($0.isDimmed ? "(dim)" : "")" }.joined(separator: " | "))
        await shot("4-paused-dark")
        await click("bar path thread")
        await pause(0.4)
        say("b7align: thread menu \(popupTexts())")
        await shot("4-path-thread-menu", popups: true)
        OpenViewsAutomation.press(.escape)
        await pause(0.3)
        w.debugPane = .console   // the run's console, not the build log
        await pause(0.4)
        await DebugEditingDriver.type(into: "console input", "p 1 + 1")
        OpenViewsAutomation.press(.return)
        await pause(1.5)
        let consoleRows = d.consoleRows
        let history = DebugAreaLook.historyRows(consoleRows.map(\.entry.kind), texts: consoleRows.map(\.text))
        say("b7align: console rows=\(consoleRows.count) history=\(history.sorted()) tail=\(consoleRows.suffix(4).map(\.text))")
        say("b7align: prompt paused=\(frame("console prompt paused") != nil) divider=\(frame("console divider") != nil)")
        await shot("4-console-history")
        await click("bar \(DebugBarExtrasTable.buttons[1].title)")
        await pause(0.5)
        say("b7align: view hierarchy note \(frame("bar note") != nil)")
        await shot("4-view-hierarchy-note", popups: true)
        OpenViewsAutomation.press(.escape)
        await pause(0.3)
        Preferences.shared.appearance = .light
        await pause(0.8)
        await shot("4-paused-light")
        Preferences.shared.appearance = .dark
        await pause(0.5)

        // 5. Stop: the navigator, the end line, the bar.
        await DebugEditingDriver.stop(w)
        await pause(1.0)
        let endRows = d.consoleRows
        let endHistory = DebugAreaLook.historyRows(endRows.map(\.entry.kind), texts: endRows.map(\.text))
        say("b7align: end history=\(endHistory.sorted()) tail=\(endRows.suffix(3).map(\.text))")
        say("b7align: stopped rows=\(d.debugRows.count) breakpointsButton=\(frame("bar breakpoints") != nil) path=\(frame("bar path") != nil)")
        await shot("5-stopped")
        say("b7align: done")
    }
}
#endif
