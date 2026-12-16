import AppKit
import YcodeIDECore

/// A navigator bottom bar's pull-down whose menu can open upward, above
/// the button (`workflows-observed.md` §8: the Breakpoint navigator's "+"
/// menu, `BreakpointAddKind.menuOpensUpward`). The pull-down's first item
/// is its title, so the menu shown is the rest.
public final class UpwardPullDownButton: NSPopUpButton {
    /// Whether a click opens the menu above the button.
    public var opensUpward = false
    /// The gap between the button's top and the menu's bottom.
    public static let gap: CGFloat = 4

    /// The items the open menu shows (the pull-down's title item left out).
    public func upwardMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = menu?.autoenablesItems ?? true
        for item in (menu?.items ?? []).dropFirst() {
            if let copy = item.copy() as? NSMenuItem { m.addItem(copy) }
        }
        return m
    }

    /// Where the menu's top-left corner goes, in the button's coordinates,
    /// so that its bottom sits `gap` above the button.
    public func upwardMenuOrigin(menuHeight: CGFloat) -> NSPoint {
        if isFlipped { return NSPoint(x: 0, y: bounds.minY - Self.gap - menuHeight) }
        return NSPoint(x: 0, y: bounds.maxY + Self.gap + menuHeight)
    }

    public override func mouseDown(with event: NSEvent) {
        guard opensUpward, isEnabled, window?.isVisible == true else { return super.mouseDown(with: event) }
        let m = upwardMenu()
        m.popUp(positioning: nil, at: upwardMenuOrigin(menuHeight: m.size.height), in: self)
    }
}

/// The Debug navigator's compressed-stack separator row (§8): a dotted
/// line `DebugNavigatorLayout.separatorRowHeight` points tall.
public final class DottedSeparatorCell: NSTableCellView {
    public override func draw(_ dirtyRect: NSRect) {
        let h = CGFloat(DebugNavigatorLayout.separatorRowHeight)
        NSColor.tertiaryLabelColor.setFill()
        var x: CGFloat = 4
        while x < bounds.width - 4 {
            NSBezierPath(ovalIn: NSRect(x: x, y: bounds.midY - h / 2, width: h, height: h)).fill()
            x += h * 2
        }
    }
}
