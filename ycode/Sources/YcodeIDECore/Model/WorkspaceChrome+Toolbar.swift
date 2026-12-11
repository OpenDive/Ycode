import Foundation

/// View ▸ Show / Hide Toolbar (⌥⌘T) on both IDEs (beta 7, B7-CARRY): with
/// the toolbar hidden the workspace window keeps only a title-bar band for
/// its window buttons (no title: the window's name shows in the toolbar's
/// activity view, `titleVisibility` hidden on macOS), and the navigator,
/// editor and inspector start right under it.
extension WorkspaceChrome {
    /// The title-bar band's height with the toolbar hidden, in points:
    /// measured on the macOS IDE's own window (frame height less
    /// `contentLayoutRect`, `B7CarryUITests`) on macOS 27.
    public static let titleBarHeightWithoutToolbar: Double = 32

    /// The band at the top of each column: the toolbar's (52) while it is
    /// shown, else the title bar's.
    public static func topBandHeight(toolbarShown: Bool) -> Double {
        toolbarShown ? toolbarHeight : titleBarHeightWithoutToolbar
    }
}
