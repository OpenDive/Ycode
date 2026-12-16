import Foundation
import Observation
import YcodeBuild
import YcodeIDECore

/// The Linux IDE's build log page (P-122, L-160): the shared `BuildLogPage`
/// over one report, as the macOS `BuildLogView` keeps it. It opens on
/// Recent; the rows carry the human titles, the status glyphs, the badges
/// and the inline transcripts. No toolkit types.
@MainActor
@Observable
public final class BuildLogShellModel {
    public let report: BuildReport
    public private(set) var page = BuildLogPage()

    public init(report: BuildReport) { self.report = report }

    /// The rows drawn, top to bottom.
    public var rows: [BuildLogPage.Row] { page.rows(report) }
    /// The rows as text (tests, the walk's log).
    public var rowText: [String] { BuildLogPage.text(rows) }

    public var scope: BuildLogPage.Scope {
        get { page.scope }
        set { page.scope = newValue }
    }
    public var messages: BuildLogModel.Messages {
        get { page.messages }
        set { page.messages = newValue }
    }
    /// The filter field's text.
    public var filterText: String {
        get { page.filterText }
        set { page.filterText = newValue }
    }

    public func toggleRow(_ id: String) { page.toggle(id) }
    public func toggleTranscript(_ id: String) { page.toggleTranscript(id) }

    /// The footer's two lines and the failed build's error badge.
    public var footer: (String, String) { BuildLogModel.footer(report) }
    public var errorBadge: BuildLogPage.Badge? { BuildLogPage.errorBadge(report) }

    /// The report as Export… writes it: the raw log, then the shown outline.
    public var exportText: String {
        (report.log + [""] + BuildLogModel.outline(page.sections(report))).joined(separator: "\n")
    }

    /// Export…: copies the report (the macOS button's Option-click; the
    /// Linux IDE has no save panel for it yet).
    public func copyReport() { ShellPasteboard.copy(exportText) }

    /// The first step that has a transcript (the walk opens it).
    public var firstTranscriptRow: String? { rows.first { $0.hasTranscript }?.id }
}
