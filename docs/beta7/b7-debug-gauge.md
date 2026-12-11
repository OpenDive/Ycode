# B7-DEBUG-GAUGE: Linux disassembly editor, Gauge window, watch run

Beta 7, sub-agent of B7-DEBUG. The remaining Linux gaps of P-130 in
`specs/ide/parity-inventory.md`: L-171 (disassembly), L-158 (Gauge) and
L-172 (phone-with-watch run). L-157 (Clean confirmation) was done in
25b05fbd before this branch.

## L-171 Disassembly in the source editor

**What was built**

- The disassembly is a synthetic, read-only `EditorDocument` that the
  debugger owns (`ShellDebugModel+Disassembly.swift`). The real source
  editor draws it (`ycode-ide/DisassemblyEditor.swift`, `SourcePaneText`),
  so it has the gutter, line numbers, the minimap, the editor font and the
  theme. The old overlay (`DisassemblyView`) is gone; the overlay now holds
  only the memory browser.
- The program counter's line is the debugger's current line
  (`EditorDebugMarks.pcLine`, drawn by the gutter and the line highlight),
  and the caret is put on it and centred when the view appears.
- The jump bar and the tab say "<frame> (disassembly)"
  (`disassemblyJumpPath`, `editorTabDescriptor`). Open As is hidden while it
  shows.
- The source comes back when Always Show Disassembly goes off or a frame
  with source is selected: the document is derived from `showsDisassembly`,
  so no state has to be undone.
- The document's path starts with `ycode-disassembly:` (not absolute, so no
  file has it). It is never in `openDocuments`, so it is never saved
  (`readOnlyReason` also refuses `save()`), watched, sent to the language
  server, or kept in history, recents or the tabs' files. The editor skips
  the language features for it (matches, issues, diamonds, highlights, symbol
  clicks) and the gutter ignores breakpoint clicks on it.
- `DisassemblyPresentation` (YcodeIDECore) is the text and title both IDEs
  use. The macOS `showDisassembly()` now calls it.

## L-158 Gauge window on Linux

**What was built**

- `ShellGaugeModel` (YcodeIDEShell, `@Observable`) wraps the shared
  `GaugeModel` and gives the window everything it shows: the toolbar texts,
  the call tree rows (the heaviest path and the selection's ancestors open),
  the timeline's tracks and range, the Source lines with their heat, the
  inspector's sections, the options, the threads and the search.
- `GaugeWindowView` (`ycode-ide/GaugeWindow.swift`, OpenViews) is a scene of
  its own (`Window(id: "gauge")`):
  - toolbar: Record/Stop, the trace's title and target, the clock (elapsed
    while recording, the length once loaded), the rate and sample count;
  - the track timeline (ruler, CPU, a row per signpost name, Hangs, Frames,
    GPU), drawn with `Canvas` like the macOS `GaugeTimelineView`; a drag
    selects a time range, a click clears it;
  - a bar with the Call Tree / Flame Graph / Source picker, the Call Tree
    options menu (toggles and charges), the threads menu, Find Symbol and the
    status;
  - the call tree (disclosure, Weight, Self Weight, Symbol Name with its
    library), the flame graph (click selects, double-click opens Source) and
    Source (counts, line numbers, heat);
  - the inspector: HEAVIEST STACK, SELECTION, SIGNPOSTS, HANGS, RECORDING.
- Opening a trace: `ShellAppModel.open(path:)` sends a `.gaugetrace` to
  Gauge (command line and File ▸ Open). A file that is not a trace gives the
  notice "Cannot Open" and the window says why.
- Product ▸ Profile (⌘I) and Profile Without Building (⌃⌘I):
  `ShellAppModel.profile(building:)`. On My Computer it builds with the
  Profile action's configuration, records the product with `LinuxRecorder`
  (perf_event_open, or the `libYcodeGaugeAgent.so` LD_PRELOAD sampler beside
  the IDE when perf is not allowed), saves the trace under
  `$XDG_DATA_HOME/ycode/gauge/` and loads it. Stop sends SIGINT to the
  recorded program. Any other destination gives the notice "Gauge cannot
  profile this destination yet" and a console line. The menu items reach it
  through `ShellMenuCoverage.swift`, so no hot menu file changed.

## Shared constants and their evidence

Gauge is Ycode's own window (Xcode has none), so every value is a Ycode
decision. They are now in one table that both IDEs read.

| Constant | Where | Value | Evidence |
|---|---|---|---|
| Window size, minimum | `GaugeLayout.windowWidth/Height`, `minWidth/Height` | 1240×820, 820×560 | the macOS window's values, moved |
| Timeline header, ruler, CPU, row, GPU extra, signpost rows | `GaugeLayout` | 132, 22, 64, 18, 4, 6 | the macOS `GaugeTimelineView`'s values, moved |
| Flame row, flame fills | `GaugeLayout.flameRow`, `flameFill` | 18; app hues 0.04–0.12, libraries 0.55–0.63, kernel grey | the macOS `GaugeFlameView`'s values, moved |
| Recording and failure texts | `GaugeTexts.recording`, `failed` | | the macOS window's texts, moved |
| Toolbar height, timeline max height, inspector width, bar height, search width, thread menu width, outline row, columns, indent, open depth | `GaugeLayout` | 52, 260, 300, 32, 200, 260, 20, 120/90/600, 14, 12 | Ycode decisions matching the macOS window's split positions and outline |
| Disassembly title suffix, fallback, line layout | `DisassemblyPresentation` | " (disassembly)", "Disassembly", two spaces, "    ; " | the macOS IDE's existing text, moved |
| Disassembly reveal wait | `DisassemblyEditorTiming` | 50 tries × 20 ms | Ycode decision (the editor must be measured before it can centre) |

## Open best-evidence values

- The Record glyph on Linux is drawn (`GaugeRecordGlyph`, a ring and a dot)
  because OpenViews' artwork has no `record.circle`. It should use the
  symbol once OpenViews has it (toolkit request).
- The disassembly's jump bar symbol is `doc.text` on Linux, the name
  OpenViews' artwork has for `doc.plaintext` (as `TestShellModel.reportSymbol`).

## Lines for B7-CARRY (hot menu files)

Product ▸ Profile and Profile Without Building already work through
`ShellMenuCoverage.swift`. Optional:

- `CommandTable.swift`, Xcode ▸ Open Developer Tool: an item "Gauge" with
  action `showGauge:`, and in `ShellAppModel.performMenuAction` (or
  `ShellCommands.swift`) `case "showGauge:": showGauge()`. Xcode's own menu
  lists Instruments there; Gauge is Ycode's tool, so this is the owner's
  choice.

## Shared-file hooks

- `YcodeIDEShell/ShellDebugModel.swift`: `disassemblyCache`; `gutterClick`
  ignores the synthetic document; `marks(for:)` gives its PC marks.
- `YcodeIDEShell/WorkspaceShellModel+EditorTabs.swift`: the selected tab's
  title while the disassembly shows.
- `YcodeIDEShell/ShellAppModel.swift`: `gauge`; `open(path:)` sends traces to
  Gauge.
- `YcodeIDEShell/ShellMenuCoverage.swift`: `profileProduct:` and
  `profileWithoutBuilding:`.
- `ycode-ide/EditorPanes.swift`: the focused pane shows `DisassemblyEditor`.
- `ycode-ide/EditorArea.swift`: the jump bar's disassembly path; Open As
  hidden.
- `ycode-ide/SourceEditorView.swift`: no language decorations or symbol
  clicks on the synthetic document.
- `ycode-ide/YcodeIDEApp.swift`: the Gauge `Window` scene; `gaugetrace` in
  `ShellOpenTypes` (File ▸ Open accepts traces).
- `ycode-ide/ShellDriver.swift`: one case line for the walk.
- macOS (compiled by reasoning only; the Mac was not used for builds):
  `YcodeUI/Window/WorkspaceWindowController.swift` (`showDisassembly` uses
  `DisassemblyPresentation`), `YcodeUI/Gauge/GaugeTimelineView.swift`,
  `GaugeFlameView.swift`, `GaugeWindowController.swift` (values from
  `GaugeLayout`/`GaugeTexts`).

## L-172 Phone-with-watch run on Linux: not built

The macOS IDE runs watch apps on Ycode's simulators over ssh
(`WorkspaceWindowController+WatchRun.swift` with the shared
`RemoteWatchRun.swift`, `RemotePairing.swift`, `WatchCompanion.swift`).
The Linux IDE runs on simulator hosts over Ycode's link
(`ShellRemoteRun`, `specs/simulator/sim-link.md` §6), which has no pairing.
What it would take:

1. Link protocol: a `pairs` op (the host's `list-pairs`), and a `run` (or
   `install`) on a watch device that goes through the watch's pairing agent
   (`device-pairing.md` §10.2) with "open" or "install only". Spec
   `sim-link.md` §6 first.
2. Host side: those ops in `SimHostService`, calling the same pairing
   controls the ssh path uses (agent wait, pair connected wait).
3. Linux watchOS build: `scripts/ycode-ios-build-linux` builds only for the
   iPhone simulator. The companion's build must also build the watch target
   for the watchOS simulator (`SDKROOT=watchsimulator`, the user's
   WatchSimulator platform), and that build route is untested on Linux.
4. The IDE: phone-with-watch destinations from the pairs, the companion
   scheme (`WatchCompanion`, shared), the embedded watch app
   (`RemoteSimulator.embeddedWatchApp`, shared), two uploads, phone run then
   watch install/open, the §11.4 "no paired watch" texts, and a second
   device window (`ycode-sim-viewer` for the watch).
5. A live test needs the simulator host (the Thor), with a paired phone and
   watch.

This is a work item of its own (estimate: L), not a small change.

## Tests

- `ShellDisassemblyEditorTests` (new, 2 tests): the synthetic document is
  read-only, has the PC line as caret and mark, titles the tab and jump bar,
  goes away with the setting and is never in the open documents; the shared
  line names the symbol once.
- `ShellGaugeTests` (new, 4 tests): a trace file opens in Gauge (title,
  target, clock, rate, heaviest path, tracks, selection, inspector, Source
  with counts and heat, range, options, threads, search, flame graph); a
  file that is not a trace says so; recording shows the target and the
  clock and Stop calls back; Profile from the menu on a simulator
  destination says Gauge cannot yet.
- x86 (Ubuntu 26.04, Swift 6.4): `ShellDisassemblyEditorTests`,
  `ShellGaugeTests`, `ShellDebugEditingTests`, `ShellDebugTests` and
  `ShellMenusB5Tests`: 33 tests in 5 suites pass (twice).

## Linux walk

`YCODE_IDE_B7DEBUGGAUGE=<prefix>` (`ShellDriver+B7DebugGauge.swift`), with
`YCODE_IDE_DEBUG_LINE` on a package and `YCODE_IDE_GAUGE_TRACE` a trace
recorded with `ycode profile record` from a debug build:

- `1-disassembly`: stopped at a breakpoint, Always Show Disassembly: the
  instructions in the editor, PC line 9 highlighted, "main (disassembly)"
  in the jump bar;
- `2-source-again`: the setting off: main.swift, line 4 the current line;
- `3-gauge-call-tree` … `8-gauge-options-menu`: the Gauge window with the
  call tree, a selected row and the inspector, the flame graph, Source, a
  time range, the options menu;
- `9-profiled` (`YCODE_IDE_GAUGE_PROFILE=1`): Product ▸ Profile on My
  Computer from the menu coverage: built with the Profile action's
  configuration (Release), recorded by the LD_PRELOAD sampler (259 samples),
  saved under `$XDG_DATA_HOME/ycode/gauge/` and shown.

The debugger's editing walk (`YCODE_IDE_DEBUG2`, `DebugEditingDriver`) still
runs to the end on a package with its loop at line 20: Always Show
Disassembly from the Debug menu gives the disassembly in the editor (40
lines), and the memory browser opens.

## Gaps and candidates

- OpenViews has no API for a window title that changes, so the Gauge
  window's title stays "Gauge" (the trace's name is in the toolbar).
  Toolkit request.
- The timeline/content and content/inspector splits are fixed sizes, not
  draggable splitters as on macOS.
- The profiled program's output does not go to the IDE's console on Linux
  (`LinuxRecorder` runs it with its own pipes).
- Profiling an app on a Ycode simulator from Linux (the macOS IDE records
  them with `RemoteProfile`).
- Linux traces show mangled Swift names (`$s9GaugeDemo4workyS2iF`) and
  release builds inline everything into `main`; demangling at record or
  load time is a candidate.
- Source view needs line tables in the trace; a debug build's trace from
  the LD_PRELOAD agent had none.
- L-172 as above.
