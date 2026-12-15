import Foundation

/// The change bar's popover (B7-F14, observed): a click on a change bar
/// opens a popover anchored to the bar, not a plain menu over the code, and
/// the changed range gets an outline while it is open. It offers the
/// change bar's commands (`ChangeBarMenu`: Show Change, Stage Change,
/// Discard Change). Both IDEs draw it from these numbers.
///
/// Where the brief does not settle a detail, this follows the HIG for
/// popovers (an arrow pointing at the control that opened it; the popover
/// beside it so the content it acts on stays visible): the arrow points
/// left at the bar's middle, the body sits to the right of the bar, over
/// the text area's left edge but not over the outlined range's first
/// characters more than it must.
public enum ChangeBarPopover {
    /// The commands (the menu's, unchanged).
    public static func items(for region: SourceChangeRegion) -> [ChangeBarMenu.Item] { ChangeBarMenu.items(for: region) }

    /// One command row's height, the body's width and its top and bottom
    /// padding (a menu-like list in a popover).
    public static let rowHeight = 22.0
    public static let width = 168.0
    public static let verticalPadding = 6.0
    /// The row title's size and its inset from the body's left.
    public static let fontSize = 13.0
    public static let titleInset = 14.0

    /// The body's size for `count` commands.
    public static func bodySize(count: Int) -> (width: Double, height: Double) {
        (width, Double(count) * rowHeight + verticalPadding * 2)
    }

    /// The command row at a point `y` from the body's top (nil: padding).
    public static func row(atY y: Double, count: Int) -> Int? {
        let i = Int(((y - verticalPadding) / rowHeight).rounded(.down))
        return y >= verticalPadding && i < count ? i : nil
    }

    /// The anchor: the bar itself, as wide as it is drawn and at least one
    /// line tall (a deletion's mark is a short circle).
    public static func anchor(bar: Rect) -> Rect {
        let h = max(bar.height, 6)
        return Rect(x: bar.x, y: bar.y + (bar.height - h) / 2, width: bar.width, height: h)
    }

    // MARK: The range outline

    /// The outline's stroke width, corner radius and colour (the system
    /// accent blue) while the popover is open.
    public static let outlineWidth = 1.0
    public static let outlineCorner = 3.0
    public static let outlineColor: UInt32 = 0x007AFF
    /// The outline's inset from the text area's left and right edges.
    public static let outlineInset = 2.0
    /// A deletion has no lines: the outline is this tall, centred on the
    /// boundary between the lines.
    public static let deletionOutlineHeight = 4.0

    /// The outline around the changed lines, in the text area's coordinates
    /// (y down): from the first line's top to the last line's bottom, the
    /// text area's width less the inset on each side.
    public static func outline(region: SourceChangeRegion, firstTop: Double, lastBottom: Double, textWidth: Double) -> Rect {
        let w = max(0, textWidth - outlineInset * 2)
        if region.kind == .deleted {
            return Rect(x: outlineInset, y: firstTop - deletionOutlineHeight / 2, width: w, height: deletionOutlineHeight)
        }
        return Rect(x: outlineInset, y: firstTop, width: w, height: max(0, lastBottom - firstTop))
    }

    /// The lines the outline covers (a deletion: the line it sits before).
    public static func lines(of region: SourceChangeRegion) -> ClosedRange<Int> {
        region.kind == .deleted ? region.firstLine...region.firstLine : region.firstLine...region.lastLine
    }

    /// A rectangle (y down).
    public struct Rect: Equatable, Sendable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
        public var maxX: Double { x + width }
        public var maxY: Double { y + height }
    }
}
