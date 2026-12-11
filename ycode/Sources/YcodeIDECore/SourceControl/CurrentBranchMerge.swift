import Foundation

/// The current branch's context menu (P-136; parity 2026-11-15, D-040): a
/// disabled "Current location" header, then the branch items, then
/// Merge from Branch… and Merge into Branch…. Both ask for the other
/// branch in the merge alert with a pop-up of the local branches
/// (`merge-sheet.md` §12 item 7, as Integrate ▸ Merge…).
public enum CurrentBranchMenuText {
    public static let header = "Current location"
    public static let mergeFrom = "Merge from Branch…"
    public static let mergeInto = "Merge into Branch…"

    static func q(_ s: String) -> String { "\u{201C}\(s)\u{201D}" }

    /// Merge into Branch…'s alert: the current branch is merged into the
    /// chosen one, which is checked out first (Ycode's wording; the
    /// reference's alert for this item was not captured).
    public static func intoTitle(target: String) -> String { "Are you sure you want to merge into \(q(target))?" }
    public static func intoMessage(target: String, current: String) -> String {
        "Changes from your current branch (\(q(current))) will be merged into \(q(target)), which is checked out first."
    }
}

extension GitRepository {
    /// Merge into Branch…: checks out `target` (refused while tracked files
    /// have changes, so nothing is carried along) and merges the branch that
    /// was current into it. Conflicts stop the merge on `target`, as any
    /// merge does.
    public func mergeCurrent(into target: String, style: MergeStyle = .fastForwardIfPossible) throws -> IntegrationResult {
        guard let source = currentBranch() else {
            throw GitError(description: "HEAD is not on a branch. Check out a branch first.")
        }
        guard source != target else { throw GitError(description: "\u{201C}\(target)\u{201D} is the current branch.") }
        try checkout(target, changes: .refuse)
        return try merge(source, style: style)
    }
}
