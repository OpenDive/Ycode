# B7-TVOS: tvOS 27.2 on Ycode's simulator

Beta 7 wave 2 (`docs/ROADMAP-1.0.md`, "Beta 7 wave 2"). Clean room: this
workstream reads only `specs/`, `docs/`, public documentation and Ycode's
own code, and learns about the tvOS runtime only from black-box runs of
Ycode's own simulator (its logs and its display stream).

## 1. Scope

- tvOS 27.2 (`tvOS-27.2-24K150`) as a platform of `ycode-simd`: Apple TV
  device types, boot to the home screen, the display through the existing
  display stream (1920 × 1080 by default, 3840 × 2160 as an option).
- Input as a remote: an on-screen remote in the device window (Ycode's own
  drawing), the keyboard (arrows, Return, Escape, Space) and the remote's
  touch surface (swipes as arrow presses, a tap as Select), in both IDEs'
  device views and the Linux viewer; `remote …` on the control socket.
- Listed in `ycrun`, Device Hub and the destination menu (tvOS Simulator
  destinations); a tvOS App template builds and runs.

## 2. Contracts (published by this branch)

### 2.1 Device types (`ycode-simd --device-type`, `DeviceFrameSpec`, the IDE's catalog)

| id | Name | Model | Display (px) | Scale | Default |
|---|---|---|---|---|---|
| `apple-tv-4k-3rd-gen-1080p` | Apple TV 4K (3rd generation) (at 1080p) | AppleTV14,1 | 1920 × 1080 | 1 | yes |
| `apple-tv-4k-3rd-gen` | Apple TV 4K (3rd generation) | AppleTV14,1 | 3840 × 2160 | 2 | |

Family `tv` (`DeviceFamily.tv` in `ycode-simd` and in `YcodeDeviceModel`),
platform `tvOS` (`RuntimePlatform.tvOS`: `SystemVersion.plist`
`ProductName` "Apple TVOS"; Mach-O platform 8, tvOS simulator). Both types
are landscape, square-cornered, and do not rotate. Runtime folder names
start with `tvOS-` (`tvOS-27.2-24K150`).

### 2.2 The remote on the display stream (`YcodeDisplayStream/TVRemote.swift`)

- `DisplayButton` gains **7 menu** (Back), **8 tv** (TV/Home), **9
  playPause**, **10 select**, **11 up**, **12 down**, **13 left**, **14
  right** (display-stream.md §5.3 message 0x84). A TV's hello lists
  `buttons` = `volumeUp, volumeDown, menu, tv, playPause, select, up, down,
  left, right` (no `home`, `lock`, `side`, `action`); viewers send a
  button only when it is listed (an older server closes on an unknown
  value). Hello's `deviceType` is one of the ids of §2.1.
- **Keys on a TV** (viewers): `TVRemote.button(forKeyUsage:)` maps the
  keyboard usages Up/Down/Left/Right arrow, Return and keypad Enter
  (select), Escape (menu) and Space (playPause) to remote buttons, sent
  as button messages; every other key is sent as a key message (typing
  into text fields).
- **Touch surface** (viewers): `TVRemote.SwipeTracker` turns one finger's
  normalized positions (0…1 over the drawn surface) into arrow buttons
  (one per quarter of the surface travelled along the dominant axis) and a
  short, still touch into Select.
- **Host** (`ycode-simd`): `DeviceButtonTable.usage(of:for: .tv)` →
  `TVRemote.table`; keyboard-page pairs go out from the HID bundle's
  keyboard service (`hid-input.md` §7 kind 2), others from its buttons
  service (kind 3). `YCODE_TV_REMOTE_MAP=name=page/usage,…` overrides
  entries (experiments).
- **Control socket**: `remote <button> [hold-ms]`, `remote press <b>…`,
  `remote swipe up|down|left|right [n]`, `remote list`
  (`ycode-simd/TVRemoteCommand.swift`).

## 3. Decisions

- The device-type values are provisional Ycode decisions (public facts and
  the other records' pattern; `TVDeviceTypes.swift` lists them). An
  observation round of the tvOS runtime's device-type files is question
  Q1 (§8).
- Remote → HID: device-hub.md §4.5 gives the reference's keys for a TV
  (arrows move focus, Return selects, Escape goes back). Ycode sends the
  remote's navigation, Select and Back as those keys; TV/Home and
  Play/Pause as consumer usages (hid-input.md §5.5). What the guest does
  with each is recorded in §5.
- The TV window (Ycode-only parts follow the HIG; the frame is Ycode's
  own drawing): the 16:9 picture in a thin dark bezel (24-point band, a
  3-point lighter rim, 14-point corners), no buttons, no rotation. Both
  types show 1920 × 1080 points (4K at scale 2), so they are the same
  size. The on-screen remote is part of the device drawing
  (`DeviceFrameGeometry.remote`, `TVRemoteGeometry`): half the body's
  height, 70 × 200 units, 6 % of the body's height to the right of it,
  centred; Zoom to Fit and the window's width include it. View ▸ Hide
  Remote (macOS), More Actions ▸ Hide Remote (Linux window and hub)
  take it away; shown by default.
- The remote: a click pad (Select in the middle, the ring's quarters the
  arrows; a drag is a swipe through `TVRemote.SwipeTracker`, a still
  press of 0.4 s holds), Back, TV, Play/Pause, Volume + and −. A button
  goes out only when the hello lists it. The capsules: TV · Screenshot ·
  Record │ Back · Play/Pause ┊ ← ↑ ↓ → · Select. Back in the capsules is a
  turning-back arrow (a bare chevron would read as Left beside it).
- Keys on a TV: arrows, Return and keypad Enter, Escape and Space go out
  as the remote's buttons (down and up) when the hello lists them; other
  keys are typed. A TV has no Home, Lock or App Switcher commands; its
  volume is the remote's.

## 4. How to run

Simulator (an arm64 Linux host; `$YCODE_DATA` as in the other specs):

- Boot: `scripts/ycode-sim.sh --device <dev> --runtime-root
  $YCODE_DATA/runtimes/tvOS-27.2-24K150/RuntimeRoot --device-type
  apple-tv-4k-3rd-gen-1080p --display-server 127.0.0.1:<port>`
  (`apple-tv-4k-3rd-gen` for 3840 × 2160). `--list-device-types` lists
  both TVs.
- Remote: `ycode-simd --device <dev> --control remote select` (also `up`,
  `down`, `left`, `right`, `menu`, `tv`, `playPause`, `volumeUp`,
  `volumeDown`; `remote press a b c`, `remote swipe down 3`, `remote
  list`); from a client, `ycrun simctl remote booted <button…>`.
- A tvOS app: `ycode new --template tvos.app --platform tvOS --name
  TVHello --org Ycode <dir>`, then `YCODE_USER_SDK=<your SDK copy>
  YCODE_LD64=<ld64.lld> YCODE_SWB=<ycode-swb> YCODE=<ycode>
  scripts/ycode-tvos-build-linux TVHello/TVHello.xcodeproj TVHello <dd>`
  (the app is `<dd>/Products/Debug-appletvsimulator/TVHello.app`), then
  boot with `--install-app <app> --launch <bundle id>`. The device needs
  `ylaunch`'s tvOS build in `<guest tools>/tvos/ylaunch`
  (`SimShim/guest-tests/build-stage7.sh` builds both on macOS; the
  Flatpak's `build-guest-tools.sh` ships both).
- The Linux IDE: Run on a host's Apple TV row builds with
  `scripts/ycode-tvos-build-linux` (`YCODE_TVOS_BUILD` overrides it).
- Live test: `YCODE_TVOS_LIVE=<booted device folder>
  YCODE_TVOS_SIMD=<ycode-simd> swift test --filter
  TVDeviceTypeTests/liveRemote`.

UI (the TV window and remote):

- macOS offscreen pictures: `YCODE_B7_SHOTS=<dir> swift test --skip-build
  --filter TVWindowTests` (`mac-tv-*.png`).
- Linux IDE walk (stand-in host with two Apple TVs, no simulator):
  `YCODE_IDE_B7TVUI=<prefix> ycode-ide` on a headless compositor; prints
  `tv: ok` or `tv: FAILED …`, pictures `<prefix>-tv-*.png`. With
  `YCODE_IDE_B7TVUI_HOLD=<s>` it prints the stand-in display's socket and
  keeps the TV live, so `ycode-sim-viewer --connect unix:<socket>
  --script …` can photograph the Linux device window with a picture.
- Linux device window without a server: a script with `device-type
  apple-tv-4k-3rd-gen` then `window-shot <png>`.

## 5. Black-box record

Ycode's own simulator, tvOS 27.2 (24K150), 2026-12-11, arm64 Linux host
(14 cores). The 1-minute load is given with each run.

| Run | Type | Load (start/end) | Result |
|---|---|---|---|
| b1 | 1080p | 44.9 / 46.4 (not representative) | Home screen by 180 s; PineBoard crash-looped (below) |
| b2 | 1080p | 3.5 / 11.6 | Home screen (Settings in the dock, focused) in the first picture at 30 s; remote walk |
| b3 | 1080p + app | 5.4 / 4.3 | App install failed: `ylaunch` is an iOS-simulator executable (below) |
| b4 | 1080p + app | 4.1 / 5.7 | TVHello installed and launched (open took 2.2 s); remote walk in the app |
| b5 | 4K | 3.6 / 2.7 | Home screen at 3840 × 2160 in the first picture at 30 s |
| b6 | 1080p + app | 3.4 / 3.1 (3.06) | Final build: TVHello installed and launched; `liveRemote` passed twice. A first try right after the launch failed (every control call after the first answered nothing within 0.15 s); not seen again |

What the guest does with each remote button (b2, b4):

| Button | Sent as | Result |
|---|---|---|
| up/down/left/right | keyboard 7/0x52, 0x51, 0x50, 0x4F | Focus moves (Settings list, the app's buttons) |
| select | keyboard 7/0x28 (Return) | Opens the focused item; presses the focused SwiftUI `Button` |
| menu | keyboard 7/0x29 (Escape) | Back: Accessibility → Settings list; in the app, leaves it. On the home screen it starts the screen saver (IdleScreen; crashes, below) |
| tv | consumer 0x0C/0x40 | Returns to the home screen from Settings |
| playPause | consumer 0x0C/0xCD | Accepted; no visible effect on the app's screen |
| swipe | arrow presses | `swipe down 6` moved six rows (General → Accessibility); `swipe left 1` moved focus one button |

Findings:

1. **PineBoard crash loop (fixed).** Network's segment free list VERIFYs
   that `vm_purgable_control` SET_STATE with the EMPTY state succeeds;
   Ycode answered KERN_INVALID_ARGUMENT, so PineBoard and every process
   using TLS stopped with SIGTRAP. Ycode now accepts SET_STATE EMPTY and
   records it (`YcodeDarwinKernel/TaskLocalTraps.swift`, commit
   "vm_purgable_control accepts SET_STATE EMPTY"); b2–b5: no PineBoard
   crash. This is a kernel change in B7-RT272's area (§7).
2. **`ylaunch` on a TV (fixed).** dyld refuses an iOS-simulator main
   executable in a tvOS process ("built for platform iOS-simulator"), and
   a signed image cannot be retagged; the device now stages
   `tvos/ylaunch` when the guest tools have it.
3. **IdleScreen** (the screen saver) stops with Swift's "Failed to create
   ModelContainer" for `/var/mobile/Library/Application
   Support/com.apple.IdleScreen` (ENOENT). Creating that folder in the
   device's data did not help: the process asks for the literal
   `/var/mobile/...` path, not the device's home, so its home directory
   comes from somewhere other than `HOME` (question Q3). The home screen
   is not affected; the screen stays black until `tv` is pressed.
4. **TVSettings ▸ Video and Audio** stops with an
   `NSInternalInconsistencyException`, "Invalid parameter not satisfying:
   routingContextUID" (MediaPlayer, through TVSettingKit): the audio and
   video route the page asks for has no identifier on Ycode's simulator
   (question Q4). Other Settings pages open.
5. Background processes that stop on every boot without a visible effect:
   intelligencetasksd, AppIntentsLiveEntityService (the same as on iOS
   runtimes; not TV work).
6. Back from the app to the home screen left the picture blank 4 s later
   (b4); not followed up (it may be the screen saver of finding 3).

Pictures (the owner's scratch folder for this workstream): `b2-home.png`,
`b2-after-select.png`, `b2-settings-down2.png`, `b2-swipe6.png`,
`b2-accessibility.png`, `b2-back.png`, `b2-after-tv.png`, `b4-app.png`,
`b4-app-pressed.png`, `b4-swipe-select.png`, `b5-4k-home.png`.

## 6. Tests

UI: `TVFrameTests` (YcodeDeviceModel: frame, 4K = 1080p size, remote
placement and fit, hit testing, pad zones, pressed paints, capsules),
`TVRemotePadTests` (YcodeDisplayStream: swipes, taps, key mapping only
when offered, pad clicks, holds, swipes), `TVWindowTests` (YcodeDeviceUI,
offscreen: compact window, hub canvas live and stopped, Hide Remote, the
remote's clicks, swipes, holds, tooltips and accessibility, sends only
when offered, keys as remote buttons), `TVRemoteViewerTests`
(YcodeRemoteViewer: the Linux window's remote, pointer, keys, nothing
sent to an older server, More Actions), `TVHubShellTests` (YcodeIDEShell:
the Linux hub end to end with the stand-in host), and the Linux walk
`YCODE_IDE_B7TVUI`.

UI results (2026-12-11): Mac: TVRemotePadTests 7/7, TVFrameTests 7/7,
TVWindowTests 8/8, TVRemoteViewerTests 5/5, TVHubShellTests 1/1, with the
device-control and layout suites (67/67). Full Mac `YcodeUITests` once:
1111 tests, 7 failures, all in suites the UI work does not touch
(time limits under load and other subsystems); `test-run-check.py`: every
run finished and every suite ran. Linux (Thor, full suite): all pass
except `RuntimeDownloadTests.xcodebuildRunsFinishesFailsAndCancels`
(passes alone, 30/30) and `ButtonUsageTests.phoneButtonsKeepTheirUsages`
(expects `buttons(for: .phone) == DisplayButton.allCases`; the new remote
cases 7–14 are not phone buttons; the test belongs with the
DisplayButton change). Linux walk, dark and light: `tv: ok` (24 checks).

Simulator and build (this branch): `TVDeviceTypeTests` (YcodeSimdTests:
the two records, capabilities, runtime detection and Mach-O platform 8;
`liveRemote` gated by `YCODE_TVOS_LIVE`), `ButtonUsageTests`
(`tvButtonsAreTheRemotes`; the phone list no longer assumes every
`DisplayButton`), `FileLockTests.purgeableControl` and
`BSDFastPathTests.purgeableControlIsTaskLocal` (SET_STATE EMPTY is
accepted on both paths), `TVDestinationShellTests.runOnATVBuildsForTheTVOSSimulator`.
Linux (Thor, arm64): the scoped run (`YcodeSimdTests`, `ButtonUsageTests`,
`TVRemote*`, purgeable, `FileLockTests`, `BSDFastPathTests`,
`TVDestinationShellTests`, `TVHubShellTests`, `YcrunTV*`, remote run)
168 tests in 7 runs, all pass; `liveRemote` against a booted TV passes.
Mac: YcodeSimdTests 100/100; the TV-focused filter
(`purgeable|ButtonUsage|TVRemote|TVFrame|TVWindow|YcrunTV|TVDestination`)
all pass; lint 0 violations.

## 7. Lines others must add

UI: none outstanding. One-line hooks the UI work added in shared files are
listed in the UI commits' report (DeviceFrameGeometry, DeviceCommands,
DeviceControlsLayout, the canvas/frame/menus/session files, the Linux
session, window, hub screen, hub model, stand-in host, hub canvas and
window, ShellDriver).

Simulator (this branch, for B7-RT272 and whoever merges):

- `YcodeDarwinKernel/TaskLocalTraps.swift` `purgeableControl`: SET_STATE
  EMPTY is accepted (B7-RT272 owns the kernel; the change is three lines
  plus its tests, finding 1). Merge with B7-RT272's branch, which also
  touches `ExecHost.swift`, `RemoteRun.swift`, `SimDevices.swift`,
  `Simctl.swift` and `SimctlFormat.swift`.
- One-line hooks in `ycode-simd`: `ExecHost.swift` (debug server os type
  `tvos`, the HID bundle for a TV, `TVRemoteCommand.handle`),
  `InputBridge.swift` (keyboard-page buttons as key events),
  `WatchInput.swift` (`buttonFamily` .tv), `HealthAgentStaging.swift`
  (no health agent on tvOS), `DeviceMode.swift` (`tvos/ylaunch`).
- Packaging: `build-guest-tools.sh` (`tvos/ylaunch`), `build-ycode.sh`
  (installs `ycode-tvos-build-linux`).

## 8. Questions for an observation round (dirty room)

- Q1. The tvOS 27.2 runtime's Apple TV device types: names, model
  identifiers, product classes, screens, capabilities plists, features.
- Q2. The reference's remote as HID: which usages its TV/Home,
  Play/Pause and Back send, and whether the touch surface is sent as
  indirect touches (digitizer) instead of arrow presses. Ycode's choices
  work (§5) but are not checked against the reference.
- Q3. Where a tvOS simulator process's home directory comes from when it
  is not `HOME` (IdleScreen asks for `/var/mobile/...`), and what the
  reference's simulator does for that path.
- Q4. What the reference's simulator gives MediaPlayer as the route
  context identifier (Settings ▸ Video and Audio).

## 9. Candidates and owner decisions

- Candidates: IdleScreen's home path (Q3, likely path translation or
  the user database: B7-RT272's area); Video and Audio's route context
  (Q4, audio host); the IDE agent's open points (TV rows under
  "Simulators", not "tvOS Simulators"; the Linux hub has no Add Device
  menu and its sidebar row always draws the phone glyph; an empty
  host's new-device row offers a phone; Linux watch and Vision rows show
  as iOS; "My Computer" listed for a tvOS app on Linux); the UI agent's
  (a click on a TV picture still sends a touch; `shellTarget` frames
  ignore `.offset`; the hub's popup menus do not open under automation).
- Owner decisions: the device types stay provisional until Q1 is
  answered; the remote's HID choices (Q2).
