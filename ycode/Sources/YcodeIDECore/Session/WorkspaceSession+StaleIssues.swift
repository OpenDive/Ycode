import Foundation
import YcodeBuild

/// No stale diagnostics (B7-F14-TESTS, bug 5). Both IDEs:
/// - A file read again from disk (a git checkout or revert outside Ycode,
///   Revert to Saved) loses at once the issues computed for its old text:
///   the language server's live issues and the last build's issues for
///   it. The server checks the new text and its answer shows.
/// - A file edited since the last build: once the language server has
///   checked its current text, its live issues stand for it, and the
///   build's issues for it go (an error fixed by an edit loses its band
///   and its Issue navigator row after the next check). Test failures are
///   results of a run, not of the text: they stay until the next run.
extension WorkspaceSession {
    /// The editor replaced a file's text with the disk's.
    /// Observers hear of it only when an issue went: an empty pass sent
    /// to the editor would end its own hold on the issues it dropped for
    /// the reload (`IssueLineTracker.reloaded`).
    public func fileReloadedFromDisk(_ path: String, text: String) {
        language?.reloaded(URL(fileURLWithPath: path), text: text)
        let p = IssueMerge.canonicalPath(path)
        let failures = testFailureMessages
        let kept = issues.filter { d in
            guard let f = d.location?.file, IssueMerge.canonicalPath(f) == p else { return true }
            return failures.contains(d.message)
        }
        noteFileEdited(path)
        if kept.count != issues.count {
            issues = kept
            notify(.issues)
        }
    }

    /// The last build's issues that still stand: not those of a file
    /// edited since the build whose current text the language server has
    /// checked (test failures always stand).
    var buildIssuesStillStanding: [Diagnostic] {
        let edited = issueEditState.editedSinceBuild
        guard includeLiveIssues, let language, !edited.isEmpty, !issues.isEmpty else { return issues }
        let checked = Set(language.checkedPaths.map(IssueMerge.canonicalPath)).intersection(edited)
        guard !checked.isEmpty else { return issues }
        let failures = testFailureMessages
        return issues.filter { d in
            guard let f = d.location?.file, checked.contains(IssueMerge.canonicalPath(f)) else { return true }
            return failures.contains(d.message)
        }
    }
}
