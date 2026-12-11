import Foundation
import YcodeIDECore

/// A history's commit diffs (P-134, `CommitDiffs`): Expand All / Collapse
/// All and one card's disclosure.
extension SourceControlShellModel {
    public var commitDiffsAllOpen: Bool {
        guard let d = commitDetail, !d.diffs.isEmpty else { return false }
        return collapsedCommitDiffs.isEmpty
    }

    public var commitDiffsToggleTitle: String { CommitDiffs.toggleTitle(allOpen: commitDiffsAllOpen) }

    /// Expand All opens every card; Collapse All closes them.
    public func toggleAllCommitDiffs() {
        guard let d = commitDetail else { return }
        collapsedCommitDiffs = commitDiffsAllOpen ? Set(d.diffs.map(\.path)) : []
    }

    public func toggleCommitDiff(_ path: String) {
        if collapsedCommitDiffs.contains(path) { collapsedCommitDiffs.remove(path) } else { collapsedCommitDiffs.insert(path) }
    }
}
