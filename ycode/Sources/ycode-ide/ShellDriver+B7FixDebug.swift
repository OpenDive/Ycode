import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7TIPS=<prefix> with YCODE_IDE_B7FIX=1: B7-FIX-DEBUG's walk on
// the Linux IDE (the data-tip walk's switch; ShellDriver+B7DebugTips.swift).
// The package's YCODE_IDE_DEBUG_FILE has, at YCODE_IDE_DEBUG_LINE, a line
// inside `report(_ value: Int, stats: inout Stats, big: Big)` (`Big` with
// more than 14 stored properties) while a second thread sleeps:
//
//   bkpt-plus-<look>       the Breakpoint navigator's "+" menu: above its button
//   first-hover            the first hover after Run, with no warm-up: its tip
//   long-<look>            `big` expanded: its rows scroll inside the body
//   threads-<look>         the thread pop-up: 22-pt rows with chevrons
//   thread-submenu-<look>  a thread's submenu: its stack
//   split                  a tip over the pane without focus
//
// Each step prints a "fix …" line with what it measured.
extension ShellDriver {
    static func b7FixDebugWalk(_ app: ShellAppModel, prefix: String) async {
        #if os(Linux)
        guard let w = app.workspace else { say("fix: no workspace"); return }
        let name = env["YCODE_IDE_DEBUG_FILE"] ?? "main.swift"
        let line = Int(env["YCODE_IDE_DEBUG_LINE"] ?? "") ?? 14
        guard let file = w.root.allFiles.first(where: { $0.name == name }), let path = file.path else {
            say("fix: no file \(name)")
            return
        }
        w.isInspectorShown = false
        w.perform(.deleteAllBreakpoints)
        w.open(path)
        await pause(0.8)
        w.debug.gutterClick(file: path, line: line)
        // 1. P-125: the "+" menu opens upward (Linux), 24-pt rows.
        w.showNavigator(.breakpoints)
        await pause(0.6)
        for (look, appearance) in [("dark", Preferences.Appearance.dark), ("light", .light)] {
            Preferences.shared.appearance = appearance
            await pause(0.6)
            await click("navigator add")
            await pause(0.5)
            let button = frame("navigator add")
            let items = OpenViewsAutomation.texts().filter { $0.inPopup && BreakpointAddKind.allCases.map(\.rawValue).contains($0.text) }
                .sorted { $0.frame.minY < $1.frame.minY }
            let above = button.map { b in items.allSatisfy { $0.frame.maxY <= b.minY } } ?? false
            let pitch = items.count > 1 ? items[1].frame.midY - items[0].frame.midY : 0
            say("fix bkpt-plus-\(look): items=\(items.map(\.text)) above=\(above) row=\(pitch) "
                + OpenViewsAutomation.screenshotWithPopups(to: "\(prefix)-bkpt-plus-\(look).png"))
            OpenViewsAutomation.press(.escape)
            await pause(0.4)
        }
        Preferences.shared.appearance = .dark
        await pause(0.4)
        // 2. Run to the breakpoint; the first hover, with no warm-up.
        var stopped = await DebugEditingDriver.runAndWait(w, paused: true)
        stopped = await DebugDriver.wait(15) { !w.debug.variables.isEmpty } && stopped
        say("fix: stopped=\(stopped) threads=\(w.debug.threads.count)")
        guard stopped else { OpenViewsAutomation.terminate(); return }
        w.open(path)
        await pause(1.0)
        await tipsHover(w, "value * 2", plus: 1, prefix, "first-hover")
        say("fix first-hover: presented=\(w.debug.dataTips.isPresented) rows=\(w.debug.dataTips.rows.map(\.text))")
        for (look, appearance) in [("dark", Preferences.Appearance.dark), ("light", .light)] {
            Preferences.shared.appearance = appearance
            await pause(0.6)
            // 3. A long tip: `big` expanded scrolls past 14 rows.
            await tipsHover(w, "big.a0", plus: 1, prefix, "long-closed-\(look)")
            await click("datatip disclosure big")
            _ = await DebugDriver.wait(3) { w.debug.dataTips.rows.count > DataTipLayout.maxVisibleRows }
            await pause(0.4)
            let pop = frame("datatip popover"), scroll = frame("datatip scroll")
            say("fix long-\(look): rows=\(w.debug.dataTips.rows.count) popover=\(pop.map { "\(Int($0.width))x\(Int($0.height))" } ?? "-") "
                + "scrolls=\(scroll != nil) " + OpenViewsAutomation.screenshot(to: "\(prefix)-long-\(look).png"))
            if let s = scroll {
                OpenViewsAutomation.scroll(at: CGPoint(x: s.midX, y: s.midY), delta: CGSize(width: 0, height: -400))
                await pause(0.5)
                say("fix long-scrolled-\(look): presented=\(w.debug.dataTips.isPresented) "
                    + OpenViewsAutomation.screenshot(to: "\(prefix)-long-scrolled-\(look).png"))
            }
            if let source = frame("source") { OpenViewsAutomation.move(to: CGPoint(x: source.maxX - 40, y: source.maxY - 40)) }
            _ = await DebugDriver.wait(2) { !w.debug.dataTips.isPresented }
            // 4. P-129: the thread pop-up and a thread's submenu.
            _ = await DebugDriver.wait(5) { (w.debug.barPathMenus?.threads.filter { !$0.children.isEmpty }.count ?? 0) > 1 }
            await click("bar path thread")
            await pause(0.5)
            // The rows' texts in the open menu (popups have no identified frames).
            let titles = (w.debug.barPathMenus?.threads ?? []).map(\.title)
            func plain(_ s: String) -> String { s.hasPrefix("✓ ") ? String(s.dropFirst(2)) : s }
            let rows = OpenViewsAutomation.texts().filter { t in t.inPopup && titles.contains { $0.hasPrefix(plain(t.text)) || plain(t.text).hasPrefix($0) } }
                .map(\.frame).sorted { $0.minY < $1.minY }
            let pitch = rows.count > 1 ? rows[1].midY - rows[0].midY : 0
            say("fix threads-\(look): threads=\(w.debug.barPathMenus?.threads.map { "\($0.title):\($0.children.count)" } ?? []) row=\(pitch) "
                + OpenViewsAutomation.screenshotWithPopups(to: "\(prefix)-threads-\(look).png"))
            if let second = rows.dropFirst().first ?? rows.first {
                OpenViewsAutomation.move(to: CGPoint(x: second.midX, y: second.midY))
                await pause(0.2)
                OpenViewsAutomation.move(to: CGPoint(x: second.midX + 2, y: second.midY))
                await pause(0.6)
                let popTexts = OpenViewsAutomation.texts().filter(\.inPopup).map(\.text)
                say("fix thread-submenu-\(look): texts=\(popTexts.filter { $0.first?.isNumber == true || $0.hasPrefix("✓") }) "
                    + OpenViewsAutomation.screenshotWithPopups(to: "\(prefix)-thread-submenu-\(look).png"))
            }
            OpenViewsAutomation.press(.escape)
            await pause(0.3)
            OpenViewsAutomation.press(.escape)
            await pause(0.3)
        }
        Preferences.shared.appearance = .dark
        await pause(0.4)
        // 5. A tip over the pane without focus (the pane under the pointer).
        w.perform(.splitEditor)
        await pause(1.0)
        let ids = w.panes.panes.map(\.id)
        if ids.count > 1 {
            w.focusPane(ids[0])
            await pause(0.6)
            if let other = frame("editor pane \(ids[1])"), let editor = w.editor {
                let c = PaneControllers.existing(pane: ids[1], path: path) ?? SourceEditorController.of(editor)
                let r = (c.buffer.text as NSString).range(of: "value * 2")
                let a = c.symbolAnchor(r.location + 1)
                // The pane's text starts under its jump bar: find the
                // source editor inside the pane's frame.
                let textTop = other.minY + CGFloat(WorkspaceChrome.jumpBarHeight) + 2
                let on = CGPoint(x: other.minX + a.x + 3, y: textTop + a.y + c.lineHeight / 2)
                OpenViewsAutomation.move(to: CGPoint(x: other.maxX - 30, y: other.maxY - 30))
                await pause(0.3)
                OpenViewsAutomation.move(to: on)
                await pause(0.02)
                OpenViewsAutomation.move(to: CGPoint(x: on.x + 1, y: on.y))
                _ = await DebugDriver.wait(2) { w.debug.dataTips.isPresented }
                await pause(0.4)
                let pop = frame("datatip popover")
                let inOther = pop.map { other.intersects($0) } ?? false
                say("fix split: focused=\(ids[0]) presented=\(w.debug.dataTips.isPresented) rows=\(w.debug.dataTips.rows.map(\.text)) "
                    + "overOtherPane=\(inOther) " + OpenViewsAutomation.screenshot(to: "\(prefix)-split.png"))
            } else {
                say("fix split: no pane frame")
            }
        } else {
            say("fix split: one pane")
        }
        await DebugEditingDriver.stop(w)
        OpenViewsAutomation.terminate()
        #endif
    }
}
