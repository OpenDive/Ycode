import Foundation

/// Inline Code Review's removed lines (P-135; `workflows-observed.md` §11):
/// a change's deleted lines are drawn inline above the lines that replaced
/// them, as read-only rows with no line numbers and no visible label
/// (assistive technologies read "Deletion at original lines n through m").
/// The bands span the full width, gutter included: deleted #4E2825 (light
/// #FDF2F0), inserted or changed #213C2D (#E3FBEB). Switching into Code
/// Review swaps the editor at once, about 180 ms after the command, with
/// no slide or fade (B7-F14, observed; it replaces the stepped opening that
/// grew the removed rows from +179 to +437 ms). The "‹ n changes ›" control
/// shows only while Code Review is on. Both IDEs draw from this.
public enum CodeReviewInline {
    /// One block of removed lines, drawn above `beforeLine` (1-based); a
    /// removal at the end has `beforeLine` one past the last line and
    /// `afterLastLine` set: it is drawn below the last line. `oldStart` is
    /// its first line in the comparison's baseline.
    public struct Block: Equatable, Sendable {
        public var beforeLine: Int
        public var lines: [String]
        public var oldStart: Int
        public var afterLastLine: Bool
        public init(beforeLine: Int, lines: [String], oldStart: Int = 0, afterLastLine: Bool = false) {
            self.beforeLine = beforeLine
            self.lines = lines
            self.oldStart = oldStart
            self.afterLastLine = afterLastLine
        }
    }

    /// The reference's opening (ms after the command): one swap, nothing
    /// before it and everything at it (B7-F14: "about 180 ms").
    public static let firstChangeMilliseconds = 180
    public static let settledMilliseconds = firstChangeMilliseconds
    /// No label is drawn over the deleted lines (the capture corrected the
    /// earlier "Uncommitted change" label).
    public static let showsLabel = false

    /// The bands (RGB) by appearance.
    public static func deletedBand(dark: Bool) -> UInt32 { dark ? 0x4E2825 : 0xFDF2F0 }
    public static func insertedBand(dark: Bool) -> UInt32 { dark ? 0x213C2D : 0xE3FBEB }
    /// The changed range inside a changed line.
    public static func changedRangeBand(dark: Bool) -> UInt32 { dark ? 0x264F38 : 0xBAF8D1 }

    /// A deleted block's accessibility label and value.
    public static let deletionAccessibilityLabel = "Show Change Deletion"
    public static func deletionAccessibilityValue(_ b: Block) -> String {
        "Deletion at original lines \(b.oldStart) through \(b.oldStart + max(0, b.lines.count - 1))"
    }

    /// The label over a block, by what the editor is compared with.
    public static func label(for source: ReviewSource) -> String {
        switch source {
        case .uncommittedChanges, .lastCommit: "Uncommitted change"
        case .unstagedChanges: "Unstaged change"
        case .stagedChanges: "Staged change"
        case .commit(_, let t): "Change since \(t)"
        case .branch(let b): "Change from \(b)"
        }
    }

    /// The removed lines of each change, from the comparison's baseline.
    /// `lineCount` is the editor text's lines (`LineDiff.lines`: a final
    /// line break adds none). A removal past the last line is drawn below
    /// it (`afterLastLine`), where the lines were.
    public static func blocks(changes: [ReviewChange], baseline: String, lineCount: Int) -> [Block] {
        let old = LineDiff.lines(baseline)
        let count = max(1, lineCount)
        var out: [Block] = []
        for c in changes where c.oldCount > 0 {
            let o0 = min(max(0, c.oldStart - 1), old.count), o1 = min(old.count, o0 + c.oldCount)
            guard o0 < o1 else { continue }
            let before = min(max(1, c.newStart), count + 1)
            out.append(Block(beforeLine: before, lines: Array(old[o0..<o1]), oldStart: o0 + 1, afterLastLine: before > count))
        }
        return out
    }

    /// The opening's progress (0 or 1) `elapsed` seconds after the
    /// command: the editor keeps its look until the swap, then shows Code
    /// Review whole; there is nothing in between (no sliding rows).
    public static func openingProgress(elapsed: Double) -> Double {
        elapsed * 1000 < Double(firstChangeMilliseconds) ? 0 : 1
    }
}
