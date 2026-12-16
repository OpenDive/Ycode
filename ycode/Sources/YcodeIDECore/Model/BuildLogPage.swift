import Foundation
import YcodeBuild

// P-122: what the build log page shows, the same on both IDEs: the scope
// (opens on Recent), the message filter, the filter field's text, which
// rows are open and which transcripts are shown, flattened into rows the
// macOS table and the Linux list draw one to one.

/// The build log page's state and its rows.
public struct BuildLogPage: Equatable, Sendable {
    /// The scope bar's first control, "All | Recent" (`reference-ui-2.md` §5.1).
    public enum Scope: Int, Sendable { case all = 0, recent = 1 }
    public static let scopeTitles = BuildLogChrome.scopeToggles.map(\.title)
    public static let messageTitles = BuildLogChrome.messageToggles.map(\.title)

    /// The page opens on Recent (P-122).
    public static let defaultScope = Scope.recent
    /// All Issues (`workflows-observed.md` §7): under it a clean build
    /// shows only its summary row, and no "Prepare build" section, which
    /// only All Messages shows.
    public static let defaultMessages = BuildLogModel.Messages.issues

    public var scope = defaultScope
    public var messages = defaultMessages
    /// The filter field's text (titles, issue messages, transcripts).
    public var filterText = ""
    /// Rows whose open state differs from the default (sections open,
    /// group steps closed unless they hold issues).
    public var toggled: Set<String> = []
    /// Steps whose transcript is shown.
    public var transcripts: Set<String> = []

    public init() {}

    /// One drawn row.
    public struct Row: Equatable, Sendable, Identifiable {
        /// `summary`: the last row, "Build succeeded   <date>   <n> seconds"
        /// over "No issues" (or the failed build's footer).
        public enum Kind: Sendable { case section, step, issue, transcript, summary }
        public var id: String
        public var kind: Kind
        /// Nesting below the section: 0 for sections, 1 for their steps …
        public var depth: Int
        public var title: String
        /// Secondary text after the title: a step's duration ("0.1
        /// seconds"), a section's subtitle.
        public var detail: String?
        /// The status glyph (steps), nil for sections and issues.
        public var status: BuildLogStatus?
        /// An issue row's severity.
        public var severity: Diagnostic.Severity?
        /// A target section's red badge (on its glyph) when it has errors.
        public var badge: Badge?
        /// A step's counters at its right end ("⚠ 1  ✖ 1").
        public var errors = 0
        public var warnings = 0
        /// A target section (its glyph); false for "Prepare build".
        public var isTarget = false
        /// nil: no disclosure; else whether the row is open.
        public var isOpen: Bool?
        /// A transcript button (steps with raw lines); whether it is on.
        public var hasTranscript = false
        public var transcriptShown = false
        /// A transcript row's lines.
        public var lines: [String] = []
    }

    /// A step's or section's issue count: red with the errors, else yellow
    /// with the warnings.
    public struct Badge: Equatable, Sendable {
        public var count: Int
        public var isError: Bool
        public var text: String { "\(count)" }
        public init(count: Int, isError: Bool) {
            self.count = count
            self.isError = isError
        }
    }

    /// The sections the scope shows: Recent is this build's steps; All adds
    /// the steps carried over from earlier builds.
    public func sections(_ r: BuildReport) -> [BuildLogSection] {
        let own = BuildLogModel.sections(r)
        let base = scope == .recent ? own : BuildLogModel.merge(own, r.context.carriedOver)
        return Self.matching(BuildLogModel.filter(base, messages: messages), filterText)
    }

    /// Steps whose title, issues or transcript contain `text` (sections
    /// left without steps go, except a target section when none is left).
    static func matching(_ sections: [BuildLogSection], _ text: String) -> [BuildLogSection] {
        guard !text.isEmpty else { return sections }
        func keep(_ step: BuildLogStep) -> BuildLogStep? {
            var s = step
            let own = s.title.localizedCaseInsensitiveContains(text) || s.transcript.contains { $0.localizedCaseInsensitiveContains(text) }
            if !own { s.issues = s.issues.filter { $0.message.localizedCaseInsensitiveContains(text) } }
            s.children = own ? s.children : s.children.compactMap(keep)
            return own || !s.issues.isEmpty || !s.children.isEmpty ? s : nil
        }
        return sections.compactMap { sec in
            let steps = sec.steps.compactMap(keep)
            return steps.isEmpty ? nil : BuildLogSection(target: sec.target, steps: steps, isPrepare: sec.isPrepare)
        }
    }

    /// The rows, top to bottom. `subtitle` is every target section's.
    public func rows(_ r: BuildReport) -> [Row] {
        let subtitle = BuildLogModel.subtitle(r.context)
        let filtering = !filterText.isEmpty
        var out: [Row] = []
        // A group step's transcript button shows its task's lines; the
        // nested task row has none of its own then.
        func add(_ s: BuildLogStep, id: String, depth: Int, inGroup: Bool = false) {
            let hasChildren = !s.children.isEmpty || !s.issues.isEmpty
            let defaultOpen = filtering || s.errorCount + s.warningCount > 0
            let open = hasChildren ? defaultOpen != toggled.contains(id) : nil
            let transcript = inGroup ? [] : s.shownTranscript
            var row = Row(id: id, kind: .step, depth: depth, title: s.title,
                          detail: s.duration.map { "\(ReportFormat.seconds($0)) seconds" }, status: s.status, isOpen: open)
            row.errors = s.errorCount
            row.warnings = s.warningCount
            row.hasTranscript = !transcript.isEmpty
            row.transcriptShown = row.hasTranscript && transcripts.contains(id)
            out.append(row)
            if row.transcriptShown {
                out.append(Row(id: id + "#transcript", kind: .transcript, depth: depth, title: "", lines: transcript))
            }
            guard open ?? true else { return }
            var seen: [String: Int] = [:]
            for c in s.children {
                let n = seen[c.title, default: 0]
                seen[c.title] = n + 1
                add(c, id: "\(id)/\(c.title)" + (n > 0 ? "#\(n)" : ""), depth: depth + 1, inGroup: true)
            }
            for (i, d) in s.issues.enumerated() {
                out.append(Row(id: "\(id)!\(i)", kind: .issue, depth: depth + 1, title: d.message, severity: d.severity))
            }
        }
        for sec in sections(r) {
            let id = sec.isPrepare ? "prepare" : "target:\(sec.target)"
            let errors = sec.steps.reduce(0) { $0 + $1.errorCount + ($1.failed && $1.errorCount == 0 ? 1 : 0) }
            let warnings = sec.steps.reduce(0) { $0 + $1.warningCount }
            let open = !toggled.contains(id)
            var row = Row(id: id, kind: .section, depth: 0, title: sec.title, detail: sec.isPrepare ? nil : subtitle,
                          badge: errors > 0 ? Badge(count: errors, isError: true) : nil, isOpen: open)
            row.isTarget = !sec.isPrepare
            row.errors = errors
            row.warnings = warnings
            out.append(row)
            guard open else { continue }
            var seen: [String: Int] = [:]
            for s in sec.steps {
                let n = seen[s.title, default: 0]
                seen[s.title] = n + 1
                add(s, id: "\(id)/\(s.title)" + (n > 0 ? "#\(n)" : ""), depth: 1)
            }
        }
        out.append(Self.summary(r))
        return out
    }

    /// The summary row (the log's last): the result, date and duration in
    /// bold over the issue counts in grey, a green check circle or a red
    /// octagon (`workflows-observed.md` §7).
    public static func summary(_ r: BuildReport) -> Row {
        let (a, b) = BuildLogModel.footer(r)
        return Row(id: "summary", kind: .summary, depth: 0, title: a, detail: b, status: r.succeeded ? .succeeded : .error)
    }

    /// Opens or closes a section or group step.
    public mutating func toggle(_ id: String) {
        if toggled.contains(id) { toggled.remove(id) } else { toggled.insert(id) }
    }

    /// Shows or hides a step's transcript (inline, under its row).
    public mutating func toggleTranscript(_ id: String) {
        if transcripts.contains(id) { transcripts.remove(id) } else { transcripts.insert(id) }
    }

    /// The error badge a failed build's log shows by its footer: the
    /// error count, nil for a build that succeeded or has no errors.
    public static func errorBadge(_ r: BuildReport) -> Badge? {
        r.succeeded || r.errorCount == 0 ? nil : Badge(count: r.errorCount, isError: true)
    }

    /// The rows as indented text (tests, Export): the glyph's status as a
    /// word, the title, the detail and the badge.
    public static func text(_ rows: [Row]) -> [String] {
        rows.map { r in
            let pad = String(repeating: "  ", count: r.depth)
            let counters = BuildLogChrome.counters(errors: r.errors, warnings: r.warnings)
                .map { "\($0.isError ? "\u{2716}" : "\u{26A0}")\($0.count)" }.joined(separator: " ")
            switch r.kind {
            case .summary: return "= " + r.title + " | " + (r.detail ?? "")
            case .section: return r.title + (r.badge.map { "  [\($0.text)]" } ?? "")
            case .transcript: return r.lines.map { pad + "  | " + $0 }.joined(separator: "\n")
            case .issue: return pad + "\(r.severity == .error ? "error" : "warning"): \(r.title)"
            case .step:
                return pad + "(\(r.status?.rawValue ?? "")) " + r.title + (r.detail.map { "  \($0)" } ?? "")
                    + (counters.isEmpty ? "" : "  " + counters) + (r.hasTranscript ? (r.transcriptShown ? "  ≡on" : "  ≡") : "")
            }
        }
    }
}

/// Ycode's own status glyph for a build-log step: a filled disc with a
/// knocked-out mark, in a 12-point box, drawn the same on both IDEs.
public enum BuildLogGlyph {
    /// The disc's diameter and the box (points).
    public static let size: Double = 12
    /// The mark's stroke width.
    public static let markWidth: Double = 1.6
    /// The mark, as polylines in the 12-point box (y down).
    public static func mark(_ s: BuildLogStatus) -> [[(Double, Double)]] {
        switch s {
        case .succeeded: [[(3.4, 6.3), (5.2, 8.1), (8.7, 4.2)]]
        case .error: [[(4, 4), (8, 8)], [(8, 4), (4, 8)]]
        case .warning: [[(6, 3.2), (6, 6.8)], [(6, 8.6), (6, 8.9)]]
        case .cancelled: [[(3.6, 6), (8.4, 6)]]
        }
    }

    /// The disc's colour (sRGB, 0–255): system green, red, yellow, grey.
    public static func color(_ s: BuildLogStatus) -> (Double, Double, Double) {
        switch s {
        case .succeeded: (52, 199, 89)
        case .error: (255, 59, 48)
        case .warning: (255, 204, 0)
        case .cancelled: (142, 142, 147)
        }
    }

    /// A status in words (accessibility, tooltips).
    public static func label(_ s: BuildLogStatus) -> String {
        switch s {
        case .succeeded: "Succeeded"
        case .error: "Failed"
        case .warning: "Succeeded with warnings"
        case .cancelled: "Cancelled"
        }
    }
}

/// Layout values of the build log shared by both IDEs
/// (`workflows-observed.md` §7; Ycode's own where it gives none: open
/// best-evidence values).
public enum BuildLogMetrics {
    /// Step, task and message rows (§7).
    public static let stepRowHeight: Double = 18
    /// A target row: its title and the "Project … | SDK …" line (§7).
    public static let sectionRowHeight: Double = 35
    /// A section without a subtitle (Prepare build; best evidence).
    public static let plainSectionRowHeight: Double = 22
    /// The summary row: a successful build's only row, a failed build's footer (§7).
    public static let summaryRowHeight: Double = 42
    /// The height of a row of `kind` (a transcript's from its lines).
    public static func rowHeight(_ r: BuildLogPage.Row) -> Double {
        switch r.kind {
        case .section: r.detail == nil ? plainSectionRowHeight : sectionRowHeight
        case .step, .issue: stepRowHeight
        case .summary: summaryRowHeight
        case .transcript: transcriptRowHeight(lines: r.lines.count)
        }
    }
    /// Indentation per nesting level.
    public static let indent: Double = 16
    /// The transcript: its monospaced font size, line height, inner
    /// padding, the box's corner radius and border width.
    public static let transcriptFontSize: Double = 11
    public static let transcriptLineHeight: Double = 14
    public static let transcriptPadding: Double = 8
    public static let transcriptCornerRadius: Double = 6
    public static let transcriptBorderWidth: Double = 1
    /// The transcript row's height for `lines` lines (box plus 4-point gaps).
    public static func transcriptRowHeight(lines: Int) -> Double {
        Double(max(1, lines)) * transcriptLineHeight + 2 * transcriptPadding + 8
    }
}
