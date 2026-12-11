# B7-E2E: an iOS app end to end in the Linux IDE, simulator on the same machine (1.0.0-beta.7)

Goal (wave 2, first priority): on an arm64 Linux machine the Linux IDE does
File ▸ New ▸ Project… ▸ iOS ▸ App, then Run (⌘R) with an iOS 27.2 (fallback
27.1) iPhone destination on a **local** Ycode simulator. The app is built
with the user's own SDK copy, signed ad hoc, installed and launched, and its
output appears in the console. Stop works, and a second Run after an edit
rebuilds incrementally. The remote case (`ycrun remote link`) is unchanged.
User guide: [docs/E2E-LINUX.md](../E2E-LINUX.md).

## Status

FIRST LAUNCH OK: 2026-12-11 00:20 EST. New Project ▸ iOS ▸ App in the Linux
IDE on the Thor, Run on this machine's iOS 27.2 iPhone (iPhone Duo): built
with the user's SDK, signed ad hoc, installed, launched (`ylaunch: launched
com.example.E2EApp pid 475`); the app's `print` reached the console.

## Design

One machine is both the IDE host and the simulator host, so the run uses
the simulator's own launcher (`<data>/bin/ycode-sim`, `scripts/ycode-sim.sh`)
directly, without the link service that the remote case pairs with.

| Piece | File | What it does |
|---|---|---|
| Destinations | `YcodeIDEShell/ShellRunIOSLocal.swift` (`ShellLocalSimulator`) | The `ycrun` "local" host (`hosts.json`, or `YCODE_DATA`/`YCODE_SIM_LAUNCHER`/`YCODE_SIM_RUNTIME`) on arm64 Linux with KVM: its iOS devices (one per device type per runtime, plus created devices) as the group **Ycode Simulator (This Computer)**, newest runtime first; identifiers `ycode-local:<device folder>`. An iOS product opens on the newest iPhone. `YCODE_IDE_LOCAL_SIMULATORS=0` hides the group. |
| SDK discovery | `YcodeIDEShell/ShellRunIOS.swift` (`ShellIOSSDK`) | Settings first (`Ycode.ios.userSDK`, `Ycode.ios.linker`), then `YCODE_USER_SDK`/`YCODE_LD64`; checks the platform, the toolchain's `usr/lib/swift` and `libclang_rt.iossim.a`, the linker (setting, env, newest `/usr/lib/llvm-*/bin/ld64.lld`); finds `ycode-swb` and `ycode` (env, else next to the IDE). Each missing piece is one `Problem` with a message saying how to fix it. |
| Build engine | `ShellRunIOS.swift` (`ShellIOSSimulatorEngine`, `ShellIOSBuildPlan`) | Wraps the Linux engine: project or workspace builds and cleans for an iOS Simulator destination run `scripts/ycode-ios-build-linux <project> <scheme> <derived data> [settings]` with the SDK's environment (`ProcessBuild`: build log, issues, activity). Without an SDK the build fails with one issue (the issue navigator) whose text is the `Problem`. Clean removes the scheme's derived data. Everything else goes to the old engine. |
| Signing | `YcodeIDEShell/ShellRunIOSSigning.swift`, `scripts/ycode-ios-build-linux` | B7-SIGNBUILD's contract (merged): the build signs the app itself (the script no longer passes `CODE_SIGNING_ALLOWED=NO`, so swift-build's CodeSign task runs `ycode codesign` through `CodesignHook`, with `get-task-allow` and the simulated entitlements). The run step (`ShellIOSProductSigner`) keeps a signature that verifies, else signs with `YcodeCodeSigner.ProductSigner` (ad hoc on a simulator SDK) and verifies. `ShellIOSSigning.signer` is the one place to change it. |
| Run | `ShellRunIOSLocal.swift` (`ShellIOSRunPlan`, `ShellLocalSimRun`, `WorkspaceShellModel.runOnLocalSimulator`) | Stop the previous run (the device saves), build, sign, copy to `<data>/apps/<App>.app` (rsync), start the launcher (`RemoteSimulator.runCommand` run by `/bin/sh` here: boot or restore, install, launch, `--app-env NSUnbufferedIO=YES`), follow its lines into the activity view and the console (only its progress, the install and launch, and failures: `ShellLocalSimRun.showsInConsole`; the rest stays in its run log), tail the app's stdout and stderr files (`<device>/data/tmp/ycode-app.out`/`.err`) into the console as the target's output, open `ycode-sim-viewer --connect unix:<display socket>`, attach the stub debugger when debugging is on. Stop sends SIGTERM (the launcher saves the device), SIGKILL after the grace period. A run lasts until Stop: the launcher's 25-minute run limit (`YCODE_SIM_TIMEOUT_MS`, made for scripted boots) is set to a week. |
| Settings | `ycode-ide/ShellRunIOSSettings.swift` | Settings ▸ Locations ▸ **iOS Apps** (Linux only): iOS Simulator SDK, Linker, Status. A Linux-only element, in the Settings window's row style (HIG). |
| SDK macros (`#Preview`, `@State`, …) | B7-MACROS's `Tools/ycode-sdk-macros` (merged at 9766db50) | SwiftUI templates use `#Preview`, a macro whose plug-in exists for macOS only. B7-E2E first shipped an empty `#Preview` stand-in (`Tools/ycode-preview-macros`); B7-MACROS replaced it with `ycode-sdk-macros` plus `ycode-foundation-macros`, which the build script loads (`YCODE_SDK_MACROS`, see docs/E2E-LINUX.md), so `@State`, `@Query` and `#Predicate` apps build too. |
| Walk | `ycode-ide/ShellDriver+B7E2E.swift` | `YCODE_IDE_B7E2E=<prefix>` (see below). |

### Hooks in shared files (one line each)

- `YcodeIDEShell/WorkspaceShellModel.swift` (4 lines): the local group in
  the destination groups; the local default destination first; `run()`
  sends a local destination to `runOnLocalSimulator`; `stop()` stops a
  local run.
- `YcodeIDEShell/PackageBuildEngine.swift` (1): `ShellBuildSetup.engine()`
  on Linux wraps its engine in `ShellIOSSimulatorEngine`.
- `ycode-ide/ShellDriver.swift` (2): `"YCODE_IDE_B7E2E"` in the switch list
  and the dispatch line.
- `ycode-ide/SettingsPanesSystem.swift` (1): `IOSSDKSettingsSection()` in
  the Locations pane.
- `Package.swift` (1): `"YcodeSigning"` in `YcodeIDEShell`'s dependencies.

## The walk

`YCODE_IDE_WALK` is the tester's walk, so this one has its own switch, as
the other beta 7 walks do: `YCODE_IDE_B7E2E=<prefix>`. It makes a new iOS
App (the sheet's three steps), shows the destination menu, adds an
`.onAppear { print(…) }` to `ContentView`, runs, waits for the launch and
the first frame (the app's `print` from `onAppear` in the console, then
the device's screen, polled with the launcher's control `screenshot`,
different from before the launch and still for three captures), takes the IDE and device
shots, stops, edits the text, and runs again. The last lines are the timing
table.

## Timings

The Thor is shared: the load (1, 5, 15 minutes, 14 cores) is next to each
run, and a load above 28 makes a timing not representative. Devices run in
device slot 0 (`YCODE_E2E_PRIORITY=1`), builds in the shared build slots
(`ycode-slot -j 4`); the wait for a build slot is logged and taken out
below. iOS 27.2 iPhone (iPhone Duo).

Walk r7, 2026-12-11 03:06–03:15 EST, after merging B7-MACROS (9766db50):
a new project whose `ContentView` has a SwiftUI `@State` (the app prints
`E2EApp: ContentView appeared (1)` from it in both runs). The load stayed
below 8, so these are the representative numbers:

| Step | First run | Second run (after an edit) |
|---|---|---|
| Load at start / at first frame | 7.1 / 5.8 | 5.3 / 5.6 |
| Build (no build-slot wait) | 344.7 s: a new project, and the first build after the merge, which also builds `ycode-sdk-macros` into the cache once | 2.0 s incremental |
| Sign (`ProductSigner`, ad hoc) | 0.1 s | 0.2 s |
| Install (copy into the device) | 0.0 s | 0.1 s |
| Launch (launcher start to `app launch: launched`) | 10.6 s, warm boot from the last save | 12.1 s, warm boot from run 1's Stop |
| Launch to first frame (the app's `onAppear` print) | 34.2 s | 35.7 s |
| Stop to the device saved | 6 s | 6.1 s (total pause 3.9 s) |

The edited text ("Hello from Ycode on Linux") is on the device's screen in
run 2. A cold boot under low load was not measured in r7 (the device had a
save); r5's cold boot at load 50–90 took 656 s.

Walk r5, 2026-12-11 00:35–00:52 EST, a new project (no derived data; the
compiler's module cache from earlier builds was warm):

| Step | First run | Second run (after an edit) |
|---|---|---|
| Load at start / at first frame | 22.6 / 80.7 | 76.8 / 48.5 |
| Build (without the build-slot wait) | 8.3 s (38.4 s, 30.1 s of it waiting) | 3.8 s incremental (124.0 s, 120.2 s of it waiting) |
| Sign (`ProductSigner`, ad hoc) | 0.1 s | 0.3 s |
| Install (copy into the device) | 0.1 s | 0.1 s |
| Launch (launcher start to `app launch: launched`) | 655.7 s, cold boot | 33.0 s, warm boot from the stop's save |
| Launch to first frame (the app's `onAppear` print in the console) | 693.5 s | 36.3 s |
| Stop to the device saved | 7 s (save finished in the background) | 11.6 s (total pause 9.1 s) |

In run 1 the device boots iOS (SpringBoard at 58 s), the launcher holds the
app steps until the home screen has settled (165 s), then installs and
opens the app (about 1 s); the rest of the 656 s was boot work under a load
of 50–90. Run 2 restores the device from the save Stop made, installs the
rebuilt app and opens it: the edited text is on screen 36 s after Run.

Walk r6, 2026-12-11 01:22–01:34 EST, the same project, the IDE on the
shared SDL 3 build (`backend sdl:wayland SDL 3.2.30`): run 1 continued from
r5's last save (warm boot) under a load of 115.6 at Run: build 6 s (126.1 s,
120.2 s of it waiting for a build slot), sign 1.9 s, launch 76.6 s, the
app's view 134.8 s after the launcher started. The stop at a load of 86
could not save the device, so run 2 booted cold: build 3.4 s incremental
(18.5 s, 15.1 s waiting), launch 288.6 s, the app's view at 318.5 s.

Walk r4, 2026-12-11 00:00–00:28 EST (first launch), a project built before
(load 16.5 to 73.3): build 572.6 s, of which about 9.5 min waiting for a
build slot / 2.6 s incremental; launch 560.0 s / 327.2 s, both cold boots,
because under that load the stop could not save the device
(`snapshot: stop: not settled after 15000 ms … 160 threads in the way`).
The device's data stays; only the boot is repeated. See Candidates.

## Proof

Screenshots (copies in the agent scratch folder `2026-12-10-b7-e2e/shots/r5`,
not in the repository; walk r7's in `shots/r7`): the New Project sheet's three steps, the
destination menu with this computer's simulators, the workspace at
1800×1190, the IDE while each run is running (`Running E2EApp on
ycode-b7e2e-iphone`, debug bar, console with `Signed E2EApp.app (Sign to
Run Locally, 1 item)`, the launch steps and `E2EApp: ContentView
appeared`), the device's screen at each first frame (the template's view,
then "Hello from Ycode on Linux" after the edit), and the IDE after each
Stop.

## Tests

- `ShellRunIOSTests` (10): the missing-SDK issue text, Settings over
  `YCODE_USER_SDK` and each piece checked, the build plan, which builds the
  engine takes, Clean, local destinations (newest runtime first), the run
  plan (copy, then the launcher with a week's run limit), following the
  app's output files, the console filter, and the signing lines and
  settings. macOS (Mac, 10 pass) and Linux (Thor, within
  `YcodeIDEShellTests`: 424 passed, the live test skipped).
- `ShellRunIOSLiveTests` (1, gated): `YCODE_E2E_LIVE=1` makes a new iOS
  App with `ycode new`, builds it with the user's SDK through the IDE's
  engine and signs it (Thor: built in 542 s with an empty compiler cache,
  signed ad hoc); `YCODE_E2E_LIVE_RUN=1` also copies it into a device,
  starts the launcher and waits for the launch (Thor: launched 250 s after
  the launcher started, cold boot), then stops the device.

## Breaks found and fixed

| Break | Fix |
|---|---|
| New Project ▸ iOS ▸ App did not build on Linux: `#Preview` needs a plug-in that exists for macOS only | first an empty stand-in; now B7-MACROS's `ycode-sdk-macros`, loaded by the build script |
| No local destinations in the Linux IDE (only link hosts) | `ShellLocalSimulator` group, default destination |
| An iOS Simulator destination built with the package/ycodebuild engine | `ShellIOSSimulatorEngine` runs the build script with the user's SDK |
| A missing SDK had no message in the IDE | one issue with the fix (Settings ▸ Locations ▸ iOS Apps, `YCODE_USER_SDK`) |
| App output reached the console only when the device stopped | the app's stdout/stderr files are followed while it runs |
| A run on the local launcher ended after 25 minutes (`--timeout-ms` default); under heavy load the install alone took longer | the run limit is a week for IDE runs |

## Candidates (for other owners)

- Stop's save under load: `snapshot: stop: not settled after 15000 ms`
  with about 160 guest threads still running, so the next Run boots cold.
  The 15 s settle limit may be short on a loaded host (snapshot owners).
- The issue navigator warns `Signing for "E2EApp" requires a development
  team.` for an iOS Simulator build, which signs to run locally and needs no
  team (signing owners).
- On Linux a process inherits the blocked signals of the thread that
  starts it, and the worker threads of a Swift test runner block SIGTERM
  (`SigBlk fffffffe3bfbea27` in `/proc/<pid>/status`; the main thread
  blocks none). The live test's launcher, started from a test, never got
  its stop and its simulator ran on until killed; the test now starts it
  with no signals blocked. The IDE starts the launcher from its main
  thread and is not affected; other code that starts long-running
  processes from worker threads and stops them with a signal may be
  (IDE shell and build owners).
- `ycode build --engine swift-build` counts an error it does not print
  (`BUILD failed (1 errors, 0 warnings)` and nothing else) when the
  build-description step fails (build owners).
- `ycrun remote setup --local` ignores runtimes that are links in
  `<data>/runtimes` (YcodeSimControl).
- The Linux language service reports `import SwiftUI` as an error in iOS
  projects: sourcekit-lsp does not get the iOS SDK (editor owners).
- The destination menu titles the local group "Simulators"; the group
  title "Ycode Simulator (This Computer)" shows only in the full list.

## Machine notes (for the report, not for users)

- The 27.2 runtime on the Thor was still being copied by another agent
  during the first walks (no `sbin/launchd_sim` yet: the launcher exits 66),
  so walk r2 used the brief's fallback, iOS 27.1. From walk r4 on, 27.2 is
  complete and the runs use it.
- Signing in the build: with `CODE_SIGNING_ALLOWED` left on, the iOS build
  on the Thor fails with `ycode: BUILD failed (1 errors, 0 warnings)` and no
  error text (the error is counted, not printed). The machine's `ycode-swb`
  is beta.4's, older than B7-SIGNBUILD's provisioning answers. The Thor's
  build wrapper for this workstream (`YCODE_IOS_BUILD`, not in the repository)
  passes `CODE_SIGNING_ALLOWED=NO`, and Run signs with `ProductSigner`
  (`Signed E2EApp.app (Sign to Run Locally, 1 item)`). The script in the
  repository does not pass it, as B7-SIGNBUILD's contract asks.
- The shared SDL3 build in the data volume first needed glibc 2.43 and did
  not load on the Thor (Ubuntu 24.04, glibc 2.39); neither do the SDL builds
  in the aarch64 release tarballs. Walks r1–r5 used an SDL 3.2 build already
  on the machine. On 2026-12-11 the shared build was replaced with one that
  loads (it needs the `libiconv.so.2` beside it, through `LD_LIBRARY_PATH`);
  the owner's start script and later walks use it.
- Load average during the runs was 70–290 on 14 cores (six other devices
  and builds), so the timings below are not representative; each timing has
  the load next to it.

- The Thor has no `/usr/lib/llvm-*/bin/ld64.lld` (no `lld` package is
  installed, though the 23:40 correction names `/usr/lib/llvm-18/bin/ld64.lld`).
  The run used an upstream LLD 23 binary already on the machine, through a
  link named `ld64.lld` (the flavour comes from the name). Users install
  their distribution's `lld`.
- No `ycode-swb` source build on the Thor (it needs the swift-build package,
  which would be a download). The run used the `ycode-swb` of a beta.4
  aarch64 release already on the machine.
- `ycrun remote setup --local` lists only runtime folders in
  `<data>/runtimes`, not links to them; the 27.1 runtime was added to this
  run's own `hosts.json` by hand.
