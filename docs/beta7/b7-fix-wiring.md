# B7-FIX-WIRING: test runs, menu wiring and small parity items (1.0.0-beta.7)

The beta 7 fix round's wiring workstream. Each item is one commit; both
IDEs change together (the macOS IDE in `Sources/YcodeUI`, the Linux IDE in
`Sources/ycode-ide` and `Sources/YcodeIDEShell`, shared rules in
`Sources/YcodeIDECore`).

## Items

| # | Item | Commit | State |
|---|---|---|---|
| 1 | Test runs end early | `7fe6651f` | Fixed |
| 1b | The other waits on the main thread | `4e6485f7` | Fixed |
| 1c | The UI tests' own waits on the main thread | `a41139fa` | Fixed; full runs still end early (see below) |
| 2 | Linux menu items one to one; the Debug menu while paused; Gauge | `4e23ffd5` | Fixed |
| 3 | P-209: no project work in a key-equivalent search | `ce3d983e` | Fixed |
| 4 | Linux capability library window (P-099, P-107) | `f4b60b80` | Fixed |
| 5 | Build in Active Scheme | `33586c6e` | Fixed |
| 6 | Status bar over the project editor | `c480d66b` | Fixed |
| 7 | Linux driver switches | `c9d10264` | Fixed |
| 8 | `welcomeOpenClosesWelcomeFirst` in full runs | `0543a9e6` | Fixed (see below) |
| 9 | README "Nothing on screen" | `eae345dd` | Done |

### 1 and 1b: waiting for a child process

`Process.waitUntilExit()` runs the calling thread's run loop until the
child ends, and on Darwin the end of the child queues a `CFRunLoopStop`
block on that run loop. On the main thread the block can outlive the wait
and stop the next run of the main run loop: the test runner's own. A full
`YcodeUITests` run then returned with status 0 and without its "Test run
with N tests" line (found by bisecting: the File inspector asked for the
window's repository, which runs git through `Subprocess.run`).

`YcodeSubprocess.ProcessExit` waits on the process's termination handler
with a semaphore instead. It is created before the child starts (a handler
set later can miss a fast child), keeps a handler set earlier, and is never
waited on when the child failed to start. `Subprocess` and
`StreamingSubprocess` use it (item 1); every other call that can run on
the main thread in the IDE modules uses it too (1b: 37 files in
`YcodeBuild`, `YcodeDebug`, `YcodeIDECore`, `YcodeIDEShell`, `YcodeUI`,
`YcodeXcodebuild` and others). Left alone: the command-line tools (`ycode`,
`ycode-simd`, `ycode-sim-viewer`, `YcodeProfiler/CLI.swift`) and
`ShellMenuCoverage`'s call in a detached task.

1c: after 1b the full runs of all three fix workstreams still ended without
their summary line, each about 23 minutes in, while `@MainActor` suites
that compile or run a child and call `waitUntilExit()` from the test were
running (`DebugSessionEndToEndTests`, `DebuggerDepthTests`,
`BreakpointEditingTests`, `WindowChromeR32Tests`). Every `waitUntilExit()`
in `YcodeUITests` now waits through `ProcessExit` too (23 files). The ycrun
launcher's wait in `DeviceHubYcrunTests` has a 30-second limit, so a missing
SIGTERM fails the test instead of blocking the main thread for the
launcher's 300-second sleep.

### Full runs still end early (handed to B7-FIX-RUNNER)

1c did not bring the summary line back: the second full run ended the same
way, about 22 minutes in. The end reproduces in two minutes with
`SourceControlBranchWorkflowTests` and `B7SCMUITests` in one process (3 of 3
runs; either suite alone, or with any of the four other suites running at
the end of the full runs, passes). Under lldb (`CFRunLoopStop` on the main
run loop, `exit`, `CFRunLoopPerformBlock` on the main run loop):

- The process ends through `exit(0)` from `swift_task_asyncMainDrainQueue`,
  after Swift Testing's async main's `CFRunLoopRun` returned.
- That run returned because a block on the main run loop called
  `CFRunLoopStop`. Two such blocks ran: one inside
  `-[NSButtonCell performClick:]`'s event wait in `fileInspectorForSeveralFiles`
  (harmless there), and one in the outer run, during
  `markAsResolvedThenContinue` / `cancelAbortsTheMerge`.
- Both were queued by AppKit's event thread (`_NSEventThread` →
  `PullEventsFromWindowServerOnConnection` → `PushToCGEventQueue` →
  `CFRunLoopPerformBlock`) when an event came from the window server: the
  wake-up for an event wait. When the main thread has already left the
  wait, the block runs in the next run of the main run loop, the outer one.
  No Ycode code calls `CFRunLoopStop`.

A test-side keeper that runs the main run loop in the default mode from the
first run-loop block and runs it again after each stop
(`Tests/CYcodeTestOffscreen/MainLoop.m`, Swift Testing processes only, not
committed) made the repro pass twice with its summary line ("16 tests in 2
suites"), each time after absorbing 4 stops. A version started from a
main-queue block hung: inside a main-queue block the main queue is not
drained. The patch, the lldb logs and the repro are with B7-FIX-RUNNER.

### 2: menus

- Linux performs, enables and checks as macOS validates them
  (`ShellMenuWiring.swift`): Editor ▸ Assistant (always; checked while
  shown), Code Review (for the open file in a repository; checked while
  on), Authors (for a source file in a repository; checked while shown),
  File ▸ Add Package Dependencies… (the first project in the project
  editor with its Add Package sheet; nothing for a package),
  Open Developer Tool ▸ Gauge, Debug ▸ View Debugging ▸ Capture View
  Hierarchy.
- Integrate ▸ Commit… (commit mode) and Product ▸ Scheme ▸ Edit Scheme… /
  Manage Schemes… were already wired on both.
- Ycode ▸ Open Developer Tool ▸ Gauge (`showGauge:`) on both, before Device
  Hub (P-018 option (c), `b7-debug-gauge.md`). macOS brings an open Gauge
  window forward, as Linux's one Gauge window.
- The Debug menu while paused (`workflows-observed.md` §8, the lines in
  `b7-debug-align.md`): "Delete Breakpoint at Current Line" with a
  breakpoint on the caret's line; "Detach from <process>" (the debugged
  product); no Load Symbols…; Induce Device Conditions a disabled item (the
  empty-submenu workaround is gone); Capture View Hierarchy enabled while
  debugging, showing the debug bar's Debug View Hierarchy note (its own
  selector `captureViewHierarchy:`: the debug area's `debugViewHierarchy:`
  takes the bar's button and is in the responder chain while the console
  has focus); StoreKit "Manage Transactions..." and GameKit "Manage Game
  Progress..." with three periods, no separator before Delete Transaction;
  no Memory Graph item.
- `MenuStateRules` (shared): Create Column Breakpoint is disabled with a
  breakpoint on the caret's line; the console's three Copy Row items, Jump
  To Source and Select Last Output are disabled while paused. Applied by
  `MenuBarDelegate.update` (macOS) and `ShellMenuModel.isEnabled` (Linux).

### 3: P-209

AppKit asks every menu to update before it performs a key equivalent.
`MenuBarDelegate.menuNeedsUpdate` now tells that search (a key-down event
with no menu open) from a menu being shown. In the search it sets titles,
conditions and enablement from one `MenuContext` per key press and skips
the fills with no key equivalent of their own that read the disk or a
process list (`DynamicMenus.keylessFills`: Product ▸ Scheme, Destination,
Test Plan; Debug ▸ Simulate Location, Attach to Process; Open Developer
Tool). Those menus get the full update in `menuWillOpen`. The Editor menu
and View ▸ Inspectors, which carry key equivalents, are still filled.

### 4: the capability library on Linux

A `Window` scene in `YcodeIDEApp.swift` (`CapabilityLibraryWindow.swift`):
681 × 504, plain style (no title bar), the content's size, title
"Capabilities". `ProjectEditorView` opens it when its editor's library
opens and closes it when the library closes; closing the window closes the
library.

### 5: Build in Active Scheme

`WorkspaceModel.schemeBuilds` / `setSchemeBuilds` (shared) read and change
the active scheme's Build targets: add the target's `BuildActionEntry`
(Test only for a test bundle, as the scheme editor's "+") or remove it,
write the scheme, and write the autocreated siblings when an autocreated
scheme gets its file. Both project editors' target menus use them;
unchecked and disabled with no active scheme.

### 6: status bar

`ProjectEditorChrome.statusBarShowsPosition` (false) is now read: macOS
clears the position when the project editor opens; the Linux bar leaves
it out while the project editor is shown. The branch stays.

### 7: Linux driver

`YCODE_IDE_TEXTUNDO`, `YCODE_IDE_CHROME5`, `YCODE_IDE_CHROME7` and
`YCODE_IDE_EDITOR_BENCH` were read by `ShellDriver.start` but not in its
`switches`, so a run with only one of them returned first. The B7TIPS line
terminates after its walk. `B7FixWiringShellTests.everyDriverSwitchIsListed`
checks the list against the function body.

### 8: `welcomeOpenClosesWelcomeFirst`

Logs of earlier full runs show two failures. (a) Line 257: after Cancel
Welcome stayed closed. Welcome comes back only when no workspace window is
open, and other tests' workspace windows are open in the same process
(also with its own suite alone). The check is now
`WelcomeWindowController.workspaceWindowIsOpen`, which the test sets.
(b) Line 256: the Open panel had not run after 20 s. The fade's end runs
when the main actor has a turn, and in a full run other suites' tests hold
it; the waits are now 120 s (60 s for the opacity) and end as soon as the
panel runs.

### 9: README

"Nothing on screen" now says what `b7-guard.md` found and fixed.

## Shared-file hooks (other workstreams' files)

| File | Hook |
|---|---|
| `YcodeIDEShell/ShellDebugModel.swift` | `barNote` (Capture View Hierarchy's note) |
| `ycode-ide/DebugBarExtras.swift` | The capture popover also shows for `barNote` |
| `ycode-ide/EditorArea.swift` | No caret position while the project editor is shown |
| `YcodeIDEShell/WorkspaceShellModel.swift`, `YcodeUI/Window/WorkspaceWindowController+MenuBar.swift` | `debuggedProcessName` in the menu context |
| `YcodeUI/Window/WorkspaceWindowController.swift` | Position cleared when the project editor opens |
| `YcodeUI/Window/WelcomeWindowController.swift` | `workspaceWindowIsOpen` |
| Item 1b: 37 files | The `ProcessExit` swap only |

## Tests

- Added: `B7FixWiringUITests` (macOS: menus and the paused Debug menu,
  Gauge, Capture View Hierarchy, P-209's key-equivalent search, Build in
  Active Scheme, the status bar), `B7FixWiringShellTests` (Linux: the same
  menu items, Build in Active Scheme, every driver switch listed); updated
  `MenuBarGoldenTests`, `MenuBarBehaviorTests`, `B7ProjectEditorShellTests`,
  `B5NewProjectUITests`.
- Mac focused: item 1b 17 + 28 + 36 + 48 passed; items 2–9 34 tests in 6
  suites + 22 in 2 + 3 passed; 1c 11 tests in 6 suites passed.
- Mac full `YcodeUITests` (under `lockf`), twice: neither run printed its
  "Test run with" line (see above). Run 1 ended with 1196 of 1270 started
  tests finished, run 2 with 1186 of 1285. Failures in both: 5 tests that
  fail in other workstreams' full runs too (`remoteSimulatorSortsWithTheSimulatorsByRuntime`,
  `onboardingStepsAndRecheck`, `typingAnOpeningParenthesisAfterATypeShowsItsParameterLists`,
  `aDeviceYcrunBootedIsRunningAndShutDownSendsSIGTERMToItsPid`,
  `anAgentsEditIsAProposalAndTheToolAnswersAfterTheReview`). Run 1 also
  had `OffscreenGuardTests.noWindowOfThisProcessHasBeenOnADisplay` (windows
  at alpha 0 on a display, from `CouncilRound5ChromeTests.longWindow` and
  others); run 2 passed it with no window reported. `B7FixWiringUITests`,
  `B5NewProjectUITests` (`welcomeOpenClosesWelcomeFirst`) and the menu
  suites passed in both.
- x86 focused: 1b 111 + 28 + 37 + 47 passed; items 2–9 all passed after the
  two fixes. x86 full: 404 tests in 77 suites, 2 failures
  (`referencesAndCallersFillTheFindNavigator`,
  `aStartedDeviceShowsItsLiveScreenAndTakesTheControls`), which fail the same
  way in B7-DEBUG's and B7-FIX-DEBUG's x86 runs and pass when run alone.
- Lint (`scripts/lint.sh` from the repository root): 0 violations.

## Candidates

- `ShellMenuCoverage.swift`'s `waitUntilExit()` runs in a detached task; the
  command-line tools keep theirs (no run loop of the IDE).
- `DeviceHubYcrunTests.aDeviceYcrunBootedIsRunningAndShutDownSendsSIGTERMToItsPid`:
  in a full run the launcher ends its 300-second sleep without the SIGTERM
  (Shut Down did not reach it), alone it passes.
- Linux: the capability library window was checked by build and model
  tests; no Linux GUI walk was run (x86 kept light).
