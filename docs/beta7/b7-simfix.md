# B7-SIMFIX: agent tool fixes from B7-MACROS' live run (1.0.0-beta.7)

Goal: the six problems B7-MACROS' live run found in the agent tools
(B7-SIMAGENT, `docs/beta7/b7-simagent.md`) and in `ycrun test`'s Linux
build (B7-SIMTEST, `docs/beta7/b7-simtest.md`), fixed with a unit test
each and proved live on the Thor.

Clean room: Ycode's own code and docs, the earlier workstreams' live
observations, public UIKit documentation (screens and coordinate spaces).
No reference tools, no Apple simulator.

## Status

DONE, live on the Thor (see "Live"): `tap @eN` and point taps on a
letterboxed SwiftUI app hit its small controls (a 47x32 pt stepper half,
a switch); the SwiftUI sample's unit and UI tests pass through
`ycrun test`.

## §1 Letterboxed apps

An app the system runs in a compatibility size (B7-MACROS' app: a
375x667 pt window on the iPhone Duo's 466x678 pt display) sees a screen
of that size, so the UI agent's frames are in it, while touches go to the
display's points. The display shows the app's screen centred, one point
per point, with black margins (B7-MACROS' screenshots: 45.5 pt left and
right, 5.5 pt top and bottom).

Fix: the host places every snapshot on the display
(`AXSnapshot.placed(onPanelWidth:height:)`, `AXPlacement.swift`): when the
app's screen is smaller than the panel (by more than half a point) every
frame moves by the margins, the snapshot's screen becomes the panel, and
`screen.appFrame` records where the app sits. The text form's header says
`app letterboxed 375x667 at 45.5,5.5`, and a note explains. A frame's
centre is then where a touch lands, and point taps accept any point on the
display. `UIAgentHost.rawSnapshot` uses the HID bridge's current panel (a
foldable's active display), else the device type's screen.

## §2 Accessibility on every launch

`ycrun ui launch` sent the two settings commands itself; `agent launch` on
the control socket did not, and an app launched another way (the run's
`--launch`, `ycrun simctl launch`, a test run) never got them. SwiftUI then
lists empty cells.

Fix, in ycode-simd (`AXAgentChannel.accessibilitySettings`: write
`com.apple.Accessibility ApplicationAccessibilityEnabled int:1`, then
notify `com.apple.accessibility.cache.app.ax` and
`com.apple.accessibility.application.status`, through the device's
settings controller):

- `agent launch` sends them before it relaunches the app; a failure is in
  the reply's `note`.
- The run's own app (`--launch`, a test run's app) gets them right before
  it opens, when the UI agent is staged (`UIAgentHost.beforeAppLaunch`,
  one line in `DeviceSession.runApps`).
- The first agent that says hello in a run sends them too, for the apps
  launched after it.

Found live: the preference must be set shortly before the app starts. A
value written into the stopped device, or queued for the settings agent
at its connection during the boot, was 0 again after the home screen (the
boot resets it), and a running SwiftUI app does not pick up the change:
its elements stay empty until it is relaunched.

`SimAgentClient.launch` no longer sends the commands.

## §3 The launch environment of a relaunch

`agent launch` relaunched the app with only `DYLD_INSERT_LIBRARIES`, so it
lost the run's launch environment, `NSUnbufferedIO=YES` among it, and its
`print` output stayed buffered.

Fix: the relaunch gets the run's launch environment
(`DeviceLayout.appEnvironment`: `--app-env`, the environment overrides,
Gauge's library) with the agent inserted once, and `NSUnbufferedIO=YES`
unless the run sets it (`AXAgentChannel.launchEnvironment`).

## §4 Devices ycrun did not create

`ycrun ui --device X` looked only among the devices of ycrun's host
settings, so a device the launcher or ycode-simd started by itself was
"Invalid device" (B7-MACROS talked to the control socket instead).

Fix (`SimAgentClient.target`, used by `ycrun ui`, `ycrun mcp` and
`ycode mcp`'s tools): after the settings' devices, one host command lists
device folders (a folder with `ycode-device-type` or `ycode-udid`): the
argument as a path, `<data>/devices/<argument>`, and every folder in
`<data>/devices`, matched by path, folder name, the UDID its run recorded
(`ycode-udid`) or the UDID ycode-simd computes from the path. A device
nothing matches gets an error that says where ycrun looked and to pass the
folder (`--device /path/to/device`).

## §5 `scroll-to` at the end

`scroll-to` compared a swipe's settled screen with the previous swipe's
settled screen, which can be from before the content came to rest; and a
first look that settled before the content moved was taken for the end.

Fix: a fresh snapshot before every swipe (also the one the target is
looked for in), and an unchanged screen after a swipe is looked at once
more after a quiet period before it counts as the end.

## §6 The SDK macros in `ycrun test`'s Linux build

`ycrun test` builds with the user's SDK copy through ycodebuild's recipe
(`UserSDKRecipe`), which did not load Ycode's plug-in for the SDK macros:
a SwiftUI app with `@State` did not compile.

Fix: the recipe finds the plug-in with the search previews use
(`UserSDKRecipe.macroPlugin`: `YCODE_SDK_MACROS`, `ycode-sdk-macros` next
to the program, the copy `scripts/ycode-sdk-macros` built into
`${XDG_CACHE_HOME:-~/.cache}/ycode/sdk-macros`; `PreviewIOSToolchain` now
calls it) and adds B7-MACROS' flags to `OTHER_SWIFT_FLAGS`:

```
-load-plugin-executable <bin>/ycode-sdk-macros#SwiftUIMacros,PreviewsMacros,SwiftDataMacros
-load-plugin-executable <bin>/ycode-foundation-macros#FoundationMacros
-Xfrontend -enable-cross-import-overlays
```

(the relay only when it is next to the plug-in; the overlay flag always).
`ycrun test` passes the plug-in it found to ycodebuild
(`YCODE_SDK_MACROS`) and says when there is none.

Sample: `Samples/SimTestSamples/SwiftUICounter`, a SwiftUI app with
`@State`, two unit tests (one makes the view) and one UI test.

## Hooks in shared files

- `Sources/ycode-simd/ExecHost.swift`: the existing `UIAgentHost(...)` line
  passes `settings: { settings.handle($0) }`.
- `Sources/ycode-simd/DeviceSession.swift`: one line before the run's app
  opens, `UIAgentHost.current?.beforeAppLaunch()`.

## Tests

Unit tests, one or more per fix (Mac, `swift build --build-tests`, then
`swift test --skip-build --filter …`):

- `AXSimFixTests` (`Tests/YcodeSimFeaturesTests/AXSnapshotTests.swift`):
  `aLetterboxedAppIsPlacedOnThePanel`,
  `tapsOnALetterboxedAppHitSmallControlsAndAnyPanelPoint` (§1);
  `accessibilityIsTurnedOnWithTheSettingsCommands` (§2);
  `agentLaunchesKeepTheRunsEnvironment` (§3);
  `scrollToWaitsForContentThatMovesLate`,
  `scrollToStopsAtTheEndAndReadsFreshBeforeEachSwipe` (§5).
- `SimAgentTests`: `launchLeavesAccessibilityToTheDevice` (§2),
  `deviceFoldersTheSettingsDoNotListAreFound`,
  `anUnknownDeviceIsExplained` (§4).
- `SimTestTests.userSDKBuildsLoadTheSDKMacroPlugIns` (§6, a plug-in path
  with a space) and `IOSToolchainTests.theSDKMacroPluginIsPassedWhenFound`
  (previews still find the plug-in).

Module suites run on the Mac, all passing: YcodeSimControlTests,
YcodeSimFeaturesTests, YcodeXcodebuildTests, YcodePreviewsTests,
YcodeMCPTests, YcodeBuildTests. `swiftlint lint --strict` is clean on the
changed files. ycode-simd's host code (`UIAgentHost`, `DeviceSession`) is
Linux arm64 only and is covered by the live runs; the Thor's release
builds of ycode-simd, ycrun, ycodebuild and ycode compile all changes.

## Live

The Thor (arm64 Linux), iOS 27.2 runtime, iPhone Duo, every device run
inside the device slot. Load is the 1-minute load average.

A. `ycrun --local test -project SwiftUICounter.xcodeproj -scheme
SwiftUICounter --device <created device>` (the sample of §6):

| Run | ycode-simd | Result | Time, load |
|---|---|---|---|
| 1 | §1–§6, offline preference write | build OK (`@State` compiles with the macro flags); 2 unit tests pass; `testTapAdd` fails, no element (the preference was 0 after the boot) | 286 s, 2.4 → 10.0 |
| 2 | + settings queued for the boot | same failure (the settings agent applied it at boot; 0 again later) | 190 s, 2.4 → 3.9 |
| 3 | + accessibility right before the app opens | `** TEST SUCCEEDED **`, 3 tests, 0 failures (JUnit) | 159 s, 3.7 → 9.7 |

Run 3: cold boot, home screen at 30.5 s, the app running at 113.9 s.

B. A device the launcher started by itself
(`ycode-sim.sh --device <data>/devices/<name> --install-app … --launch
io.ycode.samples.SwiftUICounter --app-env NSUnbufferedIO=YES --app-env
YCODE_SAMPLE_TAG=…`, never created through ycrun), the agent tools through
`ycrun ui --device`. Run 2 (the final ycode-simd), agent connected after
75 s, load 16.3, then 14–16 during the steps:

- §4: `--device <name>`, `--device <folder path>`, `--device <UDID>` all
  list the app; `--device ghost` fails with the explanation.
- §1: the snapshot's header is `466x678 pt · … · app letterboxed 375x667
  at 45.5,5.5`, frames are the display's (window `@45.5,5.5 375x667`).
  `tap Add` → Count: 1; `tap --id Increment` taps the 47x32 pt stepper half
  at (361, 301.8) → Count: 2; `tap 369 354` hits the "Show details" switch
  → "Details are visible" appears. `tap 440 600` (past the app's 375 pt
  width, inside the display) is accepted; `tap 470 600` is refused
  (outside the 466x678 pt screen). Each tap about 0.9 s.
- §2: the run's app lists its SwiftUI elements from the start (16
  elements: stepper, switch); `ycode-simd: ui agent: application
  accessibility on` is logged before the app's agent connects.
- §5: `scroll-to --label "Details are visible"` finds it after 0 swipes.
  Run 1 (before the accessibility fix, empty cells) showed the end
  detection: "reached the end scrolling down" after 2.2 s instead of
  swiping on.
- §3: `agent launch` on the control socket relaunches the app (7.6 s);
  `logs` shows `SwiftUICounter started, YCODE_SAMPLE_TAG=…` and
  `added: Count: 1` from the relaunched process at once (unbuffered), so
  it kept the run's environment.

A relaunched SwiftUI app lists its cells but not yet the stepper in its
first snapshot (13 elements, then 16 after the next change); the elements
SwiftUI builds lazily appear on the next update.

Screenshots (not committed): the launched app, the app after the taps
(Count: 2, switch on, details visible), the relaunched app.

## Evidence

Level 1 (Ycode's own code and docs) and level 3 (Ycode's simulator,
black box: B7-MACROS' screenshots and this run's) for every claim.
