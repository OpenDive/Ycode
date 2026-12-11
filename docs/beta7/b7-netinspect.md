# B7-NETINSPECT: Network inspector and response mocking

Beta 7, wave 2. Per-app HTTP(S) capture and response mocking on Ycode
simulators, with an inspector window in both IDEs, `ycrun net`, MCP tools
and HAR export. Ycode-only feature (the reference IDE has none), so the
window follows the HIG in the macOS 26 glass language, the same on macOS
and Linux.

## How it works

**Capture in the app, not on the wire.** Every app that Ycode launches on
its simulator with environment overrides (the IDEs, `ycrun simctl launch`,
Device Hub) gets one more inserted library, `libYcodeNetInspect.dylib`
(`ycode/SimGuestAgents/netinspect/YcodeNetInspect.m`, built on macOS by
`SimGuestAgents/build-netinspect.sh`). ycode-simd stages it into
`<device>/data/Library/Ycode/lib/` and adds it to `DYLD_INSERT_LIBRARIES`
(`ycode-simd/NetInspectStaging.swift`, one hook line in `ExecHost.swift`).
The library uses only public API:

- It registers a `NSURLProtocol` subclass (`registerClass:`) and puts it
  first in the `protocolClasses` of the default and ephemeral session
  configurations, so `URLSession.shared` and sessions the app creates are
  covered. Because it runs inside the app, above TLS, HTTPS is readable
  without a man-in-the-middle certificate and the app's own trust
  decisions (pinning, its delegate) still run: authentication challenges
  are forwarded to the app.
- A request it takes is sent again through a private session (the app's
  configuration with no protocol classes), and the response, data,
  redirects, challenges and errors go back to the app's client.
  `NSURLSessionTaskMetrics` gives the timing phases (queued, DNS, connect,
  TLS, send, wait, receive), the remote address, the protocol and whether
  the connection was reused.
- Traffic outside URLSession (BSD sockets) is recorded as connection
  metadata: `connect`, `read`/`write`/`send`/`recv` and friends and `close`
  are interposed (`__DATA,__interpose`), giving remote address, local port,
  bytes each way and times. The inspector hides the sockets of requests
  it already shows (same local port) and lists the rest under "Other
  Traffic".
- Bodies are kept up to a limit (default 256 KB, `--body-limit`), base64
  in the record, with the real size and a truncation flag.

**Files on the device** (`<device>/data/Library/Ycode/net/`,
`NetInspectFiles`):

| File | Written by | Contents |
|---|---|---|
| `capture.jsonl` | the app (append) | one JSON object per line: `start`/`end` of a request (merged by id `<pid>-<n>`), `open`/`conn` of a socket (`<pid>-s<n>`) |
| `mocks.json` | IDE, ycrun, MCP | `{"version":1,"rules":[…]}`; the app rereads it when its size or time changes |
| `bodies/` | IDE, ycrun | response bodies stored for rules (`bodyFile`) |
| `paused` | IDE, ycrun | present: the app records nothing |
| `settings.json` | IDE, ycrun | `capture`, `connections`, `bodyLimit`; read by ycode-simd at launch |

A `start` record carries app, pid, time, method, URL, request headers and
body; an `end` record status, response headers and body, MIME type, error
(`domain`, `code`, `message`), the mock rule's id and the timing. The
Linux IDE reads the files over the sim link (op `net`,
`YcodeSimLink/SimHostNet.swift`), the macOS IDE, ycrun and the MCP tools
over the simulator host's shell (`ShellNetAccess`). Reads are incremental
(from the last offset); a capture that got shorter was cleared and is read
again from the start.

**Mocking.** A rule is URL pattern (`*` any characters, `?` one) + method
(or `*`) + optional app → status, headers, body (text or a stored file),
delay in ms, or `fail` with a URL error (`timedOut`, `cannotFindHost`,
`cannotConnectToHost`, `networkConnectionLost`, `notConnectedToInternet`,
`secureConnectionFailed`, `cancelled`, … or a numeric code). The first
enabled rule that matches answers in the app, nothing goes to the network,
and the record carries the rule's id. Rules apply at once, per device; the
app filter makes them per app.

**On by default.** Every app launched with environment overrides is
captured. `ycrun net capture <device> off` (or the device's
`settings.json`, or `YCODE_NET_INSPECT=0` in the app's environment) turns
it off from the next launch; pause applies at once. Owner decision below.

## Surfaces

**ycrun** (`YcodeSimControl/YcrunNet.swift`; one verb-table line):

```sh
ycrun net capture <device> [status|on|off|pause|resume] [--connections on|off] [--body-limit <bytes>] [-j]
ycrun net list <device> [--filter <text>] [--app <id>] [--sockets] [--since <id>] [-j]
ycrun net show <device> <request id> [-j]
ycrun net clear <device>
ycrun net har <device> [-o file.har]
ycrun net mock add <device> --url <pattern> [--method M] [--app id] [--status N] [--header 'N: v']…
                   [--body text | --body-file f] [--delay ms] [--fail error] [--disabled] [-j]
ycrun net mock list|clear <device>;  ycrun net mock remove|enable|disable <device> <rule id>
```

**MCP** (`YcodeMCP/YcodeTools+Net.swift`; one line in `installTools`):
`network_requests`, `network_request`, `network_capture`, `network_mock_add`,
`network_mocks`, `network_mock_remove`, `network_har`.

**HAR**: HAR 1.2 (`NetHAR.export`), from ycrun, MCP and both windows.

**Window** (shared state and wording: `YcodeSimFeatures/NetInspectorCore.swift`,
`NetInspectorLayout`, `NetInspectorTexts`):

- Opened from the Debug navigator: selecting the **Network** gauge row
  while running on a Ycode simulator opens "Network — <device>"; on other
  destinations the window explains that it works with a Ycode simulator.
- Toolbar: Pause/Resume, Clear, Requests | Mocks, the app menu, Other
  Traffic, Export HAR…, the filter field.
- Requests: sortable table (Time, Method, Host, Path, Status, Type, Size,
  Duration; status coloured: 2xx green, 3xx teal, 4xx orange, 5xx and
  failures red, pending grey; mocked rows marked ◆); context menu Mock This
  Request…, Copy URL, Copy as cURL. Detail tabs: Headers (General, Request,
  Response), Request, Response (JSON pretty-printed, images previewed),
  Timing (waterfall). Status bar: counts, mocked, size, Capturing/Paused.
- Mocks: rule list with enable checkboxes, + and −; the form (Enabled,
  App, Method, URL pattern, Respond | Fail, Status, Headers, Body, Delay,
  Error), Apply and Revert, a message for a wrong value.
- macOS: `YcodeUI/NetInspector/*` (AppKit, glass toolbar). Linux:
  `ycode-ide/NetInspectorWindow.swift` (OpenViews scene
  `network-inspector`) over `YcodeIDEShell/ShellNetInspectorModel.swift`.

## Hooks in shared files

| File | Line |
|---|---|
| `ycode/Package.swift` | `"YcodeSimFeatures"` in the YcodeSimControl and YcodeSimLink dependencies (2 lines) |
| `ycode-simd/ExecHost.swift` | `layout.appEnvironment = layout.netInspectEnvironment(…)` after the gauge merge |
| `YcodeSimControl/Ycrun.swift` | `case "net": return NetCommands(env: env, request: request).run(a)` and one usage line |
| `YcodeSimLink/SimHostService.swift` | `case "net": return netRequest(req)` |
| `YcodeMCP/YcodeTools.swift` | `+ netTools` in `installTools` |
| `YcodeUI/Navigator/NavigatorAreaController.swift` | `openNetworkInspectorForSelectedGauge()` in `outlineViewSelectionDidChange` |
| `YcodeIDEShell/ShellDebugModel.swift` | `if ShellNetInspectorModel.debugRowSelected(id, destination: session.destination) { return }` in `selectDebugRow` |
| `ycode-ide/YcodeIDEApp.swift` | the `Window(… id: ShellNetInspectorModel.windowID)` scene (3 lines, Linux block) and the opener in `init` |
| `ycode-ide/ShellDriver.swift` | the `YCODE_IDE_B7NETINSPECT` case |

## Tests

- `YcodeSimFeaturesTests/NetInspectTests` (15): merge, incremental read,
  socket coverage, filter/sort, glob, rule order, mock set decoding, rule
  from a record, settings, presentation, HAR, bytes/s, the file store, the
  core (incremental, rules, pause, clear), draft validation.
- `YcodeSimFeaturesTests/NetInspectLiveTests` (1, `YCODE_NET_LIVE_DIR`):
  the live run's capture.
- `YcodeIDEShellTests/ShellNetInspectorTests` (3): the gauge row, the table
  and detail, pause/clear/mocks writing the device.
- `YcodeUITests/B7NetInspectUITests` (7, offscreen): table, colours,
  detail tabs, empty state, Mock This Request → Apply, pause/clear/HAR,
  the gauge row opening the window.
- Linux walk: `YCODE_IDE_B7NETINSPECT=<prefix> YCODE_IDE_NET_DEVICE=<device>`
  (`ShellDriver+B7NetInspect.swift`).

## Live run

Recorded on the Thor (arm64 Linux, shared machine), iOS 27.1 runtime,
device `ycode-netinspect-1` (iPhone 18 Pro), inside `ycode-device-slot`,
2026-12-11. The sample app `Samples/NetSamples/NetFetch` (built on macOS
with `Samples/NetSamples/build.sh`) fetches every 4 s from the local test
server `Samples/NetSamples/netfetch-server.py`, which listens on 127.0.0.1
only, with HTTP on one port and HTTPS on another. The HTTPS side uses a
self-signed certificate made for the run. Only the app trusts it, by
pinning its SHA-256, which is passed with `SIMCTL_CHILD_NETFETCH_PIN`.
Each round it makes five requests:

1. GET `/todos.json` (shared session);
2. POST `/echo` (ephemeral session);
3. GET `/logo.png` (default session);
4. GET `/secure.json` over HTTPS (pinned delegate);
5. a raw BSD-socket GET `/raw`.

The steps, as `live.sh` runs them (no internet, no downloads):

```sh
python3 -I netfetch-server.py <http> <https> cert.pem key.pem &
ycrun --local simctl boot ycode-netinspect-1
ycrun --local simctl install ycode-netinspect-1 NetFetch.app
ycrun --local net clear ycode-netinspect-1
SIMCTL_CHILD_NETFETCH_PIN=<sha256> ycrun --local simctl launch ycode-netinspect-1 dev.ycode.samples.NetFetch
ycrun --local net list ycode-netinspect-1 --sockets
ycrun --local net show ycode-netinspect-1 <id>
ycrun --local net mock add ycode-netinspect-1 --url 'http://127.0.0.1:<http>/todos.json' --method GET \
    --header 'Content-Type: application/json' --header 'X-Mocked: 1' \
    --body '[{"id":99,"title":"Mocked by Ycode","done":true}]' --delay 300
ycrun --local net mock add ycode-netinspect-1 --url '*/echo' --method POST --fail timedOut
ycrun --local net list ycode-netinspect-1
ycrun --local net har ycode-netinspect-1 -o netfetch.har
ycrun --local net mock clear ycode-netinspect-1; ycrun --local simctl shutdown ycode-netinspect-1
```

**Captured** (first rounds, before any rule):

```text
334-s1   —     Closed   1 ms   185 B  tcp://127.0.0.1:<http>        (raw socket: sent 37, received 185)
334-2    POST  201    669 ms    58 B  http://127.0.0.1:<http>/echo
334-3    GET   200    750 ms    30 B  https://127.0.0.1:<https>/secure.json
334-4    GET   200    457 ms   288 B  http://127.0.0.1:<http>/todos.json
334-5    GET   200    481 ms   416 B  http://127.0.0.1:<http>/logo.png
```

The HTTPS body was read in the app (`{"secure": true, "via": "TLS"}`), with
no certificate installed in the device's trust store, and the app's
pinning delegate still decided the trust. Timing phases for one HTTPS
request: queued 16 ms, connecting 107 ms, TLS handshake 89 ms (run 2,
1-minute load 25).

**Mocked** (the rules added while the app runs, applied from its next
round):

```text
334-21   GET   200 ◆  301 ms    49 B  …/todos.json  (mock ma93cbaf6)
334-22   POST  Timed Out 20 ms   0 B  …/echo        (mock m801fd4a8)
334-23   GET   200     31 ms   416 B  …/logo.png
334-24   GET   200     33 ms    30 B  https://…/secure.json
20 requests, 6 mocked, 3.1 KB
```

The app writes what it got to its `Documents/netfetch.log`. In round 1 it
had the server's `todos.json` (288 bytes) and `echo` 201. From round 3 on
it had `200, 49 bytes: [{"id":99,"title":"Mocked by Ycode","done":true}`
and `echo error NSURLErrorDomain -1001`. The HAR export was 48 KB.
`NetInspectLiveTests` passed on a copy of the device's `net/` folder, on
the Mac and on the Linux machine.

| Measurement | Value | 1-minute load |
|---|---|---|
| Boot to home screen (warm) | 13–35 s | 44 / 30 |
| Launch to first records (the device restarts to launch an app) | 32 s (run 2); 197 s (run 4) | 25; 52 (not representative) |
| Mocked request with a 300 ms delay | 301 ms | 52 |
| Request through the inspector, server on loopback (round 2 on) | 8–37 ms | 22–52 |

Loads above 28 were not representative (b7w2-common). The 32 s figure was
measured at load 25.

**Earlier runs.** Run 1 found that the first NetFetch stopped in UIKit at
launch: it had no scene configuration, and the UIScene life cycle is now
required. The sample now uses a scene delegate. Run 3 had leftover records
from run 2, so the mocks were added before the app's first round. The
script now clears the capture first.

**Screenshots.** Linux screenshots were taken from the Linux IDE on a
headless compositor, from the run's capture
(`YCODE_IDE_B7NETINSPECT`), in light and dark. macOS screenshots were taken
offscreen by `B7NetInspectUITests` with `YCODE_NETINSPECT_SHOTS`.

## Left for later

- The Linux window lists a link destination's device. A device on the
  machine the Linux IDE runs on (no link) gets the placeholder. The same
  applies to macOS destinations that are not a remote Ycode simulator.
- The Network gauge row's bytes/s still comes from the process gauges
  (zero on Ycode simulators). `NetCapture.bytesPerSecond` can feed it.
- WebSocket and stream tasks pass through unrecorded (their connections
  appear under Other Traffic). Background sessions (`backgroundSession…`)
  are not covered: their configuration getter is not swizzled.
- Requests made by system daemons are not captured. Capture is per app.
- Linux Export HAR… writes `~/Network.har` (no save panel in the Linux
  toolkit yet); macOS asks with a save panel.
- The table holds every record in memory. Very long captures want a cap or
  rotation of `capture.jsonl`.
