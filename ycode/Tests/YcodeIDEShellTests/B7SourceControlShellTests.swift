import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// Beta 7 source control on the Linux IDE's model (B7-SCM), on throwaway
/// repositories with a repository-local test identity (`GitPackage`).
@MainActor
@Suite(.serialized) struct B7SourceControlShellTests {
    func model(_ g: GitPackage) async throws -> WorkspaceShellModel {
        let m = try WorkspaceShellModel(url: g.url, engine: ScriptedEngine(lines: [], issues: []))
        await m.sourceControl.idle()
        return m
    }

    /// P-049 (`workflows-observed.md` §10): a repository with nothing to
    /// commit shows no rows but the centred "No Changes"; a change brings
    /// the rows back.
    @Test func aCleanRepositoryShowsNoChanges() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        let m = try await model(g)
        let scm = m.sourceControl
        #expect(scm.rows.isEmpty)
        #expect(ChangesNavigatorLook.showsNoChanges(changes: scm.snapshot.changes, integration: scm.snapshot.integration))
        #expect(ChangesNavigatorLook.noChanges == "No Changes")
        try g.write("README.md", "changed\n")
        scm.refresh()
        await scm.idle()
        #expect(scm.rows.map(\.title).prefix(2) == [scm.repositoryName, "Uncommitted Changes"])
        #expect(scm.rows.first?.detail == "main" && scm.rows[1].detail == "1")
    }

    /// P-133: Integrate ▸ Commit… is commit mode, not a sheet: the Source
    /// Control navigator's Changes, the commit view, the message focused.
    @Test func integrateCommitEntersCommitMode() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        try g.write("README.md", "changed\n")
        let m = try await model(g)
        let scm = m.sourceControl
        scm.mode = .repositories
        m.showNavigator(.project)
        let before = scm.messageFocusRequests
        m.perform(.scmCommit)
        await scm.idle()
        #expect(scm.commitSheet == nil)
        #expect(m.navigator == .sourceControl && m.isNavigatorShown)
        #expect(scm.mode == .changes && scm.isInCommitMode)
        #expect(scm.messageFocusRequests == before + 1)
        #expect(scm.cards.map(\.title) == ["README"])
        #expect(CommitMode.scopes == ["All Changes", "Unstaged", "Staged"])
        // Stage All, then Unstage All undoes it.
        scm.stageAll()
        await scm.idle()
        #expect(scm.snapshot.changes.allSatisfy { !$0.isUnstaged } && scm.snapshot.changes.contains { $0.isStaged })
        scm.unstageAll()
        await scm.idle()
        #expect(scm.snapshot.changes.allSatisfy { !$0.isStaged })
        scm.message = "Commit from commit mode"
        #expect(!scm.canCommit)   // nothing staged (P-133)
        scm.stageAll()
        await scm.idle()
        #expect(scm.canCommit)
        scm.commit()
        await scm.idle()
        #expect(scm.snapshot.changes.isEmpty)
        #expect(try g.git(["log", "-1", "--format=%s"]).trimmingCharacters(in: .whitespacesAndNewlines) == "Commit from commit mode")
    }

    /// P-136: Merge into Branch… from the current branch's menu asks in the
    /// merge alert (pop-up of the other branches), then merges the current
    /// branch into the chosen one.
    @Test func mergeIntoBranchFromTheCurrentBranchMenu() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        try g.git(["branch", "dev"])
        try g.write("README.md", "on main\n")
        try g.git(["commit", "-q", "-am", "Main work"])
        let m = try await model(g)
        let scm = m.sourceControl
        scm.refresh()
        await scm.idle()
        let items = scm.menu(for: "branch:main")
        #expect(items.first?.title == "Current location" && items.first?.isEnabled == false)
        #expect(items.contains { $0.title == "Merge from Branch…" && $0.isEnabled })
        scm.choose(.mergeIntoBranch)
        let alert = try #require(scm.mergeAlert)
        #expect(alert.into && alert.branch == "dev" && alert.choices == ["dev"])
        #expect(alert.title.contains("\u{201C}dev\u{201D}"))
        scm.confirmMergeAlert()
        await scm.idle()
        #expect(scm.snapshot.currentBranch == "dev")
        #expect(try g.git(["log", "-1", "--format=%s"]).trimmingCharacters(in: .whitespacesAndNewlines) == "Main work")
        scm.choose(.mergeFromBranch)
        #expect(scm.mergeAlert?.into == false && scm.mergeAlert?.choices == ["main"])
        scm.cancelMergeAlert()
    }

    /// P-067, P-135: Code Review on Linux: on and off from the toolbar's
    /// command, the changes and their removed lines above the new ones,
    /// the rows left for them, the stepper's title and steps, the label.
    @Test func codeReviewInline() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        let path = g.workspacePath("Sources/DemoCore/Greeting.swift")
        let m = try await model(g)
        m.open(path)
        let e = try #require(m.editor)
        let original = e.buffer.text
        let lines = original.components(separatedBy: "\n")
        let edited = ([lines[0], "\tpublic var title: String"] + lines[2...]).joined(separator: "\n")
        e.buffer.replace(NSRange(location: 0, length: (original as NSString).length), with: edited)
        #expect(!m.codeReview.isOn)
        #expect(m.toggleCodeReview())
        await m.codeReview.idle()
        let r = m.codeReview
        #expect(r.isOn && r.path == path)
        #expect(r.changes.count == 1 && r.stepperTitle == "1 change")
        #expect(r.blocks == [CodeReviewInline.Block(beforeLine: 2, lines: [lines[1]], oldStart: 2)])
        #expect(r.marks[2] == .changed || r.marks[2] == .added)
        #expect(r.reservedRows() == [1: 1])
        #expect(r.label == "Uncommitted change")
        #expect(r.opening(at: Date().addingTimeInterval(1)) == 1)
        #expect(r.step(forward: true) == 2 && r.current == 0)
        // An edit follows: the second line back, no change.
        e.buffer.replace(NSRange(location: 0, length: (edited as NSString).length), with: original)
        m.sourceControl.noteText(of: path)
        #expect(r.changes.isEmpty && r.stepperTitle == "0 changes")
        #expect(m.toggleCodeReview() == false && !r.isOn && r.blocks.isEmpty)
    }

    /// P-093: a History inspector row's click shows the file in Code Review
    /// against that commit; the row's date is the short date.
    @Test func historyRowShowsTheCommitInCodeReview() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        let path = g.workspacePath("Sources/DemoCore/Greeting.swift")
        let m = try await model(g)
        m.open(path)
        let scm = m.sourceControl
        scm.showFileHistory(for: path)
        await scm.idle()
        let commit = try #require(scm.fileHistory.first)
        #expect(HistoryInspectorLook.date(commit.date).split(separator: "/").count == 3)
        let e = try #require(m.editor)
        let original = e.buffer.text
        e.buffer.replace(NSRange(location: 0, length: 0), with: "// note\n")
        #expect(m.showHistoryCommit(commit))
        await m.codeReview.idle()
        let r = m.codeReview
        #expect(r.isOn && r.path == path)
        #expect(r.rightSource == .commit(hash: commit.hash, title: "\(commit.shortHash) \(commit.subject)"))
        #expect(r.baseline == original)
        #expect(r.changes.count == 1 && r.marks[1] == .added)
        #expect(r.label.hasPrefix("Change since"))
    }

    /// P-135: the change bar's menu on Linux: Stage Change stages only its
    /// region; Discard Change returns its region (one undo step); Show
    /// Change opens Code Review on it.
    @Test func changeBarMenuOnLinux() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        let path = g.workspacePath("Sources/DemoCore/Greeting.swift")
        let m = try await model(g)
        m.open(path)
        let e = try #require(m.editor)
        let original = e.buffer.text
        var lines = original.components(separatedBy: "\n")
        lines[1] = "\tpublic var title: String"
        lines[3] = "    public var text: String { \"Hi, \\(name)\" }"
        let edited = lines.joined(separator: "\n")
        e.buffer.replace(NSRange(location: 0, length: (original as NSString).length), with: edited)
        let scm = m.sourceControl
        for _ in 0..<60 where scm.changeRegions.count < 2 { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(scm.changeRegions.map(\.firstLine) == [2, 4])
        #expect(m.changeBarItems(line: 2).map(\.title) == ["Show Change", "Stage Change", "Discard Change"])
        #expect(m.changeBarItems(line: 3).isEmpty)
        #expect(m.openChangeBarMenu(line: 2) && m.codeReview.menuLine == 2)

        await m.stageChange(line: 2)?.value
        let index = try g.git(["show", ":Sources/DemoCore/Greeting.swift"])
        #expect(index.contains("public var title: String") && !index.contains("Hi, "))

        for _ in 0..<60 where scm.changeBaseline(of: path) == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        m.discardChange(line: 4)
        #expect(e.buffer.text.contains("Hello, ") && e.buffer.text.contains("public var title: String"))
        e.buffer.undo()
        #expect(e.buffer.text.contains("Hi, "))

        m.performChangeBarAction(.show, line: 4)
        await m.codeReview.idle()
        for _ in 0..<40 where m.codeReview.current == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(m.codeReview.isOn && m.codeReview.current != nil)
    }

    /// P-067: the assistant on Linux: a pane on the right that follows the
    /// primary file through its mode; Code Review ends it; off again.
    @Test func assistantEditorFollowsThePrimaryFile() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        let m = try await model(g)
        let greeting = g.workspacePath("Sources/DemoCore/Greeting.swift")
        m.open(greeting)
        #expect(!m.isAssistantShown)
        m.toggleAssistantEditor()
        #expect(m.isAssistantShown && m.panes.panes.count == 2)
        let a = try #require(m.panes.panes.first { m.isAssistantPane($0) })
        #expect(m.panes.focusedPane.path == greeting && m.panes.panes.last?.id == a.id)
        #expect(m.assistantModeTitle == "Counterparts")
        #expect(!m.disabledAssistantModeTitles.contains("Test Classes") && m.disabledAssistantModeTitles.contains("Includes"))
        m.setAssistantMode(title: "Test Classes")
        let tests = g.workspacePath("Tests/DemoCoreTests/GreetingTests.swift")
        #expect(m.panes.panes.first { $0.id == a.id }?.path == tests)
        if case .text(let d) = m.content(of: m.panes.panes.first { $0.id == a.id }!) { #expect(d.path == tests) } else { Issue.record("no text") }
        // The primary file changes: the assistant follows.
        // README has no test classes: back to Counterparts (none), as on macOS.
        m.open(g.workspacePath("README.md"))
        #expect(m.panes.panes.first { $0.id == a.id }?.path == nil && m.assistantModeTitle == "Counterparts")
        m.open(greeting)
        m.setAssistantMode(title: "Test Classes")
        #expect(m.panes.panes.first { $0.id == a.id }?.path == tests)
        // Code Review ends the assistant.
        try g.write("Sources/DemoCore/Greeting.swift", "struct Changed {}\n")
        #expect(m.startCodeReview())
        #expect(!m.isAssistantShown && m.panes.panes.count == 1)
        m.endCodeReview()
        m.toggleAssistantEditor()
        m.toggleAssistantEditor()
        #expect(!m.isAssistantShown && m.panes.panes.count == 1)
    }

    /// P-073: Editor ▸ Authors on Linux: the blocks with author, short
    /// date and message; local changes "• Not Committed"; Show details
    /// selects the commit in its history.
    @Test func authorsColumnOnLinux() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        let path = g.workspacePath("Sources/DemoCore/Greeting.swift")
        let m = try await model(g)
        m.open(path)
        m.toggleAuthors()
        await m.authors.idle()
        let a = m.authors
        #expect(a.isShown && a.path == path)
        let first = try #require(a.entries.first)
        #expect(first.title == "Shell Tester" && first.firstLine == 1 && first.message == "First commit" && !first.date.isEmpty)
        // §11: 250 points at the right; the text is not re-wrapped.
        #expect(AuthorsColumn.width == 250 && AuthorsColumn.room(shown: true) == 0)
        #expect(AuthorsColumn.background == 0x313131 && AuthorsColumn.border == 0x505050)
        // A click selects every block of the commit.
        a.select(first)
        #expect(!first.commit.isEmpty && a.selectedCommit == first.commit)
        #expect(a.selectedLines == Set(a.entries.filter { $0.commit == first.commit }.map { $0.firstLine }))
        let e = try #require(m.editor)
        e.buffer.replace(NSRange(location: 0, length: 0), with: "// new\n")
        for _ in 0..<60 where a.entries.first?.isUncommitted != true { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(a.entries.first?.title == "\u{2022} Not Committed" && a.entries.first?.lineCount == 1)
        a.select(try #require(a.entries.first))
        #expect(a.selectedCommit == nil && a.selectedLines.isEmpty)
        #expect(await m.showAuthorDetails(line: 1) == false)
        #expect(await m.showAuthorDetails(line: 2))
        #expect(m.sourceControl.selectedCommit != nil)
        m.toggleAuthors()
        #expect(!a.isShown && a.entries.isEmpty)
    }
}
