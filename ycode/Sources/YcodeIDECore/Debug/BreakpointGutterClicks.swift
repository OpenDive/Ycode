import Foundation

/// Double-clicking a breakpoint marker in the gutter (B7-F14, observed):
/// the breakpoint editor opens next to the gutter with the breakpoint still
/// enabled. The double click's first press is a plain click, which enables
/// or disables the line's breakpoint (`BreakpointStore.click`); the second
/// press undoes what the first changed, then opens the editor. A first
/// press that created the breakpoint is kept (the editor opens on the new,
/// enabled breakpoint). Both IDEs' gutters use this rule.
public struct BreakpointGutterClicks: Equatable, Sendable {
    /// The line whose existing breakpoint the last single press toggled.
    public private(set) var toggledLine: Int?

    public init() {}

    /// A single press on `line` ran `BreakpointStore.click`;
    /// `hadBreakpoint`: the line had a breakpoint before it (the press
    /// toggled it rather than created it).
    public mutating func clicked(line: Int, hadBreakpoint: Bool) {
        toggledLine = hadBreakpoint ? line : nil
    }

    /// The double click's second press on `line`: true when the first
    /// press toggled the breakpoint there, so the caller clicks once more
    /// to put it back before it opens the editor.
    public mutating func doubleClicked(line: Int) -> Bool {
        defer { toggledLine = nil }
        return toggledLine == line
    }

    /// Anything else (a drag, another line's menu): forgets the press.
    public mutating func reset() { toggledLine = nil }
}
