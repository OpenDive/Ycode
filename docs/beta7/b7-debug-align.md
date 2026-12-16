# B7-DEBUG-ALIGN: the debugger aligned with `workflows-observed.md` §8

The debugger work for P-125 to P-129 is aligned with the measured spec
`specs/ide/workflows-observed.md` §8 (and the corrections in §12). Where the
spec contradicts the earlier best evidence, the spec wins. Both IDEs read the
same tables in `YcodeIDECore`: the macOS IDE in `Sources/YcodeUI`, the Linux
IDE in `Sources/ycode-ide` and `Sources/YcodeIDEShell`.

## What changed

### P-125: breakpoint menus

- The row menu uses singular titles for one breakpoint and plural titles for
  several. Help is "Breakpoints Navigator Help" and is enabled (it opens
  Ycode's help page).
- "Move Breakpoint To ›" lists "User" (user glyph), then the project (project
  glyph). Ycode keeps no user-global breakpoints, so "User" is disabled.
- The gutter marker has its own shorter menu: Edit Breakpoint…, Disable
  Breakpoint, Disable Other Breakpoints, Delete Breakpoint ┃ Reveal in
  Breakpoints Navigator. Reveal selects the breakpoint's row in the
  Breakpoint navigator. Ycode adds no AutoFill item.
- The "+" menu lists the six kinds in order. Every item is enabled, with no
  separators and no key equivalents.
  - macOS: the menu opens upward (`UpwardPullDownButton`).
  - Linux: the menu still opens below the button. OpenViews' `Menu` has no
    placement option (see Gaps).
- On Linux, Runtime Issue, Constraint Error and Test Failure now add symbolic
  breakpoints on the same hooks as the macOS IDE (`BreakpointAddKind.hookSymbols`).
- The bottom bar's button is named "Create breakpoint". The filter's help is
  "Show breakpoints with matching content".

### P-126: the edit popover

- The popover is 476 × 220. It sits below the line, centred on the gutter
  marker, with the arrow up.
- New elements: the Name hint, "times before stopping", and "Add Action" at
  92 × 22.
- Focus opens in Condition. Tab goes Condition → Ignore (its text selected) →
  Action → Name → Condition.
- Escape closes the popover. The fields are #525252 in dark.

### P-127: the PC line, the annotation and the console

- The PC band is 18 pt: #263D28 in dark, #E5F8E5 in light. It ends at the
  annotation.
- The annotation is shown in full: #305833 with text #E8F9E8 in dark,
  #BCEABC in light. A green "≡" handle (15 × 15) sits at its left.
- While paused, the prompt "(lldb) " sits on a #305833 band with text
  #E8F9E8. This replaces the earlier green rounded field
  (`promptFieldGreenOpacity` and its siblings are removed).
- Commands and their output sit in a history area on #243825, above a 1-pt
  #212121 divider. "Debug session ended with code 9: killed" ends the history:
  the session now writes it when the session ends, after lldb's own lines and
  "Program ended with exit code: 9", not when Stop is chosen.
- The debug bar is 36 pt, #252525 in dark during a session.
- The variables bar's filter and the console bar's filter are 182 × 24, with
  the placeholder "Filter".

### P-128: the Debug navigator

- Gauge rows are 33 pt and frame rows are 22 pt.
- Compressed runs are separated by a 2-pt dotted separator row.
- The last frame is dimmed.
- The process row's controls are named:
  - "Hide Debug Gauges" / "Show Debug Gauges";
  - "View Process by Thread", with help "View process in different ways".
- The filter bar's help is "Show matching content based on filter string".

### P-129: the debug bar

- The buttons follow §8's order, names and help texts: Breakpoints, continue,
  step over, step in, step out, thread gallery, Debug View Hierarchy, Debug
  Memory Graph, Environment Overrides, Simulate Location.
- The path's help is "Choose stack frame (hold Command to show full
  backtrace)". Each item in the thread menu has a thread icon.
- Debug View Hierarchy and Debug Memory Graph are enabled. A click shows a note
  that the capture needs a run on the Ycode simulator.
  `DebugBarExtrasTable.placeholderActions` is empty.
- After the session stops, the bar keeps only Breakpoints, Line/Col, the
  branch and the area toggle. The path is cleared.

## Spec values and their constants

| Spec value (§8) | Constant |
|---|---|
| Row titles, singular / plural / opposite | `BreakpointMenu.titles` |
| Row menu order and separators | `BreakpointMenu.rowCommands`, `.separatorsBefore` |
| Gutter menu order and separator | `BreakpointMenu.gutterCommands`, `.gutterSeparatorsBefore` |
| "Breakpoints Navigator Help", "Reveal in Breakpoints Navigator" | `BreakpointMenu.titles[.help]`, `[.reveal]` |
| Move To: "User" (user glyph), project (project glyph) | `BreakpointMenu.userTarget`, `BreakpointMoveTarget.Glyph` |
| "+" menu: six kinds, all enabled, opens upward | `BreakpointAddKind.allCases`, `.isAvailable`, `.menuOpensUpward` |
| Runtime Issue / Constraint Error / Test Failure hooks | `BreakpointAddKind.hookSymbols` |
| "Create breakpoint"; filter help | `NavigatorBarSpec` (Breakpoints): `.add("Create breakpoint")`, `filterHelp` |
| Debug filter help | `NavigatorBarSpec` (Debug): `filterHelp` |
| Popover 476 × 220 | `BreakpointEditorLayout.popoverWidth`, `.popoverHeight` |
| Below the line, centred on the marker, arrow up | `BreakpointEditorLayout.edge`, `.anchor(markerMidX:lineTop:lineHeight:)` |
| Name hint | `BreakpointEditorLayout.nameHint` |
| "times before stopping" | `BreakpointEditorLayout.ignoreSuffix` |
| Add Action 92 × 22 | `BreakpointEditorLayout.addActionTitle`, `.addActionSize`, `.addActionFill` |
| Name field 345 × 21, Ignore 31 × 24, label gap 5 | `.nameFieldSize`, `.ignoreFieldSize`, `.labelToControl` |
| Fields #525252 | `BreakpointEditorLayout.fieldFillDark` |
| Focus in Condition; Tab order; Ignore selected | `.initialFocus`, `.tabOrder`, `.selectsTextOnTabIn` |
| Escape closes | `BreakpointEditorLayout.closesOnEscape` |
| PC band dark #263D28, light #E5F8E5, 18 pt | `DebugAreaLook.pcBandDark`, `.pcBandLight`, `.pcBandHeight` |
| Annotation dark #305833 / #E8F9E8, light #BCEABC | `DebugAreaLook.stopFillDark`, `.stopTextDark`, `.stopFillLight` |
| Handle 15 × 15, green | `DebugAreaLook.stopHandleSize`, `.stopHandleGreen` |
| Prompt "(lldb) " on #305833, text #E8F9E8 | `DebugAreaLook.prompt`, `.promptBandPaused`, `.promptTextPaused` |
| History #243825, divider 1 pt #212121 | `DebugAreaLook.historyFill`, `.historyDivider`, `.historyDividerWidth` |
| Which rows are history | `DebugAreaLook.historyRows(_:texts:)` |
| "Debug session ended with code 9: killed" | `DebugPresentation.sessionEndedPrefix`, `.sessionEndedLine(code:reason:)` |
| Debug bar 36 pt, #252525 | `DebugAreaLook.debugBarHeight`, `.debugBarFillDark` |
| Bar filters 182 × 24 "Filter" | `DebugAreaLook.barFilterSize`, `.barFilterPlaceholder` |
| Variables bar items | `DebugAreaLook.variablesBarItems` |
| Console bar items | `DebugAreaLook.consoleBarItems` |
| Gauge rows 33 pt | `DebugNavigatorLayout.gaugeRowHeight` |
| Frame rows 22 pt | `DebugNavigatorLayout.frameRowHeight` |
| Dotted separator 2 pt | `DebugNavigatorLayout.compressedSeparators`, `.separatorRowHeight` |
| Last frame dimmed | `DebugNavigatorLayout.dimsLastFrame`, `.isDimmed(index:count:user:)` |
| "Hide Debug Gauges" | `DebugNavigatorLayout.gaugeToggleTitle(shown:)`, `.gaugeToggleSize` |
| "View process in different ways" | `DebugNavigatorLayout.processViewHelp`, `.processViewSize` |
| "No Debug Session" | `DebugNavigatorLayout.noSession` |
| Bar order, names, help texts | `DebugBarTable.items` (`breakpoints`, `continueItem`, `stepOver`, `stepIn`, `stepOut`, then `DebugBarExtrasTable.buttons`) |
| "Deactivate Breakpoints" / "Activate Breakpoints" | `DebugBarTable.breakpointsHelp(active:)` |
| Path help | `DebugBarTable.pathHelp` |
| Thread menu rows 22 pt with a thread icon | `DebugBarTable.threadMenuRowHeight`, `.threadMenuSymbol` |
| View Hierarchy / Memory Graph enabled, with a note | `DebugBarExtrasTable.placeholderActions` (empty), `.captureNote(_:simulatorRun:)` |
| The bar after stopping | `DebugBarTable.StoppedItem`, `.shows(_:debugging:)` |

## Values that are best evidence

§8 does not give these values. They are Ycode's choice until someone
measures them:

| Value | Constant |
|---|---|
| Light prompt band #BCEABC | `promptBandPausedLight` |
| Light prompt text #1F1F1F | `promptTextPausedLight` |
| Light history fill #E5F8E5 | `historyFillLight` |
| Light history divider #D7D7D7 | `historyDividerLight` |
| Light annotation text #1F1F1F | `stopTextLight` |
| Light debug bar | not changed: it keeps the editor's bottom bar |
| Light popover fields #E6E6E6 | `BreakpointEditorLayout.fieldFillLight` |

## Gaps

- **Thread menu row height.** The thread menu's rows cannot be 22 pt.
  - macOS: NSMenu sets its own row heights.
  - Linux: the OpenViews menu row height is fixed. This needs a toolkit
    change in `frameworks/swiftui`.
- **The Linux "+" menu opens below the button.** OpenViews' `Menu` always
  opens below its label. Opening upward needs a placement option in
  `frameworks/swiftui` (`openPopup` in `Controls/Menu.swift`).
- **Missing symbols on Linux.** OpenViews has no artwork for
  `square.3.layers.3d.down.right`, `circle.hexagongrid` and `location`, so the
  debug bar shows "?" for View Hierarchy, Memory Graph and Simulate Location.
- **Thread submenu chevrons.** The thread items have no submenu chevron yet.
- **Other threads.** The other threads are collapsed with no disclosure.
  Ycode fetches frames only for the stopped thread.
- **"User" in Move Breakpoint To.** This item is disabled because Ycode has no
  user-global breakpoints.
- **View Hierarchy and Memory Graph.** Ycode cannot capture these yet. The
  button shows a note instead.

## Lines for B7-CARRY: the Debug menu while paused (§8)

`CommandTable.debugMenu` and the Linux `ShellMenus` need these changes. The
other items already match §8.

1. **The first item.** While paused it reads "Continue" ⌃⌘Y. It is "Pause"
   while running.
2. **Debug ▸ Breakpoints.**
   - With a breakpoint on the current line, the first item reads "Delete
     Breakpoint at Current Line" ⌘\ and the second reads "Disable Breakpoints
     at Current Line".
   - "Create Column Breakpoint" and "Delete Column Breakpoints at Current
     Line" are disabled in this state.
3. **Debug ▸ Console.** In this state, disable these items:
   - Copy Row with Visible Metadata, Copy Row with All Metadata, Copy Row
     without Metadata;
   - Jump To Source;
   - every Hide / Show Similar Items entry;
   - Select Last Output.

   "Clear Console" ⌘K and "Reload Console" ⌥⌘K stay enabled.
4. **Debug ▸ Debug Workflow.** It has these items: "Navigate to Source File
   when Process Pauses", "Synchronize Insertion Point to Program Counter",
   "Always Show Disassembly", "Show Library Info…", "View Memory" ⌃⌥⇧⌘M and
   "Interrupt Debugger Operation" ⌃C. Remove "Load Symbols…": §8 does not
   list it while paused.
5. **Detach.** It reads "Detach from <process>". `<process>` is the debugged
   product's name.
6. **Induce Device Conditions.** It is a disabled item, not an empty submenu.
   This also needs `MenuBarDelegate.alwaysEmptySubmenus` updated.
7. **Debug ▸ View Debugging.**
   - "Capture View Hierarchy" is enabled. It runs the same action as the debug
     bar's Debug View Hierarchy, `debugViewHierarchy:`, which shows
     `DebugBarExtrasTable.captureNote`.
   - "Disable All Environment Overrides" is disabled while no override is
     applied.
   - Rendering ›: the nine items are disabled.
8. **StoreKit and GameKit.**
   - StoreKit ›: "Manage Transactions..." with three periods, then one
     separator, then seven disabled items (Approve Transaction, Decline
     Transaction, Refund Purchase, Resolve Issue, Request Price Increase
     Consent, Edit Subscription, Delete Transaction). Remove the separator
     before "Delete Transaction".
   - GameKit ›: "Manage Game Progress..." with three periods.
9. **Memory Graph.** Do not add a Memory Graph item. It is only a debug-bar
   button.

## Shared-file hooks

Each of these shared files takes one small hook:

| File | Hook |
|---|---|
| `YcodeIDECore/Navigator/NavigatorBarSpec.swift` | `filterHelp`; "Create breakpoint" |
| `YcodeUI/Navigator/NavigatorAreaController.swift` | The "+" is an `UpwardPullDownButton` (`opensUpward`); the filter tooltip comes from `filterHelp`; the "+" accessibility label; separator rows use `DottedSeparatorCell` |
| `YcodeUI/Navigator/NavigatorAreaController+Debug.swift` | Row buttons' accessibility labels from `DebugNavigatorRows.processRowButtonNames` |
| `YcodeUI/Editor/GutterView.swift` | `breakpointArrowRect` uses `anchor(markerMidX:…)` |
| `YcodeUI/Editor/SourceEditorController.swift` | The PC line calls `drawProgramCounterLine(_:annotation:rightEdge:)` |
| `YcodeUI/Debug/BreakpointPopover.swift` | `BreakpointPopoverDelegate` is `@MainActor`. This fixes the Mac build of the parent branch. |
| `ycode-ide/NavigatorBottomBar.swift` | `.accessibilityLabel` and `.help(filterHelp)` |
| `ycode-ide/EditorArea.swift` | The debug bar is #252525 while debugging in dark |
| `YcodeIDEShell/ShellDebugModel+Editing.swift` | `revealBreakpointNavigator()` is internal, not private |
| `YcodeIDECore/Session/WorkspaceSession.swift`, `WorkspaceSession+DebugUI.swift` | `stop()` only marks the kill; `endDebugSession()` writes the killed line last |
| `ycode-ide/ShellDriver.swift` | One switch name and one case line for `YCODE_IDE_B7DEBUGALIGN` |

## Results

### Tests

- **x86 (Swift 6.4)**: focused filter
  `B7DebugBkptTests|ShellB7DebugBkptTests|B7DebugBarTests|ShellB7DebugBarTests|ShellDebugTests|ShellDebugEditingTests|BreakpointEditingTests|NavigatorR34Tests|DebuggerChromeTests|NavigatorBar|DebugMenu|BreakpointPersistence|SourceSymbol|ShellB7`.
  - 60 tests pass (26 in the Shell suites, 34 in the core suites).
  - `ShellDebugEditingTests.aLogMessageThatStopsLogsThenShowsTheStop` failed
    2 runs out of 4 under the parallel filter (the annotation was not set yet
    when it was read). It passed 4 runs out of 4 when run alone. This change
    does not touch the code it tests.
- **Mac (offscreen)**: focused filter
  `B7DebugBkptTests|B7DebugBkptUITests|B7DebugBarTests|B7DebugBarUITests|DebuggerChromeTests|BreakpointEditingTests|NavigatorR34Tests|WindowChromeR32Tests|DebugMenu|DebugArea|NavigatorInspectorR45Tests`.
  - 84 tests pass (49 + 6 + 29).
- `scripts/lint.sh`: 0 violations.

### Linux walk

Run `YCODE_IDE_B7DEBUGALIGN=<prefix>` (`ShellDriver+B7DebugAlign.swift`) on the
x86 desktop (Xwayland). The walk recorded the following:

- The gutter menu is Edit Breakpoint…, Disable Breakpoint, Disable Other
  Breakpoints, Delete Breakpoint, Reveal in Breakpoints Navigator.
- The row menu has the singular titles and "Breakpoints Navigator Help".
  Move Breakpoint To › lists "User", then the project.
- The popover is centred on the marker. Focus opens in Condition. Tab goes
  condition → ignore → Add Action → name → condition. Escape closes it.
- The "+" menu lists the six kinds and opens below the button (see Gaps).
- At the pause:
  - the annotation reads "Thread 1: breakpoint 1.1 (1)";
  - the path is "Walk › Thread 1 › 0 main";
  - gauge rows are 33 pt and frame rows are 22 pt;
  - a 2-pt dotted separator sits before the dimmed last frame;
  - the thread menu rows have the thread icon;
  - "(lldb) p 1 + 1" and "(Int) 2" sit in the history area;
  - the prompt band is shown;
  - Debug View Hierarchy shows its note;
  - the light pass shows the light PC band and prompt band.
- After Stop:
  - the history ends with "Debug session ended with code 9: killed";
  - the Debug navigator shows "No Debug Session", centred;
  - the bar keeps Breakpoints, Line/Col and the area toggle.
