# B7-SIMTEST: an app's unit and UI tests on a Ycode simulator (1.0.0-beta.7)

Goal: run an iOS app's XCTest (and Swift Testing) unit tests and its UI
tests on a Ycode simulator, from `ycrun test` / `ycode test` and from
Product ▸ Test (⌘U) in both IDEs, with per-test results in the test
navigator and the test report, a result bundle, JUnit XML, and a non-zero
status when a test fails.

Clean room: facts come from `specs/ide/testing.md` (updated: "On the Ycode
simulator", "UI tests", Evidence), `specs/ide/schemes.md`, `docs/`,
Ycode's own code, Apple's public XCUIAutomation and UIKit accessibility
documentation (interfaces only), and the open JUnit XML report format.
No Apple automation service is used or studied: UI tests run on Ycode's
own automation.

## What runs where

| Piece | File | What it does |
|---|---|---|
| UI automation | `Sources/YcodeTestAgent/UIAutomation.swift` | In the app, replaces `XCUIApplication`, `XCUIElement` and `XCUIElementQuery`'s public methods with Ycode's: queries over the app's own accessibility tree (UIKit views by kind when the system accessibility layer is not loaded), `tap`, `typeText`, swipes, `exists`, `waitForExistence`, `label`, `value`, … |
| Agent | `Sources/YcodeTestAgent/TestAgent.swift` | Installs the automation for bundles the plan marks `"ui": true`; tracks the running test case so an automation failure is recorded in it |
| Agent build | `SimGuestAgents/build-test-agent.sh` | Builds all agent sources; on Linux with the user's SDK copy (`YCODE_USER_SDK`, `YCODE_LD64`, `YCODE_SWIFT_BIN`) |
| UI bundles without a runner | `Sources/YcodeXcodebuild/UITestsInApp.swift` (+1 line in `XcodePIF.swift`, `TestActions.swift`) | `YCODE_UI_TESTS_IN_APP=1`: UI test targets build as plain test bundles marked `YCODE_UI_TESTS_IN_APP = YES` |
| Staging | `Sources/YcodeXcodebuild/SimTestStaging.swift`, `RemoteTestHost.swift` | The UI bundle's target app, its testing libraries (runner `Frameworks` or the platform's folders); hosted and UI bundles of one app in one launch; local runs (`YCODE_SIM_HOST` empty or `local`) |
| User SDK on Linux | `Sources/YcodeBuild/UserSDKRecipe.swift` (+ `UITestsInApp.userSDKOverrides`, 2 lines in `Xcodebuild.swift`) | `scripts/ycode-ios-build-linux`'s recipe inside ycodebuild: SDKROOT, no signing, arm64, Swift resources, `ld64.lld`, clang runtime; coverage off |
| JUnit | `Sources/YcodeXcodebuild/JUnitReport.swift` (+1 line in `BuildActions.swift`) | `YCODE_JUNIT_PATH=<file>`: JUnit XML after every test action |
| `ycrun test` | `Sources/YcodeSimControl/YcrunTest.swift` (+2 lines in `Ycrun.swift`) | ycodebuild `test` on a host's simulator, `--device`, `--junit`, `--no-build`, the placement options |
| `ycode test` | `Sources/ycode/TestCommand.swift` (+2 lines in `main.swift`) | Runs `ycrun test` next to it |
| Linux IDE ⌘U | `Sources/YcodeIDEShell/ShellSimTest.swift` (+1 line in `WorkspaceShellModel.swift`, +2 in `WorkspaceSession.swift`) | A link destination tests on this machine's simulator, or on ycrun's host of the same address |
| macOS IDE ⌘U | existing `remoteSimulatorForTests` route | The Ycode Simulator destination over ssh; UI bundles now run too |
| Walk | `Sources/ycode-ide/ShellDriver+B7SimTest.swift` (+1 line in `ShellDriver.swift`) | `YCODE_IDE_B7SIMTEST=<prefix>` |
| Sample | `Samples/SimTestSamples/SimCounter` | UIKit app (no SwiftUI macros, so it builds with a user's SDK on Linux), 3 unit tests (one fails on purpose), 1 UI test |

## Decisions

- **UI tests run inside the app they test.** Ycode has no UI automation
  service and does not reproduce Apple's. The UI test bundle is loaded
  into the target app like a hosted bundle; the agent answers the
  XCUIAutomation API in process. This needs no runner app, no second
  process and no simulator input path, and works the same on a remote
  host and on this machine.
- **Accessibility tree by kind.** An app on the Ycode simulator does not
  load the system accessibility layer, so UIKit views answer
  `isAccessibilityElement == false`. The walk treats labels, buttons, text
  fields, switches, sliders, … as elements and takes their labels from
  the view (label text, button title). Elements that set accessibility
  properties themselves keep them.
- **No runner on Linux.** A user's SDK copy may lack the runner app's
  executable; swift-build then refuses the target. The PIF switch avoids
  the runner entirely; the test action still treats the bundle as a UI
  bundle.
- **Linux builds use the user's SDK in ycodebuild itself** (not a wrapper
  script), so `ycrun test`, `ycode test` and the Linux IDE share one path.
  Coverage is off for these builds (no profile runtime for the simulator on
  Linux).
- **Local runs** use the same command as ssh runs, through an outer and an
  inner shell so the simulator is reaped and the output follower ends.

## Limits

- One app launch per run: `terminate` and a second `launch` keep the same
  process; `launchArguments` / `launchEnvironment` are stored, not applied.
- No screenshots, coordinates, system alerts or other apps.
- An automation failure ("no matching element") is recorded without a
  file and line (`<unknown>:0`); the assertion that follows has them.
- Swift Testing tests in a UI bundle run (the agent's Swift Testing path)
  but SimCounter has none.
- The simulator build of the agent is not yet in the release packages
  (Ycode.app ships only the macOS agent): set
  `YCODE_TEST_AGENT_IPHONESIMULATOR` or put it at
  `<ycodebuild's folder>/iphonesimulator/libYcodeTestAgent.dylib`.

## How to run

### Build the agent for the simulator

```
# macOS (Xcode's iOS Simulator SDK):
OUT=.build/debug SimGuestAgents/build-test-agent.sh
# Linux (your own SDK copy; an upstream ld64.lld):
YCODE_USER_SDK=<your SDK copy> YCODE_LD64=<ld64.lld> OUT=.build/debug SimGuestAgents/build-test-agent.sh
```

ycodebuild finds it at `<its folder>/iphonesimulator/libYcodeTestAgent.dylib`
or `YCODE_TEST_AGENT_IPHONESIMULATOR`.

### `ycrun test` / `ycode test`

```
cd Samples/SimTestSamples/SimCounter
ycrun test -project SimCounter.xcodeproj -scheme SimCounter --junit junit.xml
ycrun --host <name> test -scheme SimCounter --device <device> --no-build
ycode test -scheme SimCounter --junit junit.xml          # the same, through ycrun
```

Where it runs follows `ycrun simctl`: this machine on arm64 Linux with
KVM, else the default simulator host (`ycrun remote setup`);
`--local`, `--remote`, `--host` override. On Linux set `YCODE_USER_SDK`
(and `YCODE_LD64` unless an `ld64.lld` is in `/usr/lib/llvm-*/bin`).
`YCODE_SIM_TEST_LAUNCH_TIMEOUT` (900 s) is the time from the simulator's
start to the agent's first report: a cold boot on a busy host needs more.

The contract B7-CI designed against (`docs/beta7/b7-ci.md` §3, branch
`b7-ci`) holds:

```
ycrun test (-project P | -workspace W) -scheme S -destination id=<UDID>
           [-testPlan N] [-only-testing:ID]... [-skip-testing:ID]... [-derivedDataPath DIR]
           [--junit FILE] [--attachments DIR]
```

- `-destination id=<UDID>` (or `name=<device>`) names a device of the
  host; ycodebuild gets Ycode's own destination and the device runs as
  its own type (`--device-type` from its target).
- `--attachments DIR` writes the result bundle to `DIR/<scheme>.xcresult`
  (`<scheme>-2.xcresult` and on when one is there already: ycodebuild,
  like xcodebuild, refuses an existing bundle path).
- Status: 0 every test passed, 1 a build or a test failed, 64 a usage
  error. `ycrun test --help` exits 0.
- Ycode's own: `--device <name|udid>`, `--no-build`
  (test-without-building).

### On a shared simulator host

On a host other people use (the Thor), run every live device inside the
host's device-slot wrapper, one device at a time, with builds in the build
slot (`-j 4`), and use your own build of the simulator: point
`YCODE_SIM_TREE` at a tree with `.build/release/ycode-simd`,
`Translator/build/ycode-airc`, `SimShim/out`, `SimHostLibs/out` and
`SimGuestFrameworks/out` (`docs/THOR-HOST.md` lists the steps; the host
libraries need `specs/simulator/data` next to the tree).

### ycodebuild directly

```
YCODE_SIM_HOST=local|<user@host> YCODE_SIM_DATA=<data> YCODE_SIM_RUNTIME=<RuntimeRoot> \
YCODE_SIM_SIMD=<launcher> YCODE_SIM_DEVICE=<device> YCODE_UI_TESTS_IN_APP=1 YCODE_JUNIT_PATH=junit.xml \
ycodebuild test -project SimCounter.xcodeproj -scheme SimCounter \
  -destination 'platform=iOS Simulator,name=Ycode Simulator,arch=arm64'
```

### The IDEs

- Linux: choose a simulator destination (a paired link host's device) and
  press ⌘U (Ctrl+U). The walk: `YCODE_IDE_B7SIMTEST=<prefix>
  YCODE_IDE_B7SIMTEST_DEST=ycode-link:localhost/<device> ycode-ide
  <project>` on a headless compositor.
- macOS: Settings ▸ Components ▸ Simulator Host, the Ycode Simulator
  destination, ⌘U. Opt-in test: `B7SimTestUITests` (variables in its
  comment).

## Recorded runs

### `ycrun test` on the Thor (arm64 Linux, this machine's simulator)

2026-12-11, the SimCounter sample (three unit tests, one failing on
purpose, one UI test), the user's SDK copy, B7-CI's flags, inside the
host's device slot:

```
ycrun --local test -project SimCounter.xcodeproj -scheme SimCounter \
  -destination id=<device UDID> -derivedDataPath <dd> --no-build \
  --junit junit.xml --attachments att
```

| Step | Time | 1-minute load |
|---|---|---|
| build-for-testing (incremental, build slot) | 4 s | 23.5 |
| `ycrun test`: cold boot, install, launch, 4 tests, stop | 159 s | 29.1 → 32.6 |
| of which the settled home screen | 90 s | |
| of which the app's open (`ylaunch`) | 0.56 s | |

The load was just above 28, so the times are a little high; remeasure on
a quiet host. Status 1 (one failure, on purpose). Results:
testFailsOnPurpose failed at `SimCounterTests.swift:19` ("XCTAssertEqual
failed: ("Count: 0") is not equal to ("Count: 1") - fails as written"),
testIncrement and testStartsAtZero passed, testTapAdd (UI: finds
"Count: 0", taps "Add", reads `staticTexts["count"].label`) passed in
0.78 s. The result bundle went to `att/SimCounter-3.xcresult` (two earlier
runs had left `SimCounter.xcresult` and `-2`).

The JUnit file (`--junit`; paths shortened):

```xml
<?xml version="1.0" encoding="UTF-8"?>
<testsuites name="SimCounter" tests="4" failures="1" errors="0" skipped="0" time="0.788">
  <testsuite name="SimCounterTests" tests="3" failures="1" errors="0" skipped="0" time="0.007" timestamp="…">
    <testcase classname="SimCounterTests.SimCounterTests" name="testFailsOnPurpose" time="0.007">
      <failure message="XCTAssertEqual failed: (&quot;Count: 0&quot;) is not equal to (&quot;Count: 1&quot;) - fails as written" type="Failure"><project>/SimCounterTests/SimCounterTests.swift:19: XCTAssertEqual failed: (&quot;Count: 0&quot;) is not equal to (&quot;Count: 1&quot;) - fails as written</failure>
    </testcase>
    <testcase classname="SimCounterTests.SimCounterTests" name="testIncrement" time="0.000"/>
    <testcase classname="SimCounterTests.SimCounterTests" name="testStartsAtZero" time="0.000"/>
  </testsuite>
  <testsuite name="SimCounterUITests" tests="1" failures="0" errors="0" skipped="0" time="0.781" timestamp="…">
    <testcase classname="SimCounterUITests.SimCounterUITests" name="testTapAdd" time="0.781"/>
  </testsuite>
</testsuites>
```

### ⌘U in the Linux IDE on the Thor (headless walk)

2026-12-11, `YCODE_IDE_B7SIMTEST=<shots>/linux
YCODE_IDE_B7SIMTEST_DEST=ycode-link:localhost/ycode-simtest-2 ycode-ide
SimCounter.xcodeproj` on its own headless compositor, inside the host's
device slot. The destination resolves to this machine
(`YCODE_SIM_HOST=local`, the device's folder, UI tests in the app); Ctrl+U
builds with the user's SDK and runs on the local simulator.

| Step | Time | 1-minute load |
|---|---|---|
| ⌘U to results (build, cold boot, install, 4 tests) | 489 s | 32.4 → 49.1 |
| of which the settled home screen | 146 s | |
| of which the app's open | 0.9 s | |

The load was above 28 for the whole run: remeasure on a quiet host.
Results as the IDE shows them: Test navigator "SimCounter 4 Tests, 1
Failing" (testStartsAtZero, testIncrement, testTapAdd passed;
testFailsOnPurpose failed), the test report "1 failed and 3 passed · Test
plan with 2 test targets" with the failure at `SimCounterTests.swift:19`,
and the Issue navigator with the same message and line. Screenshots
(scratch, not committed): `linux-workspace.png`, `linux-running*.png`,
`linux-test-navigator.png`, `linux-test-report.png`,
`linux-test-report-all.png`, `linux-issues.png`.

### ⌘U in the macOS IDE through the remote link (Mac → Thor)

2026-12-11, `B7SimTestUITests` (offscreen): the session's ⌘U path with
`remoteSimulatorForTests` pointing at the Thor (ssh destination, data
folder, runtime, the launcher inside the host's device slot, device
`ycode-simtest-mac`), ycodebuild building SimCounter with Xcode's
iOS Simulator SDK through the swift-build helper, the app and the agent
copied to the Thor, the tests run there. Passed in 811 s (the Thor's load
went from 93 to 28 during it: remeasure), of which the build on the Mac
and the cold boot of a new device are most. Results: testStartsAtZero,
testIncrement and testTapAdd passed, testFailsOnPurpose failed with the
issue at `SimCounterTests.swift:19`, four outcomes, the JUnit file written
on the Mac. The test report, drawn offscreen
(`macos-test-report-light.png`), reads as on Linux: "1 failed and 3
passed · Test plan with 2 test targets", the failure and its line. (The
dark variant of that offscreen drawing has no window background, so its
text does not show; the light one is the reference.)

Earlier runs on the same day found the problems now fixed: the
simulator's follower `tail` stayed alive after the simulator ended (local
runs now go through two shells), the UI test found no elements (UIKit
views are elements by kind now), `staticTexts["count"].label` read ""
(the agent keeps the identifiers the app sets), and a named device booted
as the default type (now its target's `--device-type`).


## Tests

| Where | What | Result |
|---|---|---|
| Mac | `SimTestTests`, `YcrunTestVerbTests`, `ShellSimTestTests`, `RemoteTestHostTests`, `HostRunCollectorTests`, `TestHostProtocolTests` | pass |
| Mac | `B7SimTestUITests` with the Thor (opt-in, above) | pass |
| Thor (Linux arm64) | the same suites plus the hosted-test ones | 40 tests in 10 suites pass |
| Thor | `ycrun test` and the Linux IDE walk (above) | 4 results each, as expected |

## What's left

- Package the simulator build of the agent
  (`iphonesimulator/libYcodeTestAgent.dylib`) in Ycode.app and the Linux
  tarball, so `ycrun test` needs no `YCODE_TEST_AGENT_IPHONESIMULATOR`.
- SwiftUI test samples on Linux: B7-E2E's stand-in macro plug-in covers
  `#Preview`; this SDK's `@State` expands through `SwiftUIMacros.StateMacro`
  too. Pick both up after B7-E2E is merged.
- B7-SIMAGENT's snapshot model and its `ApplicationAccessibilityEnabled`
  preference (SwiftUI exposes elements with it) could back the in-app
  automation; not merged here.
- An automation failure has no file and line of its own.
- The Linux IDE's toolbar shows no name for a link destination chosen
  from code (the walk sets it directly); the run itself uses it.
- Remeasure the timings on a quiet host (all three runs had a load above 28).
