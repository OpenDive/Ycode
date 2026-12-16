# B7-F14-DEBUGSCM: debugger UI and source control fixes

Owner feedback round F14 for beta 7: data tips, the breakpoint editor, the
Debug navigator, commit mode, the Repositories navigator, the History
inspector, the change bar and Code Review. Every fix is in both IDEs: the
macOS app (`YcodeUI`) and the Linux IDE (`YcodeIDEShell` and `ycode-ide`).
The shared rules and constants are in `YcodeIDECore`. Clean room: this work
read only `specs/`, `docs/`, Ycode's own code and public documentation.

## What changed

| Item | Shared rule or constant | macOS | Linux |
|---|---|---|---|
| 1. Data tip | `DataTipLayout.tipFrame(word:body:rows:visible:)`, `wordGap` 2, `isOpaque`, `hasArrow` false, `showsType` | After the 540 ms dwell, the tip fades in over 212 ms (unchanged timing). It sits 2 pt below the word, with its first row's text starting under the word. It goes above the word only when there is no room below. It is a subview of the text view (`DataTipBodyView`) with an opaque fill, a 1 pt edge and a shadow. Rows read "name: Type = value". An aggregate shows its summary only when the summary says more than the type, and keeps the disclosure triangle. | `DataTipLayer` uses the same frame, an opaque rounded body and no arrow. |
| 2a. Double-click on a breakpoint | `BreakpointGutterClicks` | The first click of the double-click toggles the breakpoint as before. The second click restores it and opens the editor, so the editor always shows Enable checked. A double-click on an empty line leaves one breakpoint. | The same rule in `SourceEditorController.gutterReleased`. |
| 2b. Condition completion | `BreakpointConditionCompletion`: the frame's variables, then the file's identifiers (keywords removed, at least 2 characters), then `self` `true` `false` `nil`. Prefix matches come first, then substring matches. Up to 6 rows of 20 pt. | `ConditionCompletionListView` under the field. Down and Up move the selection, Return or Tab accepts, Escape closes the list, and a click accepts a row. | The `ConditionCompletionList` row under the field (in the layout, so the rows below move down). The same keys. |
| 3. Debug navigator | `DebugNavigatorLayout.expandsOnlyStoppedThread` false, `separatorRowHeight` 22, `elidedFramesTitle` "…" | Every thread lists its own frames, read once per stop (`WorkspaceSession.threadStacks`). A run of frames without symbols is one dimmed "…" row, as tall as a frame row. Clicking a frame of another thread selects that thread first (`selectOtherThreadFrame`). | The same in `ShellDebugModel.appendThread` and `DebugViews`. |
| 4a. Leaving commit mode | `CommitMode.projectNavigatorSelectionLeaves` true | A Project navigator selection leaves commit mode and opens the file. | The same. |
| 4b. Side-by-side diff | `SideBySideDiff` (rows, `Band`, `bandWidth` 28, `numberWidth` 40) | Commit cards are side by side: old file on the left, new on the right, line numbers, syntax colours, change tints and a band between them for each change. There are no "@@" rows; hunks are separated by an empty gap row. Branch history still uses the unified card. | `SideBySideDiffView` (`scm card old side`, `scm card bands`, `scm card new side`). |
| 4c. Faster entrance | `GitRepository.diffs(of:scope:)`: one `git diff` for all files | The changes and diffs are read from the command (`SourceControlCoordinator.commitPrefetch`) in one git pass, not at the navigator step with three git runs per file. The cards are ready by the entrance's last step (+743 ms). | `enterCommitMode` starts `loadCards()` at the command (`cardsReadByEntrance`), with the same single git pass. |
| 5a. Repositories navigator opens collapsed | `RepositoriesExpansion.initial` is empty; `saved(_:)` | Opens with only the repository row. The open rows are stored per workspace in `ycode-ui-state.json` (`sourceControlExpandedRows`) and restored. | The same through `SourceControlShellModel.repositoriesExpanded` and the workspace user state. |
| 5b. Option-click | `RepositoriesExpansion.toggled(_:key:on:recursive:descendants:)` | Option-click on a triangle opens or closes the row and every row below it. | The same (pointer modifier, or the arrow keys with Option). |
| 5c. Repository row menu | `SourceControlRowMenu.repositoryItems` with `Item.submenu` | New Branch and New Tag from the current branch, Switch to Branch ▸, Merge from Branch… and Merge into Branch…, Fetch Changes ▸, Pull…, Push…, then Branches ▸, Tags ▸, Remotes ▸ and Stashes ▸, each child with its own commands, Add Existing Remote… and New "<name>" Remote… (disabled). | The same items through `SourceControlMenuItems` (submenus). |
| 6. History inspector | `HistoryInspectorLook`: avatar 24 pt, fill #8E8E93, font 10, `initials`, `messageLineLimit` 3; rows at least 41 pt | A filled circle with initials. The message wraps to 3 lines. | The same in `FileHistoryRow`. The Authors column's message wraps on both (`AuthorsColumn.messageWraps`). |
| 7. Change bar popover | `ChangeBarPopover`: rows 22 pt, width 168, outline 1 pt #007AFF inset 2 | A click on a bar opens a popover anchored to the bar (`NSPopover`, edge `.maxX`). It offers Show Change, Stage Change and Discard Change. The changed lines are outlined while it is open (`ChangeRangeOutlineView`). | `ChangeBarPopoverLayer`: the same body, the outline, click-outside to close, and Escape (in the editor too) to close. |
| 8. Code Review swap | `CodeReviewInline.firstChangeMilliseconds` 180, opening progress 0 then 1 | The editor swaps at about 180 ms, with no sliding. | The same. |

## Choices where the brief was silent (HIG and Ycode conventions)

- Data tip:
  - Below the word unless there is no room; then above.
  - The text column is aligned under the word.
  - No arrow, because the tip is already next to the word.
- Change bar popover:
  - Opens to the right of the bar, with its arrow pointing left at the bar.
  - The outline is in the accent colour.
- Repository menu: the grouping, separators and wording follow the existing
  branch and remote menus.
- Condition completion: candidates are the frame's variables, then the
  file's names, then the literals. On Linux the list is part of the layout,
  because OpenViews has no z-order modifier and an overlay would be drawn
  under the rows below it.
- The Debug navigator departs from spec §8 ("other threads collapsed"), as
  the brief asks.

## Hooks in shared files

All are one line, or a few one-line declarations:

- `YcodeIDECore/Model/WorkspaceUserState.swift`: `sourceControlExpandedRows`.
- `YcodeUI/Navigator/NavigatorAreaController.swift`:
  - `outlineViewItemDidExpand` and `outlineViewItemDidCollapse` call
    `sourceControlExpansionChanged`.
  - Three stored properties for the saved expansion.
  - `threadStacksSource`.
  - The `threadStacks:` argument in `setDebugState`.
- `YcodeIDECore/Session/WorkspaceSession.swift` (`selectFrame`): the guard
  passes another thread's frame to `selectOtherThreadFrame`.
- `ycode-ide/ProjectNavigatorViews.swift`: `Keys.option`.
- `ycode-ide/SourceEditorView.swift` (`onEscape`): closes the change bar
  popover.
- `ycode-ide/ShellDriver.swift`: `YCODE_IDE_B7F14DEBUGSCM` in the switch list
  and one dispatch line.

`WorkspaceWindowController.swift` is not changed. The change bar popover is
added in an extension (`WorkspaceWindowController+ChangeBarMenu.swift`).

## Tests

- `B7F14DebugSCMTests` (core, 10 tests): the double-click rule, the
  completion candidates and their acceptance, the tip frame and row text, the
  "…" rows, the expansion rules, the full repository menu, the popover
  geometry, the side-by-side rows and bands, the split of a multi-file diff,
  and the history look.
- `B7F14DebugSCMShellTests` (Linux model, 6 tests):
  - Every thread's frames, with a "…" row, and selecting another thread's
    frame.
  - Condition completion.
  - The Repositories navigator opens collapsed, option-click opens and
    closes the whole tree, and the expansion is saved.
  - The change bar popover's state, and that it closes after a command.
  - The cards' read starts at the commit command.
  - The batch diffs match the per-file diffs.
- `B7F14DebugSCMUITests` (macOS offscreen, 7 tests):
  - A real double-click on a marker keeps the breakpoint enabled and opens
    the editor.
  - The completion list sits under the field and the keys work.
  - Every thread lists its frames.
  - The cards are side by side, with no "@@", fed by the command's read.
  - The Repositories navigator opens collapsed, option-click recursion works,
    the user state is saved, and the repository menu has submenus.
  - The history row has the badge and a height of 41 pt or more.
  - The change bar popover is anchored to the bar, with the outline.
- Existing tests updated for the new behaviour:
  - `ShellB7DebugBkptTests`, `B7DebugBkptUITests` and `B7DebugBkptTests`:
    "…" rows of 22 pt.
  - `DataTipModelTests`, `ShellDataTipTests` and `B7DataTipUITests`: the
    type text, no arrow, and the tip as a subview.
  - `SourceControlShellTests`, `PanesParityShellTests` and
    `CouncilRound3Glass4Tests`: the navigator opens collapsed.
  - `B7FixSCM*`: the Project navigator selection rename.
- Typing closes the tip with the reason "typing". The close on a selection
  change now waits one run-loop turn.

## Results (2026-12-14)

- macOS (arm64), focused and related suites. The last runs were:
  - `B7F14DebugSCM|…|EditorCommandsWindowTests`: 134 tests, all pass
    except one tint assertion in `B7SCMUITests`, which was then changed.
  - `B7SCMUITests|B7F14DebugSCMUITests`: 15 tests pass.
  - The suite counts are: `B7F14DebugSCMTests` 10, `B7F14DebugSCMShellTests`
    6 and `B7F14DebugSCMUITests` 7, all passing.
- macOS full `YcodeUITests`, run once under `lockf ~/.ycode-b4-fullsuite.lock`
  (before the last commit):
  - 1156 tests in 272 suites; `test-run-check.py` reports "every run
    finished and every suite ran".
  - 11 tests failed. Four were these changes ("…" rows and the collapsed
    Repositories tree): `debugNavigatorToggles`, `pausedSessionChrome`,
    `recentsAndStashesAreFilledInTheNavigator` and, in a later run,
    `integrateCommitIsCommitMode`. Their expectations are now updated.
  - The other seven passed when rerun on their own after the run. They are
    the timing and timeout cases: `DeviceHubYcrunTests`, `AgentModeUITests`,
    `B5FixLayoutUITests`, `CouncilRound8MotionTests`,
    `FindNavigatorWindowTests`, `B6OverlaysFixUITests`, and the two time
    limits `SimulatorSideR37Tests` and `HeadsetHubTests`.
- Linux (the Thor, arm64, Swift 6.4), scoped filter
  `B7F14DebugSCM|ShellB7DebugBkptTests|SourceControlShellTests|PanesParityShellTests|ShellDataTipTests|B7DebugBkptTests|DataTipModelTests|B7SourceControlShellTests|B7SourceControlTests|B7FixSCMShellTests|ConflictEditorShellTests|ShellDebugTests|ShellB7FixDebug|ShellCodeReview|ShellDebugEditing`:
  112 tests in 15 suites pass.
- Lint (`ycode/scripts/lint.sh` on every changed file): clean.

## Linux walk

`YCODE_IDE_B7F14DEBUGSCM=<prefix>` (`ShellDriver+B7F14DebugSCM.swift`) ran
under a private headless Weston on the Thor. The package was made with
`ycode new --template package.macos.executable`. Its `main.swift` starts
three threads, has a breakpoint at line 9, has a branch and a tag, and has
one uncommitted change. The walk recorded:

- The Repositories navigator shows only "Demo" at first. An option-click
  opens all 10 rows; a second one closes them again.
- The repository menu has the full set with submenus (printed from the model).
- Commit mode: 1 card, old side, bands and new side, no "@@". It settled
  in about 1.07 s, including the git read on the shared machine.
- The change bar popover is open with Show Change, Stage Change and Discard
  Change, and the range is outlined. Escape closes it.
- A double-click on a breakpoint opens the editor with Enable still on.
- Typing "cou" in Condition lists `count`. Return accepts it, the field keeps
  focus, and Escape then closes the editor.
- At the pause the Debug navigator shows 4 threads, each expanded with its
  frames and a "…" row (for example "0 main", "…", "3 _start").
- The data tip "count: Int = 2" sits 2 pt below the word.

## Screenshots

In the agent scratch folder, `2026-12-14-b7-f14-debugscm/shots/` (not in the repository):

- `linux-f14-{repositories,repositories-option,repository-menu,commit-mode,change-bar-popover,breakpoint-double,condition-completion,debug-navigator,datatip}.png`.
- `mac-scm-f14-commit-side-by-side.png`, `mac-scm-f14-change-bar-popover.png`,
  `mac-f14-condition-completion.png`, `mac-f14-history-row.png`,
  `mac-datatip-scalar-dark.png` and `mac-datatip-aggregate-light.png`.

## Gaps

- Item 4c: the time measured on the Linux walk includes the git read and
  the first layout on a shared, loaded Thor. On macOS the
  read now overlaps the timed steps; no wall-clock assertion is made in
  tests (shared test runners delay the main actor by seconds).
- The Linux walk's right-click on the repository row did not open the
  context menu. The menu's items are checked from the model and in the tests.
- The macOS change bar shot has no popover: an `NSPopover` is not shown
  for an offscreen test window. The outline does not show in the cached
  window image either. The test checks the outline view's frame and its
  superview instead.
- The full macOS run was made before the last commit, which changed
  side-by-side tints and test expectations. The suites that commit touches
  were run again on their own and pass.
