import Foundation
#if OPENVIEWS_RENAMED
import OpenViewsCore
#else
import SwiftUICore
#endif

// Table column widths (beta 7, #54; Ycode's design, no reference values).
//
// A column is fixed (`width(_:)`: never resized, by the table or by the
// user), or resizable within its minimum (default 40) and maximum (default
// none), starting at its ideal width when it has one. Columns without an
// ideal width are flexible: they share the width the others leave.
//
// The table always fills its width while the columns' limits allow it:
// - At first, fixed and ideal columns take their widths and the flexible
//   ones share the rest. Any width still left over (or missing) is given to
//   (or taken from) the resizable columns from the last one backwards,
//   within their limits.
// - Dragging the divider after column i resizes column i; the resizable
//   columns after it give or take the difference, the nearest first, so
//   the total stays the same. The drag stops at the limits of either side.
//   Only a resizable column with a resizable column after it has a divider
//   handle.
// - When the table's width changes after the user resized columns, the
//   difference is given to or taken from the resizable columns from the last
//   one backwards (as at first), and the user's widths are otherwise kept.
// - When even the minimums do not fit, the columns overflow on the right
//   (they are clipped).

/// How wide a column may be.
public struct TableColumnWidth: Equatable, Sendable {
    var fixed: CGFloat?
    var min: CGFloat?
    var ideal: CGFloat?
    var max: CGFloat?
    static let flexible = TableColumnWidth()

    var isResizable: Bool { fixed == nil }
    var lower: CGFloat { fixed ?? min ?? TableMetrics.defaultMinimum }
    var upper: CGFloat { fixed ?? max ?? .infinity }

    func clamp(_ w: CGFloat) -> CGFloat { Swift.max(lower, Swift.min(upper, w)) }
}

/// Widths the user set by dragging, and the table width they were set at.
struct TableUserWidths: Equatable {
    var widths: [CGFloat]
    var total: CGFloat
}

/// The column width rules (header comment); pure functions, tested alone.
enum TableColumnLayout {
    /// The widths for a table `total` points wide.
    static func widths(_ specs: [TableColumnWidth], total: CGFloat, user: TableUserWidths?) -> [CGFloat] {
        if let user, user.widths.count == specs.count, !specs.isEmpty {
            var w = zip(specs, user.widths).map { $0.clamp($1) }
            distribute(total - w.reduce(0, +), over: &w, specs)
            return w
        }
        var w = specs.map { $0.fixed ?? $0.ideal ?? 0 }
        let flexible = specs.indices.filter { specs[$0].fixed == nil && specs[$0].ideal == nil }
        if !flexible.isEmpty {
            let share = Swift.max(0, total - w.reduce(0, +)) / CGFloat(flexible.count)
            for i in flexible { w[i] = share }
        }
        for i in specs.indices { w[i] = specs[i].clamp(w[i]) }
        distribute(total - w.reduce(0, +), over: &w, specs)
        return w
    }

    /// Gives `delta` points to (or takes them from) the resizable columns,
    /// from the last one backwards, within their limits.
    static func distribute(_ delta: CGFloat, over w: inout [CGFloat], _ specs: [TableColumnWidth]) {
        var left = delta
        for i in specs.indices.reversed() where specs[i].isResizable && abs(left) > 0.001 {
            let target = specs[i].clamp(w[i] + left)
            left -= target - w[i]
            w[i] = target
        }
    }

    /// Whether the divider after column `i` can be dragged.
    static func hasHandle(after i: Int, _ specs: [TableColumnWidth]) -> Bool {
        guard i < specs.count, specs[i].isResizable else { return false }
        return specs[(i + 1)...].contains { $0.isResizable }
    }

    /// The widths after dragging the divider after column `i` by `dx` from
    /// `base` (the widths when the drag began).
    static func resize(_ i: Int, by dx: CGFloat, from base: [CGFloat], _ specs: [TableColumnWidth]) -> [CGFloat] {
        guard hasHandle(after: i, specs), base.count == specs.count else { return base }
        let followers = specs.indices.filter { $0 > i && specs[$0].isResizable }
        // How far the followers can shrink or grow.
        let canGive = followers.reduce(CGFloat(0)) { $0 + base[$1] - specs[$1].lower }
        let canTake = followers.reduce(CGFloat(0)) { $0 + specs[$1].upper - base[$1] }
        var d = specs[i].clamp(base[i] + dx) - base[i]
        d = Swift.min(d, canGive)
        d = Swift.max(d, -canTake)
        var w = base
        w[i] = base[i] + d
        // The followers absorb −d, the nearest first.
        var left = -d
        for j in followers where abs(left) > 0.001 {
            let target = specs[j].clamp(w[j] + left)
            left -= target - w[j]
            w[j] = target
        }
        return w
    }
}
