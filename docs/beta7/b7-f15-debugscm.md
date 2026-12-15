# B7-F15-DEBUGSCM: debugger UI and source control, second pass

The owner's recheck found more problems in the debugger UI and source
control after B7-F14. This round fixes them, plus one owner decision.
Each fix is in both IDEs: the macOS app (`YcodeUI`) and the Linux IDE
(`YcodeIDEShell`, `ycode-ide`). The shared rules are in `YcodeIDECore`.

Clean room: this work read only `specs/`, `docs/`, Ycode's own code, public
SDK headers, and the owner's sample project, which was used only as a test
corpus and is not in the repository. It ran `xcodebuild`, `lldb-dap`
(`xcrun lldb-dap`) and `git` as tools on the sample. It did not run or
watch Xcode, Simulator or Device Hub.

## Items

| Item | Cause | Fix | macOS | Linux |
|---|---|---|---|---|
| 1. Only "Thread 1" in the Debug navigator | At `configurationDone`, lldb-dap saves the thread list it has then, which is one thread at launch. It answers the next `threads` request from that saved list. Ycode's first request came at the first stop, so it got the launch list. The other project stopped later, after lldb had refreshed the list. | `WorkspaceSession.takeLaunchThreadBaseline()` asks for `threads` right after `configurationDone`, which uses up the saved list. The first stop then reads every thread. | Shared session | Shared session |
| 2. "NSEventThread" in the filter field | Nothing writes into the field. The outline scrolls under the bottom glass filter capsule, so the text of a row behind the capsule (for example "7 _NSEventThread") showed through the field. | Under the bottom bar, the rows fade out through a gradient mask on the scroll view (`NavigatorAreaController+EdgeFade.swift`): hidden behind the field's text, fully visible again 2 pt above the capsule. | Mask on the scroll view | Rows do not pass under the bar. The filter bar is laid out below the list, so no change was needed. |
| 3. Data tip shows no value for an aggregate | Expandable rows dropped the value. lldb's value for a struct is only "Type @ 0x…", and its members were read only when the row was expanded. | `DataTipSummary`: if lldb's value says nothing beyond the type and address, the summary is built from the members: up to 3 as `(x = 3, y = 4, …)`, nested aggregates as `{…}`, an indexed collection as "N elements". The tip reads the members before it shows. Expanding prefetches the summaries of child aggregates (up to 16). The row reads `name: Type = summary`. | `DataTipRowsView.text` | `DataTipView` row text |
| 4. No condition completion in the sample | Not reproduced by typing in a real popover, so the cause is not confirmed. One real gap was found: the list was built once per editor, from the variables at the time the editor opened. An editor opened before the stop, or before the frame's variables arrived, never offered them. | The list is rebuilt from the frame's current variables. | `frameVariables` invalidates the completion. An open popover is updated on every `.debugState` change (`refreshBreakpointEditorVariables`). | The completion key includes the stop count and the selected frame. |
| 5. History message cut to one line | The wrap width came from the label's own frame. That frame follows the width of the text at the previous guess. A message wider than the column but narrower than the first guess stayed on one line, and its height was not updated. | The wrap width is now the column: from the message's left edge to 8 pt before the hash and date. It is applied, and the row laid out again, in the same layout pass. | `HistoryInspectorRow.layout()` | `FileHistoryRow`: OpenViews already wraps it (checked on the Thor). |
| 6. Other threads expanded (owner decision, spec in main-line commit `f503cc38`, specs/ide/workflows-observed.md "Debug navigator") | — | At a stop, every thread row starts expanded, and frame compression and the separator are unchanged. A thread the user collapses stays collapsed across steps. A new debug session starts fully expanded again. | `NavigatorAreaController+ThreadExpansion.swift`: collapsed threads are stored by "Thread N" and collapsed again after each rebuild. | `collapsedDebugRows`, whose thread keys are cleared when the session ends |

## Hooks in shared files

- `WorkspaceSession.swift`, `handle(_:)` case "initialized", after
  `configurationDone()`: `await takeLaunchThreadBaseline()`.
- `WorkspaceWindowController.swift`, `sessionChanged` case `.debugState`:
  `refreshBreakpointEditorVariables()`.
- `NavigatorAreaController.swift`, three places:
  - `setDebugState`: `expandDebugTree()` replaces the expand-all.
  - `outlineViewItemDidExpand`/`Collapse`: each also calls
    `debugExpansionChanged`.
  - `select(_:)`: `if index == 6 { expandDebugTree() }`.
- `NavigatorAreaController+Glass.swift`, `updateOutlineInsets()`:
  `updateBottomEdgeFade()`.
- `ShellDebugModel.swift`, case `.process`: thread keys are cleared when
  debugging ends.
- `ShellDriver.swift`: `YCODE_IDE_B7F15DEBUGSCM` added to the environment
  list, plus one `case` line.

## Evidence from the sample project

The sample was copied with `cp -R`. Its Parity app was built with
`xcodebuild` (with `LSBackgroundOnly` set in the built product, so no
window appeared). It was then driven through `xcrun lldb-dap` with a small
DAP client:

- At a breakpoint in `ParityApp.body`:
  - The first `threads` after the stop returned `["Thread 1"]`.
  - Every later `threads` returned 5 to 6 threads, including
    "Thread 6 name = com.apple.NSEventThread".
  - With a `threads` request right after `configurationDone`, the first
    stop returned all 6.
- At a breakpoint in `Counter.tally()`, which `ParityApp.init` calls: lldb
  reports one thread even when asked again, because the app's other
  threads do not exist yet. Ycode now shows what lldb reports. If the
  reference shows more threads there, the difference comes from the
  launch, not from the navigator (see the owner questions).
- The value of `origin` is `Parity.Point @ 0x…`. Its row now reads
  `origin: Parity.Point = (x = 3, y = 4)`.

## Tests

Each fix has a test that fails without the fix. This was checked by
reverting each fix and rerunning the tests.

- `YcodeIDECoreTests/B7F15DebugSCMTests`: `summaryRules`, `rowTexts`,
  `theTipReadsMembersForTheSummary`, `scalarsAskForNothingMore`.
- `YcodeIDEShellTests/B7F15DebugSCMShellTests`:
  - `theFirstStopListsEveryThread`
  - `conditionCompletesTheVariablesOfALaterStop`
  - `threadsStartExpandedAndACollapseSurvivesAStep`
- `YcodeUITests/B7F15DebugSCMUITests` (offscreen windows):
  - `everyThreadAtTheFirstStopAndAnEmptyFilter`. It uses an adapter that
    acts like lldb-dap's launch-time list, and checks the rendered pixels
    behind the field's text.
  - `threadsStartExpandedAndACollapseSurvivesAStep`
  - `typedConditionShowsTheCompletionList`
  - `conditionCompletesTheVariablesOfALaterStop`. This test uses the real
    `NSPopover` and real key events.
  - `historyMessageWrapsInTheInspector`. It uses the sample's messages.
- Updated for the new summaries: `DataTipModelTests`, `ShellDataTipTests`,
  `B7DataTipUITests`, and `ShellB7DebugBkptTests.allThreadsShowAtTheFirstPause`.
  The last one allows the one launch-time `threads` request before the
  first stack.
- Linux walk: `YCODE_IDE_B7F15DEBUGSCM=<prefix>`
  (`ShellDriver+B7F15DebugSCM.swift`).

## Runs

- Mac, focused: `swift test --skip-build --filter "B7F15DebugSCM"`
  passes 12 tests in 3 suites. The related suites also pass:
  `B7F14DebugSCM`, `DataTip*`, `B7DebugBkpt*`, `ShellB7DebugBkptTests`,
  `DebuggerProtocolTests`, `DebugSessionTests`, `B7SCMUITests` and
  `HistoryInspector*`.
- Linux (the Thor, arm64, Swift 6.4): 90 tests in 13 suites pass. This was
  a scoped run with the filter
  `B7F15DebugSCM|B7F14DebugSCM|ShellB7DebugBkptTests|ShellDataTipTests|B7DebugBkptTests|DataTipModelTests|ShellDebugTests|ShellB7FixDebug|ShellDebugEditing|SourceControlShellTests|B7SourceControlShellTests|BreakpointCondition`.
- Lint (`ycode/scripts/lint.sh` on every changed file): clean.

## Linux walk

`YCODE_IDE_B7F15DEBUGSCM=<prefix>` ran under a private headless Weston on
the Thor. The package is a git repository with 4 commits that use the
sample's messages. Its `main.swift` has `origin: Point`, starts 4 threads,
and has a breakpoint at line 11. The walk recorded:

- History inspector: the 51-character message wraps to 3 lines, and "Add
  a tally for the debugger" wraps to 2.
- Debug navigator: the first stop listed all 5 threads, each one expanded.
  The filter field was empty.
- After Thread 2 was collapsed and Step Over ran: Thread 2 was still
  collapsed (▸) and the others were still expanded (▾).
- An editor opened at the stop, with "or" typed in Condition: the list
  showed `origin` first.
- Data tip on `origin`: `origin: F15Demo.Point = (x = 3, y = 4)`.

Screenshots are in the agent scratch folder
`2026-12-15-b7-f15-debugscm/shots/`, not in the repository:
`linux-f15-{history,debug-navigator,collapsed-after-step,condition-completion,datatip}.png`.
The Mac screenshots are in the worktree's `.build-ide/b7-shots/`:
`mac-f15-{debug-navigator-area,debug-navigator-rows-layer,debug-navigator-collapsed-after-step,condition-completion-typed,condition-completion-popover,history-inspector}.png`,
`mac-scm-f15-{debug-navigator-threads,history-wraps}.png`.

## Candidates (out of scope)

- The Variables view still shows lldb's `Point @ 0x…` for a struct. It
  could use `DataTipSummary` as the data tip does.
- At a breakpoint in a SwiftUI app's `App.init`, lldb reports one thread.
  Showing more there would need a change to how the app is launched, not
  to the navigator.
