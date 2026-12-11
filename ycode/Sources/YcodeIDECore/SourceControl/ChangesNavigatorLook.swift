import Foundation

/// The Source Control navigator's Changes view with nothing to commit
/// (P-049; `workflows-observed.md` §10): the rows go and the navigator
/// shows the centred grey text "No Changes" (seen right after a commit).
/// A stopped merge or rebase keeps its rows (the header carries the
/// state). Both IDEs use this.
///
/// Open (best evidence): a freshly opened clean repository was not
/// observed; here it reads "No Changes" too.
public enum ChangesNavigatorLook {
    public static let noChanges = "No Changes"

    /// Whether the Changes view shows "No Changes" instead of its rows.
    public static func showsNoChanges(changes: [GitRepository.Change], integration: GitRepository.IntegrationState) -> Bool {
        changes.isEmpty && integration == .none
    }
}
