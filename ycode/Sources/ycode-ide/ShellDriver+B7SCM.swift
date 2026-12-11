import Foundation
import SwiftUI
import YcodeEditorKit
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7SCM=<prefix>: the B7-SCM items (1.0.0-beta.7,
// `docs/beta7/b7-scm.md`) on the Linux IDE. Open a workspace in a git
// repository with a branch other than the current one and an uncommitted
// change to a Swift file (a changed line and a removed line).
//
//   changes          P-049: the Source Control navigator's Changes
//   commit-mode      P-133: Integrate ▸ Commit… as commit mode
//   branch-menu      P-136: the current branch's menu items (printed)
//   change-bar-menu  P-135: a change bar's menu
//   code-review      P-067, P-135: Code Review with the removed lines
//   code-review-opening  the same 100 ms into the opening
//   assistant        P-067: the assistant beside the editor
//   authors          P-073: Editor ▸ Authors on the right of the text
//   history-inspector  P-093: the History inspector's rows
//   history-diffs    P-134: a history commit with its file diffs
//
// Each state writes <prefix>-<state>.png.
//
// With YCODE_IDE_B7SCM_FIX=1 as well, the B7-FIX-SCM states instead
// (`docs/beta7/b7-fix-scm.md`; the same entry point, so `ShellDriver.swift`
// is unchanged). Open a workspace in a git repository whose package has
// `.swiftpm/xcode/xcuserdata/<u>.xcuserdatad/ycode-ui-state.json`, nothing
// staged, and a Swift file with its last line removed:
//
//   fix-own-state        item 1: Changes without Ycode's own user state
//   fix-commit-disabled  item 2: a message, nothing staged: Commit off
//   fix-entrance-navigator, fix-entrance-header, fix-commit-mode
//                        item 4: the entrance's steps (+393, +668, +743 ms)
//   fix-commit-mode-after-project  item 3: a Project navigator selection
//   fix-eof-removal      item 6: the removed last line below the last line
//   fix-history-popover  item 5: the History row's details popover
//   fix-authors-popover  item 5: an Authors block's details popover
//   fix-multiple-files   item 8: the File inspector for two files
extension ShellDriver {
    #if os(Linux)
    static func b7SCMWalk(_ app: ShellAppModel, prefix: String) async {
        if ProcessInfo.processInfo.environment["YCODE_IDE_B7SCM_FIX"] == "1" { await b7FixSCMWalk(app, prefix: prefix); return }
        guard let w = app.workspace else { say("b7scm: no workspace"); return }
        let scm = w.sourceControl
        func shot(_ state: String, settle: Double = 0.8, popups: Bool = false) async {
            await pause(settle)
            let path = "\(prefix)-\(state).png"
            say("b7scm \(state): " + (popups ? OpenViewsAutomation.screenshotWithPopups(0, to: path) : OpenViewsAutomation.screenshot(0, to: path)))
        }
        await scm.idle()
        w.showNavigator(.sourceControl)
        scm.mode = .changes
        say("b7scm rows: " + scm.rows.map { "\($0.title)|\($0.detail ?? "")" }.joined(separator: ", "))
        await shot("changes")

        w.perform(.scmCommit)
        await scm.idle()
        say("b7scm commit mode: on=\(scm.isInCommitMode) navigator=\(w.navigator) focusRequests=\(scm.messageFocusRequests) cards=\(scm.cards.count)")
        await shot("commit-mode")

        if let b = scm.snapshot.currentBranch {
            say("b7scm branch menu: " + scm.menu(for: "branch:\(b)").map { "\($0.title)\($0.isEnabled ? "" : "(off)")" }.joined(separator: " / "))
        }

        guard let change = scm.snapshot.changes.first(where: { $0.path.hasSuffix(".swift") }) else { say("b7scm: no changed Swift file"); return }
        let path = scm.workspacePath(change.path)
        w.open(path)
        for _ in 0..<40 where scm.changeRegions.isEmpty { await pause(0.1) }
        say("b7scm change bars: " + scm.changeRegions.map { "\($0.firstLine)+\($0.lineCount)" }.joined(separator: ", "))
        if let first = scm.changeRegions.first, w.openChangeBarMenu(line: first.firstLine) {
            say("b7scm change bar menu: " + w.changeBarItems(line: first.firstLine).map(\.title).joined(separator: " / "))
            await pause(0.6)
            say("b7scm change bar menu popups=\(OpenViewsAutomation.popupFrames().count) requests=\(w.codeReview.menuRequests)")
            await shot("change-bar-menu", settle: 0.1, popups: true)
            OpenViewsAutomation.press(.escape)
        }

        w.toggleCodeReview()
        await pause(0.1)
        await shot("code-review-opening", settle: 0)
        await w.codeReview.idle()
        let r = w.codeReview
        say("b7scm code review: on=\(r.isOn) \(r.stepperTitle) blocks=\(r.blocks.map { "\($0.beforeLine):\($0.lines.count)" }) label=\(r.label)")
        await shot("code-review")
        w.toggleCodeReview()

        w.toggleAssistantEditor()
        say("b7scm assistant: shown=\(w.isAssistantShown) mode=\(w.assistantModeTitle) panes=\(w.panes.panes.map { $0.path.map { ($0 as NSString).lastPathComponent } ?? "-" })")
        await shot("assistant")
        w.toggleAssistantEditor()

        w.toggleAuthors()
        await w.authors.idle()
        say("b7scm authors: shown=\(w.authors.isShown) blocks=\(w.authors.entries.map { "\($0.firstLine)+\($0.lineCount) \($0.title)" })")
        await shot("authors")
        // A click's selection (every block of the commit) and the hover fill.
        if let committed = w.authors.entries.first(where: { !$0.isUncommitted }) {
            w.authors.select(committed)
            w.authors.hoveredLine = w.authors.entries.first { $0.commit != committed.commit }?.firstLine
            say("b7scm authors selected: \(w.authors.selectedLines.sorted()) hovered=\(w.authors.hoveredLine.map(String.init) ?? "-")")
            await shot("authors-selected")
            w.authors.hoveredLine = nil
        }
        w.toggleAuthors()

        w.showInspector(.history)
        scm.showFileHistory(for: path)
        await scm.idle()
        say("b7scm history inspector: " + scm.fileHistory.map { "\($0.authorName)|\($0.subject)|\(HistoryInspectorLook.date($0.date))|\($0.shortHash)" }.joined(separator: ", "))
        await shot("history-inspector")

        if let b = scm.snapshot.currentBranch {
            scm.showHistory(ref: b, title: b, branch: b)
            await scm.idle()
            scm.selectedCommit = scm.history.first?.hash
            await scm.idle()
            say("b7scm history diffs: files=\(scm.commitDetail?.diffs.map(\.path) ?? []) toggle=\(scm.commitDiffsToggleTitle)")
            await shot("history-diffs")
        }
    }

    static func b7FixSCMWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else { say("b7fixscm: no workspace"); return }
        let scm = w.sourceControl
        func shot(_ state: String, settle: Double = 0.8, popups: Bool = false) async {
            await pause(settle)
            let path = "\(prefix)-\(state).png"
            say("b7fixscm \(state): " + (popups ? OpenViewsAutomation.screenshotWithPopups(0, to: path) : OpenViewsAutomation.screenshot(0, to: path)))
        }
        await scm.idle()
        w.showNavigator(.sourceControl)
        scm.mode = .changes
        say("b7fixscm changes: " + scm.snapshot.changes.map(\.path).joined(separator: ", "))
        say("b7fixscm own state listed: \(scm.snapshot.changes.contains { OwnUserStateFiles.contains($0.path) })")
        await shot("fix-own-state")

        // The entrance, timed (Reduce Motion off for the walk).
        w.showNavigator(.project)
        scm.reduceMotion = false
        scm.enterCommitMode()
        await pause(0.5)
        await shot("fix-entrance-navigator", settle: 0)
        say("b7fixscm at ~0.5 s: shown=\(scm.entranceShown) commitMode=\(scm.isInCommitMode)")
        for _ in 0..<40 where scm.entranceLog.count < 3 { await pause(0.05) }
        say("b7fixscm entrance: " + scm.entranceLog.map { "\($0.step)@\(Int($0.milliseconds))ms" }.joined(separator: ", "))
        await shot("fix-commit-mode")
        scm.message = "Message"
        say("b7fixscm commit enabled with nothing staged: \(scm.canCommit) staged=\(scm.snapshot.changes.filter(\.isStaged).count)")
        await shot("fix-commit-disabled")
        say("b7fixscm committer: \(scm.author.map { "\($0.name) <\($0.email)>" } ?? "-")")

        guard let change = scm.snapshot.changes.first(where: { $0.path.hasSuffix(".swift") }) else { say("b7fixscm: no changed Swift file"); return }
        let path = scm.workspacePath(change.path)
        w.showNavigator(.project)
        w.openFromNavigator(path)
        say("b7fixscm after a Project navigator selection: commitMode=\(scm.isInCommitMode) file=\((w.document?.path as NSString?)?.lastPathComponent ?? "-")")
        await shot("fix-commit-mode-after-project")
        scm.hidePane()
        w.open(path)

        w.toggleCodeReview()
        await w.codeReview.idle()
        let r = w.codeReview
        say("b7fixscm eof: lines=\(w.editor.map { LineDiff.lines($0.buffer.text).count } ?? 0) blocks=\(r.blocks.map { "\($0.beforeLine):\($0.lines.count) after=\($0.afterLastLine)" }) rows=\(r.reservedRows())")
        await shot("fix-eof-removal")
        w.toggleCodeReview()

        w.showInspector(.history)
        scm.showFileHistory(for: path)
        await scm.idle()
        if let c = scm.fileHistory.first {
            w.openHistoryRowDetails(c)
            let d = scm.commitDetails
            say("b7fixscm history popover: rows=\(d.map { s in s.actions.map(s.title) } ?? []) hash=\(d?.hashAccessibilityValue ?? "-") date=\(d?.date ?? "-")")
            await shot("fix-history-popover", popups: true)
            w.closeCommitDetails()
        }

        w.toggleAuthors()
        await w.authors.idle()
        if let e = w.authors.entries.first(where: { !$0.isUncommitted }) {
            w.authors.select(e)
            let ok = await w.openAuthorDetails(line: e.firstLine)
            say("b7fixscm authors popover: opened=\(ok) anchor=\(String(describing: scm.commitDetails?.anchor))")
            await shot("fix-authors-popover", popups: true)
            w.closeCommitDetails()
        }
        w.toggleAuthors()

        // Two files selected in the Project navigator: the File inspector.
        w.showNavigator(.project)
        if let top = w.projectRows.first?.id { w.setExpandedRecursively(top, true) }
        let files = w.projectRows.filter { $0.id.hasSuffix(".swift") }.prefix(2).map(\.id)
        if files.count == 2 {
            w.clickProjectRow(files[0], rows: w.projectRows)
            w.clickProjectRow(files[1], rows: w.projectRows, toggle: true)
            w.showInspector(.file)
            say("b7fixscm multiple files: \(w.inspectedFiles.count) sections=\(w.fileInspector.map(\.title))")
            await shot("fix-multiple-files")
        } else {
            say("b7fixscm multiple files: fewer than two Swift rows shown")
        }
    }
    #endif
}
