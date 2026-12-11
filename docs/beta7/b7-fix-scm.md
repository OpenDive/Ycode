# B7-FIX-SCM: source control fixes for beta 7

The fix round after B7-SCM (`docs/beta7/b7-scm.md`). Values come from
`specs/ide/workflows-observed.md` §4 and §10–§12 and the parity-inventory
rows P-049, P-073, P-091, P-093, P-133, P-135 and P-136. Shared rules and
constants are in `YcodeIDECore/SourceControl/` and `YcodeIDECore/Inspector/`;
both IDEs build on them.

## What changed

| Item | Value (constant) | macOS | Linux |
|---|---|---|---|
| 1. Ycode's own user state is not a change | `OwnUserStateFiles.names`: `ycode-ui-state.json`, `ycode-bookmarks.json`, `UserInterfaceState.xcuserstate` in `xcuserdata/*.xcuserdatad/` | Status, Stage All and stash pass an exclude pathspec (`OwnUserStateFiles.excludingPathspecs`), so a repository with no `.gitignore` does not list them. Other user data (scheme management) still shows. | The same (shared `GitRepository` / `GitHistory`). |
| 2. Commit needs a message and staged changes (P-133) | `CommitMode.commitEnabled(message:hasStagedChanges:amend:)` | Commit is enabled with a non-empty message and something staged (or Amend on). Nothing is staged on the user's behalf. | The same (`SourceControlShellModel.canCommit`, `commit()`). |
| 3. Commit mode survives a Project navigator selection (P-133) | `CommitMode.projectNavigatorSelectionLeaves = false` | A single click in the Project navigator opens the file behind the commit view; a double click, another navigator's row or a history leaves (`SourceControlCoordinator.keepsCommitMode`). | The same (`openFromNavigator` sets `openingFromProjectNavigator`; `hidePane` keeps the pane). |
| 4. The entrance's timed steps (P-133) | `CommitMode.entranceSteps`: navigator +393 ms, header +668 ms, cards +743 ms; `entranceSchedule(reduceMotion:)` | Three single-frame steps on a timer from the command: the Source Control navigator's Changes, then the header and scope bar (with the caret), then the cards. Reduce Motion: all at once. | The same; Reduce Motion comes from the environment (`MergeOverlayLayer`). |
| 5. Commit details popover (P-093, P-073) | `CommitDetailsPopover`: 326 × 245, body #494949, field 286 × 30 "Actions", avatar 44 × 44, rows 24 pt, selected #007AFF, inset 20 | A History inspector row or an Authors block opens an `NSPopover` to its left (arrow pointing right): the field with the caret, the card (avatar, author, short hash whose accessibility value is "<hash> Unverified", "<Mon d, yyyy> at <h:mm AM/PM>", message), then Show Commit (selected), Open in Code Review, Email <author>. Typing narrows the rows; ↑ ↓ move; Return runs; Escape closes. | The same in `CommitDetailsPopoverView` (OpenViews `.popover(arrowEdge: .leading)`), state in `SourceControlShellModel.commitDetails`. |
| 6. A deletion at the end of a file | `CodeReviewInline.Block.afterLastLine` | Code Review's removed block goes after the last line (the last paragraph's spacing after; `lineRect` leaves it out). | The reserved rows go after the last line (`SourceEditorController+Wrap`). |
| 7. No "No Author" | `CommitMode.committer(_:)` (`git var GIT_COMMITTER_IDENT`) | The commit header shows git's committer name and address as they are; blank when unset. The spec has no "No Author" text. | The same; the initials have no "?" fallback. |
| 8. P-091 on Linux | `MultipleFileInspector` | (unchanged) | The File inspector for several files is built from the shared rules, one to one with macOS: Type by `MultipleFileInspector.type`, Location `location`, Tags always disabled ("Only resources are taggable"), the first file's targets and Working Copy, each checkbox's help "Include these files in <target>", "Default" under the target name, Name disabled. |

## Readings (best evidence)

- Item 5: what the actions do is not observed. Ycode: Show Commit shows the
  commit selected in its history; Open in Code Review compares the open file
  with the commit; Email opens a `mailto:` to the author's address (disabled
  without one).
- Item 7: §10 has no "No Author"; with no user.name git's committer identity
  is used, else the header is blank.
- Item 3: a double click opens the file and leaves commit mode (it is a
  navigation, not a selection).
- `specs/ide/source-control.md`'s "Commit: when nothing is staged, every
  change is staged first" is superseded by §10 (item 2).

## Linux walk (x86, 2026-12-10)

Under a private Xvfb (`SDL_VIDEODRIVER=x11`, debug build), a throwaway
package repository with Ycode's `ycode-ui-state.json`, nothing staged and
the last line of `Greeting.swift` removed:

- Changes lists only `Greeting.swift`; Ycode's user state is not listed.
- The entrance: the navigator at 397 ms, the header at 1104 ms, the cards
  at 1510 ms. Never early; late because the debug build under Xvfb takes
  long frames after the navigator switch (headless tests take the steps on
  time).
- Commit stays off with a message and nothing staged; the header reads the
  committer ("Walk Tester <walk@ycode.invalid>").
- A Project navigator selection keeps commit mode (`Greeting.swift` opens
  behind).
- Code Review: one removed block after the last line (`6:1 after=true`,
  reserved rows `[5: 1]`).
- Both popovers open to the left with the three rows; the hash's
  accessibility value is the full hash and "Unverified".
- Two files: Identity and Type with "Multiple Values", the disabled tags
  field, Text Settings. A package has no targets, so there is no Target
  Membership section on Linux; the macOS inspector draws an empty table
  (open: which the reference shows for package files).

## Not done (candidates)

- Item 9: Code Review's striped change bars (about a 3-pt period, #0088FF /
  #1B518A) and the 1-pt #0088FF outline around a change while its menu is
  open.
- The commit header's avatar silhouette (Ycode draws initials).
- The macOS commit overlay is not hidden by Open Quickly.
- In a repository with no `.gitignore`, the language server's background
  index (`.build/index-build`, made by Ycode) is listed as changes. It is
  Ycode's own output like item 1's files; excluding it is a candidate.

## Tests

- macOS: `Tests/YcodeUITests/B7FixSCMUITests.swift` (offscreen), one test per
  item 1–7; screenshots `.build-ide/b7-shots/mac-scm-fix-*.png`.
- Linux model: `Tests/YcodeIDEShellTests/B7FixSCMShellTests.swift`.
- Linux walk: `YCODE_IDE_B7SCM=<prefix> YCODE_IDE_B7SCM_FIX=1` (states in
  `ShellDriver+B7SCM.swift`).

Results (2026-12-10):

- macOS focused: `B7FixSCMUITests` 8/8, `B7FixSCMShellTests` 8/8; the source
  control UI suites (B7SCM, SourceControl*, WorkflowsSourceControlB4,
  CodeReviewRound28, CommitInspectorR35, WindowChromeR32) pass.
- macOS full `YcodeUITests` (under the full-suite lock): every source
  control suite passed; 13 tests failed outside source control (Device Hub,
  runtime download, agent mode, completion timing, remote simulator). The
  run ended without its summary line while `SourceControlBranchWorkflowTests`
  ran, right after `B7SCMUITests` finished; the same happens with only those
  two suites and `WorkflowsSourceControlB4Tests` (without this work's
  suite), and `SourceControlBranchWorkflowTests` alone passes with its
  summary.
- x86 focused: 40 + 25 tests pass. x86 full (through `ycode-slot`, `-j 4`):
  3468 tests in 42 runs; two failed under load
  (`referencesAndCallersFillTheFindNavigator`,
  `aStartedDeviceShowsItsLiveScreenAndTakesTheControls`) and pass alone.
- Lint (`ycode/scripts/lint.sh`): clean.

## Evidence

| Claim | Level |
|---|---|
| Commit rule, commit mode kept on a selection, entrance steps, popover geometry and rows, Multiple Values rows | 3 (`workflows-observed.md` §4, §10, §11) |
| No `.gitignore` in new repositories | 3 (`templates.md`) |
| git pathspec magic, `git var GIT_COMMITTER_IDENT` | 1 (git documentation) |
| What the popover's actions do, "No Author" left out | Ycode's reading |
