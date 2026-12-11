# Beta 7: B7-OPENVIEWS (OpenViews `Table` and toolkit requests)

Workstream B7-OPENVIEWS owns OpenViews (`frameworks/swiftui`). Its first
item is #54's leftover: `Table` with sortable, resizable columns, which the
Linux project editor (B7-PROJECT-LINUX: Build Settings, Build Phases, Build
Rules) and the Linux scheme editor (B7-SCHEMES: scheme editor tables, Manage
Schemes, the test report) build on. Toolkit requests relayed during the beta
follow below it. Where SwiftUI has the concept the API is SwiftUI's;
OpenViews-only API is marked so.

## 1. `Table` (#54)

Files: `Sources/SwiftUI/Containers/Table.swift` (columns, the table view,
initialisers), `TableRows.swift` (row content), `TableLayout.swift` (the
column width rules, pure functions), `TableStyle.swift` (looks). Tests:
`Tests/OpenViewsTests/B7/TableB7Tests.swift` (17 tests) and the R13 suite
`R13/TableTests.swift` (4, unchanged and still passing).

### API (SwiftUI's names)

| API | Notes |
|---|---|
| `Table(_ data, columns:)`, `…selection: Binding<ID?>`, `…selection: Binding<Set<ID>>`, `…sortOrder: Binding<[KeyPathComparator<Value>]>` and their combinations | one row per element |
| `Table(_ data, children: \.children, …)` with the same selection/sort variants | outline rows (`nil` children: a leaf; `[]`: a row that expands to nothing) |
| `Table(of: Value.self, selection:, sortOrder:, columns: { … }, rows: { … })` | written-out rows (below) |
| `TableColumn("Title") { row in … }` | not sortable; `TableColumn(Text(…)) { … }` too |
| `TableColumn("Title", value: \.prop)` (String) and `TableColumn("Title", value: \.prop) { row in … }` (any `Comparable`) | sortable by that key path |
| `TableColumn("Title", sortUsing: KeyPathComparator(…)) { … }` | sortable with a given comparator |
| `.width(80)` | fixed: never resized by the table or the user |
| `.width(min:ideal:max:)` | resizable within the limits, starting at `ideal` |
| `.alignment(.leading / .center / .trailing / .numeric)` | cell and title alignment (`numeric` = trailing) |
| `.defaultVisibility(.hidden)` | leaves the column out (no column customisation UI) |
| `.customizationID(_:)` | accepted, no effect |
| `TableColumnForEach(data) { item in TableColumn(…) }` | columns from data (e.g. Build Settings' level columns) |
| rows: `TableRow(value)`, `ForEach(data) { TableRow($0) }`, `Section("Title") { … }`, `Section("Title", isExpanded: $flag) { … }`, `Section { … } header: { … }`, `DisclosureTableRow(value, isExpanded: $flag?) { … }`, `if`/`else`, `for` | `Section` with `isExpanded` draws a chevron in its header row and collapses on a header click |
| `TableRow(value).contextMenu { … }` (any row content) | a row's own menu; wins over the table's |
| `.contextMenu(forSelectionType: ID.self) { ids in … } primaryAction: { ids in … }` on the table | the selection's menu (the selection when the row is in it, else the row alone; `[]` on the empty area); **double click runs `primaryAction`** |
| `.tableStyle(.automatic / .inset / .inset(alternatesRowBackgrounds:) / .bordered / .bordered(alternatesRowBackgrounds:))` | looks, below |
| `.alternatingRowBackgrounds(.enabled / .disabled / .automatic)` | overrides the style |
| `.tableColumnHeaders(.hidden)` | no header row |
| `.tableRowHeight(19)` (OpenViews only) | the rows' height (a minimum: taller cells grow the row) |
| `.tableRowSeparators(.visible / .hidden / .automatic)` (OpenViews only) | 1-point lines under the rows; `.automatic` draws them unless the rows alternate |
| `.scrollContentBackground(.hidden)` | no table background (for unboxed tables on the editor's background) |

The table does not sort: a click on a sortable column's header writes
`sortOrder` (that column first; clicking the first column again reverses
it) and the app sorts its data in `onChange(of:)`, as with SwiftUI.

Not built (not needed by beta 7's consumers so far; ask through the
orchestrator): `TableColumnCustomization` (hiding and reordering columns by
the user), column reordering by dragging headers, generic `SortComparator`
sort orders other than `KeyPathComparator`, row drag and drop
(`draggable`, `dropDestination`, `onInsert`), editable cells beyond what the
cell view itself does (a `TextField` in a cell works like any view),
horizontal scrolling when the columns' minimums are wider than the table
(they are clipped), and AT-SPI table roles (rows are exported as list
items, as for `List`).

### Behaviour (Ycode's design; the reference's look is open)

Column widths (`TableLayout.swift`):

- Fixed columns keep their width and have no resize handle. Columns with an
  ideal width start there; columns without one share the width the others
  leave. If width is still left over (or missing), the resizable columns
  take it (or give it), from the last one backwards, within their limits
  (default minimum 40, no maximum).
- The table fills its width. Dragging the divider after column *i* resizes
  column *i*; the resizable columns after it give or take the difference,
  the nearest first, so the total stays the same; the drag stops at the
  limits on either side. Only a resizable column with a resizable column
  after it has a handle (8 points wide, centred on the line, the
  column-resize pointer).
- When the table's width changes after a drag, the user's widths are kept
  and the difference goes to the resizable columns from the last backwards.
- When even the minimums do not fit, the columns are clipped on the right.

Selection and keyboard (shared with `List`'s controller): a click selects
and focuses the table; Ctrl (or Super) toggles and Shift extends a multiple
selection; Up/Down (Shift extends), Home/End; Right/Left expand and collapse
outline rows or move to the first child/parent; **Ctrl+A (or Super+A)
selects every row** (section headers are not rows); a click on the empty
area below the rows clears the selection.

### Metrics (one table: `TableMetrics` in `Table.swift`)

These are Ycode's values until the dirty capture measures the reference's
tables (the project editor's Build Settings / Build Phases / Build Rules
tables, the scheme editor's argument and test tables, Manage Schemes); a
spec update changes only this table.

| Constant | Value | Open fact |
|---|---|---|
| `headerHeight` | 28 pt (+ a 1-pt rule under it) | header row height |
| `headerFontSize` | 11 pt, secondary colour (P-102 measured 11-pt labels in the project editor) | header title font and colour |
| `headerDividerHeight` | 16 pt, separator colour | divider line between titles |
| `rowHeight` | 24 pt minimum (rows grow with their content); per table with `tableRowHeight(_:)` | measured per table, below |
| `cellPadding` | 8 pt each side | cell insets |
| `headerPadding` | 4 pt each side, no spacing beside the title (the sort chevron 4 pt after it) | header title insets |
| `defaultMinimum` | 40 pt | default column minimum |
| `handleWidth` | 8 pt | resize hit area |
| `indent` / `chevronWidth` | 16 pt per level / 12 pt | outline indentation and chevron |
| `sortChevron` | 8 × 5 pt, `chevron.up` forward / `chevron.down` reverse, trailing | sort indicator glyph, size and place |
| `insetSelectionMargin` / `insetSelectionRadius` | 4 pt / 5 pt (`.inset` only) | selection band shape |
| `sectionHeaderHeight` | 24 pt, 11-pt semibold secondary text | section header rows |

Looks: `.automatic` is unboxed — no border, full-width square selection
bands, a 1-point separator-coloured line under each row, **no alternating
rows** (P-102 and P-104 describe the reference's
project editor tables as unboxed, against Ycode's "bordered zebra tables").
`.inset` rounds the selection band and inset it 4 points; `.bordered` adds a
1-point separator-coloured border. As in SwiftUI's public API, `.inset` and
`.bordered` alternate rows unless `alternatesRowBackgrounds: false`; the
`alternatingRowBackgrounds(_:)` modifier overrides any style. Alternate rows
use the control fill at 35 % opacity (rounded and inset 4 points with
`.inset`), and the stripes continue below the last row to the bottom of the
table, as the reference's test report draws them; the selection is the tint at the
palette's row-selection opacity while the table has focus, the control fill
otherwise (the same as `List`).

### The capture's table values (`specs/ide/workflows-observed.md`, cf28aa7c)

The capture measured the reference's tables after `Table` was built. What
the consumers set, per table:

| Table | Header | Rows | Lines |
|---|---|---|---|
| Scheme editor, Build targets | 28 | `tableRowHeight(20)` | |
| Scheme editor, Arguments / Environment | | `tableRowHeight(19)` | separators (default) |
| Scheme editor, Test plan outline | 28 | `tableRowHeight(26)` (the bundle row, 42, has a taller cell) | |
| Manage Schemes | 28 | `tableRowHeight(24)` (the default) | separators |
| Build Phases (Compile Sources, Link) | 28 | `tableRowHeight(22)` | separators, no stripes (the default) |
| Build Settings Configurations outline | sortable | `tableRowHeight(19)` | |
| Test report | 28 | 24, the default (the message row, 26, has a taller cell) | `.alternatingRowBackgrounds(.enabled)`, stripes below the data |
| Branch history | | `tableRowHeight(41)` | `.tableRowSeparators(.hidden)` |
| History inspector | | `tableRowHeight(41)` | separators |

The 28-point header matches `headerHeight`. Colours (the separators'
#343535–#3B3B3B, the selection's #0058D1 focused and #464646 unfocused) are
the palette's, shared with `List`; a table-only colour is not added. Empty
tables' placeholders ("No Arguments") are the consumer's overlay.

### Tests

On the x86 (Ubuntu, Swift 6.4): `swift test --filter
"TableColumnLayoutTests|TableB7Tests|TableTests|ListTests"` — 24 tests in 4
suites pass, and the Linux IDE (`ycode-ide`) builds against the new
`Table`. The whole OpenViews suite on the x86: 998 tests in 122 suites
pass (3 known issues). The Mac run waits for the capture gate (see the
report).

Screenshots: `B7ShotTests` (`OV_B7_SHOTS=<folder>`) renders the table at 2x
through the real presenter, dark and light, with and without alternating
rows, then after a header click (reversed sort) and a divider drag.

## 2. Toolkit requests

### 2.1 Symbols for the Linux project editor (B7-PROJECT-LINUX)

`Sources/OVRender/SymbolArtwork+ProjectEditor.swift`: Ycode's own drawings
in the set's style (outlines on the 24 × 24 grid, stroke 1.5–1.75, round
caps and joins), registered in `SymbolArtwork.all`. Names added (38, and 2 more in 2.3):

- The project editor (first): `app`, `target`, `books.vertical`,
  `puzzlepiece.extension`, `h.square`, `character.bubble`,
  `doc.badge.gearshape`, `lock.shield`.
- The capability library (the names `b7-project-linux` asks for that the
  set lacked): `checkmark.shield`, `checkmark.seal`, `doc.badge.ellipsis`,
  `lock.doc`, `lock.rectangle`, `arrow.up.right.circle`,
  `arrow.down.left.circle`, `clock.badge.exclamationmark`, `eye.slash`,
  `key.horizontal`, `location.circle`, `speaker.wave.2`, `bubble.left`,
  `square.on.square`, `person.2`, `person.3`, `person.2.circle`,
  `person.2.crop.square.stack`, `person.2.wave.2`,
  `person.badge.shield.checkmark`, `person.crop.circle.badge.checkmark`,
  `person.text.rectangle`, `antenna.radiowaves.left.and.right`,
  `dot.radiowaves.left.and.right`, `dot.radiowaves.right`, `wave.3.right`,
  `wifi.router`, `cloud.sun`, `creditcard.viewfinder`,
  `network.badge.shield.half.filled`.

Not drawn: `wallet.pass` and `tv.and.mediabox` (they depict products),
`payload.dylib` and `stats.round` (not names of a known picture; the
capability rows keep their stand-ins). Tests: `B7/ProjectEditorToolkitTests`
(every name drawn); sheet: `B7ShotTests.projectEditorSymbols`
(`b7-ov-symbols-{dark,light}.png`).

### 2.2 Middle truncation cut on whole glyphs

Cause: a middle-truncated line kept its whole cluster range with only the
ellipsis position (`.inMiddle(at:)`), and the text drawing drew every
cluster after the ellipsis, the hidden middle included, so the line ran
past its width and the cell's clip cut a glyph in two (and the tail shown
was the middle of the text, not its end). Now `TextLayout.Line.hiddenRange`
holds the clusters the ellipsis replaces (whole clusters, found by the
truncation search), and `DisplayListBuilder` skips them (and their run
backgrounds): head, "…", the text's end, inside the width. Tests:
`ProjectEditorToolkitTests` (the typesetter's hidden range; a 150-point
clipped cell whose ink ends before the clip).

### 2.3 B7-SCHEMES: `ellipsis.circle` and narrower header insets

`ellipsis.circle` and `ellipsis.circle.fill` (three dots in a circle; Ycode's
drawing) are in `SymbolArtwork+ProjectEditor.swift`. Header titles are now
inset `headerPadding` (4 points) instead of the cells' 8, with no stack
spacing beside the title, so Manage Schemes' 57-point "Shared" column
(columns 58 / 343 / 290 / 57) shows its whole title at 11 points. Test:
`ProjectEditorToolkitTests.aFiftySevenPointHeaderHoldsShared`.

### 2.4 B7-CARRY: a settable title band, and P-078's cadence on Linux

**`WindowControls.titleBarHeight`** (OpenViews API) is now settable: the
window buttons' centre (half the band) and the window's drag area (the band
under the content's top) follow it at once; values below 20 points become
20. The scene's `windowStyle(.hiddenTitleBar(titleBarHeight:))` still sets
the first value. B7-CARRY's line in `ToolbarVisibility.swift`
(`ShellTitleBar.setHeight = { $0?.titleBarHeight = $1 }`) sets 32 with the
toolbar hidden and 52 with it shown. Test:
`CarryToolkitTests.theTitleBandHeightIsSettableAndTheButtonsAndDragAreaFollow`
(52 → 32 → 52: close button centred at 26 / 16 / 26, the drag area ends at
the band).

**P-078 on Linux.** The host paced frames at a fixed 60 Hz, and the touchpad
momentum (`ScrollGestureTracker`, whose coast is the analytic curve
v₀τ(1 − e^(−t/τ)), τ = 0.33 s) stepped with the frames. Now
`AppHost.followRefreshRate(of:)` sets the frame pacing and the momentum's
step to the refresh rate of the display the window is on
(`PlatformWindow.refreshRate`: SDL's current display mode), at window
creation, on each scroll event and when the window's scale changes (a move
to another display); 24–240 Hz. Each step still lands exactly on the curve
at its time, so a 120 Hz display gets a new coast position every 8.3 ms,
the macOS IDE's cadence with `EditorMomentumInterpolator`
(`docs/beta6/b6-motion.md`, fix round 2), and the coast's length and
distance do not change. Test: `CarryToolkitTests.momentumStepsFollowTheRefreshRate`
(headless windows at 60 and 120 Hz: median step 1/60 and 1/120 s, about
twice the steps at 120 Hz). The x86's display runs at 60 Hz, so the walk
there looks the same as before; a 120 Hz Linux display is needed to see it.

### 2.5 Round 3: B7-DEBUG's requests, and middle truncation again

APIs (OpenViews API unless SwiftUI has the name):

| Item | API | Behaviour |
|---|---|---|
| 1. Menus opening upward | `public enum MenuPlacement { case below, above }`; `func menuPlacement(_ placement: MenuPlacement) -> some View` | The `Menu`s inside open their menu above the button, its bottom edge the menu gap (4 pt, `_menuOffset`) above the button's top; below when there is no room above. Submenus and pop-up pickers are unchanged. |
| 2. Menu row heights | `func menuRowHeight(_ height: CGFloat?) -> some View` | Rows of the menus that `Menu`s and menu `Picker`s inside open, and of their submenus, are exactly `height` points (default 26; nil: default; at least 12). A pop-up button's menu still opens with its chosen row on the button. |
| 3. Window titles | `WindowControls.title: String { get set }` (`@Environment(\.windowControls)`); `OpenViewsAutomation.windowTitle(_ index: Int = 0) -> String?` | The window system's title (title bar, task switcher, window list) and the window's accessibility name; the scene's title is the first value. |
| 4. Identifier frames | `OpenViewsAutomation.identifiedFrames(_:)` (same signature) | An identifier set on a container (a stack, a bar: not an accessibility element) gives the container's frame; it gave the frame of the first element inside that inherited it. Leaves, controls and combined rows keep their element's frame. |
| 5. Lost first hover | none | See below. |
| 6. Symbols | `record.circle`, `xmark.octagon.fill`, `square.3.layers.3d.down.right`, `circle.hexagongrid`, `location`, `location.fill` (`SymbolArtwork+DebugBar.swift`) | Original drawings. B7-PROJECT-LINUX's list (`app` … `lock.shield` and the capability glyphs) was already in (2.1). |
| 7. Middle truncation | none | See below. |

**5. The first synthesized hover after Run.** OpenViews delivers it.
`ov-chrome` with `OV_HOVER_PROBE=1` counts the editor's hover callbacks
for each synthesized move (`OpenViewsAutomation.move`). The cases are:
the first move into the window, after a menu opened with F10 and closed,
after Product ▸ Run chosen with clicks on the menu title and the item (as
B7-DEBUG's walk does), after a click, and after the pointer was in
another window. Every first move gave one callback, under a private Xvfb
and on the x86 desktop's Xwayland (SDL 3.5, x11 driver). The headless
test `DebugToolkitTests.theFirstMoveAfterAMenuCommandHovers` sends the
move in the same turn as the release that chooses Run, before the next
frame, and the rebuilt view gets its hover. So the loss in the data-tip
walk is after the hover callback, in the IDE's data-tip path. That path
re-opens the file after Run, and `ShellDataTips.pointer(over:)` drops a
pointer while `isPaused()` is false and skips a `rejected` word. Logging
the `HoverPhase` in `SourceEditorView`'s `onContinuousHover` would show
which one.

**7. Middle truncation.** The fix in 2.2 (d31207ba) was already in. Round
3 adds a sweep: 6 strings, cell widths 40–215 pt, 11–17-pt text, 1× and
2×. No ink passes a clipped cell's edge, on macOS or with the x86's
fonts. Two small differences between the measured and the drawn line are
also gone: the drawing added the kern from the head's last glyph toward a
hidden cluster, and drew the ellipsis in the line's last run instead of
the run it was measured in.

Tests: `B7/DebugToolkitTests.swift` (10) and
`B7/MiddleTruncationSweepTests.swift` (4 cases). Shots, dark and light:
`b7-ov-menu-above`, `b7-ov-menu-rows22` and `b7-ov-debug-symbols` (the
symbols over middle-truncated cells of 240/180/130/90 pt).

## 3. Beta 6 leftovers

### 3.1 Per-run text backgrounds

**API (OpenViews only; SwiftUI spells it as an attributed string's
`backgroundColor`).** `Text.runBackground(_ color: Color?) -> Text`, like
`foregroundColor(_:)`: it styles every segment of the text that does not set
its own, so

    Text(before) + Text(match).runBackground(.yellow.opacity(0.4)) + Text(after)

is one wrapping text with the match highlighted. The background is filled
behind the run's glyphs line by line, from the line's ascent to its descent,
one rectangle per stretch of the run on a line (a run that wraps gets a
rectangle on each line; an ellipsis is skipped). It is drawing only: it does
not change measurement. For B6-LINUX's Find rows (`docs/beta6/b6-linux.md`:
a Find row is three texts side by side today).

Files: `SwiftUICore/Text/Text.swift` (`TextAttributes.backgroundColor`),
`Text/TextMeasurer.swift` (`ResolvedText.Run.background`),
`Render/DisplayListBuilder.swift` (`textDraw`). Tests:
`B7/TextRunBackgroundTests.swift` (pixels: the band lies inside the text and
spans the line height; a wrapped run's bands cover at least two lines).

### 3.2 `Menu` with a search field

**API (OpenViews only).** `Menu { … } label: { … }.menuSearchField(text:
$query, prompt: Text("Filter"))`. The menu's first row is a search field
(magnifier, text, clear button) that has the keyboard when the menu opens.
Typing writes `query` (the app may narrow its own items from it) and hides
the rows whose titles do not contain the text (case- and
diacritic-insensitive), so fixed items filter with no app code; Return
chooses the first row still shown; Escape closes the menu; submenus get no
field. Look (Ycode's, HIG): a 22-point rounded field (radius 6) in the
subtle control fill, 6 points in from the menu's sides, in a 30-point row
with a hairline under it. The menu keeps the size it opened at while rows
are hidden. For B6-TABS' ⌃6 document items (Linux shows a popover today).

Files: `SwiftUI/Controls/MenuSearchField.swift`, hooks in `Menu.swift`
(`Menu` wraps its pop-up content; `MenuRow` hides itself when filtered out).
Tests: `B7/MenuSearchFieldTests.swift`.

### 3.3 The headless clock

Already fixed in beta 6 round 2 (R2.6 of `docs/beta6/b6-openviews.md`): an
app on the headless back end follows the wall clock
(`HeadlessBackend(followsWallClock: true)` from `Platform.makeDefaultBackend`).
Checked again on the x86: `OV_PLATFORM=headless OV_QUIT_AFTER=3 ycode-ide
<folder>` prints its state lines and exits 0 after 4.9 s (3 s plus launch),
and the `YCODE_IDE_MOTION6` walk runs to its end headless.

### 3.4 Layout passes per resize frame (measured, not changed)

New diagnostic: `OV_FRAME_PHASES_CAUSES=1` (with `OV_FRAME_PHASES=<ms>`)
adds to each frame's line the layout time of each pass and the views
invalidated after a pass's bodies (by layout, geometry or preference
actions), which are what make the frame's next pass
(`ViewGraph.onLateInvalidation`, `PhaseTimes.passLayouts`).

The Linux IDE's resize walk (`YCODE_IDE_MOTION6_ONLY=resize`, headless,
debug build, `Long.swift` of 600 long lines open, navigator and inspector
shown) gives **2 or 3 passes a frame, not 3–4**:

| | pass 1 | pass 2 | pass 3 |
|---|---|---|---|
| layout (ms, debug) | 80–105 | 6–8, or 34–38 when the minimap is rebuilt | ≈ 5 |
| why it runs | the new window size | 9 `GeometryReader`s whose size changed in pass 1 (the editor's, a `Canvas`, the rename field's and others) | 2 of the same readers changed size again in pass 2 |

So the first pass's layout is most of the layout time; pass 2 costs much
only when the minimap's body runs again, which lowers ≈ 3,800 nodes
(bodies ≈ 27 ms of the frame). Removing pass 2 altogether needs a
`GeometryReader` whose content is evaluated inside the layout pass (as
SwiftUI does), a change to the update cycle of every view; it is a
candidate, not done here. The minimap's per-line views are the editor's
(a candidate for its owner: draw them in one `Canvas`, or keep the
landmark layer out of the width-dependent body).
