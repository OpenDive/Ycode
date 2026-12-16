import Foundation

/// A commit's file diffs under its header in a history (P-134; parity
/// 2026-11-15, B-S-059, B-M-069): clicking a commit shows each changed
/// file's diff inline below the header (filled +884 → +1009 ms after the
/// click in the reference), every card open, with an Expand All / Collapse
/// All button. Both IDEs show them with the commit view's diff cards.
///
/// Facts still to observe (best evidence, `docs/beta7/b7-scm.md`): whether
/// cards start open (here: open), the button's place (here: right of the
/// header) and a cap on files (here: `maximumFiles`, then a count).
public enum CommitDiffs {
    public static let expandAll = "Expand All"
    public static let collapseAll = "Collapse All"
    /// More files than this list as names only.
    public static let maximumFiles = 40
    /// The reference's fill after the click (ms), for timing checks.
    public static let referenceFill = (first: 884, settled: 1009)

    public struct File: Equatable, Sendable {
        /// Relative to the repository's root.
        public var path: String
        public var status: GitRepository.FileStatus
        /// The unified diff of the file in the commit (empty for files past
        /// the cap).
        public var diff: String
    }

    /// A unified diff without its file header (`diff --git`, `index`,
    /// `---`, `+++`): the hunks only, as the working copy's diffs.
    public static func hunks(of diff: String) -> String {
        if diff.hasPrefix("@@") { return diff }
        guard let r = diff.range(of: "\n@@") else { return "" }
        return String(diff[diff.index(after: r.lowerBound)...])
    }

    /// The button's title for the cards' state: all open → Collapse All.
    public static func toggleTitle(allOpen: Bool) -> String { allOpen ? collapseAll : expandAll }
}

extension GitRepository {
    /// Each file the commit changed with its diff against its first parent
    /// (the empty tree for a root commit).
    public func fileDiffs(in hash: String) -> [CommitDiffs.File] {
        files(in: hash).enumerated().map { i, f in
            guard i < CommitDiffs.maximumFiles else { return CommitDiffs.File(path: f.path, status: f.status, diff: "") }
            let d = (try? git(["diff-tree", "-p", "--root", "--no-commit-id", "--no-color", "--no-ext-diff", hash, "--", f.path])) ?? ""
            return CommitDiffs.File(path: f.path, status: f.status, diff: CommitDiffs.hunks(of: d))
        }
    }
}

extension GitRepository.Change {
    /// A committed file's change (a history's diff card, P-134).
    public init(committed path: String, status: GitRepository.FileStatus) {
        self.init(path: path, index: " ", worktree: " ", status: status)
    }
}
