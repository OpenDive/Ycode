# Beta 7: B7-DEBUG-TIPS (data tips, P-124)

Sub-workstream of B7-DEBUG for 1.0.0-beta.7. P-124 asks for data tips:
while the debugger is paused, the pointer resting on a variable in the
source editor shows the variable's value in a popover.

Clean room: written from these sources:
- `specs/ide/workflows-observed.md` §8 "Data tips (P-124)", and the
  P-124 rows of its §8 Inventory and §12;
- `specs/ide/parity-inventory.md` (P-124);
- `specs/ide/popovers.md` §4 and §11;
- `specs/ide/debug.md` (the Variables view);
- the Debug Adapter Protocol's public specification;
- Ycode's own code.

Beta 5's anchored popover (`docs/beta5/b5-popovers.md`) is the base.

What the spec measured (from the moment the pointer stops):
- The first change comes at +535–547 ms.
- The tip is fully shown at +752 ms, after a fade of about 200 ms whose
  closest named curve is "ease".
- The hovered word gets a grey #808080 dashed outline.
- The popover is glass, below the token, with its arrow pointing up.
- A scalar's popover is 68 × 48 for a short value.
- A struct's root row shows a disclosure, the name, Quick Look (eye) and
  Print Description ("i").

The spec's correction replaced the first build's 630 / 708 / 833 ms.

## Shared model (`YcodeIDECore`)

### `Debug/DataTipModel.swift`

- **`DataTipTiming`:**
  - The value is asked for at +400 ms.
  - The first change is at +540 ms (`fadeStart`).
  - The tip is fully shown at +752 ms (`fadeEnd`).
  - The curve is CSS "ease", cubic Bézier (0.25, 0.1) (0.25, 1).
  - A value that arrives late fades in over the same 212 ms from its
    arrival.
- **`DataTipLayout`:** every layout value, in one table (below).
- **`DataTipExpression`:** the identifier or member chain under the
  pointer, following the `.`, `?.` and `!.` links back to its base, with
  `$` names allowed. These show nothing:
  - keywords (only `self` is allowed);
  - literals, comments, preprocessor lines and attributes;
  - strings, except code inside their interpolations;
  - whitespace;
  - a word after `)` or `]`, and an implicit member.
- **`DataTipRow`:** a scalar reads "name = value"; an aggregate reads its
  name alone. Rows expand like the variables view.
- **`DataTipController`:**
  - Phases: idle → dwelling → lookingUp → shown, with an injected clock.
  - Hover time is rounded to whole microseconds, so a frame at exactly
    +540 or +752 ms lands on the right side of the boundary.
  - It closes on: pointer left, typing, scroll, resume, Escape, click,
    no value, or a replacement.
  - `printDescription()` sends `po <expression>` to the console through
    the session; the tip stays open.
  - `quickLookText` gives Quick Look's text: "name = value".

### `Session/WorkspaceSession+DataTips.swift`

The lookup:
1. First, the selected frame's variables and their children, by path. The
   first name is looked up among the frame's variables, then among
   `self`'s children.
2. Otherwise, DAP `evaluate` with context `hover` in `selectedFrameID`.
   This happens only when the adapter reports `supportsEvaluateForHovers`.

The controller is shared by both IDEs. On a session, it closes a shown tip
when the thread resumes, and when the stop count or the selected frame
changes.

## Per IDE

### macOS (`YcodeUI/Debug/DataTipPopover.swift`)

- **Hover:** `DataTipPresenter` puts a tracking area on the text view and
  finds the word through TextKit 2: the character at the pointer, then
  the one before it. A 1/120 s timer drives the frames.
- **Popover:**
  - `AnchoredPopover.show` anchors it to the word, with the 3 pt gap above
    and below the word.
  - `DataTipLayout.placement` puts it below, or above when there is no
    room below. The system draws the glass.
  - The fade is applied to the popover window's alpha, or to the
    content's alpha when the window is offscreen.
  - The word outline is `DataTipWordOutlineView`, a non-interactive
    subview of the text view.
- **Rows:** drawn by `DataTipRowsView`:
  - There is a chevron column only when a row can expand. Clicking the
    chevron or the row toggles it.
  - A scalar row shows "name = value".
  - A struct's root row shows its name, then the eye and "i.circle" symbols
    (`NSImage(systemSymbolName:)`). Each opens a popover with
    "name = value" or runs `po`.
- **Closing:**
  - moving the pointer off the word and off the popover, after a 50 ms
    grace (the gap down to the arrow keeps the tip open);
  - typing, scrolling, a click outside, or resuming;
  - Escape, through the text view's `cancelOperation`.

### Linux (`ycode-ide/DataTipView.swift`)

- **Hover:** `DataTipHover` uses the editor's `onContinuousHover`. It reads
  only the pointer's line, and `symbolAnchor` gives the word's rectangle.
  `connection.setTimer` drives the frames.
- **Popover:** `DataTipLayer` sits over the focused pane:
  - `AnchoredPopoverBackground`, with the arrow centred on the word.
  - It goes below the word, or above when there is no room below, at the
    fade's opacity.
  - The word outline is a dashed `Rectangle` stroke.
- **Rows:** `DataTipRowsView` uses the same layout in OpenViews. Its
  automation targets:
  - the chevron: `datatip disclosure <id>`;
  - Quick Look: `QuickLookButton` (the variables bar's), target
    `datatip quick look`;
  - Print Description: `BarIcon("info.circle")`, target
    `datatip print description`.
- **Closing:** the same as macOS. While the tip is shown, the scroll
  origin and the text revision are checked every 0.1 s, so a scroll or an
  edit under the tip closes it. Escape comes through the editor's
  `onEscape`, and typing through `onActivity`.

## Values (`DataTipModel.swift`)

### Measured

| Constant | Value |
|---|---|
| `fadeStart` | 0.540 s |
| `fadeEnd` | 0.752 s |
| Curve | CSS "ease" |
| `wordOutlineColor` | #808080 |
| `edge` | `.below` (the arrow points up) |
| `minWidth` | 68 |
| One-row height | 48, from `verticalPadding` 9.5, taken as the frame with its 11 pt arrow |
| Glass in dark | #434343 (`bodyFill`) |
| Aggregate root row | the name alone, with `showsValueButtons` |

### Open best-evidence values

1. `dwell` 0.400 s: when the value is asked for. Ycode's lookup is not
   observable in the reference.
2. Two points of the measured curve sit later than "ease" predicts. Over
   540 → 752 ms, "ease" reaches 10 % at about +562 ms and 90 % at about
   +672 ms. The capture saw +615–620 ms and +730–740 ms. The spec still
   names "ease".
3. `leaveGrace` 50 ms: how long the tip stays while the pointer crosses
   from the word to the popover.
4. Row metrics, from the variables view:
   - row height 18;
   - font 11;
   - chevron column 12 and gap 4 (only when a row can expand);
   - indent 14 per level;
   - side padding 10;
   - maximum width 560;
   - at most 14 visible rows.
5. Quick Look and Print Description buttons: 16 points each, 4 apart, on
   the root aggregate row only.
6. The word outline: 1 point wide, a 2/2 dash, 1 point outside the word.
   It appears with the popover and does not fade.
7. The type is not shown (`showsType` false); this is what lets a short
   scalar fit the measured 68 width.
8. Glass in light: Quick Help's light body. On Linux the glass is drawn as
   the measured composite colour, not as a blur.
9. The root row is named after the hovered expression ("stats.round = 1").

## Tests

- **`YcodeIDECoreTests/DataTipModelTests.swift`** covers:
  - the expression under the pointer, and what shows nothing;
  - the timing constants and the "ease" values;
  - the wait and the fade;
  - every close reason;
  - a missing value, and a keyword checked once;
  - expansion, with the struct row's buttons, `po` and Quick Look's text;
  - the 68 × 48 scalar, below/above placement, the keep region and the
    outline.
- **`YcodeIDEShellTests/ShellDataTipTests.swift`**, with a scripted adapter,
  covers:
  - the fade frame by frame: nothing at +535 ms, the first change at
    +540 ms, 80 % at +646 ms, full at +752 ms;
  - a scroll and an edit closing the tip;
  - a member reached through children;
  - expand and collapse;
  - `po stats` with context `repl`;
  - Escape and typing;
  - `evaluate` with context `hover`;
  - an unknown name, and resume;
  - without `supportsEvaluateForHovers`, only the variables answer.
- **`YcodeUITests/B7DataTipUITests.swift`** (offscreen,
  `.heavyIntegration`):
  - nothing before +540 ms;
  - the outline and the popover at +540 ms;
  - 80 % at +646 ms and full at +752 ms;
  - the popover below the word, one row high;
  - Escape, a member, and a struct with its buttons and `po` in light
    mode;
  - typing, evaluate, and resume;
  - a second test: nothing on a keyword or while the program runs.
  - Shots go to `.build-ide/b7-shots/mac-datatip-*.png`.
- **Linux walk `YCODE_IDE_B7TIPS=<prefix>`**
  (`ycode-ide/ShellDriver+B7DebugTips.swift`): a scalar, a struct and an
  expanded struct, in dark and light. For each, it logs when the tip
  showed and became opaque, the outline's size, the popover's size, and
  whether the popover is below the word.

## Results (after the spec alignment)

### x86 focused

- `DataTipModelTests`: 7 pass.
- `ShellDataTipTests` (2) and `ShellDebugEditingTests` (10): 12 pass.
- B7-DEBUG's `ShellDebugEditingTests.aLogMessageThatStopsLogsThenShowsTheStop`
  failed once in 4 runs; it is not a data-tip test.

### Mac focused

- `B7DataTipUITests`: 2 pass.
- `ShellDataTipTests` and `ShellDebugEditingTests`: 12 pass.
- `DataTipModelTests`: 7 pass.
- The Mac build needed two local, uncommitted fixes in B7-DEBUG-BKPT's
  files; see the report.

### Linux walk

The walk ran on the x86 (SDL through Xwayland), on a 14-line package
paused at `stats.total += doubled`. Shots are in
`<x86 work folder>/shots/tips-*.png`.

- `value` shows "value = 1". Its popover is 68 wide with a 37-point body,
  plus the arrow: 48.
- `stats` shows "stats" with the eye and "i", and expands to "total = 0"
  and "round = 1".
- In every state the popover is below the word, which has a 42 × 20
  dashed outline.
- Moving away closes the tip. Everything works in dark and light.
- Timing, measured from the synthesized move on the loaded host:

  | | Reference | Walk |
  |---|---|---|
  | Shown | +540 ms | +631 to +653 ms |
  | Opaque | +752 ms | +847 to +907 ms |

  The 90–110 ms offset comes from pointer-event delivery and the frame
  timer. The fades themselves took 208–258 ms, against the model's
  212 ms.

### Mac shots

- They are offscreen captures. The coloured rim around them comes from
  capturing the glass offscreen; Ycode does not draw it.
- In the window shot of the expanded struct
  (`mac-datatip-aggregate-light.png`), the top row is cut off: offscreen,
  the popover's window did not grow downward to the new content size.
  The content shot (`-content.png`) shows all three rows with the eye and
  "i". Check this on screen when the owner allows a capture.

## Gaps

- More than 14 rows are clipped, not scrolled, on both IDEs.
- On Linux the tip shows in the focused pane only.
- There is no editing of a value in the tip.
- While a tip is shown, the region between the word and the popover keeps
  it open. A different word in that region (on the line below) does not
  replace the tip until the pointer leaves the region.
- On macOS the outline is a subview of the text view. The reference uses
  a small separate window.
- Walk only: on the x86, the first synthesized pointer moves after
  Product ▸ Run gave the editor no hover until it had received one move.
  The walk warms the hover on blank text first.
