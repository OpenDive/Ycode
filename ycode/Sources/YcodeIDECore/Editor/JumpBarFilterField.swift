import Foundation

/// The ⌃6 document-items menu's filter field (P-074,
/// `editor-depth-observed.md` §7): the reference shows it at the menu's top
/// only once something is typed (the field already has the keyboard while
/// the menu is open); with nothing typed the menu is the rows alone. Both
/// IDEs follow this rule (beta 7, B7-CARRY).
extension JumpBarSegmentMenus {
    /// Whether the filter field's row shows for a query.
    public static func showsFilterField(query: String) -> Bool { !query.isEmpty }

    /// The field's row height while it shows, in points (Ycode's: the
    /// macOS menu's 30-point row, the Linux list's 26-point row keeps its
    /// own until measured).
    public static let filterFieldRowHeight: Double = 30

    /// The field inside its row (x, y from the row's bottom left, width,
    /// height): 10 points in from each side, 22 high, centred in a shown
    /// row so it is whole (B7-F15-EDITOR: it was clipped); below a hidden
    /// (zero-height) row, where it keeps the keyboard unseen.
    public static func filterFieldFrame(rowHeight: Double, rowWidth: Double) -> (x: Double, y: Double, width: Double, height: Double) {
        let h = filterFieldHeight, inset = filterFieldInset
        let y = rowHeight > 0 ? ((rowHeight - h) / 2).rounded(.down) : -(h + 4)
        return (inset, y, max(0, rowWidth - 2 * inset), h)
    }

    /// The field's height and side inset in its row.
    public static let filterFieldHeight = 22.0
    public static let filterFieldInset = 10.0
}
