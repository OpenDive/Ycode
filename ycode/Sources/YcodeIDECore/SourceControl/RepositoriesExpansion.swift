import Foundation

/// The Repositories navigator's expansion (B7-F14, observed): the tree opens
/// collapsed (the repositories are visible, their children are not), the
/// rows the person opens are remembered per workspace (the workspace's user
/// state, `WorkspaceUserState.sourceControlExpandedRows`), and an
/// option-click on a disclosure triangle expands or collapses that row and
/// every row under it. Both IDEs keep the expanded rows' keys ("repository",
/// "group:Branches", "folder:…", "remote:origin", …) and apply this.
public enum RepositoriesExpansion {
    /// Nothing is expanded at first: the repository rows show, closed. (It
    /// replaces the first view of `RepositoriesViewStyle.initiallyCollapsed`,
    /// which opened the repository and Branches.)
    public static let initial: Set<String> = []

    /// The expanded keys after a disclosure click on `key`: on or off, and
    /// with `recursive` (option-click) the same for `descendants`, the
    /// expandable rows under it.
    public static func toggled(_ expanded: Set<String>, key: String, on: Bool, recursive: Bool, descendants: [String]) -> Set<String> {
        var out = expanded
        let keys = [key] + (recursive ? descendants : [])
        if on { out.formUnion(keys) } else { out.subtract(keys) }
        return out
    }

    /// The saved form: sorted, so the user state file does not change when
    /// nothing did.
    public static func saved(_ expanded: Set<String>) -> [String] { expanded.sorted() }
}
