# B7-PROJECT-LINUX: the Linux project editor (1.0.0-beta.7)

Items: **P-107** (the Linux IDE has no project editor; L-150, L-152), and
the Linux halves of **P-090** (the project document in the File inspector)
and **P-091** (several files in the File inspector). Spec rows:
`specs/ide/parity-inventory.md` P-090 … P-107; `specs/ide/project-editor.md`.

## Design

The macOS project editor (`YcodeUI/Project/*`) keeps its state in AppKit
views. On Linux that state lives in a toolkit-free model,
`ProjectEditorShellModel` (`YcodeIDEShell`, `@MainActor @Observable`), so
it is tested headless on both machines. All content and every edit go
through the shared `ProjectEditorModel` (`YcodeIDECore/Project`), the same
model the macOS controller uses, so the two IDEs write the same bytes.

- `ProjectEditorShellModel.swift`: selection, the PROJECT/TARGETS list
  (filter, +, −, context menu, the slide), the tab bar, the configuration
  pop-up, the New Target sheet's entry, deletion with a question.
- `ProjectEditorShellModel+Tabs.swift`: General, Signing & Capabilities,
  Resource Tags, Info, Build Phases, Build Rules, project Info and Package
  Dependencies (each ported from `ProjectEditorTabs`/`ProjectEditorGeneral`).
- `ProjectEditorShellModel+Settings.swift`: the Build Settings table
  (Basic/Customized/All, Combined/Levels, search, titles or names,
  per-configuration rows, editing a cell).
- `ProjectEditorShellModel+Sheets.swift`: the New Target sheet's two steps
  (`TargetTemplateCatalog`, `TemplateSheetSteps`), the capability library,
  Add Package (`PackageDependencyModel`).
- `ProjectEditorShellModel+Workspace.swift`: one editor per `.xcodeproj` per
  window; edits are written at once through the workspace's pbxproj writer
  (`saveProjects`), then the navigator, issues and source control status
  follow, as the macOS `projectChanged` does.
- Views (`ycode-ide`): `ProjectEditorView.swift` (list, tab bar, sheets,
  alert), `ProjectEditorTargetTabs.swift`, `ProjectEditorBuildTabs.swift`,
  `ProjectEditorProjectTabs.swift`, `ProjectEditorParts.swift` (rows,
  fields, pop-ups, unboxed tables).

Opening: the project's navigator row (its path is the `.xcodeproj`) now
opens the editor like a file (L-150); the editor is a new
`StructuredEditor.project` case, so tabs, the Editor menu's kind and close
behave as for the other structured editors.

The File inspector (P-090, P-091) is in
`WorkspaceShellModel+FileInspectorProject.swift` with three new
`InspectorRow.Value` cases (`checkbox`, `textField`, `checkboxes`) drawn by
`FileInspectorView.swift`.

## Per item

### P-107 (Linux)

The Linux editor draws B7-PROJECT's shared model (`ProjectEditorChrome`,
`buildPhaseRows`, `buildRuleEntries`, `localizationTable`,
`generalSectionTitles`/`testingSection`, the Signing pop-ups,
`CapabilityCatalog`, `BuildSettingValueDisplay`), so both IDEs show and
write the same thing.

- The list: 133 pt (`ProjectEditorChrome.targetListWidth`), PROJECT /
  project (the small Ycode mark) / TARGETS / targets with glyphs
  (`ProjectEditorChrome.targetGlyph`, drawn with
  `ProjectEditorMetrics.glyphSymbol`), + (New Target sheet), − (asks,
  then deletes the target), Filter. Context menu
  (`ProjectEditorChrome.targetMenu`): Duplicate (`duplicateTarget`, then
  the copy is selected), Delete, —, ✓ Build in Active Scheme (disabled on
  Linux until it has B7-SCHEMES' setter).
- The slide (P-103): the tab bar's sidebar button hides the list with
  ease-in-out over 0.283 s and shows it with ease-in over 0.279 s.
- The tab bar (P-102): 11-pt tabs, the shown one semibold on a capsule,
  Signing & Capabilities 114 wide; no tab shows the configuration pop-up
  (`ProjectEditorChrome.configurationFilterTabs` is empty).
- Target tabs: General (a test bundle: Supported Destinations, Deployment
  Info, Testing with Host Application and "Allow testing Host Application
  APIs", Frameworks and Libraries), Signing & Capabilities (Team and
  per-platform Signing Certificate pop-ups; the catalog's capabilities,
  App Sandbox with its four options, Ycode's note on service-backed ones),
  Resource Tags, Info (the Mac title, Services on a Mac target, collapsed),
  Build Settings (catalog sections, title-cased values unless Show
  Definitions, an unset setting showing its platform default
  (`BuildSettingDefaults`, as the shared `buildSettingsTable` does), a
  typed display maps back and an unchanged cell writes nothing, no platform-default column, each section's row repeats the
  column titles), Build Phases (glyphs, Compile Sources' Compiler Flags
  edit in place, the filter's counts), Build Rules (the system rules under
  All without a trash button, Copy to Target on every rule). Project tabs:
  Info (Localizations with ✓ in Default, "N Files Localized", − and Set
  Default only where they apply), Build Settings, Package Dependencies,
  with the Add Package sheet.
- New Target sheet (L-152): platform tabs, filter, template grid, then
  Product Name (and Target to be Tested for a test bundle); Finish adds the
  target through `ProjectEditorModel.addTarget` and selects it.
- Build Phases start collapsed with counts (P-104).

### P-090 (Linux)

A `.xcodeproj`'s File inspector (`workflows-observed.md` §4): Identity and
Type with Name, Location (a disabled pop-up), Full Path, Working Copy and
Relative Path (no Type row, no note), then Project Document (Compatibility
pop-up, Encoding ▸ Minimize Project References, Decoding ▸ Strictly
Validate, Organization, Class Prefix), then Text Settings with only Indent
Using and Widths (disabled, with the EditorConfig note when EditorConfig
provides them). Compatibility, Minimize Project References, Organization
and Class Prefix write the project (the two fields when editing ends,
through `ProjectDocumentInspectorModel.setOrganization`/`setClassPrefix`),
and an open project editor follows; Strictly Validate is shown, not
written, as on macOS.

### P-091 (Linux)

Two or more files selected in the project navigator (§4): Identity with an
empty Name drawn with the placeholder "Multiple Values" (Return does not
rename), Type "Default - <type>" when shared (else "Multiple Values"),
Location "Relative to Group" disabled with the folder button, Full Path
"Multiple Values", Working Copy and Relative Path "Multiple Values"; On
Demand Resource Tags ("Only resources are taggable", disabled unless every
file is a resource); Target Membership as one row per target (checkbox,
the target's glyph, its name, "Default"; on, off, or mixed when only some
of the files are in it) over Add / Remove / Edit with the reference's
helps; then Text Settings ("No Explicit Encoding", "No Explicit Line
Endings", indentation). Clicking a mixed or empty box puts every file in
the target; clicking a checked one takes every file out. Add opens a menu
of the targets not yet holding every file (the reference's Choose Targets
sheet is not drawn; see below); Remove and Edit are disabled, as observed.

### Aligned to `specs/ide/workflows-observed.md` (§3, §4, §5, §12)

| Value | Linux now |
|---|---|
| Targets list width | 163 (`ProjectEditorMetrics.sidebarWidth`) |
| List rows / header / bar | 23 / 31 / 36; bar buttons 26 wide ("Add target", "Delete the selected targets"), filter 103 |
| Signing & Capabilities tab | 131 (`signingTabWidth`) |
| List slide | starts after 0.027 s, lasts 0.25 s both ways, ease-in-out hiding and linear showing (from `ProjectEditorChrome.targetListHide` / `targetListShow`) |
| Tab widths | every tab's measured width as its minimum (`ProjectEditorChrome.tabWidth`) |
| Compatibility menu | Xcode 12.0 to 27.0, oldest first; 16.3, 26.3 and 27.0 listed but disabled (`ProjectDocumentInspectorModel.compatibilityMenu`) |
| Build Phases | Link Binary With Libraries: Name / Status with the shared placeholder and note; "+" help "Add a new build phase"; filter 252; Name 412 / Compiler Flags or Status 122; header 28, rows 22; grey "… in <target>" suffix; Link's empty text and reorder note |
| Build Rules | "+" help "Add a custom build rule"; filter 252 with its help; system rules 686 wide with Copy to Target at the right; the custom rule's form (Process / Using pop-ups, patterns, "Run once per architecture", the script, the dependency file, the four file tables) |
| Test target General | Deployment Info shows Minimum Deployments; Testing section |
| Project Info | Configurations columns 338 / 296 (634 wide, rows 19); Parallelize title with its grey suffix; Localizations 233 / 53 / 348 |
| Signing widths | Team, Bundle Identifier 271; Host Application 277; Frameworks 374 / 151 |
| Capability library | 681 × 504; top bar (34-pt filter glyph, untitled "Capabilities" search 36 high with the caret on open, "Switch to Icon View" and "Hide Details" 18 × 18); list 272 with 48-pt rows and 34 × 24 icons; first row selected on open (fill #2E4661, inset 10); detail 370 with a 71 × 62 image, bold centred title, left-aligned description; banner with a 34 × 34 warning image; Return in the search adds; Escape closes; the filter is kept between openings; a listed-only capability cannot be added (its detail says why). Sizes from `CapabilityCatalog` |

## Open best-evidence values

| Fact | Where it lives |
|---|---|
| Which tabs show the configuration pop-up (none) | `ProjectEditorChrome.configurationFilterTabs` (shared) |
| Link Binary's "Required" / "Optional" (only the empty table was captured) | `BuildPhaseItem.status` (shared) |
| Linux-only spacing (page insets, table widths not in the spec) | `ProjectEditorMetrics` |
| Build Phases' "+" (Linux lists the project's files in a menu; the reference uses a chooser sheet) | `ProjectEditorShellModel.addableFiles(toPhase:)` |
| The system rules per target type (P-105) | `SystemBuildRules` (shared) |
| The capability search's placeholder size (20) | `ProjectEditorSheetMetrics.librarySearchFontSize` |
| The capability library's light-appearance colours (only dark was observed) | `ProjectEditorCapabilityLibrary` |
| The capability list | `CapabilityCatalog` (shared) |

## Symbols on Linux

OpenViews has no app, target, books.vertical, puzzlepiece.extension,
rectangle.and.hand.point.up.left, h.square, character.bubble,
doc.badge.gearshape or lock.shield, nor most of the capability catalog's
glyphs. Until it does (a toolkit request to B7-OPENVIEWS), the Linux
editor draws the nearest symbol it has: `ProjectEditorMetrics.glyphSymbol`
(targets), `fileGlyphSymbol` (phase files) and `capabilitySymbol` (the
catalog, `checkmark.circle` for the rest).

## Not done, and why

- **Build in Active Scheme** stays disabled on Linux: it needs B7-SCHEMES'
  scheme setter in the shell.
- **The capability library as a separate dialog window** (§5): Linux
  draws it as a 681 × 504 sheet. A window of its own needs a `Window`
  scene hook in `YcodeIDEApp.swift` (not mine).
- **"Switch to Icon View" and "Hide Details"**: the toggles are drawn and
  Hide Details hides the detail pane; the icon view is not drawn (not
  observed).
- **The Choose Targets sheet** (432 × 266, §4): not drawn; Add in the
  several-files Target Membership opens a menu of targets instead.
- **OpenViews `Table`** (merged from `b7-ov`): the tables are still drawn
  with stacks (`PETable`, the Build Settings rows); moving them onto
  `Table` is a candidate, the look is the same.

## Tests and walks

- `YcodeIDEShellTests/B7ProjectEditorShellTests.swift`: the list, tabs and
  configuration pop-up, Duplicate; Build Settings edit, display values and
  their mapping back; Build Phases add/remove and Compiler Flags; Build
  Rules with the system rules, add/copy/remove (bytes restored); Resource
  Tags; the capability library, App Sandbox options, Team and certificate;
  a test bundle's Testing section; the New Target sheet and deletion;
  project Info configurations and Localizations, Parallelize's parts; the
  custom rule form (patterns, script, run once, dependency file); the
  capability library's first-row selection and kept filter; the project
  row opening the editor and saving through the workspace; P-090 rows,
  Compatibility, Minimize Project References, Organization and Class
  Prefix; P-091 rows ("Multiple Values", Type, Location, tags, glyphs) and
  membership for two files; the spec's metrics. Every edit is written and
  read back (`roundTrips`: same objects, and writing what was read gives
  the same bytes).
- Linux walk: `YCODE_IDE_B7PROJECT=<prefix>` (`ShellDriver+B7Project.swift`)
  on a copy of the Hello fixture, with `OV_QUIT_AFTER` set: each tab, the
  target menu, Duplicate, the list slid away, the project's tabs, the New Target
  sheet's steps, a new iOS App's General tab, a unit-test bundle's
  General, the capability library, Add
  Package, and the File inspector for the project and for two files.

  The walk runs under X through SDL: `OV_PLATFORM=sdl` with `DISPLAY`,
  `XAUTHORITY` (the session's Xwayland authority) and `OV_SDL3_LIBRARY`
  pointing at a libSDL3; with only `WAYLAND_DISPLAY` set OpenViews found no
  display back end and ran headless.
