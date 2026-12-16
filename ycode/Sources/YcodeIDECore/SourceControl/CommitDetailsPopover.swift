import Foundation

/// The commit details popover that a click on a History inspector row or
/// an Authors block opens (P-093, P-073; `workflows-observed.md` §10, §11):
/// 326 × 245, translucent (about #494949), to the left of the inspector or
/// the Authors column with its arrow pointing right at the row or block.
/// From the top: a 286 × 30 search field with the placeholder "Actions"
/// and the caret in it; a card with a 44 × 44 avatar, the author, the short
/// hash (its accessibility value: the full hash and "Unverified"), the date
/// "<Mon d, yyyy> at <h:mm AM/PM>" and the message; then 24-point action
/// rows "Show Commit" (selected, #007AFF), "Open in Code Review" and
/// "Email <author>". Both IDEs draw from this.
///
/// Not observed (Ycode's reading, `docs/beta7/b7-fix-scm.md`): what the
/// actions do. Show Commit shows the commit in its history; Open in Code
/// Review compares the file with the commit; Email opens a message to the
/// author's address. Typing in the field narrows the rows; ↑ ↓ move the
/// selection and Return performs it.
public enum CommitDetailsPopover {
    public static let width = 326.0
    public static let height = 245.0
    /// The body's tone (dark appearance; it is translucent).
    public static let body: UInt32 = 0x494949
    public static let searchPlaceholder = "Actions"
    public static let searchWidth = 286.0
    public static let searchHeight = 30.0
    public static let avatarSize = 44.0
    public static let actionRowHeight = 24.0
    public static let selectedRow: UInt32 = 0x007AFF
    /// It opens on the left of the row or block, its arrow pointing right.
    public static let opensLeft = true
    /// The content's inset from the popover's edges ((326 − 286) / 2).
    public static let inset = 20.0

    public enum Action: String, Sendable, CaseIterable {
        case showCommit, openInCodeReview, email
    }

    /// The rows' titles.
    public static func title(_ a: Action, author: String) -> String {
        switch a {
        case .showCommit: "Show Commit"
        case .openInCodeReview: "Open in Code Review"
        case .email: "Email \(author)"
        }
    }

    /// The rows the field's text leaves (case-insensitive, any part of the
    /// title); all of them for an empty field.
    public static func actions(matching query: String, author: String) -> [Action] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Action.allCases }
        return Action.allCases.filter { title($0, author: author).localizedCaseInsensitiveContains(q) }
    }

    /// Whether an action can run: Email needs an address.
    public static func isEnabled(_ a: Action, email: String) -> Bool {
        a != .email || !email.isEmpty
    }

    /// The card's date: "Jan 15, 2026 at 3:04 PM".
    public static func date(_ d: Date, calendar: Calendar = .current) -> String { GitDates.detail(d, calendar: calendar) }

    /// The short hash's accessibility value: the full hash, then
    /// "Unverified" (or "Verified" for a good signature).
    public static func hashAccessibilityValue(hash: String, signature: String) -> String {
        "\(hash) \(signature == "G" ? "Verified" : "Unverified")"
    }

    /// Email <author>'s address.
    public static func mailURL(_ email: String) -> URL? {
        guard !email.isEmpty, let e = email.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "mailto:" + e)
    }

    /// The selection after ↑ (-1) or ↓ (+1) among `count` rows (no wrap).
    public static func move(_ selected: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(0, selected + delta), count - 1)
    }
}
