# B7-SCHEMES: the scheme editor, Manage Schemes and test results (1.0.0-beta.7)

Items: P-114 – P-119 of `specs/ide/parity-inventory.md`, and L-155 (the
Linux IDE had no scheme editor). Clean room: facts come from `specs/`
(`specs/ide/schemes.md`, `specs/ide/testing.md`, `specs/ide/workflows-observed.md`, the inventory rows),
`docs/`, Ycode's own code, and the open-source XcodeProj library (MIT) for
`.xcscheme` attribute names and child order (evidence level 1).

Both IDEs draw from the same models in `YcodeIDECore/Schemes/`:

| Model | What it holds |
|---|---|
| `SchemeEditorSpec`, `SchemeEditorLayout` | the sheet's size, columns, actions, tabs, rows, choices and their attributes |
| `SchemeOptionBinding` | one control ↔ one attribute (moved from `YcodeUI` so Linux uses it too) |
| `SchemeTestTable` | Test ▸ Info's targets, suites and tests with Included and Parallel; Convert to use Test Plans… |
| `ManageSchemesModel`, `SchemeManagementFile`, `WorkspaceSchemeSettings` | Manage Schemes' rows, Show/Shared/order, + − Edit…, the action menu, Import, Autocreate |
| `TestRowMenu`, `RepeatTestsSheet`, `TestCountText`, `TestMarkStyle` | the Test navigator's row menu, the Run Repeatedly sheet, "2 Tests, 1 Failing", the editor's result marks |

`.xcscheme` writers for the Test and Profile actions are in
`YcodeWorkspace/SchemeTestAction.swift`; untouched parts keep their
layout, and an unchanged scheme writes back byte for byte
(`SchemeTestActionTests`).

## Observed values (`specs/ide/workflows-observed.md`)

The beta 7 capture's spec (§1, §2, §6, §12) replaced the earlier best
evidence. Each value sits in one named constant used by both IDEs.

| Value | Where | Now |
|---|---|---|
| Sheet, action list, rows, fills | `SchemeEditorLayout` | 1029 × 504; list 199 pt #242628, content #1E1F20; rows 34 pt; selection #007AFF over the whole row, white text |
| Build targets table | `SchemeEditorSpec.columnWidth`, `.buildRowHeight` | Targets 517, Analyze/Test/Run/Profile 58, Archive 62; rows 20 pt (Linux lets Targets flex) |
| Run ▸ Diagnostics, Metal | `SchemeEditorSpec.diagnosticRows` | "API Validation" (on) and "Shader Validation" (off) checkboxes on `enableGPUValidationMode` / `enableGPUShaderValidationMode`; the "Validation" radios Raise Runtime Issues on Error / Abort on Error and Set Breakpoint shown disabled; Log allocation stack traces on, not indented |
| Test ▸ Diagnostics | `SchemeEditorSpec.testDiagnosticRows` | sanitizers, API checking, Memory Management (no Metal group) |
| Test ▸ Info table | `SchemeEditorSpec.testColumns`, `.parallelSubtitle`, `.testOptionsButton` | Included (78) and Test Preview; the parallel mode is the row's subtitle with an "Options..." pull-down; Debug Process As disabled |
| Test ▸ Options | `SchemeEditorSpec.uiTesting`, `.attachments`, `.coverage` | UI Testing: Automatically capture [screen recording / screenshots], Delete if test succeeds; Attachments: Delete if test succeeds; Code Coverage with "Requires recompilation" |
| Profile ▸ Options order | `SchemeEditorSpec.profileOptions` | Testability, Persistent State, Document Versions ("Allow debugging when using document Versions Browser") |
| Manage Schemes | `ManageSchemesModel.size`, `.rowHeight`, `.columnWidths`, `.actionGroups`, `.containerTitle` | 768 × 429; Show 58, Scheme 343, Container 290, Shared 57; rows 24; Autocreate at the top; + − ⋯ Filter … Edit… Close; Container "<project> project" |
| Manage Schemes action menu | `ManageSchemesModel.isEnabled` | no selection: only Import... (observed). With a selection (not observed): Show/Hide and Share/Un-share when they change the row, Duplicate |
| Row menu | `TestRowMenu.groups`, `.title` | ‘x()’ in curly single quotes; [Run, Without Building, Repeatedly…, Repeatedly Without Building…, Profile] [Copy Test Link] [Exclude] [Jump to Report] [Reveal in Project Navigator] [Test Navigator Help, disabled] |
| Run Repeatedly sheet | `RepeatTestsSheet` | 482 × 265; Stop After Failure / Success / Maximum Repetitions; Maximum Repetitions 100 with a stepper; Pause on Failure on, Relaunch Tests for Each Repetition off; Cancel, Run |
| Result marks | `TestMarkStyle` | 17 × 18 diamonds, green #34C759 ✓ / red #FF383C ×, white glyph; hollow before a run |
| Report Tests header | `TestReportModel.testsTitle` | the scheme's name, bold |
| Reopening | `SchemeEditorMemory` | the last section and tab, also after a relaunch (preferences key `Ycode.SchemeEditorSelection`; first open Run ▸ Info) |
| Closing | `SchemeEditorController.escapePressed`, `SchemeEditorShellModel.escapePressed` | Escape and ⌘. close as Close does; with a field in editing the first one only ends the edit (P-110). Close keeps every row, empty ones and the one in editing |
| Argument and environment lists | `EditableListView.rowHeight`, `SchemeEditorShellModel.listRowHeight`, `.addListRow` | 19-pt rows; "+" adds a checked row (the first at the top), selected and already in editing; a second "+" keeps the typed text and adds the next row below |
| Failed-test lines | `EditorAnnotationLook.testFailureTint`, `.testFailureBand`, `.testFailureDivider`, `.testFailureText`, `.testFailureIcon` | line tint #4E2825 dark / #FDF2F0 light, annotation band #723A35 / #F8D2CC, a 1-pt divider #6C3732 (dark), text #F9F1F0 (dark), a 15-pt red diamond with a white × in place of the error tile |

Still best evidence (not in the spec): action glyph colours
(`SchemeEditorSpec.actions[].tint`), the Tests header title size (17 pt,
`TestReportModel.testsTitleSize`), the Copy Test Link form
(`Target/Suite/name()`), the "Execute in parallel" / "Execute serially"
subtitles (only "Execute Swift Testing in parallel" was observed), and the
action menu's enabled items with a row selected.

Mapping the Repeatedly sheet to Ycode's runs: Stop After Failure is
`TestRepetition.Mode.untilFailure`, Success is `.retryOnFailure`, Maximum
Repetitions is `.fixed`. Each Ycode iteration is its own test run, so tests
are relaunched for every repetition whatever Relaunch says; Pause on
Failure is kept with the request but Ycode runs tests without the
debugger, so a failure does not pause.

## Per item

### P-114 Scheme editor size, look and sections

1029 × 504, 11-pt labels and small controls, the action list in a darker
199-pt column with 34-pt rows and coloured glyphs, the selected row filled
#007AFF; the scheme pop-up in the sheet (it switches the scheme: this one
is written, the other one's editor opens on the same action and tab);
reopens on the last section and tab, also after a relaunch; Escape and
⌘. close it as Close does; Build lists hosted tests with the observed
column widths; Override Architectures "Use Target Settings" + More Info.
Linux: `SchemeEditorSheet` draws the same layout from
`SchemeEditorShellModel`, with OpenViews `Table` for the scheme tables.

### P-115 Test tabs and the remaining Run/Profile options

Test has Info (targets/suites/tests with Included and Test Preview, the
parallel mode as a subtitle with Options..., +/−, filter, Convert to use
Test Plans…), Arguments (Use the Run action's …), Options (UI Testing,
Attachments, Code Coverage), Diagnostics (the Test action's own rows). Run
▸ Options has View Debugging; Run ▸ Diagnostics has API Validation and
Shader Validation, and the Validation radios and Set Breakpoint disabled.
Profile has Info (Executable, Instrument) and Options (Testability,
Persistent State, Document Versions, Working Directory). Every writer has a
round-trip test.

### P-116 Manage Schemes

Autocreate schemes and Autocreate Schemes Now at the top; Show / Scheme /
Container / Shared; + (New Scheme), − (asks, deletes the file), the action
menu, the filter, Edit… and Close. The action menu runs Show / Hide /
Share / Un-share / Duplicate on the selected row and Import... (a
`.xcscheme` copied into the user schemes under a free name, byte for
byte). Export... and Convert to use Test Plans… are listed and disabled.
Show and order live in `xcschememanagement.plist`; Close lists the shown
schemes in the toolbar in their order.

### P-117 Test row menu and Run Repeatedly

The observed six groups on both IDEs. Exclude writes the active scheme's
`SkippedTests` (a whole target: `skipped = YES`). Run Repeatedly's sheet is
the observed one on both IDEs.

### P-118 Test results in the editor and navigator

⌘U brings the Test navigator up (both). Counts read "2 Tests, 1 Failing".
The capsule's test part is "Failed Tests" and test failures are no longer
counted again as errors. Result marks are 17 × 18 diamonds in place of the
line number, on the class line too; a click anywhere on a test line's mark
runs it and never sets a breakpoint. A failed test's line has its own
line tint and annotation band (#4E2825 / #723A35 dark, #FDF2F0 / #F8D2CC
light) and a red diamond icon. A line is a failed test's when its error's
message is one of the newest test report's failures
(`WorkspaceSession.testFailureMessages`); macOS sets it with
`SourceEditorController.setTestFailureMessages`, Linux with
`EditorLineIssue.isTestFailure`. Only the failure entries of
`EditorAnnotationLook` are this item's.

### P-119 Test report

The Tests page's header is the scheme's name in bold, then "1 failed and 1
passed · Test plan with 1 test target"; it opens on Failed Tests when a
test failed; the host is "<Model Name> macOS <version>" on macOS and "My
Computer" on Linux; a run without coverage has no Coverage row. Linux draws
the same page.

## Linux chooser

The Linux scheme chooser listed Edit Scheme… and Manage Schemes… disabled
(there was no editor). Both are enabled now and open the sheets
(`ShellPopoverModel.reloadChooser`, `PopoverOverlay.run`).

## Tests

| Where | Tests |
|---|---|
| `YcodeWorkspaceTests/SchemeTestActionTests` | every new `.xcscheme` writer: change, read back, undo gives the fixture bytes |
| `YcodeIDECoreTests/SchemesB7Tests` | Manage Schemes (columns, filter, Show/Shared/order files, action menu, Import round trip, duplicate, remove, Autocreate), Test table and Convert, row menu and link, Exclude, Repeatedly sheet mapping, diamond geometry and colours, the kept section and tab (relaunch, clamping, no defaults in tests), failed-test colours and messages |
| `YcodeIDEShellTests/SchemesB7ShellTests` | Linux: chooser → editor, actions and tabs, rows as on macOS, edits written on Close and byte-stable, an unchanged autocreated scheme not written, Manage from the editor, row menu and Run Repeatedly, reopening (also after a relaunch), "+" in editing and a second "+", Escape then close, Close keeping empty and in-editing rows (round trip), the failed-test flag |
| `YcodeUITests/B7SchemesUITests` | macOS offscreen: P-114 size and Build, P-115 tabs and writes, P-116 controls, P-117/P-118 menu, counts, navigator, gutter, P-119 report, reopening (also after a relaunch), "+" and Escape / ⌘. on the lists, Close keeping rows (round trip), the failed-test band |

The test projects come from Ycode's iOS app template with XCTest, which
makes a unit and a UI test bundle, so Build reads "3 targets" there (the
reference's project had one test bundle: "2 targets").

## Linux walk

`YCODE_IDE_B7SCHEMES=<prefix> ycode-ide` (no project argument: the walk
makes an iOS app "Parity" next to the shots and opens it). States: the
chooser, the editor on every action and tab, Manage Schemes and its action
menu, the test row menu, Run Repeatedly, the Test navigator, a test report.
The x86's libSDL3 copy has no Wayland driver; the walk runs through
Xwayland (`DISPLAY=:0` with the session's Xauthority file).
