import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7F14DEBUGSCM=<prefix>: the B7-F14-DEBUGSCM items
// (`docs/beta7/b7-f14-debugscm.md`) on the Linux IDE. Open a package that
// is a git repository with a second branch, a tag, and an uncommitted
// change to YCODE_IDE_DEBUG_FILE (main.swift), whose YCODE_IDE_DEBUG_LINE
// has a statement after a `count` variable and which starts threads:
//
//   repositories          item 5: the Repositories navigator, collapsed
//   repositories-option   item 5: an option-click opens the whole tree
//   repository-menu       item 5: the repository row's menu
//   commit-mode           item 4: the cards side by side
//   change-bar-popover    item 7: the popover at the bar, the range outlined
//   breakpoint-double     item 2: a double-click opens the editor, enabled
//   condition-completion  item 2: the Condition field's completions
//   debug-navigator       item 3: every thread with its frames, "…" rows
//   datatip               item 1: the tip just below the word
//
// Each state writes <prefix>-<state>.png.
#if os(Linux)
extension ShellDriver {
    static func b7F14DebugSCMWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else { say("f14: no workspace"); return }
        let scm = w.sourceControl, d = w.debug
        func shot(_ state: String, settle: Double = 0.8, popups: Bool = false) async {
            await pause(settle)
            let path = "\(prefix)-\(state).png"
            say("f14 \(state): " + (popups ? OpenViewsAutomation.screenshotWithPopups(0, to: path) : OpenViewsAutomation.screenshot(0, to: path)))
        }
        w.isInspectorShown = false
        await scm.idle()

        // Item 5: collapsed at first; option-click; the repository menu.
        w.showNavigator(.sourceControl)
        scm.mode = .repositories
        say("f14 repositories: " + scm.rows.map(\.title).joined(separator: ", "))
        await shot("repositories")
        scm.setExpanded("repository", true, recursive: true)
        say("f14 repositories option-click: \(scm.rows.count) rows, open=\(scm.repositoriesExpanded.sorted())")
        await shot("repositories-option")
        func describe(_ items: [SourceControlRowMenu.Item]) -> String {
            items.map { $0.isSeparator ? "—" : $0.title + ($0.submenu.map { " ▸ [" + describe($0) + "]" } ?? "") }.joined(separator: " / ")
        }
        say("f14 repository menu: " + describe(scm.menu(for: "repository")))
        if let title = scm.rows.first?.title {
            await DebugEditingDriver.rightClick(target: "scm row \(title)")
            say("f14 repository menu shown: \(OpenViewsAutomation.texts().filter(\.inPopup).map(\.text))")
            await shot("repository-menu", popups: true)
            OpenViewsAutomation.press(.escape)
            await pause(0.4)
        }
        scm.setExpanded("repository", false, recursive: true)

        // Item 4: commit mode, the cards side by side.
        let start = Date()
        scm.enterCommitMode()
        await scm.idle()
        say("f14 commit mode: on=\(scm.isInCommitMode) cards=\(scm.cards.count) settled=+\(Int(Date().timeIntervalSince(start) * 1000)) ms "
            + "sides=\(frame("scm card old side") != nil)/\(frame("scm card new side") != nil) bands=\(frame("scm card bands") != nil)")
        await shot("commit-mode")
        scm.hidePane()

        let name = env["YCODE_IDE_DEBUG_FILE"] ?? "main.swift"
        let line = Int(env["YCODE_IDE_DEBUG_LINE"] ?? "") ?? 9
        guard let file = w.root.allFiles.first(where: { $0.name == name }), let path = file.path else { say("f14: no file \(name)"); return }
        w.showNavigator(.project)
        w.open(path)
        await pause(2.0)

        // Item 7: the change bar's popover.
        for _ in 0..<40 where scm.changeRegions.isEmpty { await pause(0.1) }
        if let first = scm.changeRegions.first, w.openChangeBarMenu(line: first.firstLine) {
            await pause(0.6)
            say("f14 change bar popover: open=\(w.codeReview.isChangeBarPopoverOpen) region=\(first.firstLine)+\(first.lineCount) "
                + "items=\(OpenViewsAutomation.identifiedFrames().keys.filter { $0.hasPrefix("change bar popover ") }.sorted())")
            await shot("change-bar-popover", settle: 0.1, popups: true)
            OpenViewsAutomation.press(.escape)
            await pause(0.4)
            say("f14 change bar popover after Escape: open=\(w.codeReview.isChangeBarPopoverOpen)")
            if w.codeReview.isChangeBarPopoverOpen { w.closeChangeBarPopover() }
        } else {
            say("f14: no change bar")
        }

        // Item 2: a double-click on a breakpoint opens the editor, enabled.
        w.perform(.deleteAllBreakpoints)
        guard let g = b7GutterPoint(w, line: line) else { say("f14: no source editor"); return }
        await OpenViewsAutomation.click(at: g)
        await pause(0.6)
        await DebugEditingDriver.doubleClick(g)
        let opened = await DebugEditingDriver.wait(3) { d.breakpointEditor != nil }
        say("f14 double-click: editor=\(opened) enabled=\(d.breakpoints.breakpoint(file: path, line: line)?.isEnabled ?? false)")
        await shot("breakpoint-double", popups: true)
        if frame("breakpoint condition") != nil {
            await DebugEditingDriver.type(into: "breakpoint condition", "cou")
            await pause(0.4)
            say("f14 condition completion: shown=\(d.conditionCompletion.isShown) names=\(d.conditionCompletion.visible) list=\(frame("condition completions").map { "\($0)" } ?? "-")")
            await shot("condition-completion", popups: true)
            say("f14 focus before Return: \(focusedField())")
            OpenViewsAutomation.press(.downArrow)
            await pause(0.2)
            say("f14 after Down: selected=\(d.conditionCompletion.selected) focus=\(focusedField())")
            OpenViewsAutomation.press(.return)
            await pause(0.3)
            say("f14 condition after Return: '\(d.editorCondition)' focus=\(focusedField()) shown=\(d.conditionCompletion.isShown)")
            d.editorCondition = ""
        }
        OpenViewsAutomation.press(.escape)
        await pause(0.4)
        say("f14 after Escape: editor=\(d.breakpointEditor != nil) focus=\(focusedField())")
        if d.breakpointEditor != nil { d.closeBreakpointEditor() }
        await pause(0.4)

        // Item 3: run to the pause; every thread with its frames.
        w.perform(.run)
        let paused = await DebugEditingDriver.wait(300) { d.isPaused && !d.frames.isEmpty || (!w.isBusy && !d.isDebugging && w.activityText.contains("Failed")) }
        _ = await DebugEditingDriver.wait(5) { d.threadStacks.count > 1 }
        await pause(1.0)
        let rows = d.debugRows
        say("f14 debug navigator: paused=\(paused) threads=\(rows.filter { $0.kind == .thread }.map { "\($0.title)\($0.isExpanded ? "▾" : "▸")" }) "
            + "frames=\(rows.filter { $0.kind == .frame || $0.kind == .separator }.map(\.title))")
        await shot("debug-navigator")

        // Item 1: the data tip just below the word.
        await tipsHover(w, "count", plus: 2, prefix, "datatip")
        let tips = w.debug.dataTips
        if let pop = frame("datatip popover"), let source = frame("source") {
            say("f14 datatip: gap=\(pop.minY - (source.minY + tips.wordRect.maxY)) x=\(pop.minX - source.minX) word=\(tips.wordRect.minX)")
        }
        w.perform(.stop)
        await pause(1.0)
    }
}
#endif
