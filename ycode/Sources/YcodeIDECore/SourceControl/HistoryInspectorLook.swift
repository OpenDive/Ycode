import Foundation

/// The History inspector's rows (P-093; `workflows-observed.md` §10):
/// 41-point rows on #28292A with 1-point #424344 separators; the author in
/// bold, the message below it; at the right the short id in a rounded
/// badge (#2E2F30) at the top and the short date ("1/15/26", #757677)
/// below it. The pointer over a row shows **no** highlight. A click
/// selects the row (#203955 with 1-point #007AFF lines at its top and
/// bottom, the badge #263E5A) and opens the commit details popover
/// (`CommitDetailsPopover`, 326 × 245) to the left of the inspector. Both
/// IDEs draw from this; the colours are the dark appearance's (light: the
/// system's).
///
/// Open (best evidence, `docs/beta7/b7-scm.md`): the badge's radius.
public enum HistoryInspectorLook {
    /// A row is about 41 points (one-line message); a longer message wraps
    /// (B7-F14: the text wraps instead of truncating) and the row grows,
    /// up to `messageLineLimit` lines.
    public static let rowHeight = 41.0
    public static let messageLineLimit = 3
    /// The author badge at the row's left (B7-F14, observed): a filled
    /// circle with the author's initials, white on the fill. Size, fill and
    /// font are Ycode's (the commit header's avatar, `CommitMode`).
    public static let avatarSize = 24.0
    public static let avatarFontSize = 10.0
    public static let avatarFill: UInt32 = 0x8E8E93
    public static let avatarGap = 8.0
    /// The badge's initials: the first letters of the first two words of
    /// the name ("Jane Q. Doe" → "JQ"), upper-cased; an e-mail-like or
    /// one-word name gives one letter; empty for no name.
    public static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace }).filter { $0.first?.isLetter == true || $0.first?.isNumber == true }
        return String(words.prefix(2).compactMap(\.first)).uppercased()
    }
    /// The pointer over a row changes nothing.
    public static let highlightsOnHover = false
    public static let capsuleRadius = 4.0
    /// The inspector's background in dark appearance.
    public static let darkBackground: UInt32 = 0x28292A
    public static let separator: UInt32 = 0x424344
    public static let dateColor: UInt32 = 0x757677
    public static let badgeFill: UInt32 = 0x2E2F30
    public static let selectedFill: UInt32 = 0x203955
    public static let selectedEdge: UInt32 = 0x007AFF
    public static let selectedBadge: UInt32 = 0x263E5A

    public static func date(_ d: Date, calendar: Calendar = .current) -> String {
        AuthorsColumn.shortDate(d, calendar: calendar)
    }
}
