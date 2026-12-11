import Foundation
import YcodeBuild

/// How soon Build, Run and Test show in the toolbar (parity inventory
/// P-209, `workflows-observed.md` §7). The reference's first toolbar
/// change comes 46–60 ms after ⌘B, 57 ms after ⌘R and 100–347 ms after ⌘U;
/// Ycode's came about 2 s late, because the activity was set only after
/// the synchronous start of the build (the support check parses the
/// project), after the run's executable lookup, and after test discovery.
public enum BuildStartTiming {
    /// Ycode's budgets for the first change (tests): under the reference's
    /// worst observed time for ⌘U, under 100 ms for ⌘B and ⌘R.
    public static let buildBudgetMs = 100.0
    public static let runBudgetMs = 100.0
    public static let testBudgetMs = 350.0

    /// After the activity is set, the main actor waits this long so the
    /// window draws it before the rest of the start runs (one 60 Hz frame).
    public static let drawPauseNs: UInt64 = 17_000_000

    /// The toolbar's text when the command is accepted.
    public static func acceptedText(_ action: BuildRequest.Action) -> String {
        action == .test ? WorkspaceSession.RunActivityText.testAccepted : WorkspaceSession.BuildActivityText.accepted(action)
    }

    /// Lets the toolbar draw the activity just set.
    @MainActor public static func letActivityShow() async {
        try? await Task.sleep(nanoseconds: drawPauseNs)
    }
}

extension WorkspaceSession {
    /// ⌘U: "Test" shows in the command's own event, as Build and Run do.
    /// The run's progress is set first, so the window does not take it
    /// for a build; `runTests` replaces both before its first suspension.
    public func noteTestStarting() {
        let progress = TestActivityProgress(subject: scheme ?? model.displayName)
        testActivityProgress = progress
        setActivity(.building(progress.text))
    }
}
