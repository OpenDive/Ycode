import Foundation

/// The debug bar's branch menu on both IDEs (`reference-ui-5.md` §6.2;
/// P-127, L-166): the local branches of the last source-control snapshot
/// (no git call while the menu opens), the current one checked.
public enum DebugBarBranches {
    public static let toolTip = "Shows a list of available branches"
    public static let noBranches = "No Branches"

    public static func rows(_ snapshot: SourceControlSnapshot) -> [GitRepository.Ref] {
        snapshot.repository == nil ? [] : snapshot.branches
    }
}
