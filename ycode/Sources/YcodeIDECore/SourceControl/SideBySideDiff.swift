import Foundation

/// The commit view's card diff side by side (B7-F14, observed): in the
/// editor's comparison style, the old text on the left and the new on the
/// right, each with its own line numbers, the changed lines highlighted,
/// and a band joining each change's lines on the two sides; no "@@"
/// headers. Both IDEs draw a card from this.
///
/// Each side lists its lines in order without padding inside a hunk (the
/// bands show where they correspond, as the comparison editor does); the
/// shorter side is padded at the end of a hunk so the next hunk starts on
/// the same row on both sides, after one gap row.
public struct SideBySideDiff: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        /// The line's number on its side; nil for padding and gap rows.
        public var number: Int?
        public var text: String
        /// Added (right) or removed (left).
        public var isChanged: Bool
        /// The gap between two hunks (both sides).
        public var isGap: Bool
        /// The line's index in the unified lines (its syntax colours).
        public var source: Int?

        public init(number: Int?, text: String, isChanged: Bool = false, isGap: Bool = false, source: Int? = nil) {
            self.number = number
            self.text = text
            self.isChanged = isChanged
            self.isGap = isGap
            self.source = source
        }

        static let padding = Line(number: nil, text: "")
        static let gap = Line(number: nil, text: "", isGap: true)
    }

    /// One change: its rows on the left (removed lines) and on the right
    /// (added lines). An empty range is a pure insertion or deletion,
    /// joined at that row's top edge.
    public struct Band: Equatable, Sendable {
        public var left: Range<Int>
        public var right: Range<Int>
    }

    public var left: [Line] = []
    public var right: [Line] = []
    public var bands: [Band] = []

    /// Rows (both sides are as long).
    public var rowCount: Int { max(left.count, right.count) }

    /// The look: rows as tall as the card's monospaced lines, the band's
    /// column between the sides, and the number column on each side.
    public static var rowHeight: Double { CommitMode.cardLineHeight }
    public static let bandWidth = 28.0
    public static let numberWidth = 40.0
    /// The band's fill and edge take the change bar's colour
    /// (`CommitMode.barFill`) at these opacities; the changed lines keep
    /// the card's inserted and deleted tints (`CommitMode.insertedRow`,
    /// `deletedRow`).
    public static let bandFillOpacity = 0.22
    public static let bandEdgeOpacity = 0.8

    public init() {}

    public init(_ lines: [UnifiedDiffLines.Line]) {
        var open: (left: Int, right: Int)?
        var seenHunk = false
        func close() {
            if let o = open { bands.append(Band(left: o.left..<left.count, right: o.right..<right.count)) }
            open = nil
        }
        func pad() {
            while left.count < right.count { left.append(.padding) }
            while right.count < left.count { right.append(.padding) }
        }
        for (i, l) in lines.enumerated() {
            switch l.kind {
            case .hunk:
                close()
                if seenHunk {
                    pad()
                    left.append(.gap)
                    right.append(.gap)
                }
                seenHunk = true
            case .context:
                close()
                left.append(Line(number: l.old, text: l.text, source: i))
                right.append(Line(number: l.new, text: l.text, source: i))
            case .removed:
                if open == nil { open = (left.count, right.count) }
                left.append(Line(number: l.old, text: l.text, isChanged: true, source: i))
            case .added:
                if open == nil { open = (left.count, right.count) }
                right.append(Line(number: l.new, text: l.text, isChanged: true, source: i))
            }
        }
        close()
        pad()
    }

    /// The band's four corners (y down) for rows `rowHeight` tall: the
    /// left side's top and bottom at the column's left edge `x0`, the
    /// right side's at `x1`; a curve joins them (the comparison editor's
    /// ribbon).
    public static func bandEdges(_ b: Band, rowHeight h: Double = rowHeight) -> (leftTop: Double, leftBottom: Double, rightTop: Double, rightBottom: Double) {
        (Double(b.left.lowerBound) * h, Double(b.left.upperBound) * h, Double(b.right.lowerBound) * h, Double(b.right.upperBound) * h)
    }
}
