# Beta 7: B7-PROJECT (the project editor, the shared model for both IDEs)

Workstream B7-PROJECT of 1.0.0-beta.7: P-090, P-097, P-099, P-101, P-102,
P-103, P-104, P-105 and P-106. Clean room: written from the rows of
`specs/ide/parity-inventory.md`, `specs/ide/project-editor.md`,
`specs/ide/build.md`, `specs/ide/signing.md`, the `reference-ui-*.md`
sections they cite, Ycode's own code, public documentation, and the
open-source swift-build specs (Apache 2.0, evidence level 1).

The macOS editor (YcodeUI) and the Linux editor (B7-PROJECT-LINUX) draw the
same data. Everything below lives in `ycode/Sources/YcodeIDECore/Project/`.
It has no UI code: no AppKit, no OpenViews. The values are plain `Equatable`,
`Sendable` structs and constants.

## Model API (for B7-PROJECT-LINUX)

Merge `b7-project` and read these. Each one is an extension of
`ProjectEditorModel` (a value type that holds the `PBXProj` and the
`.xcodeproj` URL) unless it says otherwise. Mutating functions change
`model.proj`. Write it with `proj.serialized(projectName:)`; objects that
were not changed keep their bytes.

### Chrome: tabs, General form, target list (P-102, P-103), `ProjectEditorChrome.swift`

- `ProjectEditorChrome` holds the layout constants.
  - Tabs: `tabFontSize` (11), `tabHeight` (20), `tabHorizontalPadding`
    (8), `tabSpacing` (2), `tabBarTop` (8) and `signingTabWidth` (131).
    `targetTabWidths` and `projectTabWidths` hold every measured tab
    width (General 57, Signing & Capabilities 131, Resource Tags 93, Info
    36, Build Settings 89, Build Phases 84, Build Rules 74; the PROJECT
    entry: Info, Build Settings, Package Dependencies 138), and
    `tabWidth(_:)` looks one up. The tabs are small text buttons, centred
    over the editor.
  - `configurationFilterTabs`: an empty set. No tab shows a configuration
    pop-up.
  - General form: `formLabelFontSize` (11), `formFieldWidth` (225),
    `formLabelColumnWidth` (180), `formPlaceholders` (field → placeholder),
    `drawsRulesBetweenSections`, and `tableButtonsBordered` (false: the
    +/− buttons under tables have no border).
  - Target list: `targetListWidth` (163), `targetListRowHeight` (23),
    `targetListGroupHeaderHeight` (31), `targetListBarHeight` (36),
    `targetListBarButtonWidth` (26) and `targetListFilterWidth` (103).
    The bar holds +, − and Filter.
  - Showing and hiding the target list: `targetListHide` and
    `targetListShow` (`Motion.Curve`): the first change at +27 ms
    (`targetListSlideDelay`), then about 250 ms of movement
    (`targetListHideDuration`, `targetListShowDuration`); hide ease in-out,
    show linear (`Easing.linear` is new).
- `targetGlyph(productType:)` gives a glyph name per target kind:
  `application`, `unitTest`, `uiTest`, `extension`, `framework`, `library`,
  `tool` or `target`. Each IDE maps the name to its own image. Do not use
  trademark SF Symbols.
- `targetMenu(buildsInActiveScheme:hasActiveScheme:) -> [MenuItem]` is the
  target row's context menu: Duplicate, Delete, a separator, then Build in
  Active Scheme (checked when the scheme builds the target). The scheme
  data belongs to B7-SCHEMES, so the window passes the state in.
- `jumpBarItems(projectName:)` gives only the project's name.
  `statusBarShowsPosition` is false: the status bar shows only the
  branch.
- `mutating duplicateTarget(named:) -> String?` adds "<name> copy" (or
  "<name> copy 2" and so on). The copy gets copies of these, with new IDs:
  - the configuration list and its configurations;
  - the phases and their build files, which point at the same file
    references;
  - the build rules;
  - the dependencies and their proxies;
  - a new product reference, put in the same group as the original's;
  - the target's `TargetAttributes`.

  `PRODUCT_NAME` is renamed when it equals the old name. The function
  returns the new target's name. `removeTarget(named:)` undoes it byte for
  byte.

### Build Settings (P-101), `BuildSettingsTable.swift`

- `buildSettingsTable(target:configuration:options:) -> BuildSettingsTable`
  gives everything the tab draws.
  - `options` is a `BuildSettingsOptions`. It sets:
    - `filter`: `.basic`, `.customized` or `.all`;
    - `view`: `.combined` or `.levels`;
    - `showsTitles` and `showsDefinitions`;
    - `search`.
  - `table.sections`: each section has a `title`, its own `columns` (the
    header is repeated for each section) and its `rows`.
  - A `Row` has these fields:
    - `name`: the setting, such as `SWIFT_VERSION`.
    - `label`: the title, or the name when Show Definitions is on.
    - `cells: [ColumnKind: String]`: the values to show. Titles are
      title-cased (Yes/No, "Swift 6", "macOS", "iPhone, iPad",
      "Sign to Run Locally"). With Show Definitions on, the raw text is
      shown instead.
    - `isBold`: the setting is set at the level the tab shows.
    - `providing`: the level the resolved value comes from.
    - `configurations`: one row per configuration when the configurations
      differ. The value cell then shows `ProjectEditorModel.multipleValues`.
    - `editable`.
  - `Column` has a `kind` (`.setting`, `.value`, `.resolved`, `.target`,
    `.targetXCConfig`, `.project`, `.projectXCConfig` or `.defaults`), a
    `title` and a `glyph` (from `targetGlyph`, for target columns).
  - The Levels view shows Setting | Resolved | <target> | <project>. There
    is no platform-default column while
    `BuildSettingsTable.showsPlatformDefaultColumn` is false.
  - Look constants: `BuildSettingsTable.rowHeight` (15), `fontSize` (11),
    `valuesInBoxes` (false: values are plain text), and
    `selectedSegmentIsGrey` (true).
- `BuildSettingsCatalog`:
  - `sections`: every section in order, with the settings' public titles.
  - `titles` (name → title) and `sectionOf` (name → section).
  - `basicSections(platform:)`: the sections the Basic filter shows. A Mac
    target gets Deployment, Packaging, Signing and Swift Compiler -
    Language.
- `BuildSettingValueDisplay.display(name, value)` gives the title-cased
  value of a setting.
  `BuildSettingValueDisplay.value(name, forDisplay:current:)` maps text
  typed into a title-cased cell back to the raw value ("Yes" → `YES`,
  "Swift 5" → `5.0`). An unchanged display gives back the current value,
  so leaving a cell without typing writes nothing.
- `BuildSettingDefaults.value(name, platform:, productType:)` gives the
  default when no level sets the setting. For example, `INSTALL_PATH` is
  `/Applications` for a Mac app.
- `definitionText(_:)` and `settingsPlatform(target:configuration:)` are
  helpers.

### Build Phases (P-104), `BuildPhasesTable.swift`

- `buildPhaseRows(target:filter:) -> [BuildPhaseRow]`.
  - Each row has a `title` and a `header` with the count, such as
    "Compile Sources (2 items)".
  - It also has `phaseID`, `isa`, `isRemovable`, `columns` (Compile
    Sources: Name and Compiler Flags; Link Binary With Libraries: Name and
    Status), `items`, `script` and `shell` for a Run Script phase, and
    `emptyText` and `barNote` (Link Binary With Libraries: "Add frameworks
    & libraries here" and "Drag to reorder linked binaries").
  - Compile Sources' items are sorted by name.
  - The filter matches item names, and the counts follow the filter.
- `BuildPhaseItem` has `id` (the build file), `name`, `glyph`,
  `compilerFlags` and `status` (Link Binary With Libraries: "Required", or
  "Optional" for a weak link; best evidence, the capture saw an empty
  table). `BuildPhaseItem.glyph(forName:isPackageProduct:)` gives
  `swift`, `c`, `header`, `package`, `framework` and so on.
- `mutating setCompilerFlags(_:buildFile:)` writes
  `settings.COMPILER_FLAGS`. An empty value removes the key, and removes
  `settings` too when nothing else is left in it.
- Constants:
  - `buildPhasesStartCollapsed` (true);
  - `buildPhasesAddButtonTitle` ("+": a plain button with a menu);
  - `buildPhaseTablesBoxed` (false);
  - `buildPhaseHeaderHeight` (28), `buildPhaseRowHeight` (22) and
    `buildPhaseColumnWidths` (412, 122).
  - `addPhaseMenu(target:)` now enables New Headers Phase on every target
    that has none.

### Build Rules (P-105), `SystemBuildRules.swift`

- `SystemBuildRules.all` is the capture's 42 system rules, in the
  reference's order (`workflows-observed.md` §3). Each `SystemBuildRule`
  has a `name`, a `fileType`, `patterns`, a `tool` (the identifier, shown
  as the Using row's help) and an optional `toolName`. `processText` is
  the file type's description where one is known
  (`fileTypeDescriptions`), else the identifier; `usingText` is the tool's
  name, else its identifier; `processAccessibilityValue` adds the file
  type and patterns.
- `SystemBuildRules.rules(platform:productType:)` gives the same list for
  every target type and platform.
- `buildRuleEntries(target:scope:filter:) -> [BuildRuleEntry]` lists the
  target's custom rules first. With the "All" scope it then lists the
  system rules for the target. An entry has these fields:
  - `id`: the rule's object ID, or `system:<index>` for a system rule
    (titles repeat: four rules are "Asset Catalog Compiler");
  - `title`;
  - `process` ("Process: …");
  - `using` ("Using: …");
  - `isSystem` and `isRemovable`;
  - `detail` and `toolIdentifier` for a system rule.
- `mutating addBuildRule(target:)` saves the reference's new rule: a
  `PBXBuildRule` with `compilerSpec = com.apple.compilers.proxy.script`,
  `fileType = pattern.proxy`, empty `inputFiles` and `outputFiles`,
  `isEditable = 1` and `script` = `newBuildRuleScript`. It shows as
  "Files '' using Script".
- `mutating copyRuleEntry(_:toTarget:) -> String?` implements "Copy to
  Target" (`BuildRuleEntry.copyTitle`). A system rule becomes an editable
  `PBXBuildRule` with the same file type and tool. `removeBuildRule` takes
  it out again.

### Info, Localizations, test targets (P-106), `ProjectEditorInfoAndTesting.swift`

- The Info table's title comes from `infoTableTitle(target:configuration:)`:
  "Custom macOS Application Target Properties" for a Mac app, and
  "Custom <platform> Target Properties" for other targets.
- `infoTypeKeys(target:configuration:)` gives the four type sections. A
  Mac target gets a fifth: Services (`NSServices`).
- `infoItems` orders keys by `infoKeyOrderByPlatform[platform]`. macOS
  uses the capture's order: CFBundleShortVersionString,
  CFBundleIdentifier, CFBundleName, CFBundleInfoDictionaryVersion,
  CFBundleDevelopmentRegion, CFBundleExecutable, CFBundlePackageType,
  CFBundleVersion, then the keys the capture's app did not have. A
  generated macOS plist shows `LSMinimumSystemVersion`.
- `localizationTable -> [LocalizationRow]` lists Base first, then each
  region. A row has these fields:
  - `code` and `name`;
  - `isDefault`, which the Default column shows with
    `defaultLocalizationMark`;
  - `resources` ("N Files Localized");
  - `canSetDefault` and `canRemove`.

  The bar under the table is `localizationBarItems` (+, − and Set
  Default). `removeLocalizationRow(_:)` removes a row. Removing Base turns
  Base Internationalization off.
- Test targets:
  - `isTestTarget` and `isUITestTarget` tell a test bundle apart.
  - `generalSectionTitles(target:configuration:)` gives a test bundle
    `testGeneralSectionTitles`: Supported Destinations, Deployment Info,
    Testing, and Frameworks and Libraries. Other targets get their usual
    sections.
  - `testingSection(target:configuration:) -> TestingSection?` gives:
    - `hostApplication` (nil means None);
    - `choices`: None, then each app target;
    - `allowsTestingHostAPIs`;
    - `showsAllowTestingHostAPIs` (false for UI tests);
    - `canAllowTestingHostAPIs` (false while the host is None: the
      checkbox is disabled).
  - `mutating setHostApplication(_:target:)` writes `TEST_HOST` and
    `BUNDLE_LOADER` for a unit-test bundle, and `TEST_TARGET_NAME` for a
    UI-test bundle.
  - `mutating setAllowsTestingHostAPIs(_:target:)` turns
    `BUNDLE_LOADER = $(TEST_HOST)` on or off.
  - Text: `frameworksAndLibrariesEmptyText`, `allowTestingHostAPIsTitle`
    and `noHostApplication`.

### Capabilities (P-099), `CapabilityCatalog.swift`

- `CapabilityCatalog.all: [CapabilityDefinition]` holds the entries whose
  payload Ycode knows. `listedOnly` adds a definition (no payload,
  `canAdd` false, `notYetSupportedNote`) for every name the reference
  lists that `all` lacks; `everything` is both. A definition has these
  fields:
  - `name` and `summary`;
  - `platforms`;
  - `entitlements` (key and value) and `settings` (build settings);
  - `symbol` and `group`;
  - `requiresAppleService`;
  - `isPendingCapture`.

  `serviceNote` is the Ycode note for the entries that need an Apple
  service, or `notYetSupportedNote` for a listed name Ycode cannot add.
  `writesSomething` and `canAdd` tell the two apart. A setting's
  `removedValue` is what removing writes: Hardened Runtime writes
  `ENABLE_HARDENED_RUNTIME = NO` and keeps the key.
- The reference's lists (`workflows-observed.md` §5): `macOSNames` (80)
  and `iOSNames` (the 120 the spec names; it counts 124).
  `referenceNames(platform:)` gives them; the iOS list adds the catalog's
  iOS entries after "Wallet Identity" (WeatherKit, Wireless Accessory
  Configuration) as best evidence, because the capture may have stopped
  early (`iOSListMayBeIncomplete`, `iOSTailIsPendingCapture`). For one
  platform with a list, `library(platforms:filter:)` keeps its order;
  for several platforms, or one without a list, it is alphabetical.
- **The switch (owner decision 14):** `CapabilityCatalog.listing` is
  `.full`, which is option (b). Change it to `.entitlementOnly` for
  option (a): only entries that need no Apple service and whose payload
  Ycode writes. `CapabilityCatalog.shown` and
  `library(platforms:filter:)` respect the switch.
- `requiresAppleService` is true when any entitlement key needs a
  provisioning profile (`signing.md` §4.2: everything except
  `com.apple.security.*`). Those capabilities are listed, and adding one
  writes its entitlements. The detail view shows `serviceNote`: Ycode
  writes the entitlement but cannot register the Apple service.
- `appSandboxOptions` are the App Sandbox options (incoming and outgoing
  connections, user-selected files read-only and read/write). They are
  shown inside the App Sandbox section; they are not library entries.
- Model functions:
  - `presentCapabilities(target:configuration:)`;
  - `addCapability(_ CapabilityDefinition, target:configuration:)` and
    `removeCapability(_:target:configuration:)`. They write the
    `.entitlements` file (creating it and `CODE_SIGN_ENTITLEMENTS` when
    needed) and the build settings;
  - `capabilityPlatforms(target:configuration:)`.
- Library look (§5):
  - `panelSize` 681 × 504, `isSeparateWindow`;
  - `rowHeight` 48, `rowIconWidth` 34 and `rowGlyphSize` 24;
  - `listWidth` 272, `detailWidth` 370, `detailImageSize` 71 × 62;
  - `selectionFillHex` #2E4661 and `selectionInset` 10;
  - `detailTitleSize` 15;
  - `searchPlaceholder` "Capabilities", `searchFieldSize` 557 × 36;
  - `barToggleTitles` ("Switch to Icon View", "Hide Details");
  - `selectsFirstRowOnOpen`, `keepsFilterText`, `animates` false;
  - `noTeamBannerTitle`, `noTeamBannerText`, `footerHeadingIsBold`.

### Signing (P-097), `SigningTabModel.swift`

Team and Signing Certificate are pop-ups (`teamIsPopUp`,
`certificateIsPopUp`).

- `teamChoices(extraTeams:)` gives None, then the teams. `selectedTeam`
  gives the current choice. `setTeam(_:target:configuration:)`: None
  removes `DEVELOPMENT_TEAM`, and a nil configuration means every
  configuration.
- `certificateChoices(platform:) -> [CertificateChoice]`:
  - macOS: Sign to Run Locally (`-`), Apple Development, Apple
    Distribution and Developer ID Application;
  - other platforms: Apple Development and Apple Distribution.
- `setSigningCertificate(_:platform:target:configuration:)` writes the
  choice.
- `signingBoxes` (existing) shows a Mac target with Team None as
  Provisioning Profile "None Required" and certificate "Sign to Run
  Locally", with no warning.
- The status texts belong to B7-SIGNING (`YcodeSigning`).

### Project document inspector (P-090), `ProjectDocumentInspectorModel.swift`

- `ProjectDocumentInspectorModel.sectionTitles` and `projectDocumentRows`
  give the section and row order.
- `identity(of:repositoryRoot:)` gives Name, Location ("Absolute"), the
  "Containing directory" caption, Full Path, Working Copy and Relative
  Path.
- `section(of:)` reads the Project Document values from the
  `.xcodeproj`.
- `edit(_:_:)` applies an edit and writes the file only when it changed.
- `compatibilityMenuTitles` and `compatibilityMenu(current:)` give the
  captured Compatibility menu: Xcode 12.0 to 27.0, oldest first. Xcode
  16.3, 26.3 and 27.0 are listed but disabled, because what they write is
  not specified yet. An older current choice (Xcode 11.4) is added first.
- The edits are `setOrganization(_:)` (`ORGANIZATIONNAME`) and
  `setClassPrefix(_:)` (`CLASSPREFIX`). An empty value removes the
  attribute.

## macOS editor (YcodeUI)

Per item, what the macOS project editor now draws from the model:

- **P-102.** The tabs are small 11-pt text buttons centred over the
  editor, each at its measured width (Signing & Capabilities 131 pt). No
  tab shows the
  configuration pop-up. The General form uses 11-pt labels in a 180-pt
  column, 225-pt fields with placeholders, and a rule between sections.
  The +/− buttons under tables have no border. The jump bar already shows
  only the project name.
- **P-103.** The target list is 163 pt wide, with 23-pt rows, 31-pt group
  headers, a glyph per row and a +/−/Filter bar (26-pt buttons, 103-pt
  filter). It slides 27 ms after the click for 0.25 s (hide ease in-out,
  show linear). Reduce Motion turns the slide off. The
  context menu has Duplicate, Delete and Build in Active Scheme. Build in
  Active Scheme reads the active scheme; toggling it is B7-SCHEMES's
  setter (`ProjectEditorController.setBuildsInActiveScheme`). Until that
  setter is set, the item is disabled.
- **P-101.** Each section of the Build Settings table repeats the column
  titles in its own header row; the table has no header of its own. Rows
  are 15 pt, values are plain, title-cased text, and the segmented
  controls are small with a grey selected segment. The Levels view has no
  platform-default column.
- **P-104.** Build Phases starts collapsed. It has a plain "+" menu on the
  left and Filter on the right. Tables are unboxed, rows have file glyphs,
  and Compiler Flags can be edited. Link Binary With Libraries has Name
  and Status columns, its placeholder and "Drag to reorder linked
  binaries".
- **P-105.** Build Rules lists the target's own rules, then the capture's
  42 system rules with their Process description and Using name (help:
  the tool identifier). Copy to Target turns a system rule into a custom
  rule. A new rule is "Files '' using Script" with the reference's
  payload.
- **P-106.** A test bundle's General tab shows Testing: a Host
  Application pop-up and "Allow testing Host Application APIs" (disabled
  while the host is None). A Mac
  target's Info title names the product kind and adds a Services section.
  The project's Localizations table lists Base first and marks the
  default with ✓. Set Default sits in the table bar.
- **P-097.** The bar is "+ Capability" (76 × 18) and All / Debug /
  Release. Team (271 pt) and Signing Certificate are pop-ups; Bundle
  Identifier is 271 pt. A Mac target with
  Team None shows Provisioning Profile "None Required", "Sign to Run
  Locally", and no warning.
- **P-099.** The library is a separate 681 × 504 window over the
  workspace window. Its top bar has a filter glyph, a borderless 557 × 36
  search with the placeholder "Capabilities" (its text kept between
  openings) and the Switch to Icon View and Hide Details toggles. The
  272-pt list has 48-pt rows and a rounded #2E4661 selection inset 10 pt;
  the first row is selected on open. The 370-pt detail pane is centred,
  with a bold 15-pt title and the service or not-yet-supported note. A
  missing team shows the "Error Loading Capabilities" banner. There is no
  Add button: Return or a double-click adds the selection and closes the
  window, Escape closes it, and the arrow keys move the selection. A name
  Ycode cannot add yet is drawn grey and is not added. Adding Hardened
  Runtime writes YES; removing it writes NO. Once App Sandbox
  is added, its four options are checkboxes inside its section.
- **P-090.** Opening the project editor shows the project document in the
  File inspector. Organization and Class Prefix can be edited, and the
  edits go through the window's in-memory project (the
  `onProjectDocumentEdit` hook). The Compatibility pop-up lists the
  captured menu, with the three unspecified versions disabled.

## Aligned to the capture (`specs/ide/workflows-observed.md`, cf28aa7c)

| Fact | Where | Before | Now |
|---|---|---|---|
| Target list width (P-102) | `targetListWidth` | 133 | 163 (§4, §12) |
| Signing & Capabilities tab (P-102) | `signingTabWidth`, `targetTabWidths` | 114 | 131; every tab's width (§4) |
| List slide (P-103) | `targetListHide`, `targetListShow` | 0.283 s / 0.279 s from the click | +27 ms, then ≈ 250 ms, both ways (§4, §12) |
| System build rules (P-105) | `SystemBuildRules.all` | swift-build's list per target type | the 42 captured rules, same for app, test and framework (§3) |
| New build rule (P-105) | `addBuildRule`, `newBuildRuleScript` | empty script, `filePatterns = ""` | the saved payload (§3, level 2) |
| macOS Info key order (P-106) | `infoKeyOrderByPlatform["macOS"]` | bundle keys in the iOS order | the captured order (§4) |
| Allow testing Host Application APIs (P-106) | `canAllowTestingHostAPIs` | enabled | disabled while the host is None (§4) |
| Link Binary With Libraries (P-104) | `BuildPhaseRow.columns`, `emptyText`, `barNote` | Name only | Name / Status, placeholder, note (§4) |
| Compatibility menu (P-090) | `compatibilityMenu(current:)` | the format table, newest first | the captured menu, oldest first (§4) |
| Capability library window (P-099) | `CapabilityCatalog` look constants | glass panel 680 × 500, 40-pt rows | 681 × 504 window, 48-pt rows, 272 / 370 panes (§5) |
| Capability names and order (P-099) | `macOSNames`, `iOSNames`, `listedOnly` | public documentation, alphabetical | the captured lists (§5) |
| Hardened Runtime removal (P-099) | `SettingValue.removedValue` | key deleted | `NO`, key kept (§5, level 2) |

Still open:

- The iOS list: the spec counts 124 entries but names 120, and the list
  may stop after "Wallet Identity". The catalog's later iOS entries are
  appended as best evidence.
- Payloads of the listed names Ycode has no entry for (`listedOnly`: 86
  names). They are listed with a note and cannot be added.
- What Compatibility "Xcode 16.3", "Xcode 26.3" and "Xcode 27.0" write.
- Most file type descriptions in Build Rules' Process row: only four were
  captured; the rest show the identifier.
- Link Binary With Libraries' Status words (the capture saw an empty
  table).

## Tests

`ycode/Tests/YcodeIDECoreTests/B7ProjectModelTests.swift` holds the model
tests and the round-trip tests. Each pbxproj edit is written, read back
and checked. Undoing an edit restores the fixture byte for byte.
