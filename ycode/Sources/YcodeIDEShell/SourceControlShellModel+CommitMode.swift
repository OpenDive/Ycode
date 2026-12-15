import Foundation
import YcodeIDECore

/// Commit mode (P-133, `CommitMode`): Integrate ▸ Commit… shows the Source
/// Control navigator's Changes and the commit view over the editor area,
/// with the keyboard in the message field. Nothing slides or fades: the
/// view arrives in the reference's three single-frame steps
/// (`CommitMode.entranceSchedule`): the navigator at +393 ms, the header
/// and scope bar at +668 ms, the cards at +743 ms; with Reduce Motion
/// (`reduceMotion`, set by the window from the environment) all at once.
/// The commit sheet is no longer on the menu (`showCommitSheet()` stays
/// for its own tests).
extension SourceControlShellModel {
    public func enterCommitMode() {
        guard repository != nil else { return }
        entranceTask?.cancel()
        entranceLog = []
        let schedule = CommitMode.entranceSchedule(reduceMotion: reduceMotion)
        let start = ContinuousClock.now
        // B7-F14: the cards are read from the command on (one git pass), so
        // they are in by the cards step and the view settles in ~800 ms.
        if !isInCommitMode {
            loadCards()
            cardsReadByEntrance = true
        }
        guard schedule.contains(where: { $0.milliseconds > 0 }) else {
            for (step, _) in schedule { takeEntranceStep(step, at: start) }
            return
        }
        let t = Task { @MainActor [weak self] in
            for (step, ms) in schedule {
                try? await Task.sleep(until: start + .milliseconds(ms), clock: .continuous)
                guard !Task.isCancelled, let self else { return }
                guard self.takeEntranceStep(step, at: start) else { break }
            }
        }
        entranceTask = t
        trackEntrance(t)
    }

    /// One step; false when the entrance should stop (the user chose
    /// something else in the navigator meanwhile).
    @discardableResult
    func takeEntranceStep(_ step: CommitMode.EntranceStep, at start: ContinuousClock.Instant) -> Bool {
        switch step {
        case .navigator:
            showNavigatorPane?()
            mode = .changes
            // The row is selected now; the commit view comes at the header step.
            selection = "repository"
            entranceShown = .navigator
        case .header:
            guard selection == "repository", mode == .changes else { entranceShown = .cards; cardsReadByEntrance = false; return false }
            entranceShown = .header
            showCommitEditor(focus: nil)
            messageFocusRequests += 1
        case .cards:
            guard isInCommitMode else { entranceShown = .cards; return false }
            entranceShown = .cards
        }
        let elapsed = ContinuousClock.now - start
        entranceLog.append((step, Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15))
        return true
    }

    /// Whether commit mode is showing.
    public var isInCommitMode: Bool { if case .commit? = pane { true } else { false } }

    /// Whether the commit view shows its cards (the entrance's last step
    /// has come).
    public var showsCommitCards: Bool { entranceShown >= .cards }
}
