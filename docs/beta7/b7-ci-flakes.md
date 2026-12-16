# B7-CI-FLAKES: macOS CI test failures that passed locally (1.0.0-beta.7)

The `ycode (macOS arm64)` job of CI runs 48788343327 (2026-12-14) and
49642532103 (2026-12-15) failed on six tests that pass on a development
Mac. The hosted runner (3 cores, `--no-parallel`, suites in name order in
one process) is slower than a development Mac, and it runs the suites in a
different order. For each test the cause was found and fixed.
No assertion was removed and no test was turned off. Two of the six showed
real bugs, which are fixed in the IDE.

This is clean-room work. It used only `specs/`, `docs/`, Ycode's own code,
the CI logs, and lldb-dap's open source (llvm-project `release/21.x`,
`lldb/tools/lldb-dap/Handler`, Apache-2.0).

## 1. The tests

| Test | Cause | Fix |
|---|---|---|
| `HubFleetTests.pauseRunsOnTheHostAndSaysHowLong` (line 121) | **IDE bug.** Device Hub kept each hub's `HubFleet` and Pools view in static tables keyed by `ObjectIdentifier(hub)`, and never removed them. A new hub allocated at a freed hub's address took over the old fleet. That fleet's `onChange` pointed at the freed hub (a nil weak reference), so the new hub's Pools section never refreshed: the status was right and the view did not show it. It depends on where `malloc` puts the hub, which is why it failed in both CI runs and not locally. | `DevicesController+Fleet.swift`: the fleet and the Pools view are associated objects of the hub, so they go with it. New test `fleetGoesWithItsHub`. |
| `B7F14DebugSCMUITests.commitCardsAreSideBySide` (line 152) | Not a race. Auto Layout puts each edge on a whole device pixel. When the width left for the old and new sides is an odd number of pixels, one side gets the extra pixel. On a 1x display that pixel is a whole point; the runner's difference was exactly 1.0, which points to a 1x display, and the check `< 1` failed. | The check allows one device pixel (`1 / backingScaleFactor`) and prints both widths. |
| `DebuggerDepthTests.attachToOwnProcess` (line 140) | **IDE bug.** lldb-dap 21 resumes the process at `configurationDone` without a stop event (an attach too, unless it stops on entry). While the process runs, its `threads` request fails ("not stopped"), except that the first `threads` after `configurationDone` returns a saved baseline. Pause sent `pause` only with a thread ID from `threads`. B7-F15 (2026-12-15) reads that baseline at `configurationDone` and dropped it, so from then on Pause on a process that had not stopped did nothing. Run 1 (before B7-F15) passed after 34.6 s: the 30 s wait for a stop ran out, then Pause worked. Run 2 (after it) failed after 61 s: Pause sent nothing. | `WorkspaceSession`: `pauseThreadID` keeps a thread ID from the baseline and from every stop, and `continueOrPause` uses it when `threads` fails. The test waits 5 s (not 30) for a stop before it pauses, and prints the activity and console on failure. New test `DebugPauseRunningTests.pauseStopsAProcessResumedAfterItsAttach`, with an adapter that answers as lldb-dap 21 does. Not a task-port problem: the attach itself succeeded on CI. |
| `FindNavigatorWindowTests.steppingKeyboardStreamingHistoryAndScopes` (lines 153, 161) | Test order. The navigator opens a result for a keyboard selection but not for a mouse one, and tells them apart by `NSApp.currentEvent`. The test called `keyDown` directly, so the current event was whatever an earlier suite took from the queue last: on CI, a mouse-up posted by `B7F14DebugSCMUITests` (which runs before it in name order). The row did not open (line 153), and so `main.swift` was not an open file for the "In Open Files" scope (line 161). | The test posts the key event and takes it from the queue with `nextEvent`, as a real key press arrives, then checks that it is the current event. |
| `CouncilRound6ChromeTests.narrowingReturnsAtOnceAndTheFitSettles` (line 380) | A wall-clock budget. The synchronous `setFrame` of the narrower window took 134 ms on the runner once (57 ms in the next run), against 120 ms. | New `CITiming.budget(_:ci:)` in the UI tests: 120 ms locally, the reference's own 222 ms on a GitHub runner (`GITHUB_ACTIONS=true`). |
| `CouncilRound8MotionTests.slideFramesLeaveTheWholeLayoutForTheEnd` (line 200) | A read before an async update. The exact height is set by a run-loop timer 8 ms after the slide's end (`EditorBlurMotion.end`). The test waited 100 ms of wall-clock time for it. On the loaded runner the timer had not fired by then (the dump shows the motion anchor still set and no settle run). Run 2 passed with the same order, so no motion was left holding the bars. | The test waits up to 5 s for the settle (`spin(_:until:)` returns as soon as it happens) and first checks that no motion holds the bars, so a real leak would be named. |

## 2. Changes

- `ycode/Sources/YcodeUI/Window/DevicesController+Fleet.swift`: associated
  objects instead of the static `ObjectIdentifier` tables.
- `ycode/Sources/YcodeIDECore/Session/WorkspaceSession.swift`,
  `WorkspaceSession+ThreadStacks.swift`: `pauseThreadID`.
- `ycode/Tests/YcodeUITests/`: `CITiming.swift` (new),
  `DebugPauseRunningTests.swift` (new), and the six test files above.

Not changed: `.github/ci/known-flaky.txt` (none of the six is listed or
needs to be). Two other static tables keyed by `ObjectIdentifier`
(`SourceEditorController.diskStamps`, `renameOverlays`) have the same
shape; they were not part of these failures and are left for a follow-up.

## 3. Checks (Mac)

Build: `swift build --build-tests` (scratch path on the build volume).
Suites: `swift test --skip-build --no-parallel --filter
'YcodeUITests\.(HubFleetTests|B7F14DebugSCMUITests|DebuggerDepthTests|FindNavigatorWindowTests|CouncilRound6ChromeTests|CouncilRound8MotionTests|DebugPauseRunningTests)'`
(`--no-parallel` as in CI).

| Run | Summary line |
|---|---|
| 1 | `Test run with 44 tests in 7 suites passed after 147.820 seconds.` |
| 2 | `Test run with 44 tests in 7 suites passed after 144.793 seconds.` |
| 3 | `Test run with 44 tests in 7 suites passed after 146.596 seconds.` |
| 6 × `yes` running | `Test run with 44 tests in 7 suites passed after 145.544 seconds.` |
| 14 × `yes` (every core) | `Test run with 44 tests in 7 suites passed after 146.357 seconds.` |

On this Mac the two `DebuggerDepthTests` skip: the debugger launch probe
times out (no one can answer the debugging authorization from an agent
shell), as before this change. Their fix is covered by
`DebugPauseRunningTests` here, and by CI.

The new tests were also run against the code before the fixes (the three
production files and the Find test put back, rebuilt), with
`HubFleetTests`, `DebugPauseRunningTests`, `B7F14DebugSCMUITests` and
`FindNavigatorWindowTests` in one `--no-parallel` run:
`Test run with 19 tests in 4 suites failed after 19.507 seconds with 5 issues.`
`fleetGoesWithItsHub` failed (`gone == nil`), `pauseStopsAProcessResumedAfterItsAttach`
failed (no `pause` sent), and `steppingKeyboardStreamingHistoryAndScopes`
failed at lines 153 and 161 exactly as on CI. The old Find test alone
passed (`Test run with 4 tests in 1 suite passed after 2.742 seconds.`), so
the order is the cause.

After the fixes were put back and rebuilt, the related debugger and hub
suites (`DebugMenuTests`, `DebuggerProtocolTests`, `DebugAuditTests`,
`DebuggerChromeTests`, `B7F15DebugSCMUITests`, `DeviceHubR7Tests` and the
four above, in parallel):
`Test run with 41 tests in 10 suites passed after 22.748 seconds.`

## Evidence

- CI logs of the two runs (failure messages, dumps, timings, suite order).
- lldb-dap 21 source (`ThreadsRequestHandler.cpp`,
  `ConfigurationDoneRequestHandler.cpp`, `PauseRequestHandler.cpp`): level 1.
- Ycode's own code and tests; local runs listed in section 3.
