import Foundation
import Observation
import YcodeIDECore

/// Code Review on the Linux IDE (P-067, P-135), as the AppKit editor's
/// (`reference-ui-4.md` §15, `CodeReviewViews.swift`): the focused file
/// against a source (Last Commit by default), its changes tinted inline
/// with each change's removed lines drawn above its new ones
/// (`CodeReviewInline`), the "‹ n changes ›" stepper and the two sources
/// in the debug bar only while Code Review is on, swapped in at once
/// (`CodeReviewInline.openingProgress`, B7-F14).
@MainActor
@Observable
public final class ShellCodeReview {
    /// The file in Code Review (nil: off).
    public internal(set) var path: String?
    public var isOn: Bool { path != nil }
    public var style: ComparisonStyle = .inline
    public internal(set) var leftSource: ReviewSource = .uncommittedChanges
    public internal(set) var rightSource: ReviewSource = .lastCommit
    public internal(set) var baseline = ""
    public internal(set) var changes: [ReviewChange] = []
    public internal(set) var current: Int?
    public internal(set) var blocks: [CodeReviewInline.Block] = []
    /// Tints by 1-based line.
    public internal(set) var marks: [Int: LineDiff.Row.Kind] = [:]
    /// When it opened (the opening's clock).
    public internal(set) var openedAt: Date?
    /// The change bar whose menu the pointer opened (P-135), and a count
    /// the view opens the menu on.
    public internal(set) var menuLine: Int?
    public internal(set) var menuRequests = 0
    /// The change bar's popover is open at `menuLine` (B7-F14,
    /// `ChangeBarPopover`): the commands beside the bar, the range outlined.
    public internal(set) var isChangeBarPopoverOpen = false
    /// The baseline read (tests wait for it).
    @ObservationIgnored var loading: Task<Void, Never>?
    /// The file's editor text now (edits made while the baseline loads).
    @ObservationIgnored var currentText: (() -> String?)?

    public init() {}

    public var stepperTitle: String { CodeReviewModel.stepperTitle(changes.count) }
    public var label: String { CodeReviewInline.label(for: rightSource) }

    /// The opening's progress at `now` (1 once settled).
    public func opening(at now: Date = Date()) -> Double {
        guard let t = openedAt else { return 1 }
        return CodeReviewInline.openingProgress(elapsed: now.timeIntervalSince(t))
    }

    /// The rows each line needs above it for its removed lines (0-based
    /// line index → rows), scaled by the opening.
    public func reservedRows(opening: Double = 1) -> [Int: Int] {
        var out: [Int: Int] = [:]
        for b in blocks {
            let rows = Int((Double(b.lines.count) * opening).rounded(.up))
            if rows > 0 { out[b.beforeLine - 1, default: 0] += rows }
        }
        return out
    }

    /// Starts Code Review on `path` (its editor text `text`) against the
    /// right source, read in the background.
    func start(path: String, text: String, repo: GitRepository, gitPath: String) {
        self.path = path
        current = nil
        openedAt = Date()
        let source = rightSource
        if source == .uncommittedChanges {
            baseline = text
            refresh(text: text)
            return
        }
        changes = []
        blocks = []
        marks = [:]
        loading = Task { [weak self] in
            let base = await Task.detached { source.baseline(of: gitPath, in: repo) ?? "" }.value
            guard let self, self.path == path, !Task.isCancelled else { return }
            self.baseline = base
            self.openedAt = Date()
            self.refresh(text: self.currentText?() ?? text)
        }
    }

    func stop() {
        loading?.cancel()
        loading = nil
        path = nil
        changes = []
        blocks = []
        marks = [:]
        current = nil
        openedAt = nil
    }

    /// Recomputes the changes after an edit.
    func refresh(text: String, baseline b: String? = nil) {
        if let b { baseline = b }
        let rows = LineDiff.sideBySide(LineDiff.diff(LineDiff.lines(baseline), LineDiff.lines(text)))
        let all = CodeReviewModel.changes(rows)
        if all != changes { changes = all }
        let lineCount = max(1, LineDiff.lines(text).count)
        let bs = CodeReviewInline.blocks(changes: all, baseline: baseline, lineCount: lineCount)
        if bs != blocks { blocks = bs }
        let m = CodeReviewModel.lineMarks(all)
        if m != marks { marks = m }
        if let c = current, c >= all.count { current = nil }
    }

    /// ‹ / ›: the previous or next change; returns the line to reveal.
    @discardableResult
    public func step(forward: Bool) -> Int? {
        current = CodeReviewModel.step(from: current, count: changes.count, forward: forward)
        return current.map { max(1, changes[$0].newStart) }
    }

    /// Selects the change covering `line` (or the removal before it).
    @discardableResult
    public func select(containing line: Int) -> Int? {
        guard let i = changes.firstIndex(where: { line >= $0.newStart && line < $0.newStart + max($0.newCount, 1) }) else { return nil }
        current = i
        return i
    }

    /// Waits for the baseline read (tests).
    public func idle() async { await loading?.value }
}
