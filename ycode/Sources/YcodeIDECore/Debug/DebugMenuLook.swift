import Foundation

/// Where the debugger's and the Issue navigator's bottom-bar menus open and
/// how tall their rows are, on both IDEs (B7-FIX-DEBUG;
/// `specs/ide/workflows-observed.md` §8 and §9). One table, so a spec update
/// changes one line.
public enum DebugMenuLook {
    /// Navigator indexes (the selector's order: Project 0 … Breakpoints 7).
    public static let issuesNavigator = 4
    public static let breakpointsNavigator = 7

    /// §8: the Breakpoint navigator's "+" menu "opens upward", with 24-pt
    /// items (198 pt wide).
    public static var breakpointAddOpensUpward: Bool { BreakpointAddKind.menuOpensUpward }
    public static let breakpointAddRowHeight = 24.0
    /// §9: the Issue navigator's filter menu "opens upward from the field's
    /// left icon", with 22-pt items. The macOS IDE opens every navigator's
    /// filter options menu upward (P-037, `NavigatorOptionsButton`); the
    /// Linux IDE now does the same.
    public static let filterMenusOpenUpward = true
    public static let issueFilterRowHeight = 22.0

    /// Whether the bottom bar's left "+" menu of `navigator` opens above its
    /// button (only the Breakpoint navigator's was measured; the others keep
    /// opening below).
    public static func addMenuOpensUpward(navigator: Int) -> Bool {
        navigator == breakpointsNavigator && breakpointAddOpensUpward
    }

    /// The "+" menu's row height (nil: the toolkit's default).
    public static func addMenuRowHeight(navigator: Int) -> Double? {
        navigator == breakpointsNavigator ? breakpointAddRowHeight : nil
    }

    /// Whether the filter options menu of `navigator` opens above its icon.
    public static func filterMenuOpensUpward(navigator: Int) -> Bool { filterMenusOpenUpward }

    /// The filter options menu's row height (nil: the toolkit's default).
    public static func filterMenuRowHeight(navigator: Int) -> Double? {
        navigator == issuesNavigator ? issueFilterRowHeight : nil
    }
}
