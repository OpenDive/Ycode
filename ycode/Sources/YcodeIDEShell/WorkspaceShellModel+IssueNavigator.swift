import Foundation
import YcodeBuild
import YcodeIDECore

/// The Issue navigator's filtering on the Linux IDE, as the macOS IDE's
/// (`reference-ui-2.md` §1, §1.8; parity inventory P-046, L-117): the
/// filter-options pull-down (Additional Filtering ▸ Deprecation, Add Filter
/// ▸ Kind = Build / ≠ Deprecation, Clear Recents; `IssueNavigatorModel.
/// menuEntries`) and the field's two toggles, "Show only issues from open
/// documents and recently built sources" and "Show only errors".
extension WorkspaceShellModel {
    /// The navigator's groups for these issues through the options and toggles.
    func issueNavigatorGroups(_ shown: [Diagnostic]) -> [IssueGroupRow] {
        let nav = ShellNavigator.issues.selectorIndex
        var model = issueFilter
        model.errorsOnly = isFilterToggleOn(1, navigator: nav)
        let recent: Set<String>? = isFilterToggleOn(0, navigator: nav) ? issueRecentFiles : nil
        return IssueRows.tree(shown, grouping: session.issueGrouping, model: model,
                              keepFile: { f in recent.map { $0.contains(IssueMerge.canonicalPath(f)) } ?? true })
    }

    /// The files of "open documents and recently built sources": the files
    /// opened in this window (as the macOS IDE's `recentFiles`).
    var issueRecentFiles: Set<String> {
        Set((Array(history.items) + Array(openDocuments.keys) + (document.map { [$0.path] } ?? [])).map(IssueMerge.canonicalPath))
    }

    /// The options pull-down's entries.
    public var issueFilterMenu: [IssueNavigatorModel.MenuEntry] { issueFilter.menuEntries }

    /// An options item chosen (its tag).
    public func chooseIssueFilter(tag: Int) {
        guard issueFilter.choose(tag: tag) else { return }
        syncIssues()
    }

    /// The field's placeholder: the tokens that apply, else "Filter".
    public var issueFilterPlaceholder: String { issueFilter.filterPlaceholder }
}
