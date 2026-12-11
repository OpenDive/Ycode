# B7-SCM: source control for beta 7

Items: P-049, P-067, P-073, P-091 (macOS), P-093, P-133, P-134, P-135, P-136
(`specs/ide/parity-inventory.md`). The shared rules and constants are in
`YcodeIDECore/SourceControl/` and `YcodeIDECore/Inspector/`. Both IDEs build
on them. Tests use throwaway repositories with a test identity.

## What changed

Aligned on 2026-12-03 to `specs/ide/workflows-observed.md` §4, §10, §11 and
§12 (merged from cf28aa7c).

| Item | macOS | Linux |
|---|---|---|
| P-049 Changes view | Nothing to commit: no rows and the navigator's centred grey "No Changes" (`ChangesNavigatorLook`). A stopped merge or rebase keeps its rows. | The same (`SourceControlRows.changes` is empty; `EmptyNavigator`). |
| P-067 Assistant and Code Review on Linux | — | The assistant is a pane in the next lane. It follows the focused file (`ShellAssistantEditor`) and has a mode menu on its jump bar (`AssistantModeMenu`). Code Review is `ShellCodeReview`. Both toolbar segments and Editor Options work. |
| P-073 Authors | A 250-pt column at the right of the text, ending at the minimap, #313131 with a 1-pt #505050 left border; the text is not re-wrapped. 1-pt block boundaries across the editor (#484848 over the text, #505050 in the column). Author and date (#DFDFDF, "Jan 1, 2026"), message #A2A2A2, "• Not Committed". The block under the pointer fills #393939; a click selects every block of its commit (#27405A) and shows the commit. Each block is a "Show details" button. | The same in `drawAuthorsColumn` (hover through `onContinuousHover`, selection in `ShellAuthors.selectedCommit`). |
| P-091 Multiple selection, File inspector | Name empty with the placeholder "Multiple Values"; Type "Default - <type>"; Location "Relative to Group" disabled with a folder button; Full Path and Relative Path "Multiple Values"; Working Copy; the disabled tags field "Only resources are taggable"; a membership table with a checkbox per target (mixed when only some files are members), the target glyph, name and "Default"; Add / Remove (disabled) / Edit (disabled) with the "these files" helps; Text Settings. | Owned by B7-PROJECT-LINUX. It can use `MultipleFileInspector`. |
| P-093 History inspector rows | 41-pt rows with 1-pt #424344 separators; author in bold over the message; the short id in a #2E2F30 badge over the date (#757677). No hover highlight. A click selects the row (#203955, #007AFF lines, badge #263E5A) and shows the commit in Code Review. | The same (`FileHistoryRow`). |
| P-133 Commit mode | Integrate ▸ Commit… opens commit mode in the editor area. Scopes "All Changes" / "Unstaged" / "Staged"; Stage All becomes "Unstage All" once everything is staged; Amend on titles the main segment "Amend"; the split arrow stays disabled; Escape does not leave; inserted rows #254231, deleted #4E2825 (light #D7FAE3, #FDF1F0), #1B558A change bars. | The same in the Source Control editor. |
| P-134 History inline diffs | A selected commit shows each file's diff under the header, every card open, with Collapse All / Expand All. | The same (`CommitDiffsList`). |
| P-135 Change bars, menu and Code Review | Bars 5 pt with rounded ends: dark #1B518A with a #0088FF edge, light #1D94FE; a deletion is a 5 × 5 circle on the boundary. The menu: Show Change / Stage Change / Discard Change for a modified block, no Show Change for a pure insertion. Code Review draws deleted lines inline above their replacement on #4E2825 (light #FDF2F0) with no visible label (AX "Show Change Deletion", "Deletion at original lines a through b"); inserted lines #213C2D (light #E3FBEB); bands span the gutter. It opens from +179 ms (a quarter at +195 ms, then linear to +437 ms), no slide or fade. "‹ n changes ›" shows only in Code Review. | The same. Removed lines take reserved rows in the wrap model. The menu opens through `MenuTrigger`. |
| P-136 Current branch menu | A Merge section: Merge from Branch… and Merge into Branch… (form A of §10). | The same. |

## Constants and open facts (best evidence)

Values now come from `workflows-observed.md` (level 3). Still *open*:

- P-133: the reference takes three single-frame steps (+393, +668, +743 ms; settled +784). Ycode takes the same steps in that order without waiting (`CommitMode.entranceSteps`, `entranceAnimates = false`); the delays are the reference's own work, not a motion.
- P-133: the split button's menu items (the arrow never enabled): the menu code stays, unreachable. The Commit segment's "message and staged changes" rule and keeping commit mode on a Project navigator selection are done in B7-FIX-SCM (`b7-fix-scm.md`).
- P-049: a freshly opened clean repository was not observed; it shows "No Changes" too.
- P-073 and P-093: the light appearance's colours (here: system colours); the 326 × 245 commit popover ("Actions", the card, Show Commit / Open in Code Review / Email) is built in B7-FIX-SCM.
- P-135: Code Review's striped change bars and the menu's outline rectangle are not drawn.
- P-136: which repository state gives form B is not established; Ycode shows form A's merge section.
- `CommitDiffs.maximumFiles = 40` (files past it are listed by name only). The inline-diff fill timing was not re-measured.
- `MultipleFileInspector`: files of different types read "Multiple Values" for Type; a folder in the selection counts as a file; every project target gets a row.

## Known limitations

- A removal at the end of a file is drawn above the last line, not below it (fixed in B7-FIX-SCM, `b7-fix-scm.md`).
- `NavigatorInspectorR45Tests` expected the date over the id; it now expects the id badge over the date (§10).
- macOS: an edit that changes Code Review's gaps regenerates every paragraph's layout. This is fast enough for normal files, but not measured on very large ones.
- Linux: the Side By Side comparison is not built. It stays disabled in Editor Options.

## Hooks in shared files

These are one-line or small changes in files other agents also edit:

- `YcodeUI/Editor/SourceEditorController.swift`: `reviewGapSnapshot`; `lineRect` takes the first line's top inset into account.
- `YcodeUI/Editor/SourceEditorController+Layout.swift`: the paragraph delegate adds Code Review's room. `updateTextContainerWidth` leaves room for the Authors column (zero now: the column overlays).
- `YcodeUI/Editor/GutterView.swift`: the old Authors drawing is removed. `visibleLines` adds the room offset. The deletion marker is a circle.
- `YcodeIDECore/Editor/MinimapLandmarks.swift`: the change-bar width, corner and colours (`EditorAnnotationLook`).
- `YcodeUI/Inspector/InspectorAreaController.swift`: history rows use `HistoryInspectorRow`. Text Settings is extracted into `textSettings(_:)`. A few helpers (`row`, `popUp`, `heading`, `onDemandResourceTags`, …) are now internal so that `+MultipleFiles.swift` can use them. `show(file:)` clears `shownFiles`. `selectHistoryRow` marks the row selected.
- `YcodeUI/Navigator/NavigatorAreaController.swift`: one line in `outlineViewSelectionDidChange`; `sourceControlEmptyText` (one line in `updateEmpty`).
- `YcodeUI/SourceControl/SourceControlCoordinator.swift`: sets `sourceControlEmptyText` in `refresh()`.
- `YcodeUI/Window/WorkspaceWindowController+EditorCommands.swift`: a change-bar click opens the menu.
- `YcodeIDEShell/WorkspaceShellModel.swift`, `+Panes.swift`: the assistant editor.
- `ycode-ide/SourceEditorView.swift`, `SourceEditorController+Wrap.swift`, `EditorArea.swift`, `EditorPanes.swift`, `EditorOptionsMenu.swift`, `ToolbarOverflowChrome.swift`, `ShellDriver.swift`.

## Menu lines for B7-CARRY

Linux Editor menu: Assistant → `model.toggleAssistantEditor()`, Code Review →
`model.toggleCodeReview()`, Authors → `model.toggleAuthors()`. Linux
Integrate ▸ Commit… → `model.sourceControl.enterCommitMode()`.

## Linux walk

`YCODE_IDE_B7SCM=1` in a git workspace (`ShellDriver+B7SCM.swift`) shows these states in turn: changes, commit mode,
the branch menu (printed), the change-bar menu, Code Review while it
opens, Code Review, the assistant, Authors, Authors with a commit selected
and a block hovered, the History inspector, and a commit's inline diffs.

On the x86 test desktop on 2026-12-03, SDL's Wayland driver reported "wayland not available".
The walk ran through Xwayland instead: `DISPLAY=:0`, with `XAUTHORITY` set to the session's
Xwayland authority file. Three faults found by the walk are fixed:

- A commit's file diffs listed the `---`/`+++` header as rows. `CommitDiffs.hunks(of:)` now strips the header.
- Diff rows lost their runs of spaces. The rows are now drawn as one concatenated `Text`.
- The change-bar menu opened before it was rebuilt for the bar that was pressed. It now opens about 60 ms later.

## Tests (2026-12-03, after the spec alignment)

- x86 (through `ycode-slot`, `-j 4`): the full suite, 2948 tests in 40 runs passed; `ShellLanguageTests.referencesAndCallersFillTheFindNavigator` failed under load and passes alone (seen before this work).
- macOS: the focused source-control suites pass. The full YcodeUITests run (under the full-suite lock): `OffscreenGuardTests` passed; 7 tests failed. One was this work's (`B6TextUITests` expected the 4-pt change bar; now 5 pt per §11). The others are outside source control: two time limits (`SimulatorSideR37Tests`, `HeadsetHubTests`), `DeviceHubYcrunTests`, `AgentModeUITests`, `B6OverlaysFixUITests`, and `B5NewProjectUITests.welcomeOpenClosesWelcomeFirst`. In a rerun of their suites only the welcome test failed, and it passes alone (timing).
