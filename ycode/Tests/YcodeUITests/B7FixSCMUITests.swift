import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeUI

/// Beta 7's source-control fix round on macOS (B7-FIX-SCM,
/// `docs/beta7/b7-fix-scm.md`). Each test makes a throwaway repository with
/// a repository-local test identity; windows stay off the displays (the
/// offscreen guard); pictures go to `.build-ide/b7-shots/`.
@MainActor
@Suite(.serialized) struct B7FixSCMUITests {
    typealias Base = B7SCMUITests

    func window(_ dir: URL, open file: String? = nil) async throws -> WorkspaceWindowController {
        try await Base().window(dir, open: file)
    }

    func pump(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func shot(_ wc: WorkspaceWindowController, _ name: String) { Base().shot(wc, "fix-" + name) }
    /// A popover's own window (the window shot leaves it out).
    func shot(_ d: CommitDetailsViewController, _ name: String) {
        let v: NSView = d.view.window?.contentView?.superview ?? d.view
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build-ide/b7-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("mac-scm-fix-\(name).png"))
    }

    // MARK: Item 1: the IDE's own user state is not a change

    /// The interface state Ycode keeps in the package's user data
    /// (`.swiftpm/xcode/xcuserdata/<user>.xcuserdatad/ycode-ui-state.json`)
    /// and its bookmarks are not listed, staged or stashed, even with no
    /// `.gitignore`; other user data still is.
    @Test func ownUserStateIsNotAChange() async throws {
        let dir = try Base.repository("uistate")
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(".gitignore").path))
        let state = WorkspaceUserState.fileURL(container: dir, isPackage: true, user: "tester")
        var s = WorkspaceUserState()
        s.noteRecentFile(dir.appendingPathComponent("Sources/App/main.swift").path)
        s.save(to: state)
        try "[]".write(to: state.deletingLastPathComponent().appendingPathComponent("ycode-bookmarks.json"), atomically: true, encoding: .utf8)
        let repo = try #require(GitRepository(containing: dir))
        #expect(try repo.status().isEmpty)
        #expect(try repo.changes().isEmpty)
        #expect(OwnUserStateFiles.contains(".swiftpm/xcode/xcuserdata/tester.xcuserdatad/ycode-ui-state.json"))
        // The window's Changes view: "No Changes".
        let wc = try await window(dir)
        wc.showNavigator(1)
        wc.sourceControl.setMode(.changes)
        wc.sourceControl.scheduleRefresh()
        await wc.sourceControl.idle()
        pump()
        #expect(wc.navigator.rows(1).isEmpty && wc.navigator.emptyStateLines == ["No Changes"])
        // The window saves its own state there too: still nothing to commit.
        wc.userState.save(to: state)
        #expect(try repo.changes().isEmpty)
        // A real change is listed; Stage All and Stash leave the state alone.
        try "print(2)\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        let other = state.deletingLastPathComponent().appendingPathComponent("other.plist")
        try "<plist/>".write(to: other, atomically: true, encoding: .utf8)
        #expect(try repo.changes().map { ($0.path as NSString).lastPathComponent }.sorted() == ["main.swift", "other.plist"])
        try repo.stageAll()
        #expect(try Base.git(dir, "ls-files", "--others", "--exclude-standard").contains("ycode-ui-state.json"))
        #expect(!(try Base.git(dir, "diff", "--cached", "--name-only")).contains("ycode-"))
        try repo.stash(message: "")
        #expect(FileManager.default.fileExists(atPath: state.path))
        #expect(try repo.changes().isEmpty)
        wc.close()
    }

    // MARK: Item 2: Commit needs a message and staged changes

    /// §10: the main Commit segment is disabled until there is a message
    /// and something is staged; nothing is staged on the user's behalf.
    @Test func commitNeedsMessageAndStagedChanges() async throws {
        let dir = try Base.repository("staged")
        defer { try? FileManager.default.removeItem(at: dir) }
        try "print(2)\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        try "let b = 1\n".write(to: dir.appendingPathComponent("Sources/App/B.swift"), atomically: true, encoding: .utf8)
        SourceControlCoordinator.entranceReducesMotion = true
        defer { SourceControlCoordinator.entranceReducesMotion = nil }
        let wc = try await window(dir)
        let c = try #require(wc.sourceControl.enterCommitMode())
        await wc.sourceControl.idle()
        #expect(!c.commitButton.isEnabled)
        c.messageView.string = "Only main"
        c.textDidChange(Notification(name: NSText.didChangeNotification))
        #expect(!c.commitButton.isEnabled)
        #expect(await c.commit() == nil)
        #expect(try Base.git(dir, "log", "--format=%s").split(separator: "\n") == ["Initial"])
        try GitRepository(containing: dir)?.stage([dir.appendingPathComponent("Sources/App/main.swift").path])
        c.reload()
        await c.idle()
        #expect(c.commitButton.isEnabled)
        shot(wc, "commit-enabled")
        #expect(await c.commit() != nil)
        // Only the staged file went in.
        #expect(try Base.git(dir, "show", "--name-only", "--format=", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines) == "Sources/App/main.swift")
        #expect(try Base.git(dir, "status", "--porcelain").contains("B.swift"))
        // Amend needs only a message.
        c.amendSwitch.state = .on
        c.messageView.string = "Only main, amended"
        c.textDidChange(Notification(name: NSText.didChangeNotification))
        #expect(c.commitButton.isEnabled && c.commitButton.title == "Amend")
        wc.close()
    }

    // MARK: Item 3: commit mode survives a Project navigator selection

    /// §10: selecting a file in the Project navigator does not leave commit
    /// mode (the file opens behind it); a double-click or another
    /// navigator's row does.
    @Test func commitModeSurvivesProjectNavigatorSelection() async throws {
        let dir = try Base.repository("survive")
        defer { try? FileManager.default.removeItem(at: dir) }
        try "print(2)\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        SourceControlCoordinator.entranceReducesMotion = true
        defer { SourceControlCoordinator.entranceReducesMotion = nil }
        let wc = try await window(dir)
        wc.sourceControl.enterCommitMode()
        await wc.sourceControl.idle()
        #expect(wc.sourceControl.isInCommitMode)
        wc.showNavigator(0)
        let file = dir.appendingPathComponent("Package.swift").path
        wc.openFromNavigator(path: file, line: nil, modifiers: [], clickCount: 1)
        pump()
        #expect(wc.sourceControl.isInCommitMode)
        #expect(wc.editor.fileURL?.path == file)   // opened behind the commit view
        shot(wc, "commit-mode-after-project-selection")
        // A double-click leaves it (Ycode's reading).
        wc.sourceControl.hideEditor(clickCount: 2)
        #expect(!wc.sourceControl.isInCommitMode)
        // Another navigator's row leaves it too.
        wc.sourceControl.enterCommitMode()
        await wc.sourceControl.idle()
        wc.showNavigator(4)
        wc.openFromNavigator(path: file, line: nil, modifiers: [], clickCount: 1)
        #expect(!wc.sourceControl.isInCommitMode)
        wc.close()
    }

    // MARK: Item 4: the entrance's timed steps

    /// §10: the navigator switches at +393 ms, the header and scope bar
    /// appear at +668 ms, the cards at +743 ms, each in one frame; with
    /// Reduce Motion everything comes at once.
    @Test func commitModeEntranceSteps() async throws {
        let dir = try Base.repository("entrance")
        defer { try? FileManager.default.removeItem(at: dir) }
        try "print(2)\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        SourceControlCoordinator.entranceReducesMotion = false
        defer { SourceControlCoordinator.entranceReducesMotion = nil }
        let wc = try await window(dir, open: "Sources/App/main.swift")
        wc.showNavigator(0)
        let factor = max(1, UIMachineFactor.factor(try #require(wc.window), referenceMilliseconds: 9.0).factor)
        #expect(wc.sourceControl.enterCommitMode() == nil)
        // Nothing yet: the Project navigator and the file.
        #expect(wc.navigator.selectedIndex == 0 && !wc.sourceControl.isInCommitMode)
        var seen: [String] = []
        let start = Date()
        // Until all three steps are in (a loaded full-suite run has delayed
        // the main actor by tens of seconds).
        while wc.sourceControl.entranceLog.count < 3 && Date().timeIntervalSince(start) < 90 {
            try await Task.sleep(for: .milliseconds(5))
            let c = wc.sourceControl.commitEditor
            let state = "\(wc.navigator.selectedIndex)/\(c.map { $0.view.isHidden ? "hidden" : ($0.cardScroll.isHidden ? "header" : "cards") } ?? "none")"
            if seen.last != state { seen.append(state) }
        }
        await wc.sourceControl.idle()
        // In this order (a loaded runner can merge two steps into one
        // frame, so a middle state may go unseen; the log has all three).
        let order = ["0/none", "1/hidden", "1/header", "1/cards"]
        #expect(seen.first == "0/none" && seen.last == "1/cards" && seen.allSatisfy(order.contains)
                && seen.compactMap { order.firstIndex(of: $0) } == seen.compactMap { order.firstIndex(of: $0) }.sorted(), "\(seen)")
        let log = wc.sourceControl.entranceLog
        #expect(log.map(\.step) == [.navigator, .header, .cards])
        // Never early (so the steps are timed, not taken at once). How
        // late depends on the runner: other suites share the main thread
        // (tens of seconds seen in a full run), so there is no late bound.
        for (got, want) in zip(log, CommitMode.entranceSteps) {
            #expect(got.milliseconds >= Double(want.milliseconds) - 1,
                    "\(got.step): \(got.milliseconds) ms, want \(want.milliseconds)")
        }
        let c = try #require(wc.sourceControl.commitEditor)
        #expect(wc.window?.firstResponder === c.messageView)
        shot(wc, "commit-mode-entered")
        // Reduce Motion: all three steps at once.
        wc.sourceControl.setMode(.repositories)
        wc.showNavigator(0)
        SourceControlCoordinator.entranceReducesMotion = true
        let now = try #require(wc.sourceControl.enterCommitMode())
        #expect(!now.view.isHidden && !now.cardScroll.isHidden && wc.navigator.selectedIndex == 1)
        #expect(wc.sourceControl.entranceLog.allSatisfy { $0.milliseconds < 300 * factor })
        wc.close()
    }

    // MARK: Item 6: a removal at the end of a file

    /// Code Review draws a removal at the end of the file below the last
    /// line, in room made after it, not over or above it.
    @Test func endOfFileRemovalIsBelowTheLastLine() async throws {
        let lines = (1...6).map { "let v\($0) = \($0)" }.joined(separator: "\n") + "\n"
        let dir = try Base.repository("eof", files: ["Sources/App/main.swift": lines])
        defer { try? FileManager.default.removeItem(at: dir) }
        let edited = (1...5).map { "let v\($0) = \($0)" }.joined(separator: "\n") + "\n"
        try edited.write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        let wc = try await window(dir, open: "Sources/App/main.swift")
        let e = wc.editor
        await e.sourceChangesIdle()
        #expect(e.sourceChanges.map(\.firstLine) == [6] && e.sourceChanges.first?.kind == .deleted)
        // The gutter's circle sits on the boundary under line 5.
        let rows = e.gutter.visibleLines()
        let five = try #require(rows.first { $0.line == 5 })
        let circle = try #require(e.gutter.changeBarRects(rows).first)
        #expect(abs(circle.1.midY - (five.rect.minY + five.rect.height)) < 1.5, "\(circle.1) \(five.rect)")
        e.showInlineComparison(baseline: lines, source: .uncommittedChanges)
        e.finishReviewOpening()
        pump()
        let block = try #require(e.review.blocks.first)
        #expect(block.afterLastLine && block.beforeLine == 6 && block.lines == ["let v6 = 6"])
        // Room after line 5: the empty line after the final line break
        // moves down by one row; line 5 does not move.
        let r4 = try #require(e.textView.lineRect(4)), r5 = try #require(e.textView.lineRect(5))
        #expect(abs(r5.minY - r4.maxY) < 1.5)
        let end = try #require(e.textView.lineRect(6))
        #expect(abs((end.minY - r5.maxY) - Theme.lineHeight) < 1.5, "\(r5) \(end)")
        shot(wc, "eof-removal-code-review")
        wc.endCodeReview()
        wc.close()
    }

    // MARK: Item 7: no made-up author

    /// Commit mode's header shows the committer git will record; with no
    /// usable identity it shows nothing rather than a made-up name.
    @Test func commitHeaderShowsTheCommitter() async throws {
        let dir = try Base.repository("committer")
        defer { try? FileManager.default.removeItem(at: dir) }
        try "print(2)\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        try Base.git(dir, "config", "user.name", "Repo Tester")
        try Base.git(dir, "config", "user.email", "repo@ycode.invalid")
        let repo = try #require(GitRepository(containing: dir))
        #expect(repo.committer() == GitRepository.Author(name: "Repo Tester", email: "repo@ycode.invalid"))
        let c = CommitEditorController(repository: repo)
        c.loadView()
        await c.idle()
        #expect(c.authorLabel.stringValue == "Repo Tester\nrepo@ycode.invalid")
        // An empty name: git has no identity, the header stays empty.
        try Base.git(dir, "config", "user.name", "")
        #expect(repo.committer() == nil)
        c.reload()
        await c.idle()
        #expect(c.authorLabel.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(!c.authorLabel.stringValue.contains("No Author"))
        #expect(GitRepository.parseIdent("A B <a@b.invalid> 1700000000 +0000") == GitRepository.Author(name: "A B", email: "a@b.invalid"))
    }
    // MARK: Item 5: the History / Authors details popover

    /// A History inspector row's click opens the 326 × 245 popover left of
    /// the inspector: "Actions" with the caret, the commit card, Show
    /// Commit (selected) / Open in Code Review / Email <author>.
    @Test func historyRowOpensTheDetailsPopover() async throws {
        let dir = try Base.repository("details")
        defer { try? FileManager.default.removeItem(at: dir) }
        var opened: [URL] = []
        SourceControlCoordinator.openExternally = { opened.append($0) }
        defer { SourceControlCoordinator.openExternally = { NSWorkspace.shared.open($0) } }
        let wc = try await window(dir, open: "Sources/App/main.swift")
        wc.showInspector(nil)
        let i = wc.inspector
        i.select(1)
        await i.historyIdle()
        pump()
        i.selectHistoryRow(0)
        pump()
        let d = try #require(wc.sourceControl.commitDetails)
        let hash = try Base.git(dir, "rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(d.view.frame.size == NSSize(width: CommitDetailsPopover.width, height: CommitDetailsPopover.height))
        #expect(d.searchField.placeholderString == "Actions" && d.searchField.frame.width == CGFloat(CommitDetailsPopover.searchWidth))
        #expect(d.avatar.frame.size == NSSize(width: 44, height: 44))
        #expect(d.authorLabel.stringValue == "Ycode Test" && d.hashLabel.stringValue == String(hash.prefix(7)))
        #expect(d.hashLabel.accessibilityValue() as? String == "\(hash) Unverified")
        #expect(d.dateLabel.stringValue.contains(" at ") && d.messageLabel.stringValue == "Initial")
        #expect(d.rowViews.map(\.titleLabel.stringValue) == ["Show Commit", "Open in Code Review", "Email Ycode Test"])
        #expect(d.rowViews.map(\.isSelected) == [true, false, false])
        #expect(d.rowViews.allSatisfy { $0.frame.height == 24 })
        // Left of the inspector, pointing at the row (the offscreen guard
        // moves windows, so the anchor is checked, not screen frames).
        #expect(wc.sourceControl.commitDetailsAnchor?.view === i.selectedHistoryRowView && wc.sourceControl.commitDetailsAnchor?.edge == .minX)
        shot(wc, "history-details-popover")
        shot(d, "history-details-popover-content")
        // The field narrows the rows; ↓ ↓ Return runs Email.
        d.filter("review")
        #expect(d.shownActions == [.openInCodeReview])
        d.filter("")
        d.moveSelection(1)
        d.moveSelection(1)
        d.moveSelection(1)
        #expect(d.selectedRow == 2)
        d.performSelected()
        #expect(opened == [URL(string: "mailto:test@ycode.invalid")])
        // Show Commit: the commit selected in its history.
        i.selectHistoryRow(0)
        let d2 = try #require(wc.sourceControl.commitDetails)
        d2.perform(.showCommit)
        for _ in 0..<150 where wc.sourceControl.history?.selectedCommit == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(wc.sourceControl.history?.selectedCommit?.hash == hash)
        wc.close()
    }

    /// An Authors block's click: every block of the commit selected and
    /// the same popover, left of the column.
    @Test func authorsBlockOpensTheDetailsPopover() async throws {
        let lines = (1...4).map { "let v\($0) = \($0)" }.joined(separator: "\n") + "\n"
        let dir = try Base.repository("authorsdetails", files: ["Sources/App/main.swift": lines])
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try await window(dir, open: "Sources/App/main.swift")
        let e = wc.editor
        e.showsAuthors = true
        await e.authorsIdle()
        pump()
        let column = try #require(e.authorsColumn)
        let first = try #require(column.entries.first)
        column.showDetails(first)
        for _ in 0..<100 where wc.sourceControl.commitDetails == nil { try await Task.sleep(for: .milliseconds(20)) }
        let d = try #require(wc.sourceControl.commitDetails)
        #expect(!column.selectedLines.isEmpty)
        #expect(d.commit.authorName == "Ycode Test" && d.rowViews.first?.isSelected == true)
        #expect(wc.sourceControl.commitDetailsAnchor?.view === column && wc.sourceControl.commitDetailsAnchor?.edge == .minX)
        shot(wc, "authors-details-popover")
        shot(d, "authors-details-popover-content")
        // Open in Code Review: the file against the commit.
        d.perform(.openInCodeReview)
        pump()
        #expect(e.isShowingInlineComparison || e.isShowingComparison)
        wc.close()
    }
}
