# B7-DEBUG-LOG: the build log on both IDEs (1.0.0-beta.7, P-122)

Sub-workstream of B7-DEBUG. Item: P-122 of `specs/ide/parity-inventory.md`
(the build log: "Prepare build", human titles, status glyphs, transcripts),
with its Linux rows L-160 (Log page) and L-161 (console). Clean room: written
from `specs/ide/parity-inventory.md`, `specs/ide/reference-ui-2.md` §5,
`specs/ide/navigators.md` §Report navigator, `specs/ide/build.md`, Ycode's own
code, and the public form of xcodebuild's and SwiftPM's log lines that Ycode's
own engines already print (`YcodeXcodebuild.BuildLog`, `ProcessBuild`).

## What changed

| Part | Reference (P-122) | Before | Now (both IDEs) |
|---|---|---|---|
| Scope | opens on Recent | opened on All | opens on Recent (`BuildLogPage.defaultScope`) |
| First section | "Prepare build" (dependency graph, build description, tool versions …), then the targets | started at "Build target" | a "Prepare build" section when the log has planning steps, then one section per target |
| Step titles | human titles | raw rule names (`WriteAuxiliaryFile`, `MkDir`) | `BuildLogTitles.rules`: one table, raw task → title; a rule the table lacks is split into words ("Frobnicate bundle"), never shown in CamelCase |
| Status | a green glyph per step | none | Ycode's own glyph (`BuildLogGlyph`: a disc with a knocked-out check, cross, "!" or dash) per step: succeeded green, warning yellow, error red, cancelled grey; issue rows use the error/warning glyph |
| Transcript | the button opens an inline bordered transcript in one frame | the click only selected the row; the log turned into a flat grey box and the footer went under the bottom bar (macOS phase 2) | the button adds a transcript row right under the step, in the same pass (no animation): the raw lines, monospaced 11 pt on 14-pt lines, in a rounded box with a 1-pt border |
| Filter | a filter field | a magnifier button (macOS) | a field at least 200 pt wide at the bar's right end; it matches titles, issue messages and transcript lines |
| Badges | failed builds get an error badge | a count in red text | issue-count capsules (red with the errors, yellow with the warnings) on steps and target sections; the footer of a failed build adds a red badge with the error count |
| Footer (macOS) | above the bottom bar | under the translucent bottom bar | pinned to the view's safe area, which ends at the bar |
| Linux Log page | — | plain text lines (L-160) | `ycode-ide/BuildLogView.swift`, the same rows |

Group steps (Compiling, Linking, Signing, Copying, Emitting module) keep
`reference-ui-2.md` §5.3's nesting, group → task → issues. A group opens by
default only when it holds issues; its transcript button shows its task's
lines, so the task row has none. Other tasks are one row each (no second line).

Statuses come from the log: an issue, or a task named in xcodebuild's failure
summary ("The following build commands failed:", whose tab-indented lines no
longer become duplicate steps), is an error; a build that failed with no error
and no failed task was stopped, so its last step is cancelled.

The xcodebuild reader also names a task's object correctly now: the first path
(`Ld <product> normal` read "Linking normal" before), and the source file of
`CompileC` / `ScanDependencies` / `ProcessPCH` (the compiler identifier
before). Escaped spaces stay inside their word.

SwiftPM 6.4 (swift-build inside `swift build`) prints "Building for
debugging...", "[Planning deferred tasks]", progress lines ("[19 / 23]
App-product") and, on a failure, "error: <Rule> … failed with a nonzero exit
code." with ANSI colour codes. The reader strips the colour codes, puts the
planning lines in Prepare build as "Plan build", and turns each failed-task
error into a failed step ("Compiling main.swift", "Emitting module App"; the
target comes from `Sources/<target>/`) instead of four duplicate issues.
"error: Build failed" is the footer's, not a step.

## Code

- Shared model (`YcodeIDECore`, new files): `Model/BuildLogTitles.swift` (the
  title table), `Model/BuildLogSections.swift` (`BuildLogModel.sections`, moved
  here from `ReportModel.swift`; the step parser; statuses), `Model/BuildLogPage.swift`
  (`BuildLogPage`: scope, messages, filter text, open rows, shown transcripts →
  `rows`; `BuildLogGlyph`; `BuildLogMetrics`). `ReportModel.swift`: `BuildLogStep`
  gains `failed` / `cancelled`, `BuildLogSection` gains `isPrepare`; All / carry-over
  skip the Prepare build section.
- macOS: `YcodeUI/Window/ReportViews.swift` (`BuildLogView`, now an `NSTableView` over
  `BuildLogPage.rows`), `YcodeUI/Window/BuildLogRowViews.swift` (row, glyph, badge,
  transcript box).
- Linux: `YcodeIDEShell/BuildLogShellModel.swift`, `ycode-ide/BuildLogView.swift`;
  the hook is one line in `ycode-ide/TestNavigator.swift` (`ReportPaneView` shows
  `BuildLogView` where it showed `ReportLogView`).

## Open best-evidence values (one place each)

The dirty capture of the build log's "Prepare build" titles had not landed. These
values are Ycode's until it does:

- `BuildLogTitles.rules`: every row with `fromSpec: false`. The spec gives
  "Compiling / Compile <file>" (§5.3); Linking / Signing / Copying / Emitting
  module were Ycode's before and are marked from the spec's pattern. The Prepare
  build titles ("Compute target dependency graph", "Create build description",
  "Gather tool versions", "Create Clang stat cache", "Prepare packages", "Resolve
  package graph", "Plan build", "Write source list") and the one-row titles
  ("Write auxiliary file <f>", "Create directory <f>", "Create symbolic link <f>",
  "Process <f>", "Run script", …) are best evidence.
- `BuildLogTitles.prepareSectionTitle` = "Prepare build" (the parity row's wording).
- `BuildLogPage.defaultMessages` = All Messages: `reference-ui-2.md` §5.1 says All
  Issues is the default, but P-122's capture shows every step of a clean build with
  its green glyph on opening, which only All Messages shows.
- Group steps closed unless they hold issues (P-122's "raw task names with a second
  line" against the reference's one line per step; §8 "Build-log step disclosure"
  is still to be observed).
- `BuildLogGlyph` (shape, 12-pt size, colours), `BuildLogMetrics` (row heights 22 /
  40 for a section with a subtitle / 26 for one without (Prepare build),
  indent 16, transcript 11-pt font, 14-pt lines, 8-pt padding, 6-pt radius, 1-pt
  border), the badge capsule (15 pt high, 10-pt semibold).

## Tests

- Model: `BuildLogPageTests` (`YcodeIDECoreTests`): the title table, the Prepare
  build section and human titles from an xcodebuild log, SwiftPM's prepare steps,
  failed tasks and the failure summary, a stopped build's cancelled step, Recent
  first, closed groups, inline transcripts, the filter, scopes, the glyph table.
  The existing `ReportModelTests`, `ReportLooseEndsTests`, `LanguageNavigationTests`
  build-log cases still hold.
- Linux: `BuildLogShellTests` (`YcodeIDEShellTests`): the Log page's rows, a
  transcript, the filter, a failed build's badges and error glyph.
- macOS: `B7BuildLogUITests` (`YcodeUITests`, offscreen guard on): opens on Recent,
  a filter field ≥ 200 pt, Prepare build then the target with human titles and
  glyphs; the transcript button adds the bordered box in the same pass with the
  other rows' heights unchanged; the footer above the debug bar; the filter; a
  failed build's footer badge, error glyph and issue; dark and light shots.
- Linux walk: `YCODE_IDE_B7DEBUGLOG=<prefix>` (`ShellDriver+B7DebugLog.swift`):
  succeeded, transcript, filtered ("Link" typed in the field) and failed (an
  error written into the file, then restored), in dark and light. It runs on a
  SwiftPM package (`YCODE_IDE_B7DEBUGLOG_FILE`, default `Sources/App/main.swift`):
  a generated Xcode project needs the `ycode-swb` helper, which the walk machine
  did not have built.

Results (2026-12-03):

- x86 (Linux), focused: `BuildLogPageTests|BuildLogShellTests|ReportModelTests|
  ReportLooseEndsTests|LanguageNavigationTests|ShellModelTests|IssueNavigator`,
  25 + 28 tests pass (two test products). The walk ran in dark and light;
  shots in the worktree's `.build-ide/b7-shots/linux/` (not committed).
- Mac: not run. The beta-7 capture gate (`capture-running`) stayed set for the
  whole session, so the macOS build, `B7BuildLogUITests` and the macOS shots are
  still to run: `swift build --build-tests` then `swift test --skip-build
  --filter 'B7BuildLogUITests|ReportLooseEndsTests|ReferenceUI2Tests|BuildLogPageTests|ReportModelTests'`.

## Gaps and candidates

- L-161 (the Linux console's build lines) is not changed: the console belongs to
  P-127 (B7-DEBUG's `DebugArea.swift`). The same titles could be given there by
  drawing `BuildLogPage.rows` instead of `model.buildLog` in `LogView`.
- The default engine (swift-build's `swbuild`) passes only task output to the log,
  not the tasks it starts (`SwiftBuildMessageReader`, `YcodeBuild`): its builds show
  no Prepare build steps and few step rows. Recording `taskStarted`'s rule
  info as a log line would give its builds the same rows (candidate, YcodeBuild).
- `ReportLogView` in `TestNavigator.swift` is no longer used (left for its owner).
- The walk's check of the filter text (`OpenViewsAutomation.texts()`) does not see a
  `TextField`'s value, so the walk relies on the screenshot for that step
  (toolkit note, not a request).

## Aligned to the measured spec (B7-DEBUG-LOG2, 2026-12-03)

`specs/ide/workflows-observed.md` §7 landed after the first pass and wins over
its best-evidence values. Every measured value sits in one table,
`YcodeIDECore/Model/BuildLogChrome.swift` (scope bar, sizes, colours, texts),
plus `BuildLogMetrics` (row heights) and `NavigatorBars.specs[8]` (the
Report navigator's bar).

| Part | Measured (§7) | Now (both IDEs) |
|---|---|---|
| Navigator rows | one 22-pt row per build, newest first: hammer, "Build", grey "Today, <time>"; a failed build ends in a red "Error" image | `ReportNavigatorModel.Row.errorImage` replaces the count badge on build rows (test runs keep theirs); the hammer stays grey; the image is `xmark.octagon.fill` on macOS and Ycode's octagon with × on Linux (`BuildLogOctagon`), white on the accent band on both |
| Navigator bar | untitled "+" menu, filter "Show reports with matching name", checkbox "Recent reports filter" (help "Show only recent reports") | `NavigatorBars.specs[8]`: `.add(nil)` (was the action "…"), `placeholder` (new spec field, read through `NavigatorBars.placeholder(_:)`); the toggle was already right |
| Editor | "Build <scheme> - Log"; jump bar "<project>" › "Build" › "No Selection" | `BuildLogChrome.editorTitle` / `jumpBar`; macOS: the editor tab and the window title (`SourceEditorController.auxiliaryTitle`), the jump bar's three parts; Linux: the window title and the Log page's jump bar |
| Scope bar | 27 pt, separator #3D3C3D; toggles 19 pt, selected pill #335273 (light #D1E7FF, blue text); All / Recent (Recent), a separator, All Messages / All Issues / Errors Only (All Issues), their help texts; Export… 66 × 22 with its help; filter 177 × 24 "Filter" | toggle groups in place of segmented controls (`BuildLogToggleGroup` on macOS, keeping `selectedSegment`); the toggles filter as their help texts say (All adds the carried-over steps; All Messages every step; All Issues steps with issues; Errors Only errors). Export… saves (macOS) or, with Option, copies; Linux has no save panel for it, so it copies |
| Log | #262626 (light #FFFFFF), no stripes | the table / scroll view's fill |
| Clean build | one 42-pt row: green #30D158 check circle 23 × 23, bold "Build succeeded   <date>   <n> seconds", grey "No issues" | `.summary`, the last row of every log (`BuildLogPage.summary`); `BuildLogModel.footer` puts three spaces between the fields and says "No issues" for a build with neither |
| Failed build | target row 35 pt (glyph with red badge, "Build target <t>", "Project … \| Configuration … \| Destination … \| SDK …"); 18-pt step, task and message rows (10 × 10 icons); counters "⚠ 1  ✖ 1"; transcript button 33 × 13 #323232 "≡"; 42-pt footer: red octagon with white × 24 × 24, "Build failed   …", "1 error, 1 warning" | the target's glyph is Ycode's rounded accent square (the inspector's target icon) with an 8-pt red disc; step and section capsule badges are replaced by the counters; the footer is the summary row (it was a view pinned under the table) |
| Prepare build | not shown under the default scope | **kept, under All Messages only** (All Issues and Errors Only drop it: its steps have no issues). It is not carried into All |
| Light | navigator #EDEDEE, selected report row ≈ #0070F5 with a white error image | already the navigator's light fill (`GlassMaterials.navigatorArea`) and accent band; the error image now turns white on the band on macOS too (`NavigatorCellView.trailingGlyph`; the Linux rows already did) |

### Still best evidence (one constant each, in `BuildLogChrome` / `BuildLogMetrics`)

- `lightBarSeparator` (#E0E0E0), `selectedText(dark: false)` (#0064D8), `transcriptButtonFill(dark: false)` (#E4E4E4): only the dark values were sampled.
- Toggle text 11 pt, padding 7, spacing 2, pill radius 5, group separator 1 × 15 with 8-pt gaps, bar insets 8; the transcript glyph 11 pt, radius 3.5; the target badge 8 pt at the glyph's lower right; Prepare build's section row 22 pt.
- Step rows keep Ycode's status glyph (P-122's "a green glyph per step"); §7 names none on step rows, so a later capture may drop it.
- Errors with no warnings still read "1 error, 0 warnings" (the spec shows only "1 error, 1 warning").
- "Show reports with matching name" is taken as the filter's placeholder.
- The scope bar's own fill is the log's background (`BuildLogChrome.barBackground`); §7 measures only its separator.

### Shared-file hooks (small)

`NavigatorBarSpec.swift` (a `placeholder` field and `NavigatorBars.placeholder`),
`NavigatorAreaController.swift` (placeholder; the report rows' error image),
`NavigatorBars.swift` + `NavigatorRowViews.swift` (the trailing glyph turns white
on the accent band), `SourceEditorController.swift` (`showAuxiliary(…, title:)`,
`auxiliaryTitle`), `EditorAreaController+Tabs.swift` and
`WorkspaceWindowController.swift` (the title; `openReportPage` uses the log's
title and jump bar), `NavigatorBottomBar.swift` (placeholder),
`SourceControlNavigator.swift` (`OutlineRowAccessories` draws the error image),
`TestShellModel.swift` (the rows' error image), `TestNavigator.swift`
(`ReportPaneView`'s jump bar), `WorkspaceShellModel.swift` (the window title).

### Results (B7-DEBUG-LOG2, 2026-12-03)

- macOS (offscreen, `CYcodeTestOffscreen`): `B7BuildLogUITests` 3 tests (5 cases) pass,
  three runs in a row; with `ReportLooseEndsTests`, `ReferenceUI2Tests`,
  `ReportModelTests`, `WindowChromeR32Tests`, `OffscreenGuardTests`, `NavigatorFilter`,
  `IssueNavigator`: 42 tests in 6 suites, one failure, `WindowChromeR32Tests.debugNavigatorToggles`
  (the Debug navigator's compressed frames; this branch does not touch it, it fails alone too).
  Core: `BuildLogPageTests`, `ReportModelTests`, `B7DebugBkptTests` and the rest, 35 tests
  in 5 suites; `ShellB7DebugBkptTests` 4.
- x86: 38 tests in 10 suites and 42 tests in 6 suites pass
  (`BuildLogPageTests|BuildLogShellTests|ReportModelTests|ReportLooseEndsTests|…|NavigatorBar`).
- `B7BuildLogUITests` sends the toggles' and the transcript button's actions; with
  `performClick` a later test's window made the test process's main run loop return, and
  the process quit with status 0 and no summary line.
- Linux walk (`YCODE_IDE_B7DEBUGLOG`, dark then light): succeeded, messages, transcript,
  filtered ("Link") and failed; the window title "App — Build App - Log", the jump bar
  `["App", "Build", "No Selection"]`, navigator rows "Build Today, <time>" with
  `xmark.octagon.fill` on the failed ones. On this desktop SDL reported "wayland not
  available", so the walk ran through Xwayland (`SDL_VIDEODRIVER=x11`).
- Toolbar status (Linux walk): "Build Succeeded • Today at <time>" and
  "Build Failed • Today at <time>", with the red error and yellow warning capsules, as §7 reads.
