# B7-F14-TESTS: tests, issues, membership

Beta 7 fix round 14, the tests workstream: test discovery and results, the
Test navigator and report, the Issue navigator, editor diagnostics and
target membership. Both IDEs share the rules in `YcodeIDECore` and
`YcodeBuild`; each item is one to one on macOS (`YcodeUI`) and Linux
(`YcodeIDEShell` / `ycode-ide`).

## What changed

| Item | Shared rule | macOS | Linux |
|---|---|---|---|
| 1. No false "No such module 'XCTest'" | (no change needed on this base) | A unit-test file is indexed with the test target's settings: its SDK, `<platform>/Developer/Library/Frameworks` and `<platform>/Developer/usr/lib`. Guarded by three tests (below). | The same build server; checked by hand on the Thor (see Readings). |
| 2. Test failures in the Issue navigator and the editor | `TestResultParser` reads xcodebuild's own end-of-run lines (`Test case 'Class.method()' failed on '…' (0.2 seconds)`); `TestResultBundleFailures` reads the messages from the run's result bundle (`xcrun xcresulttool get test-results tests`) when the output has none; `TestFailureFiles` gives them the test file's whole path | The failure is listed under its test target, in its file's row, with the assertion's message, and the editor draws the failed-test band and annotation (P-118 look) on the failing line. | The same (shared session); Linux runs print the runner's own lines, which the parser already read. |
| 3. Test report Insights | `TestReportModel.Summary.ranFor` ("Ran for 1.4 seconds", "Ran for 2 minutes 5 seconds"), `TestReportModel.Card` (ring 72 pt, stroke 8, corner radius 10, padding 16), `destinationRowName` (the host's name already ends with its OS: not added twice) | The header's right side reads "Ran for …"; the Tests title, ring, legend and Devices & Configurations sit in one card (`TestReportView.resultsCard`). | New Insights page (`TestInsightsView`), the same header, card and ring; the report's pages are Insights, Tests, Log. |
| 4. Target membership survives a drag | `ProjectFileOperations.keepMemberships`: a file moved into a synchronized folder another target owns keeps each target it had (an exception-set entry for that target) and gets no other | Project navigator drag (`moveNavigatorRows`). | The same (`WorkspaceShellModel.moveNavigatorRows`). |
| 5. No stale diagnostics | `WorkspaceSession.fileReloadedFromDisk`, `LanguageService.reloaded`: a file read again from disk drops its live issues and the build's issues for it at once, the server checks the new text, and answers for older versions are ignored; a build error fixed by an edit goes once the server has checked the new text (`buildIssuesStillStanding`); test failures stay until the next run | `SourceEditorController.onReloadedFromDisk` → the session. | `WorkspaceShellModel.dropIssuesForReload` → the session. |

## Readings (best evidence)

- Item 1: on this base the build server's arguments for the test file of
  a `ycode new` macOS App with XCTest unit tests are the test target's
  (macOS SDK, `-F …/MacOSX.platform/Developer/Library/Frameworks`, `-I
  …/Developer/usr/lib`), with and without a scheme and destination; the
  same holds for a Multiplatform App with My Mac. sourcekit-lsp, started
  as the window starts it (scheme, My Mac, the app's view and the test
  open), publishes no error for the test file. On the Thor the
  arguments type-check `import XCTest` and `import Testing`. The false
  error was not reproduced; the tests keep it from coming back.
- Item 2: black-box, xcodebuild of the reference toolchain ends a test
  run (output to a pipe) with `Testing started`, `Test suite '<Class>'
  started on '<destination>'` and one `Test case '<Class>.<method>()'
  passed|failed on '<destination>' (<n> seconds)` line per test, and
  prints no `<file>:<line>: error:` line for the failure; the messages
  are in the result bundle. The bundle's path is the line after `Test
  session results, code coverage, and logs:`. `xcresulttool get
  test-results tests` prints JSON by default (it has no `--format`); its
  schema (`--schema`) names `testNodes`, `nodeType` ("Test Case",
  "Failure Message", …) and `sourceLocation` (`filePath`, `lineNumber`).
  The `File.swift:<line>: <message>` form of a failure message's `name`
  is taken from the schema's description and was not read from a real
  bundle: the hosted test runs on this Mac stalled before writing one
  (below), so the bundle step is covered by the parsing tests and not yet
  by a real run.
- Item 2: the failure keeps the P-118 look (red band and diamond) that
  the editor already used for failed tests; it is drawn from the same
  issue as a compile error's annotation.
- Item 3: "Ran for" past a minute and the card's radius and padding are
  Ycode's (HIG grouped content). The Linux report opens on its Tests page
  as before; macOS opens on Insights (unchanged).
- Item 4: a moved folder keeps the old rule (its files keep the targets
  of the folder they came from through exclusions); only files and
  bundles get explicit memberships.

## Tests

| Test | Where | What |
|---|---|---|
| `B7F14TestTargetIndexingTests` (2) | YcodeBuildServerTests (macOS) | the test file's arguments; no error through sourcekit-lsp |
| `B7F14LanguageWindowTests.unitTestFileHasNoModuleErrorInTheWindow` | YcodeUITests (`.heavyIntegration`) | the window's live check of the test file (sourcekit-lsp and `ycode-bsp`; stopped before the test returns) |
| `B7F14TestFailureParsingTests` (4) | YcodeIDECoreTests | summary lines, a runner line then the summary, bundle messages to whole paths, a nested failure with its `sourceLocation` |
| `B7F14TestFailureIssuesTests` (opt-in, `YCODE_B7F14_XCODEBUILD=1`) | YcodeIDECoreTests (macOS) | a real run of a macOS App's unit tests: issue at the line, under the target |
| `ReportModelTests.testSummaryRanForAndDestinationOnce` | YcodeIDECoreTests | Ran for, destination once, ring size |
| `B7F14TestsUITests.insightsCardRingAndDestination` | YcodeUITests | card, 72 × 72 ring inside it, header, one destination row |
| `B7F14MembershipDragTests` (4) | YcodeIDECoreTests | drags into another target's folder, within, out and back, between groups |
| `B7F14MembershipDragShellTests`, `B7F14TestsUITests.dragIntoTheTestsFolderKeepsTheAppMembership` | YcodeIDEShellTests, YcodeUITests | the navigator drag in each IDE |
| `B7F14StaleIssuesShellTests` (3), `B7F14TestsUITests.noBandRemainsAfterARevertOnDisk` | YcodeIDEShellTests, YcodeUITests | error in, reverted on disk: no band, no row; a late answer does not bring it back |
| `B6TextUITests.issueAnnotationsFollowEditsAndDropOnReload` (existing) | YcodeUITests | the editor's own hold on dropped issues: a reload tells observers only when it removed an issue, so no empty pass ends that hold |

## Linux walk

`YCODE_IDE_B7F14TESTS=<prefix>` (`ShellDriver+B7F14Tests.swift`) with a
project or package whose tests include a failing one: Ctrl+U, the Issue
navigator, the failing line, the Insights page.

Recorded on the simulator host (arm64 Linux, headless Weston, debug
build), a package whose `ShapesTests.testRectangle` fails at line 10:

    b7f14tests ran in 2 s: 1 failing; activity finished("Test Failed")
    b7f14tests issues: ShapesTests 1 issue
    b7f14tests failure: …/Tests/ShapesTests/ShapesTests.swift:10 XCTAssertEqual failed: ("6") is not equal to ("5") - area is off
    b7f14tests editor: line 10 error true test true XCTAssertEqual failed: …
    b7f14tests insights: Ran for 1.4 seconds; ring 72×72; card 808×200
    b7f14tests destinations: My Computer | Test Scheme Action

## One-line hooks in shared files

- `ycode/Sources/YcodeUI/Window/WorkspaceWindowController.swift`:
  `e.onReloadedFromDisk = { … self?.session.fileReloadedFromDisk(url.path, text: text) }   // B7-F14 bug 5`
- `ycode/Sources/YcodeIDEShell/WorkspaceShellModel.swift`, first line of
  `dropIssuesForReload`: `session.fileReloadedFromDisk(d.path, text: d.buffer.text)   // B7-F14 bug 5`
- `ycode/Sources/ycode-ide/ShellDriver.swift`: the `YCODE_IDE_B7F14TESTS` case line.

## How to run

    swift build --build-tests --scratch-path <scratch>
    swift test --skip-build --scratch-path <scratch> \
      --filter "B7F14|ReportModelTests|TestResultLinuxTests|TestShellTests"
    # opt-in, runs xcodebuild on a generated macOS App (see below):
    YCODE_B7F14_XCODEBUILD=1 swift test --skip-build --filter B7F14TestFailureIssuesTests

The macOS Insights page as drawn is written by
`B7F14TestsUITests.insightsCardRingAndDestination` to
`ycode/.build-ide/b7f14-shots/mac-insights.png`.

## Hosted test runs on this Mac

A first run of `B7F14TestFailureIssuesTests` ran all of the generated
App's tests, including its UI tests; xcodebuild asked to enable
automation mode and timed out. Later runs of the App's unit tests
(hosted in the App, and with no host) stalled after the test runner
started, so no result bundle was written. The opt-in test now runs only
the unit-test class; it was not run again. A system prompt for
automation mode may still be waiting on the Mac's screen.

## Not done here / candidates

- Bug 1 was not reproduced on this base (see Readings); if it shows
  again, the build server's `--log` names the file and why it had no
  arguments, and `ycode-bsp args <project> <file> --scheme S` prints what
  the editor gets.
- On Linux the build server gives test targets `-plugin-path
  /usr/lib/swift/host/plugins/testing` (an empty `TOOLCHAIN_DIR`); the
  toolchain's own default finds the macros, so nothing fails, but the
  path should come from the toolchain.
- The Linux report still opens a test run on its Tests page (macOS opens
  on Insights).

## Runs

- Mac, focused (fresh `--build-tests`): `B7F14TestsUITests` (3) and
  `B7F14LanguageWindowTests` (1), `B6TextUITests.issueAnnotationsFollowEditsAndDropOnReload`,
  `TestRunEndToEndTests`, `B7F14TestFailureParsingTests` (4),
  `B7F14StaleIssuesShellTests` + `ShellLanguageTests` (12),
  `B7F14MembershipDrag*`, `ReportModelTests`, `NavigatorOperationTests`,
  `B7F14TestTargetIndexingTests`, `TestResultLinuxTests`, `TestShellTests`,
  `TestDiscoveryTests`: all pass.
- Mac, full `YcodeUITests` under the full-suite lock: 1153 tests in 273
  suites; `scripts/test-run-check.py` OK (every run finished, every suite
  ran). 8 tests failed under the load of the full run (motion timing,
  the debugger probe, a remote simulator, onboarding, completion, ycrun
  SIGTERM, agent mode, runtime download); each passes run alone.
  Two earlier full runs ended on SIGPIPE: that was the live-server test
  stopping its server late (fixed above). One ended on another suite's
  120 s main-actor watchdog under load.
- Linux (arm64, scoped to what this branch touches): 35 tests in 10
  suites and 62 tests in 7 suites, all pass; the walk above.
