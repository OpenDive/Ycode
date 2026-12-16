import Foundation

/// Menu-bar items whose state both IDEs decide the same way, over each
/// IDE's own validation: the Debug menu while paused
/// (`specs/ide/workflows-observed.md` §8, P-129).
///
/// - With a breakpoint on the caret's line, Create Column Breakpoint is
///   disabled (item 4).
/// - While the process is paused, the console's three Copy Row items, Jump
///   To Source and Select Last Output are disabled (item 5).
/// - Capture View Hierarchy is enabled while a debug session runs (item 9).
///
/// The macOS menu bar applies `isForcedOff` in `MenuBarDelegate.update`,
/// the Linux menu model at the start of `ShellMenuModel.isEnabled`.
public enum MenuStateRules {
    /// Disabled while the process is paused (item 5).
    public static let disabledWhilePaused: Set<String> = [
        "copyConsoleRowWithVisibleMetadata:", "copyConsoleRowWithAllMetadata:", "copyConsoleRowWithoutMetadata:",
        "jumpToConsoleSource:", "selectLastConsoleOutput:",
    ]

    /// Disabled while the caret's line has a breakpoint (item 4).
    public static let disabledWithLineBreakpoint: Set<String> = ["createColumnBreakpoint:"]

    /// Enabled only while a debug session runs (item 9).
    public static let needsDebugSession: Set<String> = ["captureViewHierarchy:"]

    /// Every action a rule here can turn off.
    public static let governed = disabledWhilePaused.union(disabledWithLineBreakpoint).union(needsDebugSession)

    /// True when the item is disabled in this context whatever its own
    /// validation says; false leaves it to that validation. `ctx` is nil
    /// with no workspace window.
    public static func isForcedOff(_ action: String, in ctx: MenuContext?) -> Bool {
        guard governed.contains(action) else { return false }
        guard let ctx else { return needsDebugSession.contains(action) }
        if ctx.isPaused, disabledWhilePaused.contains(action) { return true }
        if ctx.caretLineBreakpointsEnabled != nil, disabledWithLineBreakpoint.contains(action) { return true }
        return !ctx.isDebugging && needsDebugSession.contains(action)
    }
}
