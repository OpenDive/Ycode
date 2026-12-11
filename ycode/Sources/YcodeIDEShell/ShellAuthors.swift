import Foundation
import Observation
import YcodeIDECore

/// Editor ▸ Authors on the Linux IDE (P-073), as the AppKit editor's: the
/// open file's blame on the right of the text (`AuthorsColumn`), read in
/// the background when shown, on open and after an edit's pause; each
/// block's "Show details" shows the commit; a click selects every block of
/// that commit and the block under the pointer is filled
/// (`workflows-observed.md` §11).
@MainActor
@Observable
public final class ShellAuthors {
    public internal(set) var isShown = false
    /// The file the entries are for.
    public internal(set) var path: String?
    public internal(set) var entries: [AuthorsColumn.Entry] = []
    /// The clicked block's commit: all its blocks are selected.
    public internal(set) var selectedCommit: String?
    /// The first line of the block under the pointer.
    public var hoveredLine: Int?
    @ObservationIgnored var loading: Task<Void, Never>?

    public init() {}

    func load(path: String, text: String?, repo: GitRepository, gitPath: String, delay: Double = 0) {
        loading?.cancel()
        if self.path != path { entries = []; selectedCommit = nil; hoveredLine = nil }
        self.path = path
        loading = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
            guard !Task.isCancelled else { return }
            let commits = await Task.detached { repo.blame(of: gitPath, contents: text) }.value
            guard let self, !Task.isCancelled, self.isShown, self.path == path else { return }
            let e = AuthorsColumn.entries(commits.map(GitBlame.blocks) ?? [])
            if e != self.entries { self.entries = e }
        }
    }

    func clear() {
        loading?.cancel()
        loading = nil
        path = nil
        entries = []
        selectedCommit = nil
        hoveredLine = nil
    }

    /// A click on a block: selects every block of its commit (none for
    /// local changes).
    public func select(_ entry: AuthorsColumn.Entry) {
        selectedCommit = AuthorsColumn.selection(for: entry, in: entries).isEmpty ? nil : entry.commit
    }

    /// The first lines of the selected commit's blocks.
    public var selectedLines: Set<Int> {
        guard let selectedCommit else { return [] }
        return Set(entries.filter { $0.commit == selectedCommit }.map(\.firstLine))
    }

    /// The block holding `line`.
    public func entry(atLine line: Int) -> AuthorsColumn.Entry? {
        entries.first { line >= $0.firstLine && line < $0.firstLine + $0.lineCount }
    }

    /// Waits for the blame read (tests).
    public func idle() async { await loading?.value }
}

extension WorkspaceShellModel {
    public var authors: ShellAuthors { sourceControl.authors }

    /// Editor ▸ Authors (⌃⇧⌘A) and Editor Options ▸ Authors.
    public func toggleAuthors() {
        authors.isShown.toggle()
        if authors.isShown { refreshAuthors() } else { authors.clear() }
    }

    /// Reads the open file's blame again (shown only).
    func refreshAuthors(delay: Double = 0) {
        let scm = sourceControl
        guard authors.isShown, let path = document?.path, let repo = scm.repository else {
            if authors.isShown { authors.entries = [] }
            return
        }
        let text = openDocuments[path].flatMap { $0.isDirty ? $0.buffer.text : nil }
        authors.load(path: path, text: text, repo: repo, gitPath: scm.repoPath(path), delay: delay)
    }

    /// A block's "Show details": the commit that last changed the line, in
    /// its history with the commit selected, as a click in the macOS
    /// column (`showLastChange`). False for local changes.
    @discardableResult
    public func showAuthorDetails(line: Int) async -> Bool {
        let scm = sourceControl
        guard let path = document?.path, let repo = scm.repository else { return false }
        let text = openDocuments[path].flatMap { $0.isDirty ? $0.buffer.text : nil }
        let gitPath = scm.repoPath(path)
        let commits = await Task.detached { repo.blame(of: gitPath, contents: text) }.value
        guard let commits, commits.indices.contains(line - 1), !commits[line - 1].isUncommitted else { return false }
        let c = commits[line - 1]
        scm.showHistory(ref: c.hash, title: c.shortHash, branch: nil)
        await scm.idle()
        scm.selectedCommit = c.hash
        return true
    }
}
