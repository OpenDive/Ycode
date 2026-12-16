import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeUI

private let worktree = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()

/// Beta 7's source control on macOS (B7-SCM, `parity-inventory.md` P-049,
/// P-067, P-073, P-091, P-093, P-133, P-134, P-135, P-136). Each test makes
/// a throwaway repository with a test identity (never the user's); every
/// window stays off the displays (the offscreen guard); pictures go to
/// `.build-ide/b7-shots/`.
@MainActor
@Suite(.serialized) struct B7SCMUITests {
    /// Runs git in `dir` with the test identity and no signing.
    @discardableResult
    static func git(_ dir: URL, _ args: String...) throws -> String {
        try GitRepository.run("/usr/bin/git", ["-C", dir.path, "-c", "user.name=Ycode Test", "-c", "user.email=test@ycode.invalid",
                                               "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false"] + args)
    }

    /// A package in a fresh repository with one commit.
    static func repository(_ name: String, files: [String: String] = [:]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7-scm-\(name)-\(UUID().uuidString.prefix(8))")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sources/App"), withIntermediateDirectories: true)
        try "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"App\", targets: [.executableTarget(name: \"App\")])\n"
            .write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        var all = files
        if all.isEmpty { all["Sources/App/main.swift"] = "let greeting = \"Hello\"\nprint(greeting)\n" }
        for (path, text) in all {
            let u = dir.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: u, atomically: true, encoding: .utf8)
        }
        try git(dir, "init", "-q", "-b", "main")
        try git(dir, "add", "-A")
        try git(dir, "commit", "-q", "-m", "Initial")
        return dir
    }

    func window(_ dir: URL, open file: String? = nil, dark: Bool = true) async throws -> WorkspaceWindowController {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        _ = NSApplication.shared
        let wc = WorkspaceWindowController(session: WorkspaceSession(model: try WorkspaceModel(url: dir)), loadDestinations: false,
                                           startLanguageService: false, openFirstFile: false, userStateURL: nil)
        wc.window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        wc.window?.setContentSize(NSSize(width: 1400, height: 880))
        wc.showWindow(nil)
        wc.applyDefaultLayout()
        await wc.sourceControl.idle()
        if let file { wc.open(path: dir.appendingPathComponent(file).path, line: nil) }
        wc.window?.contentView?.layoutSubtreeIfNeeded()
        pump()
        return wc
    }

    func pump(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    func shot(_ wc: WorkspaceWindowController, _ name: String) {
        guard let v = wc.window?.contentView?.superview else { return }
        let dir = worktree.appendingPathComponent(".build-ide/b7-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("mac-scm-\(name).png"))
    }

    // MARK: P-049

    /// A clean repository's Changes: the centred "No Changes".
    @Test func cleanRepositoryShowsNoChanges() async throws {
        let dir = try Self.repository("clean")
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try await window(dir)
        wc.showNavigator(1)
        wc.sourceControl.setMode(.changes)
        pump()
        // §10: nothing to commit, no rows but the centred "No Changes".
        #expect(wc.navigator.rows(1).isEmpty && wc.navigator.outline.numberOfRows == 0)
        #expect(wc.navigator.emptyStateLines == ["No Changes"])
        shot(wc, "p049-clean-changes")
        // Repositories keeps its own rows.
        wc.sourceControl.setMode(.repositories)
        pump()
        #expect(!wc.navigator.rows(1).isEmpty && wc.navigator.emptyStateLines.isEmpty)
        wc.close()
    }

    // MARK: P-133

    /// Integrate ▸ Commit… is commit mode: the Changes navigator, the commit
    /// view with the message focused, syntax-coloured cards; Tab leaves the
    /// message; Commit commits.
    @Test func integrateCommitIsCommitMode() async throws {
        let dir = try Self.repository("commitmode")
        defer { try? FileManager.default.removeItem(at: dir) }
        try "let greeting = \"Hi\"\nprint(greeting)\nlet added = 2\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        let wc = try await window(dir)
        wc.showNavigator(0)
        wc.showCommitSheet(nil)
        await wc.sourceControl.idle()
        pump()
        #expect(wc.navigator.selectedIndex == 1 && wc.sourceControl.mode == .changes)
        let c = try #require(wc.sourceControl.commitEditor)
        #expect(wc.sourceControl.isInCommitMode)
        #expect(wc.window?.firstResponder === c.messageView)
        #expect(c.scope.label(forSegment: 0) == "All Changes" && c.placeholderLabel.stringValue == "Commit message (required)")
        let card = try #require(c.cards.first)
        // The added line's keyword is coloured, not the plain text colour.
        let storage = try #require(card.body.textStorage)
        let added = (storage.string as NSString).range(of: "let added")
        #expect(added.location != NSNotFound)
        let colour = storage.attribute(.foregroundColor, at: added.location, effectiveRange: nil) as? NSColor
        #expect(colour != nil && colour != NSColor.textColor)
        // B7-F14: the row's tint is drawn across the side's width (not a text attribute).
        let addedRow = storage.string.prefix(added.location).filter { $0 == "\n" }.count
        #expect((card.body as? SideBySideTextView)?.tintedRows.contains(addedRow) == true)
        shot(wc, "p133-commit-mode")
        // Tab leaves the message field.
        c.messageView.string = "Commit "
        #expect(c.textView(c.messageView, doCommandBy: #selector(NSResponder.insertTab(_:))))
        #expect(c.messageView.string == "Commit " && wc.window?.firstResponder !== c.messageView,
                "next=\(String(describing: c.messageView.nextKeyView)) valid=\(String(describing: c.messageView.nextValidKeyView)) auto=\(wc.window?.autorecalculatesKeyViewLoop ?? false)")
        // §10: the split arrow stays disabled; Stage All ↔ Unstage All.
        #expect(!c.commitMenuButton.isEnabled && c.stageAllButton.title == "Stage All")
        c.stageAll()
        await c.idle()
        #expect(c.stageAllButton.title == "Unstage All" && c.stageAllButton.isEnabled)
        c.unstageAll()
        await c.idle()
        #expect(c.stageAllButton.title == "Stage All")
        // Escape does not leave commit mode.
        _ = c.textView(c.messageView, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        wc.window?.firstResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: nil)
        pump()
        #expect(wc.sourceControl.isInCommitMode)
        c.messageView.string = "Commit from commit mode"
        c.textDidChange(Notification(name: NSText.didChangeNotification))
        #expect(!c.commitMenuButton.isEnabled && c.commitButton.title == "Commit")
        // P-133: a message alone does not enable Commit; staged changes do.
        #expect(!c.commitButton.isEnabled)
        let refused = await c.commit()
        #expect(refused == nil)
        c.stageAll()
        await c.idle()
        #expect(c.commitButton.isEnabled)
        let hash = await c.commit()
        #expect(hash != nil)
        #expect(try Self.git(dir, "log", "-1", "--format=%s").trimmingCharacters(in: .whitespacesAndNewlines) == "Commit from commit mode")
        wc.close()
    }

    // MARK: P-136

    /// The current branch's menu: "Current location", the merge section;
    /// Merge into Branch… merges the current branch into the chosen one.
    @Test func currentBranchMenuMergesIntoAnotherBranch() async throws {
        let dir = try Self.repository("mergeinto")
        defer { try? FileManager.default.removeItem(at: dir) }
        try Self.git(dir, "branch", "dev")
        try "print(\"main\")\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        try Self.git(dir, "commit", "-q", "-am", "Main work")
        let wc = try await window(dir)
        wc.sourceControl.scheduleRefresh()
        await wc.sourceControl.idle()
        let items = wc.sourceControl.rowMenuItems(forKey: "branch:main")
        #expect(items.first?.title == "Current location" && items.first?.isEnabled == false)
        #expect(items.map(\.title).contains("Merge from Branch…") && items.map(\.title).contains("Merge into Branch…"))
        let alert = try #require(wc.sourceControl.presentMergeAlert(branch: "dev", choices: ["dev"], into: true))
        #expect(alert.mergesInto && alert.titleField.stringValue.contains("\u{201C}dev\u{201D}"))
        shot(wc, "p136-merge-into-alert")
        alert.merge(nil)
        pump(0.3)
        await wc.sourceControl.idle()
        #expect(try Self.git(dir, "branch", "--show-current").trimmingCharacters(in: .whitespacesAndNewlines) == "dev")
        #expect(try Self.git(dir, "log", "-1", "--format=%s").trimmingCharacters(in: .whitespacesAndNewlines) == "Main work")
        wc.close()
    }

    // MARK: P-135

    /// A change bar's click opens Show Change, Stage Change, Discard Change;
    /// Stage Change stages only that region; Discard Change returns only
    /// that region (undoably); Show Change opens Code Review with the
    /// removed lines above the new ones and the "‹ n changes ›" bar, which
    /// is not there outside Code Review.
    @Test func changeBarMenuAndInlineDeletions() async throws {
        let lines = (1...12).map { "let v\($0) = \($0)" }.joined(separator: "\n") + "\n"
        let dir = try Self.repository("changebar", files: ["Sources/App/main.swift": lines])
        defer { try? FileManager.default.removeItem(at: dir) }
        var edited = lines.replacingOccurrences(of: "let v2 = 2\n", with: "let v2 = 20\n")
        edited = edited.replacingOccurrences(of: "let v10 = 10\n", with: "let ten = 10\n")
        try edited.write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        let wc = try await window(dir, open: "Sources/App/main.swift")
        let e = wc.editor
        await e.sourceChangesIdle()
        #expect(e.sourceChanges.map(\.firstLine) == [2, 10])
        // Not in Code Review: no changes bar.
        #expect(e.reviewBar.superview == nil && wc.debugArea.reviewSlot.arrangedSubviews.isEmpty)
        let menu = try #require(wc.popUpChangeBarMenu(line: 2, in: e))
        #expect(menu.items.map(\.title) == ["Show Change", "Stage Change", "Discard Change"])
        #expect(menu.items.allSatisfy { $0.isEnabled })

        // Stage Change: only line 2's region goes into the index.
        await wc.stageChange(line: 2, in: e)?.value
        await e.sourceChangesIdle()
        let cached = try Self.git(dir, "diff", "--cached", "-U0")
        #expect(cached.contains("+let v2 = 20") && !cached.contains("ten"))
        #expect(e.sourceChanges.first { $0.firstLine == 2 }?.staged == true)
        #expect(wc.popUpChangeBarMenu(line: 2, in: e)?.items.dropFirst().allSatisfy { !$0.isEnabled } == true)

        // Discard Change on line 10: back to the index's line, one undo step.
        wc.performChangeBarAction(.discard, line: 10, in: e)
        #expect(e.text.contains("let v10 = 10\n") && e.text.contains("let v2 = 20\n"))
        e.textView.undoManager?.undo()
        #expect(e.text.contains("let ten = 10\n"))

        // Show Change: Code Review, inline, opening in steps (+179 → +437 ms).
        wc.performChangeBarAction(.show, line: 10, in: e)
        #expect(e.isShowingInlineComparison)
        #expect(e.review.opening < 1)
        e.finishReviewOpening()
        pump()
        let block = try #require(e.review.blocks.first { $0.beforeLine == 10 })
        #expect(block.lines == ["let v10 = 10"])
        #expect(e.reviewBar.superview === wc.debugArea.reviewSlot)
        #expect(e.reviewBar.count.stringValue == "2 changes")
        // The new line sits below the room its removed line takes.
        let r9 = try #require(e.textView.lineRect(9)), r10 = try #require(e.textView.lineRect(10))
        #expect(abs((r10.minY - r9.maxY) - Theme.lineHeight) < 1.5, "\(r9) \(r10) opening=\(e.review.opening)")
        shot(wc, "p135-inline-deletions")
        wc.endCodeReview()
        #expect(e.reviewBar.superview == nil && e.review.blocks.isEmpty)
        let r10b = try #require(e.textView.lineRect(10))
        #expect(abs(r10b.minY - (try #require(e.textView.lineRect(9))).maxY) < 1.5)
        wc.close()
    }

    // MARK: P-073

    /// Editor ▸ Authors: a 210-pt column on the right of the text, the
    /// text re-wrapped before it; two lines per block; "• Not Committed";
    /// each block a "Show details" button.
    @Test func authorsColumnOnTheRight() async throws {
        let lines = (1...6).map { "let v\($0) = \($0)" }.joined(separator: "\n") + "\n"
        let dir = try Self.repository("authors", files: ["Sources/App/main.swift": lines])
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try await window(dir, open: "Sources/App/main.swift")
        let e = wc.editor
        let thin = e.gutter.ruleThickness
        let before = e.textContainerEnd
        e.showsAuthors = true
        await e.authorsIdle()
        pump()
        let column = try #require(e.authorsColumn)
        // §11: 250 points at the right, ending at the minimap; the text is
        // not re-wrapped.
        #expect(column.frame.width == 250)
        #expect(abs(e.textContainerEnd - before) < 1)
        #expect(e.gutter.ruleThickness == thin)
        let first = try #require(column.entries.first)
        #expect(first.title == "Ycode Test" && first.message == "Initial" && first.date.contains(","))
        // A click selects every block of the commit; hover fills a block.
        // (The details, the commit in its history, are not opened here.)
        let details = e.gutter.onAuthorsClick
        e.gutter.onAuthorsClick = nil
        column.showDetails(first)
        e.gutter.onAuthorsClick = details
        #expect(column.selectedLines == AuthorsColumn.selection(for: first, in: column.entries) && !column.selectedLines.isEmpty)
        column.setHovered(line: first.firstLine)
        #expect(column.hoveredLine == first.firstLine)
        column.setHovered(line: nil)
        let ax = (column.accessibilityChildren() as? [NSAccessibilityElement]) ?? []
        #expect(ax.first?.accessibilityLabel() == "Show details" && ax.first?.accessibilityRole() == .button)
        // A local change: "• Not Committed".
        e.textView.setSelectedRange(NSRange(location: 0, length: 0))
        e.textView.insertText("// new\n", replacementRange: NSRange(location: 0, length: 0))
        e.refreshBlame()
        await e.authorsIdle()
        #expect(column.entries.first?.title == "\u{2022} Not Committed")
        shot(wc, "p073-authors")
        e.showsAuthors = false
        pump()
        #expect(e.authorsColumn == nil && abs(e.textContainerEnd - before) < 1)
        wc.close()
    }

    // MARK: P-134

    /// A history commit's file diffs under its header, every card open,
    /// with Collapse All / Expand All.
    @Test func historyCommitShowsItsDiffs() async throws {
        let dir = try Self.repository("diffs", files: ["Sources/App/main.swift": "print(1)\n", "Sources/App/Other.swift": "let a = 1\n"])
        defer { try? FileManager.default.removeItem(at: dir) }
        try "print(2)\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        try "let a = 2\n".write(to: dir.appendingPathComponent("Sources/App/Other.swift"), atomically: true, encoding: .utf8)
        try Self.git(dir, "commit", "-qam", "Two files")
        let wc = try await window(dir)
        let h = try #require(wc.sourceControl.showHistory(ref: "main", branch: "main"))
        await h.idle()
        let commit = try #require(h.shown.first { $0.subject == "Two files" })
        h.select(commit)
        await h.idle()
        pump()
        #expect(h.diffCards.count == 2)
        #expect(h.diffCards.allSatisfy { !$0.isCollapsed })
        #expect(!h.expandButton.isHidden && h.expandButton.title == CommitDiffs.collapseAll)
        shot(wc, "history-diffs")
        h.toggleAllDiffs()
        #expect(h.diffCards.allSatisfy { $0.isCollapsed } && h.expandButton.title == CommitDiffs.expandAll)
        h.toggleAllDiffs()
        #expect(h.diffCards.allSatisfy { !$0.isCollapsed } && h.expandButton.title == CommitDiffs.collapseAll)
    }

    // MARK: P-093

    /// History inspector rows: 41 points, author over message on the left,
    /// the id badge over the short date on the right, no hover; a click
    /// selects the row.
    @Test func historyInspectorRows() async throws {
        let dir = try Self.repository("rows")
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try await window(dir, open: "Sources/App/main.swift")
        let i = wc.inspector
        i.select(1)
        await i.historyIdle()
        pump()
        let rows = (i.view.subviews.flatMap(\.allSubviewsB7SCM)).compactMap { $0 as? HistoryInspectorRow }
        let row = try #require(rows.first)
        row.layoutSubtreeIfNeeded()
        #expect(row.frame.height == CGFloat(HistoryInspectorLook.rowHeight))
        #expect(row.left.frame.minX < row.right.frame.minX)
        #expect(i.historyRows.first?.author == "Ycode Test" && i.historyRows.first?.subject == "Initial")
        #expect(i.historyRows.first?.date == HistoryInspectorLook.date(Date()))
        // §10: no hover highlight (no tracking area); a click selects the row.
        #expect(!HistoryInspectorLook.highlightsOnHover && row.trackingAreas.isEmpty)
        #expect(!row.isSelected)
        i.selectHistoryRow(0)
        #expect(row.isSelected)
        shot(wc, "history-inspector-rows")
    }

    // MARK: P-091

    /// Two files selected in the project navigator: the File inspector for
    /// both ("Multiple Values", the tags field, a checkbox per target with
    /// "these files" help, Text Settings); back to one, its own.
    @Test func fileInspectorForSeveralFiles() async throws {
        let dir = try Self.repository("multi", files: ["Sources/App/main.swift": "print(1)\n", "Sources/App/Other.swift": "let a = 1\n"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try await window(dir, open: "Sources/App/main.swift")
        let i = wc.inspector
        i.select(0)
        let a = dir.appendingPathComponent("Sources/App/main.swift"), b = dir.appendingPathComponent("Sources/App/Other.swift")
        var set: [(String, String, Bool)] = []
        i.fileInfo = { url in
            FileInspectorInfo(memberships: [TargetMembership(targetID: "T1", name: "App", isMember: url == a, isEditable: true)])
        }
        i.onSetMembership = { url, id, member in set.append((url.lastPathComponent, id, member)) }
        i.show(files: [a, b])
        #expect(i.shownFiles == [a, b])
        // §4: "Multiple Values", Type, disabled Location with a folder
        // button, the tags field, the membership table and its buttons.
        #expect(i.sectionTitles == MultipleFileInspector.sections)
        #expect(i.nameField?.stringValue == "" && i.nameField?.isEnabled == false && i.nameField?.placeholderString == "Multiple Values")
        #expect(i.rowValues.contains { $0 == ("Full Path", "Multiple Values") })
        #expect(i.rowValues.contains { $0 == ("Type", "Default - Swift Source") })
        #expect(i.fileControls["Choose Location"] != nil)
        let tags = try #require(i.fileControls["On Demand Resource Tags"] as? NSTokenField)
        #expect(!tags.isEnabled && tags.placeholderString == "Only resources are taggable")
        let add = try #require(i.fileControls["Add Target"] as? NSButton), remove = try #require(i.fileControls["Remove Target"] as? NSButton)
        let edit = try #require(i.fileControls["Edit Target Membership"] as? NSButton)
        #expect(add.isEnabled && add.toolTip == "Choose which targets include these files")
        #expect(!remove.isEnabled && remove.toolTip == "Remove these files from selected targets")
        #expect(!edit.isEnabled && edit.toolTip == "Edit target membership options")
        let box = try #require(i.fileControls["Target App"] as? NSButton)
        #expect(box.state == .mixed && box.toolTip?.contains("these files") == true)
        box.performClick(nil)
        #expect(set.map(\.0).sorted() == ["Other.swift", "main.swift"] && set.allSatisfy { $0.1 == "T1" && $0.2 })
        shot(wc, "file-inspector-two-files")
        i.show(file: a)
        #expect(i.shownFiles.isEmpty && i.nameField?.stringValue == "main.swift")
        // From the navigator: two file rows selected.
        let o = wc.navigator.outlineView
        o.expandItem(nil, expandChildren: true)
        let rows = (0..<o.numberOfRows).filter { r in
            guard let item = o.item(atRow: r) as? OutlineItem, let p = item.path else { return false }
            return p.hasSuffix("main.swift") || p.hasSuffix("Other.swift")
        }
        try #require(rows.count == 2)
        o.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
        pump()
        #expect(i.shownFiles.count == 2)
    }
}

private extension NSView {
    var allSubviewsB7SCM: [NSView] { [self] + subviews.flatMap(\.allSubviewsB7SCM) }
}
