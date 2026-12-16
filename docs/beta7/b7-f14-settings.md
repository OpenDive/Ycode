# Beta 7 fix round: B7-F14-SETTINGS (the project editor)

Workstream B7-F14-SETTINGS of the 1.0.0-beta.7 fix round (2026-12-14). It
owns the project editor (General, Signing & Capabilities, Resource Tags,
Info, Build Settings, Build Phases, Build Rules), its target list and the
File inspector, on macOS (`YcodeUI`) and Linux (`YcodeIDEShell`,
`ycode-ide`). Clean room: written from the observed behaviour in the brief,
`specs/ide/workflows-observed.md` §3–§4, `specs/ide/project-editor.md`,
Ycode's own code and public documentation. Where the observations do not
settle a detail, the HIG and Ycode's conventions decide; each such choice
is listed under "Decisions".

Shared, UI-free model in `ycode/Sources/YcodeIDECore/`; both IDEs draw it.

## What changed, by item

1. **Build Settings keeps the window's layout.** Cause: a tab's view was
   pinned to the editor's trailing edge at priority 480, above every split
   item's holding priority (editor 249, navigator and inspector 260–263).
   Build Settings' bar (+, four segmented controls, a 180-pt search field)
   is wider than the editor in a 1400-pt window, so Auto Layout widened the
   editor by squeezing the navigator (290 → 208 pt) and the inspector
   (260 → 202 pt), and the toolbar's left items overflowed ("»").
   `ProjectEditorController.tabFillPriority` is now 240 (below the holding
   priorities) and the bar and its stack have low horizontal clipping
   resistance, so a wide tab clips instead. Linux never had the bug (the
   walk prints the same navigator and inspector widths on General and Build
   Settings).
2. **Build Settings content.** Every section has its header with a
   disclosure control (the platform's: a chevron on macOS 26 and on Linux).
   Levels shows Resolved, the target, the project and the platform default
   ("macOS Default", `BuildSettingsTable.showsPlatformDefaultColumn`), in
   narrower columns (`levelsSettingColumnWidth` 190, `levelsResolvedColumnWidth`
   125, `levelsLevelColumnWidth` 105) so all fit a 1400-pt window's editor.
   The winning level's cell is tinted green (`winningCellTint`, light
   #34C759 / dark #30D158 at 22 %, corner radius 3), with no outline box;
   a setting no level assigns wins in the platform-default column
   (`ProjectEditorModel.winningLevel`, `platformDefault`).
3. **Another target keeps the tab.** `ProjectEditorChrome.tabAfterSelecting`:
   between targets the shown tab stays; between the project and a target a
   tab that means the same on both (Build Settings,
   `tabsSharedByProjectAndTargets`) stays, else the tab last shown for that
   kind (General for targets, Info for the project at first). The project's
   Info never carries over to a target's Info (the bug: General → project
   (Info) → target showed Info).
4. **A macOS unit-test target's General.** macOS drew the iOS app's
   Deployment Info rows (status bar style, scene manifest, orientations).
   Now a test bundle's Deployment Info is its platform's deployment target
   only (the macOS combo and the "+"), and Frameworks and Libraries has
   Name and Embed columns. Linux already drew this; unchanged.
5. **Build Rules.** Every rule is a full-width card (`BuildRuleCard`): a
   right-aligned label column (Name, Process, Using) on the left, values on
   the right, "Copy to Target" (and a custom rule's trash) at the top right.
   Process is a pop-up showing the file type's human-readable name
   (`BuildRuleFileTypes.names`, Ycode's own wording for every system rule's
   type and the common custom types); a custom rule's pop-up is enabled
   and writes `PBXBuildRule.fileType` (`setBuildRuleFileType`), a system
   rule's is read-only. A script tool reads "Custom script". An "Add Build
   Rule" row ends the list. A new rule's generated name uses the type's
   name too ("Files Swift source files using Script").
6. **Capability library.** Every listed capability has its own one-line
   description (`CapabilityCatalog.listedOnlySummaries` for the names the
   catalog has no payload for; `detailText`), never the shared "not yet
   supported" line as its description (that note stays as the service note
   under it). Glyphs are multicolour badges (`CapabilityBadge`: a white
   symbol on a rounded square of the capability's colour, by subject), the
   same badge in the library's rows, its detail and on the Signing &
   Capabilities cards. Rows use the platform's standard selection (macOS
   `selectedContentBackgroundColor` with white text; Linux the accent with
   white text) instead of the custom #2E4661 fill. The filter field at the
   top filters as you type (unchanged; tested). Every badge glyph for a
   listed-only name is one both SF Symbols and OpenViews draw, so the two
   IDEs show the same badge.
7. **File inspector, several files.** A field the files share shows the
   shared value; one that differs shows "Multiple Values" in the
   placeholder style (Name as the empty field's placeholder; Full Path,
   Working Copy and Relative Path dimmed). Target membership boxes are
   mixed where membership differs (unchanged). On macOS the deferred
   "inspector follows the editor" timer no longer replaces the several-file
   inspector with the last file (`navigatorShowsSeveralFiles`).
   `MultipleFileInspector.identity` is the shared rule.
8. **Jump bar and Name for the project.** The jump bar over the project
   editor reads `<Project> › <the selected project or target>`
   (`ProjectEditorChrome.jumpBarItems`), never "No Selection"; on Linux the
   path before it is only the project's own item (the workspace root is
   left out, as on macOS). The File inspector's Name for a project shows
   its name without ".xcodeproj"; typing a name keeps the extension
   (`FileInspectorIdentity`).

## Decisions (HIG and Ycode conventions where the observations are silent)

- Winning-cell tint: the system green at 22 % opacity, light and dark
  variants, so text keeps its contrast.
- The disclosure control is the platform's own (a chevron on macOS 26 and
  in OpenViews), not a drawn triangle.
- File type names, capability descriptions and badge colours are Ycode's
  own wording and palette (colour by subject: health red, payments orange,
  networking blue, devices green, location teal, security grey, files
  indigo, assistant purple).
- The tab rule treats only Build Settings as shared between the project
  and a target.

## Hook lines in shared files

- `ycode/Sources/ycode-ide/ShellDriver.swift`: one line after the
  `YCODE_IDE_B7PROJECT` line:
  `if let prefix = env["YCODE_IDE_B7F14SETTINGS"] { await b7F14SettingsWalk(app, prefix: prefix); OpenViewsAutomation.terminate() }`.
  (Run the walk with `OV_QUIT_AFTER` set, which is already in the switch
  list.)
- `ycode/Sources/ycode-ide/EditorArea.swift`: the jump bar's last item
  reads `model.shownProjectEditor?.jumpBarItems.last` in the focused pane.
- `ycode/Sources/YcodeUI/Window/WorkspaceWindowController+B7Project.swift`
  (`wireB7ProjectEditor`): `onSelectionChange` sets the jump bar's last
  item.
- `ycode/Sources/YcodeUI/Window/WorkspaceWindowController+FileSwitch.swift`:
  `showInspectorAfterEditor` returns early while several files are
  selected (two guards) and `navigatorShowsSeveralFiles`.
- `ycode/Sources/YcodeIDEShell/WorkspaceShellModel+Panes.swift`
  (`jumpPath(for:)`, `jumpPathSkip`) and
  `WorkspaceShellModel+JumpBarMenus.swift` (`jumpBarSegmentMenu` offset):
  the project's jump path.
- `WorkspaceShellModel+FileInspector*.swift`: Name without ".xcodeproj",
  the shared identity for several files.

## How to run

- Mac (offscreen): `swift build --build-tests --scratch-path <cache>`, then
  `swift test --skip-build --scratch-path <cache> --filter B7F14Settings`.
  `B7F14SettingsUITests` writes screenshots to
  `ycode/.build-ide/b7-f14-shots/` (light and dark).
- Linux: `swift test --skip-build --filter B7F14SettingsShellTests`; the
  walk: `OV_QUIT_AFTER=90 YCODE_IDE_B7F14SETTINGS=<prefix> ycode-ide
  <project.xcodeproj>` on a headless compositor, on a project made with
  `ycode new --template App --platform macOS --option "testingSystem=Swift Testing"`.

## Tests

- `B7F14SettingsUITests` (macOS, offscreen): `buildSettingsKeepsTheWindowLayout`
  (1400 and 1180 pt windows; fails without the item-1 fix: navigator
  290 → 208, inspector 260 → 202, toolbar overflow), `selectingATargetKeepsTheTab`,
  `jumpBarAndNameForTheProject`, `levelsShowDefaultsAndTintTheWinner`,
  `testTargetGeneralIsMacOS`, `buildRulesAreCardsWithFileTypeNames`,
  `capabilityLibraryHasOwnDescriptionsAndBadges`, `severalFilesShowSharedOrMultipleValues`.
- `B7F14SettingsShellTests` (Linux model, also runs on macOS):
  `anotherTargetKeepsTheTab`, `jumpBarNamesTheSelection`,
  `levelsShowDefaultsAndTheWinner`, `buildRulesShowFileTypeNames`,
  `capabilityLibraryHasOwnTextAndBadges`.
- Updated for the intended changes: `B7ProjectModelTests` (Levels columns,
  TIFF rule detail, listed-only summaries), `B7ProjectEditorShellTests`
  (defaults column), `ProjectEditorUITests` (tinted winner, defaults
  column, library badge), `B7ProjectEditorUITests` (Levels columns, Process
  pop-up), `ProjectEditorR35Tests` (`ruleCards`), `ProjectEditorReferenceTests`.

## Measurements

- Item 1, macOS, 1400 × 900 window: before the fix, Build Settings moved
  the navigator 290 → 208 pt and the inspector 260 → 202 pt and sent the
  left toolbar items to the overflow menu; after it, every tab keeps
  290 / 260 with no overflow (also at 1180 pt). Linux walk: General and
  Build Settings both 290 / 260.
- Linux walk (1400 × 900, headless): Levels columns Setting, Resolved,
  target, project, "macOS Default"; selecting ParityTests from Build
  Phases keeps Build Phases; a test target's General has Supported
  Destinations, Deployment Info (macOS), Testing, Frameworks and
  Libraries; a custom rule's Process reads "Swift source files"; the
  library filtered "Cam" lists Camera with its own text; jump bar
  `Parity › Parity`, Name "Parity"; two files: Name, Full Path and
  Relative Path "Multiple Values", Type shared.
- Screenshots: macOS `ycode/.build-ide/b7-f14-shots/` (item2, item4,
  item5, item6, item7; light and dark), Linux from the walk
  (`<prefix>-general … -inspector-files.png`, plus
  `-capability-library-window.png`).

## Test results (2026-12-14/15)

- Mac focused: `B7F14SettingsUITests` 8/8; the project-editor group
  (B7F14Settings, B7Project*, ProjectEditor*, Levels, CapabilityLibrary,
  InspectorArea, FileInspector, MultipleFile, CapabilityCatalog, JumpBar)
  46 + 22 + 36 tests, all passed.
- Mac full `YcodeUITests` (under the full-suite lock): 1157 tests in 272
  suites; `test-run-check.py` OK (every run finished, every suite ran).
  6 failures under load, all outside the project editor (Device Hub
  ycrun, agent mode, headset onboarding, remote simulator sort, slide
  motion, completion parameter lists); each passes when run alone.
- Linux (arm64, scoped): 22 tests in 7 suites and 21 tests in 4 suites,
  all passed; the walk ran on a headless compositor.
- `ycode/scripts/lint.sh`: 0 violations.

## Left for later (candidates)

- System rules' Using row shows the tool identifier when the rule has no
  tool name (e.g. `com.apple.build-tasks.copy-png-file`); readable tool
  names need their own table.
- The capability library on Linux is a window of its own
  (`CapabilityLibraryWindow`); the brief calls it in-window (decision 14).
  macOS shows it as a panel over the window. Not changed here.
- OpenViews lacks several SF Symbols names (camera, mic, location,
  calendar, lock.shield, creditcard…); badges use drawn alternatives.
