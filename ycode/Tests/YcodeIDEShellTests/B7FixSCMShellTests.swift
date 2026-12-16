import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// Beta 7's source control fixes on the Linux IDE's model (B7-FIX-SCM),
/// one to one with `B7FixSCMUITests` on macOS, on throwaway repositories
/// with a repository-local test identity (`GitPackage`).
@MainActor
@Suite(.serialized) struct B7FixSCMShellTests {
    func model(_ g: GitPackage) async throws -> WorkspaceShellModel {
        let m = try WorkspaceShellModel(url: g.url, engine: ScriptedEngine(lines: [], issues: []))
        await m.sourceControl.idle()
        return m
    }

    // MARK: Item 1: the IDE's own user state is not a change

    /// Ycode's interface state and bookmarks in the package's user data are
    /// not listed, staged or stashed, with no `.gitignore`; other user data
    /// still is.
    @Test func ownUserStateIsNotAChange() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        let data = ".swiftpm/xcode/xcuserdata/tester.xcuserdatad"
        try FileManager.default.createDirectory(at: g.url.appendingPathComponent("\(data)/xcschemes"), withIntermediateDirectories: true)
        try g.write("\(data)/ycode-ui-state.json", "{}\n")
        try g.write("\(data)/ycode-bookmarks.json", "[]\n")
        try g.write("\(data)/xcschemes/xcschememanagement.plist", "<plist/>\n")
        let m = try await model(g)
        let scm = m.sourceControl
        scm.refresh()
        await scm.idle()
        let paths = scm.snapshot.changes.map(\.path)
        #expect(!paths.contains { $0.hasSuffix("ycode-ui-state.json") || $0.hasSuffix("ycode-bookmarks.json") }, "\(paths)")
        #expect(paths.contains { $0.hasSuffix("xcschememanagement.plist") }, "\(paths)")
        #expect(OwnUserStateFiles.contains("\(data)/ycode-ui-state.json") && !OwnUserStateFiles.contains("\(data)/xcschemes/xcschememanagement.plist"))
        scm.stageAll()
        await scm.idle()
        let staged = try g.git(["diff", "--cached", "--name-only"])
        #expect(!staged.contains("ycode-ui-state.json") && staged.contains("xcschememanagement.plist"))
    }

    // MARK: Item 2: Commit needs a message and staged changes

    @Test func commitNeedsMessageAndStagedChanges() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        try g.write("README.md", "changed\n")
        try g.write("Notes.txt", "new\n")
        let m = try await model(g)
        let scm = m.sourceControl
        scm.message = ""
        #expect(!scm.canCommit)
        scm.message = "Message"
        #expect(!scm.canCommit)   // nothing staged
        #expect(CommitMode.commitEnabled(message: "Message", hasStagedChanges: false, amend: true))
        #expect(!CommitMode.commitEnabled(message: "  ", hasStagedChanges: true, amend: false))
        _ = try g.git(["add", "README.md"])
        scm.refresh()
        await scm.idle()
        #expect(scm.canCommit)
        scm.commit()
        await scm.idle()
        // Only what was staged went in; the other change is still there.
        #expect(try g.git(["show", "--name-only", "--format=", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines) == "README.md")
        #expect(scm.snapshot.changes.contains { $0.path.hasSuffix("Notes.txt") })
    }

    // MARK: Item 3 (B7-F14): a Project navigator selection leaves commit mode

    @Test func projectNavigatorSelectionLeavesCommitMode() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        try g.write("README.md", "changed\n")
        let path = g.workspacePath("Sources/DemoCore/Greeting.swift")
        let m = try await model(g)
        let scm = m.sourceControl
        scm.reduceMotion = true
        m.perform(.scmCommit)
        await scm.idle()
        #expect(scm.isInCommitMode && CommitMode.projectNavigatorSelectionLeaves)
        m.showNavigator(.project)
        m.openFromNavigator(path)
        // B7-F14: commit mode ends and the file shows in the editor.
        #expect(!scm.isInCommitMode && m.document?.path == path)
        // Any other open leaves it too.
        m.perform(.scmCommit)
        await scm.idle()
        #expect(scm.isInCommitMode)
        m.open(path)
        #expect(!scm.isInCommitMode)
    }

    // MARK: Item 4: the entrance's timed steps, Reduce Motion

    @Test func commitModeEntranceSteps() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        try g.write("README.md", "changed\n")
        let m = try await model(g)
        let scm = m.sourceControl
        #expect(CommitMode.entranceSteps.map(\.milliseconds) == [393, 668, 743])
        #expect(CommitMode.entranceSchedule(reduceMotion: true).allSatisfy { $0.milliseconds == 0 })
        // Reduce Motion: all three at once.
        scm.reduceMotion = true
        scm.enterCommitMode()
        #expect(scm.isInCommitMode && scm.showsCommitCards && scm.entranceLog.map(\.step) == [.navigator, .header, .cards])
        // Otherwise timed: nothing at once, then the navigator, the header,
        // the cards; never early.
        scm.hidePane()
        m.showNavigator(.project)
        scm.reduceMotion = false
        scm.enterCommitMode()
        #expect(!scm.isInCommitMode && scm.entranceLog.isEmpty)
        var seen: [CommitMode.EntranceStep] = []
        let start = Date()
        while scm.entranceLog.count < 3, Date().timeIntervalSince(start) < 8 {
            try await Task.sleep(nanoseconds: 5_000_000)
            if let step = scm.entranceLog.last?.step, seen.last != step { seen.append(step) }
        }
        #expect(scm.entranceLog.map(\.step) == [.navigator, .header, .cards])
        #expect(seen.last == .cards && seen == seen.sorted())
        for (got, want) in zip(scm.entranceLog, CommitMode.entranceSteps) {
            #expect(got.milliseconds >= Double(want.milliseconds) - 1, "\(got.step): \(got.milliseconds) ms, want \(want.milliseconds)")
        }
        #expect(scm.isInCommitMode && scm.showsCommitCards)
    }

    // MARK: Item 6: a deletion at the end of the file is below the last line

    @Test func endOfFileRemovalIsBelowTheLastLine() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        let path = g.workspacePath("Sources/DemoCore/Greeting.swift")
        let m = try await model(g)
        m.open(path)
        let e = try #require(m.editor)
        let original = e.buffer.text
        var lines = original.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        let removed = try #require(lines.last)
        let edited = lines.dropLast().joined(separator: "\n") + "\n"
        e.buffer.replace(NSRange(location: 0, length: (original as NSString).length), with: edited)
        #expect(m.toggleCodeReview())
        await m.codeReview.idle()
        let r = m.codeReview
        let block = try #require(r.blocks.last)
        let count = LineDiff.lines(edited).count
        #expect(block.lines == [removed] && block.afterLastLine && block.beforeLine == count + 1, "\(r.blocks) \(count)")
        // Its rows go after the last line.
        #expect(r.reservedRows()[count] == 1)
        // Shared rule (both IDEs).
        let blocks = CodeReviewInline.blocks(changes: CodeReviewModel.changes(LineDiff.sideBySide(LineDiff.diff(LineDiff.lines("a\nb\n"), LineDiff.lines("a\n")))),
                                             baseline: "a\nb\n", lineCount: LineDiff.lines("a\n").count)
        #expect(blocks.last?.afterLastLine == true)
    }

    // MARK: Item 7: the header's committer (no "No Author")

    @Test func commitHeaderShowsTheCommitter() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        try g.write("README.md", "changed\n")
        let m = try await model(g)
        let scm = m.sourceControl
        scm.reduceMotion = true
        m.perform(.scmCommit)
        await scm.idle()
        #expect(scm.author?.name == "Shell Tester" && scm.author?.email == "shell@ycode.invalid")
        #expect(GitRepository.parseIdent("A B <a@b.invalid> 1700000000 +0000") == GitRepository.Author(name: "A B", email: "a@b.invalid"))
        #expect(GitRepository.parseIdent(" <a@b.invalid> 1700000000 +0000") == nil)
    }

    // MARK: Item 5: the History / Authors details popover

    @Test func historyRowOpensTheDetailsPopover() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        let path = g.workspacePath("Sources/DemoCore/Greeting.swift")
        let m = try await model(g)
        m.open(path)
        let scm = m.sourceControl
        var opened: [URL] = []
        scm.openExternally = { opened.append($0) }
        scm.showFileHistory(for: path)
        await scm.idle()
        let commit = try #require(scm.fileHistory.first)
        m.openHistoryRowDetails(commit)
        let d = try #require(scm.commitDetails)
        #expect(d.anchor == .historyRow(commit.hash) && d.file == path)
        #expect(d.actions.map(d.title) == ["Show Commit", "Open in Code Review", "Email Shell Tester"])
        #expect(d.selectedRow == 0 && d.hashAccessibilityValue == "\(commit.hash) Unverified" && d.date.contains(" at "))
        #expect(CommitDetailsPopover.width == 326 && CommitDetailsPopover.height == 245 && CommitDetailsPopover.searchPlaceholder == "Actions")
        // The field narrows; ↓ ↓ Return runs Email and closes.
        m.filterCommitDetails("review")
        #expect(scm.commitDetails?.actions == [.openInCodeReview])
        m.filterCommitDetails("")
        m.moveCommitDetailsSelection(1)
        m.moveCommitDetailsSelection(1)
        m.moveCommitDetailsSelection(1)
        #expect(scm.commitDetails?.selectedRow == 2)
        m.performSelectedCommitDetails()
        #expect(opened == [URL(string: "mailto:shell@ycode.invalid")] && scm.commitDetails == nil)
        // Open in Code Review: the file against the commit.
        m.openHistoryRowDetails(commit)
        m.performCommitDetails(.openInCodeReview)
        await m.codeReview.idle()
        #expect(m.codeReview.isOn && m.codeReview.rightSource == .commit(hash: commit.hash, title: "\(commit.shortHash) \(commit.subject)"))
        // Show Commit: the commit selected in its history.
        m.openHistoryRowDetails(commit)
        m.performCommitDetails(.showCommit)
        for _ in 0..<100 where scm.selectedCommit != commit.hash { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(scm.selectedCommit == commit.hash && scm.pane?.isHistory == true)
    }

    @Test func authorsBlockOpensTheDetailsPopover() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        let path = g.workspacePath("Sources/DemoCore/Greeting.swift")
        let m = try await model(g)
        m.open(path)
        m.toggleAuthors()
        await m.authors.idle()
        let first = try #require(m.authors.entries.first)
        #expect(await m.openAuthorDetails(line: first.firstLine))
        let d = try #require(m.sourceControl.commitDetails)
        #expect(d.anchor == .authors(firstLine: first.firstLine) && d.commit.authorName == "Shell Tester")
        m.closeCommitDetails()
        #expect(m.sourceControl.commitDetails == nil)
        // Local changes have no commit: nothing opens.
        let e = try #require(m.editor)
        e.buffer.replace(NSRange(location: 0, length: 0), with: "// new\n")
        for _ in 0..<60 where m.authors.entries.first?.isUncommitted != true { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(await m.openAuthorDetails(line: 1) == false && m.sourceControl.commitDetails == nil)
    }
}
