import AppKit
import YcodeIDECore

/// The commit details popover (P-093, P-073; `CommitDetailsPopover`): a
/// click on a History inspector row or an Authors block opens it to the
/// left of the inspector or the column, its arrow pointing right at the
/// row or block. Show Commit shows the commit in its history; Open in Code
/// Review compares the file with it; Email <author> writes to the author.
extension SourceControlCoordinator {
    /// Where Email <author> goes (tests replace it: nothing is opened).
    public static var openExternally: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// The popover's content while it is open.
    public var commitDetails: CommitDetailsViewController? { commitDetailsPopover?.contentViewController as? CommitDetailsViewController }

    /// Opens the popover for `commit` next to `rect` in `view`.
    @discardableResult
    public func showCommitDetails(_ commit: GitRepository.Commit, file: URL?, relativeTo rect: NSRect, of view: NSView) -> CommitDetailsViewController {
        commitDetailsPopover?.close()
        let vc = CommitDetailsViewController(commit: commit)
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = false   // §10: it appears in one step
        pop.contentViewController = vc
        pop.contentSize = NSSize(width: CommitDetailsPopover.width, height: CommitDetailsPopover.height)
        vc.onClose = { [weak pop] in pop?.close() }
        vc.onAction = { [weak self] a in self?.performCommitDetailsAction(a, commit: commit, file: file) }
        commitDetailsPopover = pop
        commitDetailsAnchor = (view, CommitDetailsPopover.opensLeft ? .minX : .maxX)
        if view.window != nil {
            pop.show(relativeTo: rect, of: view, preferredEdge: commitDetailsAnchor?.edge ?? .minX)
        } else {
            _ = vc.view
        }
        return vc
    }

    /// Runs one of the popover's actions.
    public func performCommitDetailsAction(_ a: CommitDetailsPopover.Action, commit: GitRepository.Commit, file: URL?) {
        switch a {
        case .showCommit:
            Task { _ = await showCommit(hash: commit.hash) }
        case .openInCodeReview:
            if let file { owner.showHistoryCommit(commit, of: file) } else { NSSound.beep() }
        case .email:
            if let url = CommitDetailsPopover.mailURL(commit.authorEmail) { Self.openExternally(url) } else { NSSound.beep() }
        }
    }

    /// Shows `hash` selected in its history (Show Commit).
    @discardableResult
    public func showCommit(hash: String) async -> Bool {
        guard let h = showHistory(ref: hash, branch: nil) else { return false }
        await h.idle()
        h.select(h.shown.first { $0.hash == hash })
        return true
    }

    /// An Authors block's click: the popover for the commit of `line`,
    /// left of the column (nothing for local changes).
    public func showAuthorsDetails(line: Int, in e: SourceEditorController) async {
        guard let repo = repository, let url = e.fileURL else { return }
        let contents = e.isDirty ? e.text : nil, path = url.path
        let commit = await Task.detached { () -> GitRepository.Commit? in
            guard let blame = repo.blame(of: path, contents: contents), blame.indices.contains(line - 1), !blame[line - 1].isUncommitted else { return nil }
            return repo.commit(blame[line - 1].hash)
        }.value
        guard let commit, let column = e.authorsColumn,
              let entry = column.entries.first(where: { line >= $0.firstLine && line < $0.firstLine + max(1, $0.lineCount) }),
              let rect = column.rect(of: entry) else { return }
        showCommitDetails(commit, file: url, relativeTo: rect, of: column)
    }
}
