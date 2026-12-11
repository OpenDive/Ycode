import Foundation

/// Inline Code Review's removed lines (P-135; `workflows-observed.md` §11):
/// a change's deleted lines are drawn inline above the lines that replaced
/// them, as read-only rows with no line numbers and no visible label
/// (assistive technologies read "Deletion at original lines n through m").
/// The bands span the full width, gutter included: deleted #4E2825 (light
/// #FDF2F0), inserted or changed #213C2D (#E3FBEB). Code Review opens in
/// steps with no slide or fade: first change +179 ms, about half at +195
/// ms, settled at +437 ms. The "‹ n changes ›" control shows only while
/// Code Review is on. Both IDEs draw from this.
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

    /// The reference's opening (ms after the command): the first change,
    /// about half of it, settled.
    public static let firstChangeMilliseconds = 179
    public static let halfMilliseconds = 195
    public static let settledMilliseconds = 437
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

    /// The opening's progress (0…1) `elapsed` seconds after the command:
    /// nothing before the first change, a quarter at it, half from
    /// `halfMilliseconds`, then the rest in steps (whole rows) to settled.
    public static func openingProgress(elapsed: Double) -> Double {
        let ms = elapsed * 1000
        if ms < Double(firstChangeMilliseconds) { return 0 }
        if ms < Double(halfMilliseconds) { return 0.25 }
        if ms >= Double(settledMilliseconds) { return 1 }
        return 0.5 + 0.5 * (ms - Double(halfMilliseconds)) / Double(settledMilliseconds - halfMilliseconds)
    }
}
