# Beta 7: B7-SHARE (share a running device by link)

Workstream B7-SHARE of 1.0.0-beta.7, wave 2. A running Ycode simulator
device can be shared by link: the share server serves a small web viewer of
its own (HTML, JS and CSS written for Ycode, no third-party code, no CDN)
that shows the device's screen live and, with a control link, sends touches
(multi-touch from a phone's browser), keys and the hardware buttons, plus
the device's sound. Clean room: written from `specs/simulator/display-stream.md`,
`specs/simulator/sim-link.md`, `docs/YCRUN.md`, Ycode's own code, the RFCs
(HTTP/1.1 RFC 9112, WebSocket RFC 6455, TLS 1.3 RFC 8446, X.509 RFC 5280,
HKDF RFC 5869), the W3C WebCodecs and Pointer Events specifications and the
HIG.

## What works

| Surface | What |
|---|---|
| `ycrun share start <device> [--mode watch\|control] [--expires 1h] [--bind localhost\|all\|<address>\|<interface>] [--port N] [--tls] [--advertise <host>] [-j]` | starts the device's share server (in the background) and makes the first link; prints the URL (and the certificate's SHA-256 when it uses TLS) |
| `ycrun share link <device> [--mode] [--expires] [-j]` | another link to a shared device |
| `ycrun share list [<device>] [-j]` | shared devices, their links (state, expiry, viewers) and who is connected |
| `ycrun share revoke <device> <link id>\|all [-j]` | ends a link; its viewers are disconnected at once |
| `ycrun share stop <device>\|all [-j]` | stops sharing (the server ends) |
| MCP `simulator_share` | `action` start, link, list, revoke, stop, with `simulator`, `mode`, `expiresInMinutes`, `network`, `linkId`; runs `ycrun share … --json` |
| macOS Device Hub | More Actions ▸ Share… and the row's menu ▸ Share… (a running Ycode simulator) open the Share popover under More Actions |
| Linux Device Hub | the same items and the same popover (OpenViews), under the More Actions capsule |
| The web viewer | the screen live (H.264 through WebCodecs, else JPEG, else zlib tiles), touches (ten fingers, pointer events), the keyboard (HID usages), Home, Lock, the volume and side buttons as the device has them, a screenshot (PNG download), sound (Opus or PCM through Web Audio), a statistics overlay (fps, KB/s, round trip, input-to-screen and frame age p50) |

## Decisions

- **The server runs where ycrun runs.** `ycrun share start` on the
  simulator host (the Thor) reads the device's display socket directly; on
  a Mac (or any machine that reaches the host by ssh) it starts an ssh
  forward of the display socket (`ssh -N -L <state>/upstream.sock:<socket>`)
  and serves from the Mac; on a machine paired over Ycode's link it reads the
  link's display (`LinkClient.display`). The IDEs pass the device's display
  route outright (`--socket`, `--ssh` with `--remote-socket`, or
  `--link-host` with `--link-device`), so they never depend on ycrun's own
  host configuration.
- **One server per device**, one process (`ycrun share serve`, started with
  `setsid`), state in `$YCODE_SHARE_HOME`, else
  `$XDG_CONFIG_HOME/ycode/share`, else `~/.config/ycode/share`, one folder
  per device: `server.json` (0600: the port, pid, scheme, fingerprint),
  `control.sock` (JSON lines: `link`, `list`, `revoke`, `stop`),
  `server.log`. The server ends by itself after 15 minutes with no active
  link and no viewer (`--idle-exit`).
- **No SwiftNIO** (it is not a dependency): the HTTP/1.1 server, the
  WebSocket layer and the TLS 1.3 server are Ycode's own, on POSIX sockets
  (`YcodeDisplayStream`'s `LinkListener`/`DisplayConnection`) and
  swift-crypto (already a dependency).
- **The display server takes one viewer at a time** (`display-stream.md`
  §1.1). The share server is one viewer for all its browsers: it connects
  when the first browser joins and leaves 10 s after the last one goes. When
  the device's own window (or Device Hub) takes the display back, the share
  pauses (every browser shows "Paused: the device's window is showing it")
  and does not reconnect by itself; Resume in the browser takes it back.
  A companion viewer in `ycode-simd` would remove the pause (see "Lines
  others must add").
- **Encoding**: H.264 when every browser decodes it (WebCodecs) and the
  device offers it (NVENC on the Thor), else JPEG, else zlib. The share
  asks for QP 24 and a keyframe whenever a browser joins or falls behind.
- **Several controllers at once** (several Full Control links, or several
  browsers on one): each browser's fingers get their own slots, every touch
  message to the device carries every finger that is down (the others as
  moved), and a browser that leaves lifts its fingers, keys and buttons.
  Input sequences are renumbered per browser, and frames carry each
  browser's own number back (for its input-to-screen time).
- **Security**:
  - a link is `<scheme>://<host>:<port>/#<token>`: a 256-bit random token
    (base64url, 43 characters) in the URL's fragment, so it never reaches
    the server's request line, logs or a Referer; the server keeps its
    SHA-256 only and compares in constant time;
  - View Only or Full Control; a View Only browser's input is dropped
    (and it is told so);
  - links expire (default 1 hour, 15 minutes to 7 days) and can be revoked;
    an expired or revoked link's browsers are disconnected at once;
  - the server listens on 127.0.0.1 unless `--bind` names a network
    (`all`, an address or an interface name); off the loopback it always
    uses TLS 1.3 with a self-signed ECDSA P-256 certificate made for this
    machine's addresses (kept 30 days in the share folder, key 0600), and
    ycrun, the popover and the MCP tool show its SHA-256 fingerprint to
    compare with the browser's;
  - plain HTTP only on the loopback (browsers count `http://127.0.0.1` as a
    secure context, so WebCodecs works there);
  - Host header checked on the loopback (no DNS rebinding), Origin checked
    on the WebSocket; ten bad tokens from one address in a minute shut it
    out for the rest of the minute (HTTP 429);
  - every page carries `Content-Security-Policy: default-src 'none';
    script-src 'self'; …`, `X-Frame-Options: DENY`, `Referrer-Policy:
    no-referrer`, `Cache-Control: no-store`.
- **UI (Ycode-only)**: the HIG's popover in the OS 26 look — the popover's
  own glass material, a segmented Access control (View Only, Full Control),
  an Expires After pop-up (15 minutes, 1 hour, 4 hours, 1 day), "Allow
  devices on my network", a prominent Create Link, the link with Copy
  (copied on creation), Active Links with Revoke, Connected, the
  certificate's fingerprint, Stop Sharing. The layout and words are one
  table (`SharePopoverSpec`) read by both IDEs. Symbols: `eye`,
  `hand.point.up.left` and `person.crop.circle` from the system on macOS,
  OpenViews' own on Linux. The web viewer's look (dark glass bars, round
  44-point buttons) and its icon are Ycode's own drawing.

## Contracts

- `ycrun share … --json`: one JSON line. `start`/`link`:
  `{"ok":true,"server":ShareServerInfo,"link":ShareLinkInfo}` (the link's
  `url` appears only here); `list`: `{"ok":true,"shares":[ShareListing]}`;
  `revoke`: `{"ok":true,"revoked":[id]}`; `stop`: `{"ok":true,"stopped":[udid]}`;
  failures `{"ok":false,"error":"…"}` with a non-zero status. The types are
  `YcodeSimShare/ShareModel.swift`.
- The control socket: one JSON request per line (`ShareControlRequest`:
  `op` link/list/revoke/stop, `mode`, `expiresIn` seconds, `id`), one
  `ShareControlResponse` line back.
- The browser protocol (`/ws`, WebSocket): the browser's first text message
  `{"type":"hello","token","decoders":[…],"audio":[…],"downscale","client"}`;
  the server answers `welcome` (`mode`, `expires`, `device`, `viewer`,
  `sameClock`, `serverNow`, `stream`) or `ended` (`reason` unknown, expired,
  revoked, stopped); then binary messages are display-stream messages without
  the length prefix (type byte + payload, `display-stream.md` §2), both ways;
  text messages `viewers`, `paused`, `resumed`, `reconnecting`, `notice`,
  `ended` from the server, `resume`, `audio`, `downscale` from the browser.
- `SharePanelModel` (YcodeSimControl): the popover's model, the same in
  both IDEs.

## How to run

```
ycrun share start booted --mode control --expires 30m      # this machine only
ycrun share start booted --bind all                        # the network, HTTPS
ycrun share list
ycrun share stop all
```

Tests:

- `swift test --skip-build --filter YcodeSimShareTests` — tokens,
  durations, the certificate (its signature verifies with its own key), HTTP,
  WebSocket framing, and the server end to end against a fake device: frames,
  a touch renumbered and answered, View Only refused, bad, expired and
  foreign requests refused, two controllers' fingers, the encoding following
  the browsers, the pause on take-over and Resume, the control socket,
  screenshots, TLS 1.3 with curl.
- `--filter YcrunShareTests` — the built ycrun: start, the page, link, list,
  revoke, stop.
- `--filter B7ShareUITests` (macOS, offscreen) and `--filter DeviceHubShareTests`.
- Linux walk: `OV_PLATFORM=headless OV_COLOR_SCHEME=light|dark
  YCODE_IDE_B7SHARE=<prefix> ycode-ide` (`ShellDriver+B7Share.swift`):
  Device Hub on the stand-in host, More Actions ▸ Share…, Full Control,
  Create Link (the real `ycrun share start`), the link copied and serving
  the page, Stop Sharing; photographs `<prefix>-share-{new,link,stopped}.png`.
  It runs on the headless back end: on the SDL back end under the headless
  Wayland compositor no pop-up opens from a synthetic click (Device Hub's
  own walk fails its row menu and More Actions the same way there), so the
  menu and the popover cannot be photographed with SDL. With dark, the walk
  sets Settings ▸ Appearance Dark in a volatile defaults domain for the run
  (the headless back end has no desktop setting).
- Live (Thor): `ycrun share start … --test-report <file>` and a headless
  browser on `<link>?autotest=1` (the page swipes, measures and posts its
  statistics to the file).

## Measurements

Live, on the Thor (arm64 Linux), one iPhone Duo device from this branch's own
`ycode-simd` inside `ycode-device-slot`, the share server from `ycrun share
start --socket … --test-report`, and headless Chromium on `<link>?autotest=1`
on the same machine. The page's self-test taps and swipes and measures:
input→screen (the input was sent → the first frame whose `input` stamp covers
it, read in the page), swipe start→screen, frame age (the frame's guest time →
painted), and the WebSocket round trip. This is a glass-to-glass
approximation: it leaves out the browser's compositor and the display (one
refresh, about 8–17 ms) and adds nothing for a real network.

| Run | Decoder | Load (1 min) | First frame | Frames | Input→screen p50 / p90 | Swipe start→screen | Frame age p50 / p90 | RTT p50 |
|---|---|---|---|---|---|---|---|---|
| 2026-12-11 00:40 | JPEG | 71–103 | — | 40 | 833 / 2530 ms | — | 22 ms | — |
| 2026-12-11 01:03 | H.264 (WebCodecs) | 61.87 | 401 ms | 105 | 71 / 190 ms | 273, 109, 170, 99, 158, 88 ms | 25.7 / 55.6 ms | 0.9 ms |
| 2026-12-11 01:03 | JPEG | 52.47 | 200 ms | 127 | 58 / 124 ms | 131, 124, 174, 113, 123, 104 ms | 8.1 / 15.3 ms | — |
| 2026-12-11 02:08 | H.264 (WebCodecs) | 48.53 | 401 ms | 114 | 67 / 170 ms | 236, 100, 173, 106, 101, 78 ms | 23.5 / 49.6 ms | 5 ms |
| 2026-12-11 02:08 | JPEG | 51.57 | 202 ms | 82 | 118 / 200 ms | 223, 223, 191, 153, 217, 120 ms | 15.5 / 49.5 ms | 1.2 ms |
| 2026-12-11 02:42 | H.264 (WebCodecs) | 32.89 | 1002 ms | 59 | 177 / 3322 ms | 211, 243, 224, 3404, 1772, 140 ms | 17.0 / 67.6 ms | 1.3 ms |
| 2026-12-11 02:43 | JPEG | 40.13 | 200 ms | 85 | 97 / 1713 ms | 220, 102, 138, 1795, 163, 123 ms | 10.8 / 35.0 ms | 1.4 ms |

Device boot to the home screen: 101 s (load 71–103) and 130.7 s (load 63.95),
cold; 50.5 s cold at 02:07 (load 26.36 rising to 48.53). The 02:08 runs waited for the
1-minute load to fall to 28 (it was 26.36 when the device slot was taken),
but the shared machine was back at 48–52 by the time the device was up and
the browser ran. None of these numbers was taken at load 28 or less, so they
are not representative (b7w2-common, correction 2026-12-10 23:40); remeasure
on a quiet machine. What they show already: with H.264 a touch reaches the
screen in about 70 ms at the median and the frames are about 25 ms old when
painted; the two codecs are within the noise of a loaded machine. The
02:42 runs (slot taken at load 11.58, boot 73.6 s cold, then 29–40 while
measuring) began 10 s after the home screen appeared, and their 1.7–3.4 s
outliers are the guest itself still busy after boot (the round trip to the
server stayed at 1.3 ms); a run that waits a minute after boot should
leave them out.

## Test results (2026-12-11)

- Mac, focused: YcodeSimShareTests 17/17, YcrunShareTests 3/3 (the built
  ycrun), DeviceHubShareTests 2/2, B7ShareUITests 3 tests (4 cases),
  MCPServerTests + MCPEndToEndTests 12/12.
- Mac, full YcodeUITests (03:23–04:09): Swift Testing 1114 tests in 262
  suites, 19 issues in 11 tests; `test-run-check.py`: every run finished,
  257/257 suites. XCTest 19/19. Of the 11, four came from this branch
  (Share… in two menus' expected lists, the MCP tool count, the share test's
  stop racing the 3-second refresh) and are fixed; rerun alone, 10 of the 11
  pass. `buildErrorsAndUnsupportedTargets()` (PreviewTests) fails alone too
  and touches nothing here.
- Linux (Thor): focused 22/22; full `swift test` 3507 Swift Testing tests:
  the MCP tool count (fixed) plus `xcodebuildRunsFinishesFailsAndCancels()`
  and `calendarTimersFollowTheWallClockAcrossARestore()`, which pass alone
  (timing under load 43–55).
- Linux walk (headless back end): light and dark, `share: ok`.
- `swiftlint lint --strict`: 0 violations.

## Lines others must add

None: every hook is already in this branch, one line each (each marked
`// B7-SHARE`):

- `ycode/Package.swift`: one block after the ycrun targets (the
  `YcodeSimShare` target and `YcodeSimShareTests`, and the loop that adds
  `YcodeSimShare` to YcodeSimControl, YcodeSimControlTests, YcodeMCP,
  YcodeUI, YcodeUITests, YcodeIDEShell, YcodeIDEShellTests and ycode-ide).
- `YcodeSimControl/Ycrun.swift`: the `share` verb case and its usage line.
- `YcodeMCP/YcodeTools.swift`: `+ shareTools`.
- `YcodeUI/Window/DeviceHubToolbar.swift`: `moreItems()` adds
  `shareMenuItems(for:)`.
- `YcodeUI/Window/DevicesController.swift`: the row's context menu adds
  `shareMenuItems(for:separated:)`.
- `ycode-ide/DeviceHubWindow.swift`: `.deviceHubSharePopover()` on the More
  capsule and `DeviceHubShareItem` in `DeviceHubLifecycleItems`.
- `ycode-ide/ShellDriver.swift`: `YCODE_IDE_B7SHARE` in the switch list and
  the walk's `if let`.
- `YcodeIDEShell/DeviceHubStandIn.swift`: `displaySocket(_:)`.
- `Tests/YcodeMCPTests/MCPServerTests.swift` and `MCPEndToEndTests.swift`,
  `Tests/YcodeUITests/AgentModeUITests.swift`: the tool list gains
  `simulator_share` (30 tools).
- `Tests/YcodeUITests/FoldControlsTests.swift` (two lists) and
  `SimulatorSideR37Tests.swift` (one list): a device row's menu has
  "Share…" after Open in New Window.

When B7-POOL's Device Hub hooks merge next to these, keep both lines.

## What is left

- A companion viewer in `ycode-simd` (`DisplayServer`): simd serves one
  viewer, so a share takes the display over from the IDE (and the IDE from
  the share; the page shows a Resume button). A second, read-only viewer
  slot would let both run at once.
- The relay does not send frame acks (`frameWindow`, display-stream §4.2.1)
  yet; a browser that falls behind has frames dropped at its queue, and the
  relay asks for a keyframe to resynchronize.
- Share… in the Linux SDL device window (the separate device window, not
  Device Hub).
- An on-screen keyboard button for phones (today the page takes keys from a
  hardware keyboard), the foldable posture control, HEVC in the browser.
- Sound is relayed (Opus or PCM, display-stream §15) but was not heard in a
  live run: the headless browser has no audio device. Check it with a real
  browser.
