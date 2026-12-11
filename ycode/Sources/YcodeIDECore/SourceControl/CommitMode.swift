import Foundation
import YcodeSyntax

/// Commit mode (P-133; `workflows-observed.md` §10): Integrate ▸ Commit…
/// does not open a sheet. It switches the window to the Source Control
/// navigator's Changes and shows the commit view ("Local Changes") over
/// the editor area with the message field focused: the committer's
/// identity, "Commit message (required)", the Amend switch, the Commit
/// split button, All Changes / Unstaged / Staged, Stage All, and one
/// syntax-coloured diff card per file. Tab leaves the message field;
/// Escape does not leave commit mode. Both IDEs show it from this model.
public enum CommitMode {
    /// Where the commit view is drawn: over the editor area with the
    /// Changes navigator beside it.
    public enum Placement: Sendable { case editorArea }
    public static let placement = Placement.editorArea

    public static let scopes = ["All Changes", "Unstaged", "Staged"]
    public static let placeholder = "Commit message (required)"

    /// The reference's entrance: no animation, three single-frame steps
    /// after the command (milliseconds): the navigator switches to
    /// Changes, the header and scope bar appear, the cards appear; all
    /// settled by `entranceSettledMilliseconds`. Ycode takes the same steps
    /// at the same times (`entranceSchedule`); nothing slides or fades
    /// (`entranceAnimates` is false). Until the header step the editor
    /// keeps what it showed.
    public enum EntranceStep: String, Sendable, CaseIterable, Comparable {
        case navigator, header, cards
        public static func < (a: Self, b: Self) -> Bool { (allCases.firstIndex(of: a) ?? 0) < (allCases.firstIndex(of: b) ?? 0) }
    }
    public static let entranceSteps: [(step: EntranceStep, milliseconds: Int)] = [(.navigator, 393), (.header, 668), (.cards, 743)]
    public static let entranceSettledMilliseconds = 784
    public static let entranceAnimates = false
    /// The steps and their times from the command. With Reduce Motion on,
    /// every step is taken at once (a staged reveal is motion the setting
    /// asks to leave out).
    public static func entranceSchedule(reduceMotion: Bool) -> [(step: EntranceStep, milliseconds: Int)] {
        reduceMotion ? entranceSteps.map { ($0.step, 0) } : entranceSteps
    }
    /// Escape keeps commit mode (§10).
    public static let escapeLeaves = false
    /// Selecting a file in the Project navigator keeps commit mode too
    /// (§10): the file opens behind the commit view. Ycode's reading for
    /// leaving it: opening a file any other way (macOS: a double-click in
    /// the Project navigator, a row of another navigator; Linux: Open
    /// Quickly, a tab, the jump bar) or choosing a branch's history.
    public static let projectNavigatorSelectionLeaves = false

    /// The split button's arrow stayed disabled in every state seen; its
    /// menu's items are unobserved.
    public static let splitArrowEnabled = false
    /// The main segment is enabled only with a message and staged changes
    /// (§10); with Amend on, a message is enough (the segment reads
    /// "Amend" and is enabled). Nothing is staged on the user's behalf.
    public static func commitEnabled(message: String, hasStagedChanges: Bool, amend: Bool) -> Bool {
        !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (hasStagedChanges || amend)
    }
    /// The header's identity: the committer git will record
    /// (`GitRepository.committer()`), or an empty name and e-mail when git
    /// has none (it would refuse the commit). No placeholder name is shown.
    public static func committer(_ repo: GitRepository) -> GitRepository.Author {
        repo.committer() ?? GitRepository.Author(name: "", email: "")
    }
    /// The main segment's title: "Amend" while the Amend switch is on.
    public static func commitTitle(amend: Bool) -> String { amend ? "Amend" : "Commit" }
    /// The Amend switch's label: Amend “<short hash of HEAD>”.
    public static func amendLabel(head: String?) -> String {
        head.map { "Amend \u{201C}\($0.prefix(7))\u{201D}" } ?? "Amend"
    }
    /// Stage All, or "Unstage All" once nothing is left unstaged and
    /// something is staged (it undoes Stage All).
    public static func stageButtonUnstages(unstaged: Bool, staged: Bool) -> Bool { !unstaged && staged }
    public static func stageButtonTitle(unstaged: Bool, staged: Bool) -> String {
        stageButtonUnstages(unstaged: unstaged, staged: staged) ? "Unstage All" : "Stage All"
    }

    /// The diff cards' text (points, monospaced) and line pitch.
    public static let cardFontSize = 11.0
    public static let cardLineHeight = 16.0
    /// Inserted and deleted rows in the cards (RGB).
    public static func insertedRow(dark: Bool) -> UInt32 { dark ? 0x254231 : 0xD7FAE3 }
    public static func deletedRow(dark: Bool) -> UInt32 { dark ? 0x4E2825 : 0xFDF1F0 }
    /// The cards' change gutter: solid bars, #1B558A with a 1-point
    /// #0091FF edge.
    public static let barFill: UInt32 = 0x1B558A
    public static let barEdge: UInt32 = 0x0091FF
    public static let barWidth = 3.0
}

/// The two texts inside a diff: the new side (context and added lines)
/// and the old side (context and removed lines), so that each is coloured
/// as a whole file would be (a comment that spans lines stays a comment),
/// and the place of each diff line in its side.
public struct DiffSyntaxSides: Sendable, Equatable {
    public var newLines: [String] = []
    public var oldLines: [String] = []
    /// For each diff line: (new side?, index in that side), nil for a hunk.
    public var places: [(isNew: Bool, index: Int)?] = []

    public init(_ lines: [UnifiedDiffLines.Line]) {
        for l in lines {
            switch l.kind {
            case .hunk: places.append(nil)
            case .context, .added:
                places.append((true, newLines.count))
                newLines.append(l.text)
                if l.kind == .context { oldLines.append(l.text) }
            case .removed:
                places.append((false, oldLines.count))
                oldLines.append(l.text)
            }
        }
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.newLines == b.newLines && a.oldLines == b.oldLines
            && a.places.map { $0.map { "\($0.isNew)\($0.index)" } } == b.places.map { $0.map { "\($0.isNew)\($0.index)" } }
    }

    /// Syntax runs for every diff line (tabs expanded), in the editor's
    /// colour roles; a hunk line has none.
    public func runs(fileName: String) -> [[(text: String, role: SyntaxTokenKind.Role?)]] {
        let new = MergeSheetLayout.highlight(newLines, fileName: fileName)
        let old = MergeSheetLayout.highlight(oldLines, fileName: fileName)
        return places.map { p in
            guard let p else { return [] }
            let side = p.isNew ? new : old
            return side.indices.contains(p.index) ? side[p.index] : []
        }
    }
}
