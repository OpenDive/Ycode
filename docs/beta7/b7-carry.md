# Beta 7: B7-CARRY (beta 6 carry-overs and the menu files)

Workstream B7-CARRY of 1.0.0-beta.7 (`docs/ROADMAP-1.0.md`): beta 6's
leftovers that are not another workstream's, and the hot menu files
(`AppCommands.swift`, `MenuBarDelegate.swift`, `ShellMenus.swift`,
`ShellCommands.swift`, `CommandTable.swift`). Clean room: written from
`specs/ide/parity-inventory.md`, `specs/ide/editor-depth-observed.md`,
`docs/beta6/*.md`, the macOS IDE's own code and public documentation.

## Per item

| Item | Change | macOS | Linux |
|---|---|---|---|
| 1. Test processes | `IDEProcess.isTestProcess` already named SwiftPM's `…-test-runner` (B6-LINUX fix round 2); Open Quickly's SDK search still had its own copy of the rule without it, so on Linux its tests searched the machine's SDK. It now reads the one rule (`OpenQuicklySDK.isEnabledByDefault`) | same rule | same rule |
| 2. Editor ▸ Minimap (⌃⇧⌘M) | enabled with a source file, checked while `Preferences.showMinimap` | unchanged | was disabled (always checked); now the setting both editors draw by |
| 2. Editor ▸ Show All Issues (⌃⌘L) | the editors' inline issues (tints, underlines, messages, minimap marks) off and on; the title stays (P-007) | unchanged | `WorkspaceShellModel.showsInlineIssues`, read by `SourceEditorView` |
| 2. Navigate ▸ Jump to Next / Previous Change (⌃\ / ⌃\|) | the caret to the next change's first line, wrapping (`SourceChanges.step`, as macOS) | unchanged | `jumpToChange(forward:)` over the source-control model's change regions |
| 2. Navigate ▸ Jump to Next / Previous Placeholder (⌃/ / ⌃?) | the next `<#…#>` selected, wrapping (`Placeholders.next`) | unchanged | `jumpToPlaceholder(backward:)` |
| 2. Find ▸ Find and Select Next / Previous (⌥⌘G / ⌥⇧⌘G) | the next find match added to the selections (the macOS editor's `addToSelection`) | unchanged | `findAndSelect(forward:)`; with the bar hidden the query's matches are computed |
| 2. The several-selection items | Edit All in Scope, Select All Symbols, Split Selection By Lines, Select Column Up / Down, Select Next / Previous Occurrence were already enabled by B6-EDITING's `+EditingCommands.swift` (the B6-LINUX table was older); now tested against macOS | unchanged | unchanged, tested |
| 2. Show Completions | already performed (`EditorViewActions.showCompletions`), enabled in the app (the model-only comparison has no editor view) | unchanged | unchanged |
| 2. Show Predictive Completion | **not done**: the Linux editor has no predictive completion (L-142, B6-EDITING left it: the model and the ghost text are their own piece) | unchanged | stays disabled |
| 2. Tabs | New ▸ Tab, Duplicate Editor Tab, Open in New Tab, Show Editor Tab Bar, Pin Editor Tab were already B6-TABS'; **Navigate ▸ Open using Tab** (⌥⌘,) added (as Open in New Tab, always enabled, as macOS) | unchanged | added |
| 2. View ▸ Editor ▸ Related Items, Group Files, Document Items | enabled with no file too, as macOS (`validateMenuParityItem`); Top Level Items as before | unchanged | `carryMenuState` |
| 3. View ▸ Show / Hide Toolbar (⌥⌘T) | titled from the window's toolbar on both IDEs (`MenuContext.toolbarShown`, `MenuTitles`) | `menuContext.toolbarShown` from `window.toolbar.isVisible` | enabled; the four toolbar bands give way to one empty 32-pt title band (`ToolbarVisibility.swift`, `WindowControls.titleBarHeight`) |
| 3. The parity test's toolbar leak | `ParityMenuTableTests.menuBarsMatchItemByItem` sets the new window's toolbar visible and compares the title again | — | — |
| 4. ⌃6's filter field | shown only once something is typed (`editor-depth-observed.md` §7; `JumpBarSegmentMenus.showsFilterField`); the field holds the keyboard from the start | the field's menu row is 0 pt high (clipped) and the separator hidden until a character is typed | the popover's field row is 0 pt high until the query is not empty |
| 5. P-078 flicks | see below | done in beta 6 (B6-MOTION fix round 2: `EditorMomentumInterpolator`) | the toolkit's momentum steps follow the refresh rate (OpenViews round 2) |

## Values

- `WorkspaceChrome.titleBarHeightWithoutToolbar` = 32 pt, measured on the
  macOS IDE's own window with the toolbar hidden (frame height less
  `contentLayoutRect`; 52 with the toolbar), `B7CarryUITests`. It was
  28 (best evidence) until measured.
- `JumpBarSegmentMenus.filterFieldRowHeight` (30 pt, the macOS menu's row,
  Ycode's own).
- File ▸ Duplicate Editor Tab on Linux: enabled with a workspace and no
  file, as macOS and P-008 (the item-by-item comparison found it).

## Relayed menu lines

- From B7-SCHEMES (`b7-schemes` merged into this branch for the methods):
  Linux Product ▸ Scheme ▸ Edit Scheme… and Manage Schemes… enabled with a
  workspace, calling `showSchemeEditor()` / `showManageSchemes()`
  (`ShellAppModel+MenuActions.swift`; test `editAndManageSchemes`).

## Gaps

- **The Linux title band's height** (closed after OpenViews round 2,
  19188faf): `WindowControls.titleBarHeight` is settable, and
  `ShellTitleBar.setHeight` sets it, so the band is 32 with the toolbar
  hidden and 52 with it shown, the buttons and the drag area following.
- **P-078 on Linux** (closed by OpenViews round 2, 19188faf): the
  toolkit's synthesized momentum steps now follow the display's refresh
  rate, so the Linux editor's coast draws once a frame without an
  interpolator of its own.
- Show Predictive Completion on Linux (L-142).

## Tests and runs

- New: `YcodeIDEShellTests/B7CarryShellTests` (8 tests: the test-process
  rule, Minimap and Show All Issues, change jumps, placeholders and Find and
  Select, the next-range rule, tabs and jump-bar items, the toolbar, the
  filter-field rule); `YcodeUITests/B7CarryUITests` (2 tests: the toolbar
  title and the band it leaves, ⌃6's field row); `ParityMenuTableTests`
  compares the beta 7 items and the toolbar title again.
- `ShellLanguageTests.referencesAndCallersFillTheFindNavigator`: a slow
  language server (the 15-s call-hierarchy timeout under load) indexed an
  empty row list and crashed the whole shell test runner; `#require`s now
  fail that one test only.
- x86, merged HEAD: full suite 41 runs, 3,302 tests; two failures under
  load (`referencesAndCallersFillTheFindNavigator`, now failing alone;
  `DeviceHubShellTests.aStartedDeviceShowsItsLiveScreenAndTakesTheControls`)
  pass alone.
- Mac, merged HEAD: `B7CarryUITests`, `ParityMenu*`, `B7CarryShellTests`,
  `SchemesB7ShellTests`, `MenusB5Tests`, `BetaPolishUITests`,
  `B6TabsUITests`, `ShellLanguageTests`, `OffscreenGuardTests`: 78 tests
  pass. Full `YcodeUITests` (before the merge): 1,047 tests, 17 failing
  tests: known load ones (time limits in the simulator, headset and
  device-hub suites, `AgentMode`, `B5NewProjectUITests.welcomeOpenClosesWelcomeFirst`,
  a B6-OVERLAYS completion) and `OffscreenGuardTests` (windows of older
  suites seen on a display; none of this workstream's). `OffscreenGuardTests`
  passes in the focused run.
- Linux walk: `YCODE_IDE_B7CARRY=<prefix>` (`ShellDriver+B7Carry.swift`),
  through Xwayland. States: editor (two issues, minimap), issues-hidden,
  minimap-off, toolbar-hidden (the four toolbar bands gone, an empty band
  left for the window buttons), toolbar-shown, ctrl6-open (no field, the
  items), ctrl6-typed ("look": the field and two rows), view-menu.

## After OpenViews round 2 (19188faf)

- `ShellTitleBar.setHeight` sets `WindowControls.titleBarHeight`. Linux
  walk (`b7carry-r2-toolbar-hidden.png`, `b7carry-r2-toolbar-shown.png`):
  the band is 32 pt with the toolbar hidden (the separator at y = 32, the
  window buttons centred in it) and 52 pt with it shown. x86 focused shell
  tests (`B7CarryShellTests`, `ShellMenusB5Tests`, `B6TabsShellTests`,
  `SchemesB7ShellTests`): 36 pass.
