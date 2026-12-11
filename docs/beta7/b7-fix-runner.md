# B7-FIX-RUNNER: UI test runs that end early, and the structure header crash (1.0.0-beta.7)

Two problems in the macOS `YcodeUITests` runs of 2026-12-10:

1. **Early end.** A full run (11:32–11:57) ended with status 0 and no
   "Test run with N tests" summary; 34 suites never ran or never finished
   (the merge-sheet suites, `WorkflowsSourceControlB4Tests`,
   `B7DataTipUITests`, the previews and end-to-end suites). No crash report.
2. **Crash.** Another run crashed at 11:30 with SIGSEGV in `objc_msgSend`
   under `NSTextView.characterIndexForInsertion(at:)` ←
   `SourceEditorController.updateStructureHeader()` ← the clip view's
   bounds-change observer that `applyDisplayPreferences` installs.

## 1. The early end

### Cause

Swift Testing runs a test process from an `async` main. Its main thread
runs the main run loop once (`CFRunLoopRun`, the main executor) for the
whole run, and the testing library calls `exit` itself, from inside that
run, after it has written the summary. If anything stops that outermost run
first, `CFRunLoopRun` returns, the async main ends, and the runtime calls
`exit(0)`: the run stops in the middle, prints nothing more, and
`swift test` reports success.

Two things queue a block that stops the main run loop, meant for a nested
run (a wait) but run by the outer one when the wait has already returned:

1. **`Process.waitUntilExit()`** on the main thread: it runs the run loop
   until the child is gone and queues a stop when the child ends.
   B7-MERGE-DEBUG's lldb logs (`bisect3-lldb2.log`, `bisect4-lldb.log`)
   show it. Fixed by B7-FIX-WIRING: 7fe6651f (`Subprocess`), 4e6485f7 (IDE
   modules) and a41139fa (the 23 UI test files) wait with `ProcessExit`.
2. **AppKit's event thread.** When an event arrives from the window server
   it queues a block on the main run loop that stops it, to wake an event
   wait (`nextEvent`, `performClick:`'s tracking, a test's run-loop pump).
   B7-FIX-WIRING's lldb run (`2026-12-03-b7-fix-wiring/handoff-runner/`,
   `lldb-3.txt`) shows the block queued from `_NSEventThread` →
   `PullEventsFromWindowServerOnConnection` → `PushToCGEventQueue` →
   `CFRunLoopPerformBlock`, then `CFRunLoopStop` running in the outer run
   during `SourceControlBranchWorkflowTests` and `exit(0)` from
   `swift_task_asyncMainDrainQueue`. No Ycode code calls `CFRunLoopStop`. An
   application never notices, because `NSApp.run` simply runs again; Swift
   Testing's main does not. This is what still ended runs with (1) fixed:
   B7-FIX-SCM's 2-minute repro (`SourceControlBranchWorkflowTests`,
   `B7SCMUITests`, `WorkflowsSourceControlB4Tests` in one process).

Nothing else in the IDE modules or the UI tests stops the main loop: no
`CFRunLoopStop`, `NSApp.stop`, `stopModal`/`abortModal` or `exit` reachable
from the tests (`NSApp.terminate` only behind the Quit command and the
layout and motion probes, which no test runs; the `exit` calls in
`YcodePreviews` are in the preview host executables; the SCM suite's
watchdog `exit(70)` prints a line first and did not fire).

Both are races: 3,000 `waitUntilExit()` calls on the main thread of an
idle test process (a throw-away probe, not committed) left no stop behind;
the event-thread one needs a window-server event to arrive just as a wait
ends. A fix of the call sites alone cannot show that nothing else does the
same, so the runner itself is fixed and guarded.

### The fix: the keeper

`ycode/Tests/CYcodeTestOffscreen/RunLoopGuard.m`, in the target every
macOS test target links, installs itself when the bundle loads. Once the
async main's run has started, a run-loop block inside it runs the main run
loop itself, in the default mode, and runs it again whenever something
stops it, as `NSApp.run` does in an application (B7-FIX-WIRING's design,
reviewed and taken over here). Main-actor work, timers, sources and blocks
are served as before; a stray stop ends only this inner run; the process
still ends when Swift Testing calls `exit` from its last job. It is a
run-loop block, not a main-queue block: inside a main-queue block the main
queue is not drained and main-actor work would wait. At exit it prints
`RunLoopGuard: the main run loop was stopped N time(s) during the run and
kept running` when it absorbed any. `YCODE_TESTS_PLAIN_MAIN_LOOP=1` turns
it off.

Compared with the handed-over patch, the keeper starts from the guard's
observer at the moment the async main's run is entered (found by
`swift_task_asyncMainDrainQueue` on the stack), not from the first run-loop
block of any process whose arguments name Swift Testing: it cannot catch an
earlier run of the main loop, and the XCTest helper never arms it.

### The guard

- A `CFRunLoopObserver` on the main run loop (common modes) counts its
  entries and exits, so it knows how deeply runs are nested.
- The entry at depth 0 whose stack holds `swift_task_asyncMainDrainQueue`
  arms it (and starts the keeper). Nested runs (the keeper's, a test's
  `RunLoop.main.run(until:)`, AppKit's tracking loops) never count.
- When the armed run exits anyway (the keeper is off, or something got past
  it), the run cannot be complete (a finished run exits from inside it). The
  guard prints a block of lines starting with `RunLoopGuard: FAILED:` and
  ends the process with status 1, so `swift test` fails.

On B7-FIX-SCM's repro without the keeper (before it was added here), the
guard fired: `scm-repro-1.log`, status 1, the `RunLoopGuard: FAILED` block
where the run used to end silently.

Tests (`RunLoopGuardTests`):

- `theGuardWatchesTheMainLoopAndTheKeeperRuns`: fails if the guard is not
  armed or the keeper is not running, so neither can stop working silently.
- `aStrayStopIsAbsorbedAndTheRunGoesOn`: queues two stop blocks on the main
  run loop, as the event thread does; the run goes on and the keeper counts
  them.
- `withoutTheKeeperAStrayStopEndsTheRunLoudly` (opt-in:
  `YCODE_TESTS_PLAIN_MAIN_LOOP=1 YCODE_RUNLOOP_GUARD_DEMO=1`): the run ends
  with the guard's block and status 1 (`demo-guard-2.log`).

Two log checks back it up, for any other way a run can end early (an
`exit` in a test, for example):

- `.github/scripts/run-tests.py` (CI) fails a run in which a Swift Testing
  run started (`Test run started.`) and never wrote its
  `Test run with N tests` summary, whatever the exit status. On the log of
  the 11:32 run it reports the missing summary.
- `ycode/scripts/test-run-check.py LOG [--list LIST]` for agents' runs:
  runs without a summary, suites that started and never finished, suites
  that `swift test list` lists and that never started, any `RunLoopGuard`
  or `OffscreenGuard` line, and the failing tests. Status 1 for any
  problem other than failing tests. Use it after every full run:

  ```sh
  swift test list --skip-build --scratch-path … --filter YcodeUITests > list.txt
  python3 -I scripts/test-run-check.py full.log --list list.txt
  ```

### A test that holds the main actor

The first full run with the keeper (`mac-full-uitests-1.log`) did not end
silently: `SourceControlBranchWorkflowTests`' watchdog ended it with
status 70 and its line ("the conflict editor hung; the main actor did not
answer for 120 s"). At that time `MergeSheetR5UITests.drive`, which runs an
accessibility driver (`xcrun swift` with a script) against the test
process, waited for it by pumping `RunLoop.main.run(until:)` inside its
main-actor test, three calls in a row. Inside a main-queue job the main
queue is not drained, so no other main-actor work ran for as long as the
drivers took to compile and run under the full run's load. `drive` now
waits with `Task.sleep`: the main thread goes back to its run loop, where
the accessibility requests are served, and other tests go on. No other UI
test waits for a child process with a pump.

`RunLoopGuardTests`' own stop block could likewise come up inside another
test's nested wait and end it early; it now stops only the run at the depth
it aims at (2, the keeper's; `YcodeMainRunLoopDepth()`), and otherwise
queues itself again 20 ms later.

To find what stopped the loop when the guard fires: run the
`swiftpm-testing-helper` of `YcodeUITests` under lldb (B7-FIX-WIRING's
`lldb-3.txt` has the command line and environment) with
`breakpoint set -n CFRunLoopPerformBlock -c '(void*)$x0 == (void*)CFRunLoopGetMain()' -C 'bt 12' -G true`,
the same condition on `CFRunLoopStop`, and a breakpoint on `exit`.

## 2. The structure header crash

### Cause

Not a torn-down view: a re-entrant TextKit layout. The crash stack, from
the bottom: a window layout pass changes the scroll view's frame →
`SourceTextView.setFrameSize` → `keepingTopLine` (during a motion) calls
`textViewportLayoutController.layoutViewport()` → at the end of that pass
TextKit scrolls to the selection (`textViewportLayoutControllerDidLayout`
→ `scrollRectToVisible`) → the clip view posts its bounds change, which
`NotificationCenter` delivers at once (main queue, posted on the main
thread) → the observer from `applyDisplayPreferences` →
`updateStructureHeader()` → `characterIndexForInsertion(at:)` → a second
`layoutViewport` inside the first → its own scroll-to-selection sends
`location` to a text range the outer pass had already released → SIGSEGV
(pointer-authentication failure on a freed object).

### Fix

- `SourceTextView+LayoutPass.swift`: the text view counts TextKit's
  viewport layouts (`textViewportLayoutControllerWillLayout` /
  `DidLayout`, both calling `super`; public overrides in the macOS 27 SDK,
  and NSTextView has implemented them since TextKit 2) and reports
  `isLayingOutText`, also true during a re-wrap (`rowsState.isRewrapping`).
  It also counts viewport layouts that start inside another
  (`rowsState.nestedViewportLayouts`, for tests).
- `updateStructureHeader()` called while the text view lays out does its
  work once on the run loop's next pass (a run-loop block in common modes,
  so it also runs while a test's main-queue job pumps the run loop),
  coalesced (`displayState.headerAfterLayout`), and not for an editor that
  has left its window.

### Tests (`B7FixRunnerUITests`)

- `aScrollInsideTheViewportLayoutStartsNoSecondLayout`: the crash's shape.
  The pass is marked as `WillLayout` marks it, then real scrolls go through
  the real observer. Without the fix it fails: the header started a
  viewport layout inside the marked one (`nestedViewportLayouts` grew).
  TextKit's own scroll-to-selection inside a layout could not be produced
  on demand offscreen, so the test marks the pass itself.
- `reWrapsDuringAMotionWithJumpsLeaveNoLayoutOpen`: an inspector-slide-like
  motion with jumps to other scopes between its frames; no pass stays open,
  no nested layout, the header settles.
- `aHeaderUpdateInsideALayoutWaitsForItsEnd`: inside a re-wrap the header
  is not touched; it updates once afterwards, to what a direct update shows.

## Files

- `ycode/Tests/CYcodeTestOffscreen/RunLoopGuard.m` (new: keeper and guard),
  `ycode/Tests/CYcodeTestOffscreen/include/CYcodeTestOffscreen.h` (four
  declarations)
- `ycode/README.md` (one bullet under the full-run notes)
- `ycode/Tests/YcodeUITests/RunLoopGuardTests.swift` (new),
  `ycode/Tests/YcodeUITests/MergeSheetR5UITests.swift` (`drive` waits by
  suspending)
- `.github/scripts/run-tests.py` (the summary check),
  `ycode/scripts/test-run-check.py` (new)
- `ycode/Sources/YcodeUI/Editor/SourceTextView+LayoutPass.swift` (new),
  `SourceTextView+Rows.swift` (two counters in `SourceTextRowsState`),
  `SourceEditorDisplayExtras.swift` (the check and the deferred update)
- `ycode/Tests/YcodeUITests/B7FixRunnerUITests.swift` (new)

## Results

Logs are in the agent's scratch folder for 2026-12-10 (`b7-fix-runner`).

- Guard without the keeper, on B7-FIX-SCM's repro: the guard fired
  (`scm-repro-1.log`, status 1). The opt-in demo does the same
  (`demo-guard-2.log`, `demo-guard-3.log`).
- Keeper, same repro, twice: `Test run with 21 tests in 3 suites passed`,
  4 stops absorbed each time (`scm-repro-2.log`, `scm-repro-3.log`).
- Structure header: `aScrollInsideTheViewportLayoutStartsNoSecondLayout`
  and `aHeaderUpdateInsideALayoutWaitsForItsEnd` fail with the check turned
  off and pass with it (`mac-focused-6-prefix.log`, `mac-focused-7.log`).
- Full `YcodeUITests` run 1 (keeper, before the `drive` change): ended by
  `SourceControlBranchWorkflowTests`' watchdog (status 70, see "A test that
  holds the main actor"). It ended loudly, not silently.
- Full `YcodeUITests` run 2, at 9231d5e8, under the full-suite lock, 31
  minutes: `Test run with 1107 tests in 260 suites failed after 1870.857
  seconds with 7 issues (including 1 known issue).` 260 suites started,
  260 finished; `swift test list` lists 264: 259 ran and 5 are skipped as a
  whole (`EditorR4ShotTests`, `FlickRecordingTests`, `Glass4ShotTests`,
  `Motion4ShotTests`, `PerfProbeTests`, all opt-in). The keeper absorbed 24
  stops: `RunLoopGuard: the main run loop was stopped 24 time(s) during the
  run and kept running`. Each of them would have ended the run silently
  before. No OffscreenGuard line. `test-run-check.py`: OK.
- The 5 failing tests of run 2, each rerun alone, all pass:
  `DeviceHubYcrunTests/aDeviceYcrunBootedIsRunningAndShutDownSendsSIGTERMToItsPid`,
  `AgentModeUITests/anAgentsEditIsAProposalAndTheToolAnswersAfterTheReview`,
  `SimulatorSideR37Tests/remoteSimulatorSortsWithTheSimulatorsByRuntime`
  (300 s time limit in the full run),
  `B6MotionRound2UITests/theCoastDrawsEveryRefresh` (first frame 361 ms
  under load), and
  `B6OverlaysFix2UITests/typingAnOpeningParenthesisAfterATypeShowsItsParameterLists`.
  These are load-dependent in a full run, not regressions from this change.
- Lint: 0 violations.
