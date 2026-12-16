import Foundation
import YcodeIDECore

/// Code Review and the change-bar menu on the Linux IDE (P-067, P-135), as
/// the AppKit window's (`WorkspaceWindowController+CodeReview.swift`,
/// `+ChangeBarMenu.swift`).
extension WorkspaceShellModel {
    public var codeReview: ShellCodeReview { sourceControl.review }

    /// Editor ▸ Code Review (⌥⇧⌘↩) and the toolbar's Code Review segment:
    /// on for the open file, or off.
    @discardableResult
    public func toggleCodeReview() -> Bool {
        if codeReview.isOn {
            codeReview.stop()
            return false
        }
        return startCodeReview()
    }

    /// Starts Code Review on the open file; false outside git or without
    /// a text file.
    @discardableResult
    public func startCodeReview() -> Bool {
        let scm = sourceControl
        guard let path = document?.path, let e = editor, let repo = scm.repository else { return false }
        endAssistantForCodeReview()
        codeReview.currentText = { [weak self] in self?.openDocuments[path]?.buffer.text }
        codeReview.start(path: path, text: e.buffer.text, repo: repo, gitPath: scm.repoPath(path))
        return true
    }

    public func endCodeReview() { codeReview.stop() }

    /// A History inspector row (P-093): Code Review on the open file
    /// against that commit, as the AppKit `showHistoryCommit`.
    @discardableResult
    public func showHistoryCommit(_ commit: GitRepository.Commit) -> Bool {
        if codeReview.isOn { codeReview.stop() }
        codeReview.rightSource = .commit(hash: commit.hash, title: "\(commit.shortHash) \(commit.subject)")
        guard startCodeReview() else {
            codeReview.rightSource = .lastCommit
            return false
        }
        return true
    }

    /// ‹ / ›: the previous or next change, revealed.
    public func stepReviewChange(forward: Bool) {
        guard let path = codeReview.path, let line = codeReview.step(forward: forward) else { return }
        open(path, line: line)
    }

    /// Show Change: Code Review on the open file, on the change at `line`.
    public func showChangeInCodeReview(line: Int) {
        guard let path = document?.path else { return }
        if codeReview.path != path {
            if codeReview.isOn { codeReview.stop() }
            guard startCodeReview() else { return }
        }
        Task { [weak self] in
            guard let self else { return }
            await self.codeReview.idle()
            if self.codeReview.select(containing: line) != nil { self.open(path, line: line) }
        }
    }

    // MARK: The change bar's menu (P-135)

    /// The menu for the change bar on `line` of the open file (empty: no
    /// bar there).
    public func changeBarItems(line: Int) -> [ChangeBarMenu.Item] {
        let scm = sourceControl
        guard let path = document?.path, scm.changeRegionsPath == path,
              let region = scm.changeRegions.first(where: { $0.contains(line: line) }) else { return [] }
        return ChangeBarMenu.items(for: region)
    }

    /// The bar the pointer opened its menu on.
    public func openChangeBarMenu(line: Int) -> Bool {
        guard !changeBarItems(line: line).isEmpty else { return false }
        codeReview.menuLine = line
        codeReview.menuRequests += 1
        codeReview.isChangeBarPopoverOpen = true
        return true
    }

    /// Closes the change bar's popover (a click outside, Escape, a command).
    /// Closes the change bar's popover; false when none was open (Escape
    /// then goes on to the editor's other uses).
    @discardableResult
    public func closeChangeBarPopover() -> Bool {
        guard codeReview.isChangeBarPopoverOpen else { return false }
        codeReview.isChangeBarPopoverOpen = false
        return true
    }

    /// The region the open popover acts on (nil when it is closed).
    public var changeBarPopoverRegion: SourceChangeRegion? {
        guard codeReview.isChangeBarPopoverOpen, let line = codeReview.menuLine, let path = document?.path,
              sourceControl.changeRegionsPath == path else { return nil }
        return sourceControl.changeRegions.first { $0.contains(line: line) }
    }

    /// One of the menu's actions on the region at `line` of the open file.
    public func performChangeBarAction(_ action: ChangeBarMenu.Action, line: Int) {
        closeChangeBarPopover()
        switch action {
        case .show: showChangeInCodeReview(line: line)
        case .stage: stageChange(line: line)
        case .discard: discardChange(line: line)
        }
    }

    /// Stage Change: only the region's lines go into the index.
    @discardableResult
    public func stageChange(line: Int) -> Task<Void, Never>? {
        let scm = sourceControl
        guard let path = document?.path, let e = editor, let repo = scm.repository else { return nil }
        let text = e.buffer.text, gitPath = scm.repoPath(path)
        return Task { [weak self] in
            _ = await Task.detached { try? repo.stageChange(of: gitPath, line: line, workingText: text) }.value
            guard let self else { return }
            self.sourceControl.forgetBaseline(of: path)
            self.sourceControl.refresh()
        }
    }

    /// Discard Change: the region's lines return to the index version, as
    /// one edit Edit ▸ Undo takes back; the file is not saved.
    public func discardChange(line: Int) {
        guard let path = document?.path, let b = editor?.buffer, let base = sourceControl.changeBaseline(of: path),
              let hunk = ChangeHunk.at(line: line, text: b.text, base: base) else { return }
        let edit = hunk.revertEdit(of: b.text, base: base)
        b.replace(edit.range, with: edit.replacement, actionName: ChangeBarMenu.discardTitle)
    }
}
