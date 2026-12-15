import Foundation

/// Editor ▸ Authors as the reference draws it (P-073; `workflows-observed.md`
/// §11): a column at the right of the text, ending at the minimap, 250
/// points wide, #313131 with a 1-point #505050 left border; the text is
/// not re-wrapped. Block boundaries are 1-point lines across the whole
/// editor (#484848 over the text, #505050 in the column). Each block is a
/// button as tall as its lines: the author (#DFDFDF) with the date
/// ("Jan 1, 2026") at the right, then the message (#A2A2A2); local changes
/// read "• Not Committed" (#A2A2A2). The pointer over a block fills it
/// #393939; a click selects every block of the same commit (#27405A) and
/// opens the commit details popover to the left of the column
/// (`CommitDetailsPopover`). Both IDEs draw from this.
///
/// Open (best evidence, `docs/beta7/b7-scm.md`): the light appearance's
/// colours (here: the system's).
public enum AuthorsColumn {
    public static let width = 250.0
    /// Between the text's end and the column when the text re-wraps (it
    /// does not: `reflowsText`).
    public static let gap = 0.0
    public static let reflowsText = false
    public static let notCommitted = "\u{2022} Not Committed"
    /// The message wraps over the block's rows under the title instead of
    /// being cut to one line (B7-F14: Authors text wraps); a one-line
    /// block still shows one line of message under it (the column draws
    /// past the block only into its own rows).
    public static let messageWraps = true
    /// How many lines of message a block of `lineCount` lines shows.
    public static func messageLineLimit(blockLines lineCount: Int) -> Int { max(1, lineCount - 1) }
    public static let showDetails = "Show details"
    public static let titleFontSize = 11.0
    public static let messageFontSize = 11.0

    /// Colours (RGB, dark appearance).
    public static let background: UInt32 = 0x313131
    public static let border: UInt32 = 0x505050
    public static let boundaryOverText: UInt32 = 0x484848
    public static let boundaryInColumn: UInt32 = 0x505050
    public static let titleColor: UInt32 = 0xDFDFDF
    public static let messageColor: UInt32 = 0xA2A2A2
    public static let hoverFill: UInt32 = 0x393939
    public static let selectedFill: UInt32 = 0x27405A

    /// What one block shows.
    public struct Entry: Equatable, Sendable {
        public var firstLine: Int
        public var lineCount: Int
        public var title: String
        public var date: String
        /// The message, on the block's second line (nil: one-line block or
        /// local changes).
        public var message: String?
        public var isUncommitted: Bool
        /// The commit's full id (empty for local changes): a click selects
        /// every block with the same id.
        public var commit: String = ""
    }

    public static func entries(_ blocks: [GitBlame.Block], calendar: Calendar = .current) -> [Entry] {
        blocks.map { b in
            let c = b.commit
            if c.isUncommitted {
                return Entry(firstLine: b.firstLine, lineCount: b.lineCount, title: notCommitted, date: "", message: nil, isUncommitted: true)
            }
            return Entry(firstLine: b.firstLine, lineCount: b.lineCount, title: c.author, date: date(c.date, calendar: calendar),
                         message: b.lineCount >= 2 ? c.summary : nil, isUncommitted: false, commit: c.hash)
        }
    }

    /// The blocks a click on `entry` selects: every block of its commit
    /// (none for local changes).
    public static func selection(for entry: Entry, in entries: [Entry]) -> [Int] {
        guard !entry.isUncommitted, !entry.commit.isEmpty else { return [] }
        return entries.filter { $0.commit == entry.commit }.map(\.firstLine)
    }

    /// "Jan 1, 2026".
    public static func date(_ d: Date, calendar: Calendar = .current) -> String {
        let p = calendar.dateComponents([.year, .month, .day], from: d)
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let m = months[max(0, min(11, (p.month ?? 1) - 1))]
        return "\(m) \(p.day ?? 1), \(p.year ?? 2000)"
    }

    /// "1/5/26" (the History inspector's short date).
    public static func shortDate(_ d: Date, calendar: Calendar = .current) -> String {
        let p = calendar.dateComponents([.year, .month, .day], from: d)
        return "\(p.month ?? 1)/\(p.day ?? 1)/\(String(format: "%02d", (p.year ?? 2000) % 100))"
    }

    /// The room the column takes from the text when shown (none: the text
    /// stays as it was).
    public static func room(shown: Bool) -> Double { shown && reflowsText ? width + gap : 0 }
}
