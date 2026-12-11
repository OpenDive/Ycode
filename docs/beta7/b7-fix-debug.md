# Beta 7: B7-FIX-DEBUG (the debugger's fix round)

The fix round after B7-DEBUG for 1.0.0-beta.7. It closes the gaps that
B7-DEBUG listed (`b7-debug.md`, Candidates), on both IDEs.

Clean room: written from these sources:
- `specs/ide/workflows-observed.md` §7 and §8;
- `specs/ide/popovers.md` §4.2 (the overlay scroller);
- `specs/xcodebuild/build-actions.md` and `specs/ide/build-pif.md`
  (swift-build's messages);
- the beta 7 notes in `docs/beta7/`;
- Ycode's own code and OpenViews round 3 (`b7-openviews.md` §2.5).

## Items

| Item | Result | Measured (both IDEs) | Constant |
|---|---|---|---|
| P-125 Breakpoint "+" opens upward | Fixed (Linux; macOS was already done) | Linux: above its button, 24-pt rows (§8: 24) | `DebugMenuLook.breakpointAddRowHeight` |
| P-129 thread pop-up rows and submenus | Fixed on Linux; partly fixed on macOS | Linux: 22-pt rows (§8: 22), thread icon, chevron, the thread's stack as its submenu. macOS: icon, chevron and submenu; rows are 24 pt | `DebugBarTable.threadMenuRowHeight` |
| First data-tip hover after Run | Fixed (it was the walk, not the model) | Linux: shown at +616–624 ms with no warm-up | — |
| Data tips past 14 rows | Fixed | Body 14 rows, then an overlay scroller (§4.2); Linux 101 × 282 for 19 rows | `DataTipLayout.maxVisibleRows`, `DataTipLayout.scrolls(rowCount:)` |
| Linux tips only in the focused pane | Fixed | The tip shows over the pane under the pointer | `ShellDataTips.belongs(to:)` |
| Narrow macOS Debug navigator | Fixed | The title keeps its width; the sparkline hides when it would come closer than 8 pt | `DebugNavigatorLayout.sparklineTrailing` (70), `sparklineTitleGap` (8) |
| OpenViews symbols | Fixed | Gauge's record button uses `record.circle`; the build log's error octagon uses `xmark.octagon.fill`. The debug bar's buttons already use `square.3.layers.3d.down.right`, `circle.hexagongrid` and `location` by name, so they now get OpenViews' artwork | `GaugeTexts.recordSymbol`, `ReportNavigatorModel.errorImageSymbol` |
| swift-build `taskStarted` rows | No change needed (agreed with the coordinator) | `taskStarted` gives the toolbar's activity and the task count, not a log line | — |
| `ReportLogView` | Deleted (no references) | — | — |
| Linux Export… save panel | Not done (candidate) | — | — |

### P-125: menus that open upward

`YcodeIDECore/Debug/DebugMenuLook.swift` is the one table for the
navigator bottom bar's menus on Linux:
- The Breakpoint navigator's "+" opens upward with 24-pt rows (§8). The
  macOS IDE already did this (`UpwardPullDownButton`).
- Every navigator's filter options menu opens upward, as the macOS IDE's
  `NavigatorOptionsButton` does. The Issue navigator's has 22-pt rows (§9).

`ycode-ide/NavigatorBottomBar.swift` uses OpenViews' `menuPlacement(_:)`
and `menuRowHeight(_:)`. `ycode-ide/MenuPlacementShim.swift` gives the
macOS comparison build no-op versions.

### P-129: the thread pop-up

- `DebugBarPathMenus.Item` has `children` and `hasSubmenu`. Each thread
  row has a submenu with its stack ("<i> <name>"). Only the current thread's
  selected frame is checked. A thread whose stack has not been read shows
  "Loading…" (`DebugBarTable.threadStackLoading`).
- `WorkspaceSession+ThreadStacks.swift` reads every thread's stack once per
  stop, up to 64 frames (`DebugBarTable.threadStackLimit`), into
  `threadStacks`. `selectThreadFrame(thread:frame:)` selects the thread,
  then the frame.
- macOS: `DebugBarPathView` gives each thread item an image and a submenu.
  AppKit has no setting for a menu's row height: it is 24 pt on macOS 27 at
  any font or control size (measured by `B7FixDebugUITests`). Rows of
  22 pt would need custom item views (candidate).
- Linux: the thread segment is a menu of thread menus with
  `.menuRowHeight(22)`.

### The first hover after Run

The model lost nothing. Neither hypothesis held: `pointer(over:)` is not
called before the pause, and no word was rejected. A trace of every hover
showed that the first hover arrived with the debugger paused, 26 pt below
the word, on blank text.

The cause is the walk. Product ▸ Run leaves the window's menu bar out
until the pointer moves. The walk read the editor's frame (`minY` 112)
before that move. The move then hid the menu bar and moved the editor up
to `minY` 86. The old warm-up worked only because it moved the pointer
first.

`tipsHover` now moves the pointer off the text, then reads the frame. The
warm-up is gone. Without it, the first hover shows its tip at
+606–624 ms in both walks.

### Data tips past 14 rows

`DataTipLayout.scrolls(rowCount:)` is true past 14 rows, and
`contentHeight(rowCount:)` gives the full height.
- macOS: `DataTipContentController`'s view is a scroll view (a flipped clip
  view, an overlay scroller that hides itself, no background) around
  `DataTipRowsView`. Scrolling inside the tip does not close it; only the
  editor's scrolling does.
- Linux: the rows sit in a `ScrollView` (target "datatip scroll") inside the
  body. A tip on a struct with 18 fields is 101 × 282 and scrolls.

### Linux: the pane under the pointer

On macOS, each text view's presenter shows tips in any pane of the key
window. On Linux, `DataTipLayer` is now on every pane. `ShellDataTips`
remembers the editor (`source`) where the hover started:
- Only that editor shows the tip and drives its frames.
- Another pane's late "nothing under the pointer" does not end the hover.

### Narrow Debug navigator (macOS)

`addSparkline(_:to:after:)` pins the sparkline 70 pt from the row's end.
The priorities are:
- the title's compression resistance (750);
- the 8-pt gap after the title (749);
- the sparkline's 44-pt width (748).

When the row is short, the sparkline narrows, and `GaugeSparklineView`
hides it below 44 pt. The Linux navigator has a fixed width, so it is not
affected. `DebugNavigatorLayout.showsSparkline(rowWidth:titleEnd:)` holds
the shared rule.

## Shared files (small hooks)

- `YcodeIDECore/Session/WorkspaceSession.swift`:
  - added `threadStacks`;
  - cleared it in `clearStopState()`;
  - one `Task { await self.loadThreadStacks() }` at the end of
    `refreshStopState`.
- `YcodeUI/Navigator/NavigatorAreaController.swift`: the call is now
  `addSparkline(s, to: cell, after: label)`.
- `YcodeUI/Window/WorkspaceWindowController+Debugger.swift`:
  `debugArea.onSelectPathThreadFrame`.
- `ycode-ide/EditorPanes.swift`: the pane without focus gets a
  `DataTipLayer` overlay.
- `ycode-ide/NavigatorBottomBar.swift`: `menuPlacement` and
  `menuRowHeight` on its two menus.
- `ycode-ide/TestNavigator.swift`: `ReportLogView` removed.
- `ycode-ide/BuildLogView.swift`: `BuildLogOctagon` draws
  `xmark.octagon.fill`. Its signature is unchanged, so source control's
  navigator, which also uses it, needed no edit.

## Tests

- `YcodeIDECoreTests/B7FixDebugTests` (5):
  - the menus;
  - the thread submenus;
  - long tips;
  - the sparkline rule;
  - swift-build's `taskStarted` adding no log rows.
- `YcodeIDEShellTests/ShellB7FixDebugTests` (3):
  - each thread row opens its stack, and a submenu frame selects thread and
    frame (`LateThreadsAdapter`);
  - a tip belongs to the pane under the pointer;
  - the bottom-bar menus match the macOS IDE.
- `YcodeUITests/B7FixDebugUITests` (4), offscreen:
  - thread rows and submenus, with AppKit's row height;
  - a long tip scrolls to its last row;
  - the narrow navigator (rows 320, 200 and 160 pt wide);
  - the Breakpoint "+" opens upward.
- Linux walk: `YCODE_IDE_B7TIPS=<prefix> YCODE_IDE_B7FIX=1` on a package
  (`ShellDriver+B7FixDebug.swift`). Its `main.swift`, at line 14, is inside
  `report(_:stats:big:)`, where `Big` has 18 fields and a second thread
  sleeps. The walk writes `-bkpt-plus-<look>`, `-first-hover`,
  `-long-<look>`, `-long-scrolled-<look>`, `-threads-<look>`,
  `-thread-submenu-<look>` and `-split`.
- The data-tip walk (`YCODE_IDE_B7TIPS` alone) runs with no warm-up.

## Results

- **Mac focused:**
  - `B7FixDebug|ShellB7FixDebug|B7DataTip|ShellDataTip|ShellB7DebugBar|B7DebugBar`:
    9 + 7 + 11 tests pass (three runs, each with its summary line).
  - The build-log, report, gauge and `SwiftBuildMessageReader` suites:
    17 + 2 + 11 + 39 + 3 tests pass.
- **x86 focused:** the two Linux walks.
  - The data-tip walk runs with no warm-up. In dark and light, the scalar,
    the struct and the expanded struct show at +602–610 ms and are opaque
    at +807–862 ms.
  - The B7-FIX-DEBUG walk:
    - the "+" menu is above its button with 24-pt rows;
    - the first hover shows `value = 1`;
    - the long tip scrolls (19 rows, 101 × 282);
    - the thread rows are 22 pt, and Thread 2's submenu lists its 10 frames;
    - a tip shows in the pane without focus.
- **x86 full suite** (at 187c16e4, with 7fe6651f): 42 runs and 3458 tests.
  - 2 runs failed under load.
  - Failed, then passed alone:
    - the `YcodeSubprocess` tests (`SubprocessTests`,
      `ChildHygieneTests`, `StreamingSubprocessTests`; 28 tests pass
      alone);
    - `ShellLanguageTests.referencesAndCallersFillTheFindNavigator`;
    - `DeviceHubShellTests.aStartedDeviceShowsItsLiveScreenAndTakesTheControls`.
- **Mac full `YcodeUITests`** (at 187c16e4, with 7fe6651f): incomplete.
  - The main run ended with exit 0 and no "Test run with N tests" line.
  - Before it ended:
    - 958 tests passed;
    - 5 failed, all known load failures: `remoteSimulatorSortsWithTheSimulatorsByRuntime`,
      `aDeviceYcrunBootedIsRunningAndShutDownSendsSIGTERMToItsPid`,
      `typingAnOpeningParenthesisAfterATypeShowsItsParameterLists`,
      `anAgentsEditIsAProposalAndTheToolAnswersAfterTheReview` and
      `welcomeOpenClosesWelcomeFirst`;
    - 50 tests and 5 suites were skipped.
  - `OffscreenGuardTests.noWindowOfThisProcessHasBeenOnADisplay` passed.
  - 23 suites never ran, and 11 did not finish.
- **Mac full `YcodeUITests`, second run** (ef90389c, with B7-FIX-WIRING's
  4e6485f7 and a41139fa merged): also incomplete.
  - It ended after about 22 min, with exit 0 and no summary line.
  - Before it ended:
    - 969 tests passed;
    - 4 failed, all known load failures (the first four above);
    - 49 were skipped.
  - `B7FixDebugUITests` and `B7DebugBarUITests` passed in the run.
  - `OffscreenGuardTests` passed.
  - 27 suites never ran, and 7 did not finish, among them
    `B7DataTipUITests` (it passes in the focused run).
- **Mac focused after the full runs** (ef90389c, `--no-parallel`): the
  suites the full runs missed, plus the debugger suites this round touches.
  - `B7DataTipUITests`, `B7DebugBarUITests`, `B7DebugBkptUITests`,
    `B7FixDebugUITests`, `BreakpointEditingTests`, `DebugAuditTests`,
    `DebugSessionEndToEndTests`, `DebuggerChromeTests`,
    `DebuggerDepthTests` and `DebuggerProtocolTests`.
  - 23 tests in 10 suites pass, and the run ends with its summary line.
- **x86 focused at the final state** (ef90389c):
  - `B7FixDebug|ShellB7FixDebug|ShellB7DebugBar|ShellDataTip|B7DebugBar|DataTipModel|SwiftBuildMessageReader|SubprocessTests|ChildHygiene`:
    28 + 7 + 18 + 3 tests pass.
  - B7-FIX-RUNNER is investigating the early end and the
    `SourceEditorController.updateStructureHeader` SIGSEGV seen in another
    branch's run.
- **Lint** (`ycode/scripts/lint.sh`): clean after one trailing-newline fix.

## Candidates

- YcodeBuild: record `taskStarted` as step rows, from its rule info, so
  swbuild builds show the same step rows as xcodebuild's.
- macOS: 22-pt rows in the thread pop-up need custom menu item views.
- OpenViews:
  - A thread's submenu near the window's bottom runs past the window (the
    shot grows to 1400 × 1010) instead of moving up.
  - The debug path's tooltip stays over the open menu.
  - After a menu command, the window's menu bar stays out until the pointer
    moves.
- A frame named "closure #1 in " shows its name cut off in the thread
  submenu, as the adapter reports it.
- Linux data tips first show at +606–640 ms; §8 measured +535–547 ms.
  This is B7-DEBUG-TIPS's timing on the x86 under load.
- The Linux Export… save panel, the project-upgrade sheet (§9) and the
  Linux watch run (L-172).
