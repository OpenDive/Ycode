# B7-SIMAGENT: agent tools for Ycode simulators

Beta 7 wave 2. A coding agent can do on a Ycode simulator what a human tester
does: read the screen as text, tap, type, swipe, press buttons, wait for and
check what appears, read logs and crash reports, launch and end apps, open
URLs and send notifications. Surfaces: `ycrun ui …` (text or `--json`), MCP
tools in `ycode mcp`, and a standalone `ycrun mcp` server.

Clean room: built from public UIAccessibility documentation
(developer.apple.com: the UIAccessibility informal protocol,
UIAccessibilityContainer, UIAccessibilityIdentification,
UIAccessibilityCustomAction, UIKeyInput, UIApplication), the USB HID Usage
Tables, the MCP specification, and Ycode's own code and specs
(`specs/simulator/hid-input.md`, `display-stream.md`, `simulator-features.md`,
`specs/ide/ycrun.md`, `specs/ide/testing.md`). Nothing of Apple's simulator,
Xcode or Accessibility Inspector was run or read.

## 1. Contract (published 2026-12-10)

**Contract commit: `2a3075e6`** on branch `b7-simagent` (the model in
`YcodeSimFeatures/Accessibility/` and its tests). Later additive change:
`AXCondition.Kind` is `CaseIterable` (`990169d6`). Merge `2a3075e6` (or the
branch tip) to build on it.

The model is pure Swift in `YcodeSimFeatures` (Foundation only, every
platform), in `ycode/Sources/YcodeSimFeatures/Accessibility/`:

| File | Types |
|---|---|
| `AXSnapshot.swift` | `AXRef` (`@e12`), `AXFrame`, `AXTrait`, `AXRole`, `AXElement`, `AXApp`, `AXScreen`, `AXSnapshot` (JSON, `hitTest`, `element(_:)`, `all`) |
| `AXQuery.swift` | `AXQuery` (find elements), `AXTarget`, `AXCondition` (wait/expect), `AXButton`, `AXDirection`, `AXAction`, `AXActionResult` |
| `AXActionCoding.swift` | `AXAction`'s JSON (`{"op": …}`) |
| `AXReferences.swift` | `AXReferenceTable`: stable references |
| `AXText.swift` | `AXText.render`: the screen as text, one line per element |
| `AXAgentChannel.swift` | the guest agent's wire protocol (frames, guest path, library name), `AXDriverError` |
| `AXDriver.swift` | `AXDriver` (runs actions, settles, returns the next snapshot), `AXDeviceBackend` (the device side), `AXTouchStep`, `AXKeys` |

B7-AXINSPECT (Accessibility Inspector) and B7-SIMTEST (UI tests) build on
these types. Merge `b7-simagent` for them; nothing else in this branch is
needed to compile against the model.

### 1.1 The snapshot

```json
{
  "version": 1, "sequence": 7, "device": "<UDID>",
  "app": {"bundleID": "com.apple.Preferences", "name": "Settings", "pid": 412, "state": "active"},
  "screen": {"width": 402, "height": 874, "scale": 3, "orientation": "portrait"},
  "focused": "@e4", "keyboardShown": true, "guestMilliseconds": 38.5,
  "elements": [
    {"ref": "@e1", "role": "window", "element": false, "class": "UIWindow",
     "frame": {"x": 0, "y": 0, "width": 402, "height": 874},
     "children": [
       {"ref": "@e4", "role": "searchField", "label": "Search", "placeholder": "Search",
        "traits": ["searchField"], "focused": true, "actions": ["activate"],
        "frame": {"x": 16, "y": 140, "width": 370, "height": 36}, "class": "UISearchTextField"}
     ]}
  ],
  "notes": ["Only accessibility elements are listed: text an app draws as pixels without an accessibility element is not."]
}
```

- **Frames** are in points of the screen's fixed (portrait) coordinate space:
  the device's touch space, the same as `ycrun ui tap <x> <y>`.
- **Defaults are left out**: `enabled`, `onScreen` and `element` (=
  `isAccessibilityElement`) are true unless the key says false; `selected`
  and `focused` false unless true; empty arrays and absent strings are left out.
  Keys are sorted, so a snapshot's JSON is byte-stable.
- **`id`** (`guestID`) is the guest's name for the object. The device host
  keeps it to run accessibility actions; the JSON that `ycrun` and the MCP
  tools return leaves it out (`withoutGuestIDs`).
- **`actions`**: `activate`, `increment`/`decrement` (adjustable),
  `custom:<name>` (custom actions).
- **Traits** are names (`button`, `staticText`, `notEnabled`, …): the agent
  reads the public `UIAccessibilityTrait…` constants at run time, so bit
  values never appear.

### 1.2 Roles (Ycode decision)

UIAccessibility has no role attribute. The agent derives one word from the
object's public class, then the traits: `window`, `navigationBar`,
`tabBar`, `toolbar`, `table`, `collection`, `cell`, `searchField`,
`textField`, `secureTextField`, `textView`, `switch`, `slider`,
`segmentedControl`, `picker`, `progress`, `activityIndicator`, `webView`,
`map`, `key`, `header`, `adjustable`, `button`, `link`, `image`, `text`,
`scrollView`, else `element` (an accessibility element) or `group`.

### 1.3 The tree (Ycode decision)

VoiceOver's view of the app, per window, front to back: an element that is
an accessibility element is a leaf (a cell keeps the elements it holds as
children); a container's children come from `accessibilityElements`, else
`accessibilityElementCount`/`accessibilityElementAtIndex:`, else its
subviews. Hidden views, `accessibilityElementsHidden` and the siblings of a
modal view (`accessibilityViewIsModal`) are left out. Containers are kept
only when they are a window, bar, table, collection, cell, picker, segmented
control, web view or map, or carry a label (or an identifier) and hold
something; the rest are flattened into their parent.

### 1.4 References

`@e<n>`. A reference stays while the element is the same: the same guest
object with the same role, label, identifier and class; or, for containers
that rebuild their elements for every query, the same role, label,
identifier and class in the same place (the parent's reference and the
position among siblings with that fingerprint). Frames and values may change
(scrolling, typing). Anything else is a new number; numbers never repeat
within a device run, so a stale `@e` never names a different element. An
action naming a reference that is gone fails with "@eN is not on the screen
any more … take a new snapshot".

### 1.5 Queries, actions, conditions

- `AXQuery`: `ref`, `label` (exact, case and diacritics ignored),
  `labelContains`, `identifier`, `role`, `value`, `pattern` (regular
  expression over label/value/placeholder), `traits`, `onScreenOnly`
  (default true), `index` (the n-th match).
- `AXAction` (JSON `{"op": …}`, `AXActionCoding.swift`): `snapshot`, `tap`
  (target, count), `longPress`, `type` (text, into, replace, submit),
  `swipe`, `scroll` (direction, in, pages), `scrollTo` (query, direction,
  maxSwipes), `press` (home, lock, volumeUp, volumeDown, side, action),
  `perform` (an accessibility action), `wait` (condition, timeout),
  `expect` (condition).
- `AXCondition`: `exists`, `gone`, `text` (regular expression, or `exact`),
  `enabled`, `disabled`, `selected`, `focused`, `count`.
- `AXActionResult`: `ok`, `message` (one line: what happened or why not),
  `element`, `snapshot` (the screen after the action settled),
  `milliseconds`, `timings` (`resolve`, `input`, `settle`, `wait`,
  `snapshots`).

### 1.6 The text form

```
Settings (com.apple.Preferences, pid 412) · 402x874 pt · 41 elements · keyboard shown · focus @e4
@e1 window
  @e2 navigationBar "Settings"
    @e3 header "Settings" @16,96 200x41
  @e4 searchField "Search" placeholder="Search" [focused] @16,140 370x36
  @e5 cell "General" [button] @0,300 402x52
(3 elements off screen not shown)
Note: Only accessibility elements are listed: …
```

### 1.7 Out of scope

Text an app draws as pixels (a game, a canvas, an image of text) has no
accessibility element and is not in a snapshot. Apps that hide their
elements from accessibility are seen as VoiceOver would see them.

## 2. In the device: the UI agent

`libYcodeUIAgent.dylib` (`ycode/SimGuestAgents/uiagent/YcodeUIAgent.m`, built
by `SimGuestAgents/build-uiagent.sh` with the iOS simulator SDK, shipped in
the guest tools) is loaded into apps Ycode launches through
`DYLD_INSERT_LIBRARIES` (ycode-simd stages it into
`<device>/data/Library/Ycode/lib/`; `YCODE_SIM_UI_AGENT=0` on the host, or
`YCODE_UI_AGENT_DISABLE=1` in the app's environment, turns it off). After the
app finishes launching it connects to `/var/run/dev.ycode.ui-agent`, which
the device host answers (the VMM's host stream sockets), says hello (pid,
bundle ID, name, state) and answers requests on the app's main queue:

| op | answer |
|---|---|
| `snapshot` | the windows of the app's foreground scenes, front to back, as §1.3 describes (`elements`, `screen`, `keyboardShown`, `guestMilliseconds`) |
| `perform` `{element, action}` | `accessibilityActivate`, `accessibilityIncrement`/`Decrement`, or a custom action by name |
| `insertText` `{text}` | `insertText:` on the first responder (text a US keyboard cannot type) |
| `openURL` `{url}` | `UIApplication.open` |
| `push` `{payload}` | the app delegate's remote-notification method, and a local notification for `aps.alert` |
| `terminate`, `ping` | |

Frames: a 4-byte big-endian length and a JSON object (`AXAgentChannel.swift`).
It uses only public UIKit/UIAccessibility API; nothing of Apple's testing or
accessibility tooling is involved.

## 3. On the host: ycode-simd's agent host

`ycode/Sources/ycode-simd/UIAgentHost.swift` keeps the agents' connections
(the frontmost app is the active agent that said hello last), feeds touches,
keys and buttons into the device's HID input (the viewer's bridge, or one of
its own when the device runs without a viewer), and runs `AXDriver`. Control
commands (`ycode-sim --device D --control agent …`, the same socket the other
device commands use, so it works locally and over ssh):

| command | answer |
|---|---|
| `agent act <base64url AXAction JSON>` | `ok <AXActionResult JSON>` |
| `agent apps` | the connected agents |
| `agent launch <bundle id> [<base64url URL>]` | opens the app with the agent (`ylaunch open --relaunch`), waits for its hello |
| `agent terminate <bundle id>` / `agent openurl …` / `agent push <id> <payload>` | |
| `agent logs` | the apps' output files and the device's crash reports |

The driver settles after each action: it takes snapshots until two in a row
have the same shape (roles, labels, values, frames rounded to a point), at
least 0.25 s and at most 3 s after the input, and returns the last.
Taps go to the centre of the visible part of the element; scrolls drag
between 15 % and 85 % of the area so they never start on a screen edge;
typing presses US-keyboard HID keys (Return, Cmd-A for replace) and inserts
anything else as text.

## 4. `ycrun ui`

`ycode/Sources/YcodeSimControl/YcrunUI.swift`, `SimAgentClient.swift`.
`ycrun ui --help` lists the verbs: `snapshot [--all]`, `find`, `tap`,
`long-press`, `type`, `swipe`, `scroll`, `scroll-to`, `press`, `perform`,
`wait`, `expect`, `launch`, `terminate`, `openurl`, `push`, `apps`,
`logs [--app ID|--device] [--follow]`, `crashes`. Targets: `@e12`, `x y`, a
label, or `--label/--contains/--id/--role/--value/--match/--index`. Every
action prints its message with the time and the next screen as text;
`--json` prints the `AXActionResult`; `--quiet` only the message. Exit 0 when
the action (or check) succeeded, 1 when not, 64 for usage errors. Placement
options (`--local`, `--remote`, `--host`) work as for `ycrun simctl`.

Existing verbs cover the rest: `ycrun simctl install|launch|terminate`,
`location`, `ui appearance`, `io screenshot`, `spawn`.

## 5. MCP: `ycrun mcp` and `ycode mcp`

`SimAgentTools.swift` is one table of tools; `ycrun mcp`
(`SimAgentMCPServer.swift`, stdio, MCP 2025-06-18/2025-03-26/2024-11-05)
serves it without the IDE, and `ycode mcp` adds the same tools to its own
(`YcodeMCP/YcodeTools+SimAgent.swift`). Tools: `ui_snapshot`, `ui_find`,
`ui_tap`, `ui_long_press`, `ui_type`, `ui_swipe`, `ui_scroll`,
`ui_scroll_to`, `ui_press`, `ui_perform`, `ui_wait`, `ui_expect`,
`device_launch_app`, `device_terminate_app`, `device_open_url`,
`device_push`, `device_logs`, `device_crash_reports`, `device_set_location`,
`device_set_appearance`, `device_screenshot`. Each answers the screen as text
(the model reads it) and the `AXActionResult` as `structuredContent`; a
failed action or check is a result with `isError: true` and the reason, not a
protocol error. The Ycode skill (`AgentSkill.swift`) describes the loop.

Register: `claude mcp add ycode-sim -- ycrun mcp` (or `ycode mcp`).

## 6. Live proof (the Thor, iOS 27.1, iPhone 18 Pro)

`ycode/Tests/YcodeSimControlTests/SimAgentLiveTests.swift` (runs with
`YCODE_SIMAGENT_LIVE=1`; see its header) follows one script twice: through
`ycrun ui` (a process per call) and through `ycrun mcp` with a small MCP
client in Swift (initialize, tools/list, tools/call over stdio). The script:
open Settings, take the screen, find "General" by its label, tap it, wait for
"About", tap the back button (`--role button --label Settings`), type
"Wallpaper" into the search field (`--into --role searchField`, which taps it
first), check the field holds exactly that text, and wait for the search's
answer naming it.

Run 2026-12-11 00:20 (both tests passed; the 1-minute load was 33 before and
56 after, above the 28 at which timings stop being representative, so these
are upper bounds):

| step | ycrun ui (ms) | MCP (ms) |
|---|---|---|
| launch Settings with the agent | 11 201 | 13 428 |
| snapshot (28 elements) | 660 | 1 801 |
| wait for "General" | 1 310 | 461 |
| tap "General" (incl. settle) | 3 639 | 4 144 |
| wait for "About" | 66 | 49 |
| tap back | 2 076 | 2 115 |
| type "Wallpaper" into the search field | 5 776 | 8 006 |
| expect the field's text | 63 | 60 |
| wait for the search's answer | 81 | 36 |
| MCP initialize / tools/list (21 tools) | | 18 / 10 |

Runs 2 and 3, 2026-12-11 00:55–00:58, with the final build (both routes
passed each time; load 44 → 42 and 42 → 33, still above 28: to remeasure on
a quiet machine). Run 3, in ms, ycrun ui / MCP: launch 10 457 / 11 582,
snapshot 921 / 774, wait "General" 1 172 / 678, tap "General" 3 189 / 3 073,
wait "About" 74 / 46, tap back 1 870 / 1 537, type 4 940 / 5 214, expect
74 / 46, wait for the answer 53 / 38; MCP initialize 17, tools/list 10. (Run
2's first `ycrun ui launch` took 80 s: the app's first launch on a cold
device.) Results: `SimAgentLiveTests` writes them as JSON and transcripts to
`$YCODE_SIMAGENT_REPORT`.

A call that only reads the screen costs one snapshot in the guest (5–40 ms
when the app is idle) plus the process and control-socket round trip
(about 60 ms for `ycrun ui`). Actions are dominated by the settle (the screen
must be unchanged for 0.5 s) and, for typing, by one key press per character.
The search answered "No Results for “Wallpaper”" because the fresh device was
still building its search index ("Optimizing Search and Siri").

## 7. Ycode decisions and limits

- **Application accessibility is turned on** in the device (AX domain
  `ApplicationAccessibilityEnabled` = 1 and the two setter notifications,
  simulator-features.md §4.9, without VoiceOver) before `launch`: SwiftUI
  builds no accessibility elements without it (the first live snapshot of
  Settings without it had 14 empty cells with zero frames). It stays on for
  the device.
- Only apps launched with the agent are read. SpringBoard (the home screen,
  alerts it shows, the lock screen) is not: after `press home` the snapshot
  is empty with a note once the app reports it is in the background (under
  load that can take more than the action's settle, so the snapshot right
  after `press home` may still list the app). Candidate: an agent in
  SpringBoard.
- Elements covered by another view are still listed when their frames are on
  the screen (the previous page of a navigation stack can stay in the
  hierarchy during a transition); the hit test follows the tree, not the
  pixels.
- A reference survives scrolling and value changes; when an app rebuilds a
  container (going back in Settings), its children get new references.
- Status bar override, the system log stream (`log stream`) and keyboard
  layouts other than US are not covered (candidates).
