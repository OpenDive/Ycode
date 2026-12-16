import AppKit
import YcodeIDECore

/// Commit mode (P-133, `CommitMode`): Integrate ▸ Commit… shows the Source
/// Control navigator's Changes and the commit view, with the keyboard in
/// the message field. Nothing slides or fades: the view arrives in the
/// reference's three single-frame steps (`CommitMode.entranceSchedule`):
/// the navigator at +393 ms, the header and scope bar at +668 ms, the
/// cards at +743 ms. With Reduce Motion on, all three come at once. The old
/// commit sheet is gone from the menu.
extension SourceControlCoordinator {
    /// Tests set this to take the timed steps (or not) whatever the
    /// system's Reduce Motion says.
    public static var entranceReducesMotion: Bool?

    /// Enters commit mode. With Reduce Motion the commit view is returned
    /// at once; otherwise nil, and the steps follow (`idle()` waits for
    /// them).
    @discardableResult
    public func enterCommitMode() -> CommitEditorController? {
        guard let repo = repository else { NSSound.beep(); return nil }
        entrance?.cancel()
        entrance = nil
        // B7-F14: the changes and diffs are read from the command on, so
        // the cards are in by their step (+743 ms) and the view settles
        // within about 800 ms (it took about 1700 ms when the read began
        // with the navigator step, one git run per file).
        if commitEditor == nil { commitPrefetch = Task { await CommitEditorController.load(repo, scope: .all) } }
        let reduce = Self.entranceReducesMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let schedule = CommitMode.entranceSchedule(reduceMotion: reduce)
        entranceLog = []
        let start = ContinuousClock.now
        guard schedule.contains(where: { $0.milliseconds > 0 }) else {
            for (step, _) in schedule { takeEntranceStep(step, at: start) }
            return commitEditor
        }
        entrance = Task { @MainActor [weak self] in
            for (step, ms) in schedule {
                try? await Task.sleep(until: start + .milliseconds(ms), clock: .continuous)
                guard !Task.isCancelled, let self else { return }
                guard self.takeEntranceStep(step, at: start) else { break }
            }
            self?.entrance = nil
        }
        return nil
    }

    /// One step of the entrance. Returns false when the entrance should
    /// stop (the user chose something else meanwhile).
    @discardableResult
    func takeEntranceStep(_ step: CommitMode.EntranceStep, at start: ContinuousClock.Instant) -> Bool {
        let w = owner
        switch step {
        case .navigator:
            w.navigatorItem.isCollapsed = false
            w.navigator.showsCodingAssistant = false
            if w.navigator.selectedIndex != 1 { w.navigator.select(1) }
            if mode != .changes { setMode(.changes) }
            // Selecting the repository row installs the commit view
            // (`handleRow`); it stays hidden until the header step.
            _ = w.navigator.selectSourceControlRow(key: "repository")
            let c = commitEditor ?? showCommitEditor(focus: nil)
            c?.showEntrance(upTo: .navigator)
        case .header, .cards:
            guard let c = commitEditor else { return false }
            c.showEntrance(upTo: step)
            if step == .header { c.focusMessage() }
        }
        let elapsed = ContinuousClock.now - start
        entranceLog.append((step, Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15))
        if step == .cards || step == .navigator { w.updateToolbarState() }
        return true
    }

    /// Whether commit mode is showing (the commit view in the editor area).
    public var isInCommitMode: Bool { commitEditor?.view.superview != nil }
}
