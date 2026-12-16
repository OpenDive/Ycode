# B7-DEBUG: build log, debugger and build-start timing (1.0.0-beta.7)

B7-DEBUG covered P-046, P-122, P-124 to P-130 and P-209 on both IDEs. It was
first built from best evidence. When `specs/ide/workflows-observed.md` landed
(cf28aa7c, 2026-12-03), the work was aligned to its §7, §8, §9 and §12.

Sub-agents in their own worktrees did part of the work. Their notes have the
details, constants and results:

| Notes | Items |
|---|---|
| `b7-debug-log.md` (LOG, then LOG2) | P-122 build log, aligned to §7 |
| `b7-debug-bkpt.md` | P-125, P-126, P-128, first pass |
| `b7-debug-align.md` | P-125 to P-129, aligned to §8 |
| `b7-debug-tips.md` | P-124 data tips, aligned to §8 |
| `b7-debug-gauge.md` | P-130: Linux disassembly editor, Linux Gauge window, watch run |

This file covers the B7-DEBUG items no sub-agent owned, the items that span
several notes, and the open values.

## P-046 Issue navigator (both IDEs)

- **Shared core:** `IssueNavigatorModel+Menu.swift`.
  - The filter-options menu entries: "Additional Filtering" ▸ Deprecation; "Add Filter" ▸ Kind = Build, ≠ Deprecation; Clear Recents.
  - The tag rules.
  - The field's placeholder, built from the tokens.
  - `isEnabled(tag:)`: Clear Recents is disabled while there are no recent tokens (§9).
  - The row icons (`IssueNavigatorRowIcons`).
- **macOS:**
  - The menu is built from `menuEntries`.
  - `IssueRowLook`: the project row shows the Ycode mark, and file rows show their file icon in the Project navigator's tint.
- **Linux:**
  - The same rows (`OutlineRows.issues`: groups first, file rows not bold).
  - The options pull-down (`IssueFilterMenuItems`).
  - The two field toggles: recent files and errors only (`WorkspaceShellModel+IssueNavigator.swift`).
  - Message rows follow the Issue navigator detail preference (default 3 lines, §9's 54-pt rows).
- **§9 values:**
  - No "+": `left: .none`, so the filter takes the "+"'s width (276 pt against 241).
  - The filter's help "Show issues with matching name" (`NavigatorBarSpec.filterHelp`).
  - The toggles' titles and help texts.
- **Not done:** the project-upgrade sheet that opens when "Update to recommended settings" is selected (§9). It is a candidate below.

## P-127 and P-129 (first pass here, then aligned in `b7-debug-align.md`)

- **`DebugBarPathMenus` (core):** the paused path "<process> › Thread <n> › <index> <function>" as three pop-ups on both IDEs.
  - The thread pop-up shows that thread's stack (`WorkspaceSession.selectThread`).
  - The frame pop-up selects the frame.
  - macOS uses `DebugBarPathView`; Linux uses `DebugBarPathMenusView`.
- **`DebugBarExtrasTable` (core):** the buttons after Step Out on both IDEs. Linux gained them (L-165). After §8, View Hierarchy and Memory Graph are enabled and show a note.
- **The Linux variables menu** matches macOS: Print Description, Copy Value, Watch Variable ▸ Write / Read / Read & Write (a watchpoint), Edit Value…, Add Expression…, and Delete Expression on a watch row.
- **`DebugAreaLook` (core):** the pane fill, the stop label's placement, and the console's Metadata Options popover and branch menu on Linux. §8 then replaced the prompt values.

## P-130 Linux gaps

- **Clean Build Folder…** (⇧⌘K) asks first; Clean Build Folder Immediately (⌥⇧⌘K) does not. The text is shared with macOS (`CleanBuildFolderPrompt`). Linux asks through `ShellMenuCoverageState.cleanBuildFolder` and shows an alert in `NavigatorArea`.
- **The disassembly** is shown in the source editor itself (L-171). **The Gauge window** exists on Linux (L-158). See `b7-debug-gauge.md`.
- **The phone-with-watch run (L-172)** is not built: it is not cheap (size L). See `b7-debug-gauge.md`.

## P-209 Build, Run and Test start timing

**Corrected targets (§7).** The reference's first toolbar change comes 46–60 ms after ⌘B, 57 ms after ⌘R and 100–347 ms after ⌘U. Ycode's budgets in `BuildStartTiming` are therefore 100, 100 and 350 ms.

**Cause.** Ycode set the activity only after the work that came before the first suspension:
- **⌘B:** the build start was synchronous. `FallbackEngine.supports` parses the project, and the engine's own start ran on the main actor.
- **⌘R:** Run waited for the executable lookup first. xcodebuild's settings can take seconds.
- **⌘U:** Test waited for test discovery first.

**Fix (both IDEs):**
- `performBuild` sets the activity first, then pauses one frame (`BuildStartTiming.drawPauseNs`, 17 ms) so it is drawn.
- A start that is superseded during that pause does not run (`startGeneration`).
- `FallbackEngine.start` returns at once. The support check and the chosen engine's start run detached, and a cancel that arrives before the inner operation exists is kept (`DeferredCancel`).
- Build and Run set "Build" in the command's own event (macOS `buildProduct` / `runProduct`, Linux `perform(.build)` / `perform(.run)` once the files are saved), so the first change does not wait for the main actor's queue or the executable lookup.
- Test does the same (`WorkspaceSession.noteTestStarting`, macOS `testProduct`, Linux `perform(.test)`). It sets the run's progress before "Test", so the window does not take "Test" for a build. `runTests` then sets both again before discovery. In a full Mac suite, ⌘U's task had waited 65 s in the main actor's queue.

**Measured.** `B7BuildStartUITests` drives the real window, offscreen. Its engine parses the project in `start`, then blocks for 0.4 s, and takes 1.5 s to find the executable. First change on the Mac, with other agents' full suites running at the same time:

| Command | First change |
|---|---|
| ⌘B | 0 ms, also in the process's first window |
| ⌘R | 0 ms |
| ⌘U | 1 ms (4–79 ms, and once 65 s in a full suite, before Test also used the command's event) |

Before the command-event change, ⌘B measured 4–6 ms alone and 507–1317 ms beside other main-actor suites: the build's task waited in the main actor's queue. On the x86, `ShellB7BuildStartTests` gives 0 ms for ⌘B, ⌘R and ⌘U.

**Not measured.** The real key path on macOS: the menu bar's key-equivalent search (`MenuBarDelegate.menuNeedsUpdate` refreshes every menu) runs before `buildProduct`. It belongs to B7-CARRY; see "Lines for others".

## The stop's order (found in the final x86 runs)

Under load, three debugger tests on the x86 failed: the data tip's fade, the
top frame's selection at the first pause, and a log message's stop
annotation. All had one cause. `noteStop` (the stop count, the hit counts
and the annotation) and the "Paused" title came only after the variables,
watches and disassembly had loaded:
- A data tip shown once the variables appeared was closed as a resume
  (`DataTipController` closes on a new stop count).
- The Linux Debug navigator selected the top frame late.

The fix:
- The stop is now recorded with its stack, before the variables are asked
  for (`refreshStopState(record:)`).
- The annotation is redone (`annotateStop`) when the thread list, read
  again after the variables, names the thread differently.

With the fix, the x86 shell suite passes these tests twice in a row (353
tests each run). The macOS debugger suites also pass.

## Open best-evidence values (one constant each)

| Value | Where |
|---|---|
| The draw pause, one 60 Hz frame (17 ms) | `BuildStartTiming.drawPauseNs` |
| The data tip's lookup at +400 ms, its row metrics and its leave grace | `DataTipTiming`, `DataTipLayout`; the "ease" curve against the captured 10 %/90 % points (`b7-debug-tips.md`) |
| Light values §8 does not give (prompt band text, history fill and divider, annotation text, popover field fill) | `b7-debug-align.md` |
| Light build-log values, toggle and pill sizes, the bar fill, "1 error, 0 warnings" | `BuildLogChrome` / `BuildLogMetrics` (`b7-debug-log.md`) |
| Linux Gauge's drawn Record glyph, and `doc.text` for the disassembly's jump-bar symbol | `b7-debug-gauge.md` |
| The pane fill in light (#FFFFFF) | `DebugAreaLook.paneFillLight` |
| The bars' filter height in Ycode's 28-pt bars: 20 pt (§8 gives 24 pt in the reference's taller bars) | `DebugAreaLook.barFilterHeight` |

## Lines for others

**B7-CARRY (hot menu files):**
- The Debug menu while paused (§8): the list is in `b7-debug-align.md`, "Lines for B7-CARRY".
- Optional: Open Developer Tool ▸ "Gauge" (`showGauge:`), described in `b7-debug-gauge.md`.
- P-209: measure the macOS key-equivalent path. `menuNeedsUpdate` filling every menu (`DynamicMenus.fill`, the destination menu model, `loadSchemes`) during ⌘B / ⌘R / ⌘U's key-equivalent search should not do synchronous project work. If it does, defer it to when the menu opens.

**B7-OPENVIEWS (toolkit requests):**
- A `Menu` placement option, so menus can open upward (the breakpoint "+", the Issue filter menu).
- Settable menu row heights (22-pt thread rows).
- Artwork for `record.circle`, `xmark.octagon.fill`, `square.3.layers.3d.down.right`, `circle.hexagongrid` and `location`.
- An API to change a window's title.
- Frames for identifiers set on containers.
- The first synthesized hover after Run is lost.

## Shared-file hooks (small)

| File | Hook |
|---|---|
| `WorkspaceSession.swift` | `selectThread`, `startGeneration`, the build/test start order |
| `WorkspaceSession+DebugUI.swift` | `debugBarPath` from `DebugBarPathMenus` |
| `FallbackEngine.swift` | an asynchronous start |
| `WorkspaceWindowController.swift` | Run's early "Build" |
| `WorkspaceWindowController+Debugger.swift` | the path pop-ups' wiring |
| `WorkspaceWindowController+Product.swift` | the shared clean prompt |
| `DebugAreaController.swift` | the `pathView` |
| `DebugBarExtras.swift` (macOS) | the shared table |
| `NavigatorAreaController.swift` | the issue menu from entries; the issue row looks |
| `SourceEditorController.swift` | the stop label's right edge |
| `WorkspaceShellModel.swift` | `issueFilter`, `syncIssues`, the clean question, Run's early "Build" |
| `WorkspaceShellModel+NavigatorFilter.swift` | the issue toggles |
| `ShellMenuCoverage.swift` | `cleanBuildFolder`, `cleanProductImmediately:` |
| `ShellDebugModel.swift` | `backtraceInEditor`, `consoleMetadata` |
| `OutlineRows.swift`, `NavigatorRows.swift` | the issue rows |
| `NavigatorBarSpec.swift` | the Issues filter help |
| `NavigatorArea.swift` | the line limit; the clean alert |
| `NavigatorBottomBar.swift` | the issue options |
| `EditorArea.swift` | the branch menu |
| `DebugViews.swift` | the path, the extras, the variables menu |
| `DebugEditingDriver.swift` | the new menu titles |
| `ShellDriver.swift` | the walk switches and case lines |
| `TestNavigator.swift` | `BuildLogView` |

The sub-agents' hooks are listed in their own notes.

## Tests

| Item | Tests |
|---|---|
| P-046 | `B7IssueNavigatorShellTests` (4), `B7IssueRowsUITests` |
| P-127, P-129 | `B7DebugBarTests`, `ShellB7DebugBarTests`, `B7DebugBarUITests` |
| P-130 | `ShellB7CleanTests` (plus the gauge notes' `ShellDisassemblyEditorTests`, `ShellGaugeTests`) |
| P-209 | `B7BuildStartUITests`, `ShellB7BuildStartTests` |

The other items' tests are listed in their notes. Older tests were updated to the B7 behaviour:
- `SimulatorSideR37Tests.viewHierarchyAndMemoryGraphShowTheirNote`: §8 gives these buttons actions.
- `B5NavigatorTests`: Reports' untitled "+" (§7).
- `NavigatorContentTests`: a failed report's error image (§7). Linux walk: `YCODE_IDE_B7DEBUG`, which shows the Issue navigator after a failed build, with its token, and the Clean question, in dark and light.

## Final runs (HEAD of b7-debug, 2026-12-03)

- **Full x86 suite:** 41 runs and 3331 tests. The only failures were two Device Hub tests (`aFailedStartSaysWhy`, `aStartedDeviceShowsItsLiveScreenAndTakesTheControls`); both are load flakes outside B7-DEBUG's code.
- **Full Mac `YcodeUITests`:** 1058 tests in 251 suites, with 6 issues in 5 tests (and 1 known issue). The 5 tests are `remoteSimulatorSortsWithTheSimulatorsByRuntime` (the 300 s limit), `aDeviceYcrunBootedIsRunningAndShutDownSendsSIGTERMToItsPid`, `typingAnOpeningParenthesisAfterATypeShowsItsParameterLists`, `anAgentsEditIsAProposalAndTheToolAnswersAfterTheReview` and `welcomeOpenClosesWelcomeFirst`. Each passes alone. The machine was under load: tests took up to 790 s. `OffscreenGuardTests.noWindowOfThisProcessHasBeenOnADisplay` passed.

## Candidates

- The project-upgrade sheet from "Update to recommended settings" (§9).
- `ShellDebugEditingTests.aLogMessageThatStopsLogsThenShowsTheStop` was flaky under parallel load: the annotation was read before it was set. The stop-order fix above addresses it.
- `ShellLanguageTests.referencesAndCallersFillTheFindNavigator` fails under the full x86 suite, also on other branches. Its 15 s language timeout fires while the main actor is crowded. It then indexes `callHierarchy.rows[1]` and crashes the test process, so the rest of `YcodeIDEShellTests` does not run. The test should use `try #require` before indexing. It passes alone.
- `DeviceHubShellTests.aFailedStartSaysWhy` and `DeviceHubLiveShellTests.aStartedDeviceShowsItsLiveScreenAndTakesTheControls` fail now and then under the full x86 suite. They pass alone, and no B7-DEBUG code is involved.
- swift-build `taskStarted` rows in the log.
- The unused `ReportLogView`.
- Linux Export… has no save panel.
- The Linux watch run (L-172).
- Data-tip rows past 14 are clipped.
- On Linux, data tips show in the focused pane only.
- In a narrow Mac Debug navigator, the gauge sparklines overlap the titles.
