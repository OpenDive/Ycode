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
}
