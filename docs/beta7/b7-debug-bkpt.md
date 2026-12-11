# B7-DEBUG-BKPT: breakpoint menu, edit popover, Debug navigator

Beta 7, sub-agent of B7-DEBUG. Items P-125, P-126 and P-128 of
`specs/ide/parity-inventory.md`, on both IDEs. The shared model is in
`YcodeIDECore/Debug/BreakpointMenu.swift` and
`YcodeIDECore/Debug/BreakpointEditorLayout.swift`. Both IDEs draw from it.

## P-125 Breakpoint context menu

**What was built**

- `BreakpointMenu` keeps one table of titles, the order, the separators and
  the enabled rules. Its commands' effects are `BreakpointStore` methods:
  `setEnabled`, `delete`, `setShared`, `setName`. `BreakpointRef` names a line,
  symbolic or exception breakpoint.
- The menu has these items, in this order: Edit Breakpoint…, Disable / Enable
  Breakpoints, Disable Other Breakpoints, Disable / Enable Breakpoint
  Location, Delete Breakpoints, Delete Disabled Breakpoints, Share / Unshare
  Breakpoints, Move Breakpoints To ›, Help.
- macOS:
  - The Breakpoint navigator's rows get the menu, for the clicked row or the
    selection that contains it (`NavigatorAreaController.breakpointRowMenu`).
  - The gutter's breakpoint also gets it (`GutterView.onBreakpointMenu`).
  - The window builds the NSMenuItems in `YcodeUI/Debug/BreakpointPopover.swift`.
- Linux:
  - `BreakpointContextMenuItems` is used by both the gutter and the row menu.
  - This removes the old Edit / Disable / Delete / Reveal list. "Reveal in
    Breakpoint Navigator" (L-092) is no longer in the gutter menu, because the
    reference list does not have it. Whether to keep Reveal (P-219) is the
    owner's decision.
- The "+" menu shows the same six kinds on both IDEs (`BreakpointAddKind`).
  On Linux, Runtime Issue, Constraint Error and Test Failure are shown but
  disabled. They are hooks of Apple's runtimes.
- Row names are the same on both IDEs (L-239): `BreakpointRowText` gives
  "function  line", or "line N" outside any function, then "line:column" and
  " [condition]".
- Exception breakpoints now have an enabled state
  (`BreakpointStore.disabledExceptionFilters`). Only the enabled filters are
  sent to the adapter (`effectiveExceptionFilters`). The state is saved in
  `ycode-breakpoints.json`.
- Share Breakpoints moves line breakpoints to
  `xcshareddata/xcdebugger/Breakpoints_v2.xcbkptlist` and back. Ycode-only
  extras (name, condition, actions) stay in the per-user
  `ycode-breakpoints.json`, keyed by the proxy uuid of whichever list holds
  the breakpoint.

**Open best-evidence values**

All are in `BreakpointMenu` unless noted.

- `separatorsBefore`: a separator before Disable, Delete, Share and Help. The
  separators were not observed.
- Disable / Enable Breakpoint Location is always disabled. Ycode shows no
  location rows under a breakpoint.
- Move Breakpoints To › lists the workspace (checked, disabled) and
  `userTarget` "User" (disabled). The specs do not describe user-global
  breakpoints.
- Help is disabled.
- Share applies only to line breakpoints, because only they have an
  xcbkptlist encoding (§10.1). The shared path is
  `BreakpointList.sharedFileURL`.
- On macOS, Edit Breakpoint… is disabled for symbolic and exception rows,
  because the macOS popover edits line breakpoints only. On Linux, Edit opens
  the row's editor.

## P-126 Breakpoint edit popover

**What was built**

- Placement: the popover opens below the line, and its arrow sits at the
  gutter tag's tip (`BreakpointEditorLayout.anchor`, `edge = .below`).
  - macOS: `NSPopover` relative to `GutterView.breakpointArrowRect(line:)`,
    with preferred edge maxY on the flipped gutter.
  - Linux: `PopoverPlacement.place(... edge: .below)` from the gutter arrow
    (`DebugGutter.arrowTipX`). A row anchor uses the row's left part.
- Header: a checkbox "Enable Breakpoint in File:12" that turns the breakpoint
  on and off.
- Rows:
  - Name: lldb's naming rule (`BreakpointName`). An invalid edit is refused and
    the field keeps the last good name.
  - Condition.
  - Ignore, with a stepper, "times before stopping".
  - Action: "Add Action", then one row per action with a kind pop-up, "+" and
    "−", and the action's text.
  - Options: "Automatically continue after evaluating actions".
- The name is stored with the breakpoint in `ycode-breakpoints.json`
  (`lineOptions.name`). It is not sent to the adapter.
- Tab goes Ignore → Action → Name → Condition
  (`BreakpointEditorLayout.tabOrder`).
  - macOS: a `nextKeyView` loop, with `KeyLoopButton` / `KeyLoopPopUpButton`
    as stops without Full Keyboard Access.
  - Linux: an `.onKeyPress(.tab)` handler drives a `@FocusState`.
- Closing takes one frame.
  - macOS: `BreakpointPopoverDelegate` turns `animates` off in
    `popoverShouldClose`, and `closeBreakpointEditor()` does the same.
  - Linux: the card is removed with no transition.
- Opening:
  - macOS keeps the system popover animation (P-126: the opening matches).
  - Linux fades in over `openFadeSeconds` (L-170, one-frame appearance).
- The Linux Done button is removed. Escape or a click outside closes the
  popover. `DebugEditingDriver` now presses Escape.
- L-079: a double-click on a breakpoint in the Linux gutter opens the popover
  (`onGutterDoubleClick`), and Super-click still works. The walk below checks
  this.

**Open best-evidence values**

All are in `BreakpointEditorLayout`.

- `initialFocus = .condition`: not observed.
- `bodyWidth = 448`: not measured.
- `openFadeSeconds = 0.15` (Linux): not measured.
- `ignoreRange = 0…999 999`.
- Labels: `rowLabels`, `ignoreSuffix`, `addActionTitle`, `autoContinueTitle`
  and `actionKinds`.

## P-128 Debug navigator

**What was built**

- The process row has two controls at its right, the gauge toggle and the
  "View Process by Thread / Queue" pop-up (`DebugNavigatorLayout.ProcessView`).
  On both IDEs they replace Ycode's earlier pause and stop buttons.
  `DebugNavigatorRows.processRowButtons` on macOS and `DebugProcessControls`
  on Linux.
- Gauge rows are 28 points tall (`gaugeRowHeight`). Each has a sparkline of
  the last `sparklineSamples` samples (`GaugeHistory`, kept by the session's
  gauge sampling). Energy Impact is shown as text with no level bar.
- Frames are compressed (`DebugPresentation.compressedFrames`): the frames
  with debug symbols plus the outermost frame, for example 0, 1, 5, 247. The
  stack is fetched up to `stackTraceLevels = 1000` frames.
  - Frame 0 is selected at each stop.
  - macOS: `NavigatorAreaController.selectTopFrame()`, called once per stop
    from `refreshDebugChrome`.
  - Linux: `noteStop` already selects frame 0.
- All threads now show at the first pause.
  - Why only the stopped thread showed: lldb-dap (LLVM 21, reproduced on
    x86 with a four-thread C program) answers a `threads` request sent right
    after the first `stopped` event with its launch-time list, which has one
    thread. After one `stackTrace` round trip (8–16 ms) it returns all four.
    Ycode asked for the threads first.
  - The fix: `WorkspaceSession.refreshStopState` now asks for the stack
    first, then the threads. After the variables load, it reads the threads
    again and updates if they changed.

**Open best-evidence values**

All are in `DebugNavigatorLayout`.

- `compressedSeparators = false`: the measurement lists no separator rows.
- `gaugeToggleToolTip` ("Hide Gauges" / "Show Gauges"): not observed.
- `sparklineWidth = 44`, `sparklineHeight = 14`: Ycode's values.
- The pop-up's symbol (`list.bullet.indent`) and the toggle's symbol
  (`gauge.with.dots.needle.33percent`, dimmed when the gauges are hidden):
  Ycode's choice.

## Tests

- `YcodeIDECoreTests/B7DebugBkptTests`:
  - the menu table and its order, separators, enabled rules and Move To;
  - title flips (Enable, Unshare);
  - Disable Others, Delete and Delete Disabled, including symbolic indices;
  - the six "+" kinds and their Linux availability;
  - row text;
  - the naming rule;
  - Tab order and the header;
  - the round trip of the name, Share (two files) and disabled exceptions;
  - compressed frames 0, 1, 5, 247;
  - `GaugeHistory`.
- `YcodeIDEShellTests/ShellB7DebugBkptTests`:
  - the row and gutter menus through the model;
  - exception and symbolic rows;
  - the popover's header, enabled state, name and stepper, with the name
    saved;
  - `LateThreadsAdapter`, an adapter that answers like lldb-dap (one thread
    until the stack is asked for): four threads at the first pause, compressed
    frames, frame 0 selected, 28-point gauges with sparklines, the gauge toggle
    and by-queue view.
- `ShellDebugTests`: the stack now has no separator row.
- `YcodeUITests/B7DebugBkptUITests` (offscreen):
  - the gutter and row menus;
  - Disable Others through the menu item;
  - the popover below the line at the arrow;
  - header, name and stepper;
  - the Tab loop through `selectNextKeyView`;
  - closing without animation;
  - the Debug navigator's controls, 28-point rows, frames 100/101/105/347,
    top frame selected, the process-view menu.
- `BreakpointEditingTests` and `NavigatorR34Tests` are updated for the new
  controller and process-row controls.
- Linux walk `YCODE_IDE_B7DEBUGBKPT=<prefix>` (`ShellDriver+B7DebugBkpt.swift`)
  takes these screenshots: gutter menu, popover, row menu, "+" menu, Debug
  navigator at the pause, process-view menu, gauges hidden. It also logs the
  Tab order, the frames until the popover closes, and whether a double-click
  opens it.

## Results

- x86 (Swift 6.4), focused filter
  `B7DebugBkpt|ShellDebug|BreakpointPersistence|BreakpointEditing|DebuggerChrome|DebugMenu|SourceSymbol`:
  47 tests pass.
- Linux walk on the x86 desktop (Xwayland, the x11-only SDL copy), on a
  package that starts three worker threads, with breakpoints at lines 9
  and 10. It recorded the following:
  - the gutter menu and the row menu are the reference list;
  - the popover's name field is below the anchor, and the arrow is at the
    gutter tag's tip;
  - the header reads "Enable Breakpoint in main.swift:9";
  - the Name field and the stepper work (`loop_end`, Ignore 1);
  - Tab goes ignore → Add Action → name → condition → ignore;
  - Escape closes the popover after 1 presented frame;
  - a double-click on the breakpoint opens the popover (L-079);
  - the "+" menu has the six kinds;
  - at the first pause: 4 threads, frames "0 main" and "3 _start", frame 0
    selected, five 28-point gauge rows, the process-view menu
    "✓ View Process by Thread" / "View Process by Queue", and the gauge toggle
    hides the gauges.
- The walk found a row-name bug, now fixed. A one-line function above
  top-level code (`func area(_ w: Int) -> Int { w * w }`) named the
  top-level rows "area(_:)  9". `SourceSymbolLocator` now skips a
  declaration whose body opens and closes on its own line.
- macOS: not built or run here, because the capture gate (`capture-running`)
  was on for the whole task. To run:
  `B7DebugBkptUITests|BreakpointEditingTests|NavigatorR34Tests|B7DebugBkptTests`.

## Gaps

- The name is not sent to lldb (`breakpoint name add`). The adapter's
  `setBreakpoints` has no name field.
- Move Breakpoints To › User needs user-global breakpoints, which are not in
  the specs.
- On macOS, Edit Breakpoint… does nothing for symbolic and exception
  breakpoints. Those breakpoints have their own prompts in the "+" menu.
- The NSMenu itself is not captured offscreen. The macOS shots cover the
  popover and the navigators.
