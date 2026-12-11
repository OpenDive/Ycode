import Foundation
import YcodeIDECore

/// The commit details popover on the Linux IDE (P-093, P-073;
/// `CommitDetailsPopover`), as the AppKit `CommitDetailsViewController`:
/// a click on a History inspector row or an Authors block opens it to the
/// left of the row or block. The "Actions" field narrows the rows; ↑ ↓
/// move the selection; Return or a click runs it and closes the popover.
public struct CommitDetailsState: Equatable, Sendable {
    public enum Anchor: Equatable, Sendable {
        /// A History inspector row (the commit's hash).
        case historyRow(String)
        /// An Authors block (its first line).
        case authors(firstLine: Int)
    }

    public var commit: GitRepository.Commit
    public var anchor: Anchor
    /// The file Open in Code Review compares (the open file).
    public var file: String?
    public var query = ""
    public var selectedRow = 0

    /// The rows the field's text leaves.
    public var actions: [CommitDetailsPopover.Action] { CommitDetailsPopover.actions(matching: query, author: commit.authorName) }
    public func title(_ a: CommitDetailsPopover.Action) -> String { CommitDetailsPopover.title(a, author: commit.authorName) }
    public func isEnabled(_ a: CommitDetailsPopover.Action) -> Bool { CommitDetailsPopover.isEnabled(a, email: commit.authorEmail) }
    /// The short hash's accessibility value: the full hash and "Unverified".
    public var hashAccessibilityValue: String { CommitDetailsPopover.hashAccessibilityValue(hash: commit.hash, signature: commit.signature) }
    public var date: String { CommitDetailsPopover.date(commit.date) }
}

extension WorkspaceShellModel {
    /// Opens the popover for `commit` at `anchor`.
    public func openCommitDetails(_ commit: GitRepository.Commit, anchor: CommitDetailsState.Anchor) {
        sourceControl.commitDetails = CommitDetailsState(commit: commit, anchor: anchor, file: document?.path)
    }

    public func closeCommitDetails() { sourceControl.commitDetails = nil }

    /// A History inspector row's click: the row selected and the popover.
    public func openHistoryRowDetails(_ commit: GitRepository.Commit) {
        openCommitDetails(commit, anchor: .historyRow(commit.hash))
    }

    /// An Authors block's click: the popover for the commit of `line`
    /// (nothing for local changes).
    @discardableResult
    public func openAuthorDetails(line: Int) async -> Bool {
        let scm = sourceControl
        guard let path = document?.path, let repo = scm.repository,
              let entry = authors.entry(atLine: line) else { return false }
        let text = openDocuments[path].flatMap { $0.isDirty ? $0.buffer.text : nil }
        let gitPath = scm.repoPath(path)
        let commit = await Task.detached { () -> GitRepository.Commit? in
            guard let blame = repo.blame(of: gitPath, contents: text), blame.indices.contains(line - 1), !blame[line - 1].isUncommitted else { return nil }
            return repo.commit(blame[line - 1].hash)
        }.value
        guard let commit, document?.path == path else { return false }
        openCommitDetails(commit, anchor: .authors(firstLine: entry.firstLine))
        return true
    }

    /// The field's text narrows the rows (the first stays selected).
    public func filterCommitDetails(_ text: String) {
        guard var d = sourceControl.commitDetails else { return }
        d.query = text
        d.selectedRow = 0
        sourceControl.commitDetails = d
    }

    /// ↑ (-1) or ↓ (+1).
    public func moveCommitDetailsSelection(_ delta: Int) {
        guard var d = sourceControl.commitDetails else { return }
        d.selectedRow = CommitDetailsPopover.move(d.selectedRow, by: delta, count: d.actions.count)
        sourceControl.commitDetails = d
    }

    /// Return: runs the selected row.
    public func performSelectedCommitDetails() {
        guard let d = sourceControl.commitDetails, d.actions.indices.contains(d.selectedRow) else { return }
        performCommitDetails(d.actions[d.selectedRow])
    }

    /// Runs an action and closes the popover. Show Commit shows the commit
    /// in its history; Open in Code Review compares the file with it;
    /// Email <author> writes to the author.
    public func performCommitDetails(_ a: CommitDetailsPopover.Action) {
        guard let d = sourceControl.commitDetails, d.isEnabled(a) else { return }
        closeCommitDetails()
        let c = d.commit
        switch a {
        case .showCommit:
            Task { [weak self] in await self?.showCommit(hash: c.hash, title: c.shortHash) }
        case .openInCodeReview:
            if let f = d.file, f != document?.path { open(f) }
            showHistoryCommit(c)
        case .email:
            if let url = CommitDetailsPopover.mailURL(c.authorEmail) { sourceControl.openExternally(url) }
        }
    }

    /// Shows `hash` selected in its history (Show Commit).
    public func showCommit(hash: String, title: String) async {
        let scm = sourceControl
        scm.showHistory(ref: hash, title: title, branch: nil)
        await scm.idle()
        scm.selectedCommit = hash
    }
}
