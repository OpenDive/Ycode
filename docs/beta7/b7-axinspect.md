# Beta 7: B7-AXINSPECT (Accessibility Inspector)

Workstream B7-AXINSPECT of 1.0.0-beta.7: an Accessibility Inspector in both
IDEs, opened by **Ycode ▸ Open Developer Tool ▸ Accessibility Inspector**.
Clean room: written from `specs/ide/accessibility-inspector.md`, Apple's
public documentation that spec cites (Accessibility Inspector, "Inspecting
the accessibility of the screens in your app", "Performing accessibility
audits for your app", "Testing system accessibility features in your app",
`XCUIAccessibilityAuditType`, `UIAccessibility`), the Human Interface
Guidelines, WCAG 2.2, Ycode's simulator settings
(`specs/ide/devices.md`, `YcodeSimFeatures`) and Ycode's own code.

## Decisions

- **Packaging: a window inside the IDE**, not a separate executable (spec
  §1 proposes one). A second app would need its own product in
  `Package.swift` (a hot file), its own menu bar, bundling and launch
  plumbing on both platforms, and a way to find the IDE's simulators; the
  window shares the IDE's process, its simulator connections and its
  settings plumbing. The menu command is the same. One window per app
  (`AccessibilityInspectorWindowController.shared` on macOS, the
  `accessibility-inspector` scene on Linux).
- **The screen column.** The spec's inspector is a narrow column that
  highlights on the target's own screen. Ycode adds, at the window's left,
  the target's current screen (the simulator's framebuffer) with the
  highlights drawn over it; Target an element works over that picture.
  Drawing the highlight inside the Device Hub's simulator view too is a
  candidate (another workstream's files).
- **Save Audit Report As… and the calculator** live in the inspector
  window: a save button in the Audit section, and the calculator as a card
  at the top of the section (toolbar button and ⌥⌘C while the window is
  key). The IDE's File menu and its ⌥⌘C are the IDE's own commands, so the
  spec's menu placement is not copied.
- **Settings switches whose simulator setting is OPEN** (spec §8) are
  shown disabled with the tooltip "Not available for Ycode simulators yet":
  Invert colors, Full Keyboard Access, Differentiate without color, On/Off
  labels, Bold text. The others go through the simulator's settings grammar
  (`SimSettingsCommand`): Increase contrast, Reduce transparency, Reduce
  motion and Button shapes (`accessibility <switch> on|off`), Grayscale
  (`ui color-filter grayscale|none`), Dynamic Type (`ui content_size <size>`,
  12 steps).
- **Audit types**: the seven of the iOS family with their public
  `XCUIAccessibilityAuditType` bits (`AXAuditKind.xcuiBit`): Contrast 1<<0,
  Element detection 1<<1, Hit region 1<<2, Element description 1<<3,
  Dynamic Type 1<<16, Clipped text 1<<17, Traits 1<<18. Parent/child
  (1<<33) and Action (1<<32) are macOS-target types; Ycode's inspector has
  no Mac targets yet.
- **Names.** The inspector's own model types are `AXInspector…`
  (`AXInspectorSnapshot`, `AXInspectorElement`, `AXInspectorTrait`,
  `AXInspectorAction`) so they don't clash with B7-SIMAGENT's `AXSnapshot`,
  `AXElement`, `AXTrait`, `AXAction` in `YcodeSimFeatures`, which the same
  files import; the live source maps theirs onto these.
- **Speak** says the element's description through the `onSpeak` hook and
  the status line; no speech engine is wired yet (candidate).

## Where things are

| Piece | Files |
|---|---|
| Values from the spec and public sources (one place) | `ycode/Sources/YcodeIDECore/AccessibilityInspector/AXInspectorConstants.swift` |
| Sizes, symbols (both IDEs) | `AXInspectorLayout.swift` |
| Snapshot model (elements, traits, actions, frames, pixels, JSON) | `AXInspectorSnapshot.swift` |
| Audit engine (pure), WCAG 2 contrast, fix suggestions | `AXAudit.swift` |
| Captures, HTML report, PNG writer | `AXAuditReport.swift` |
| Contrast calculator | `AXContrastCalculator.swift` |
| Data-source protocol, targets, settings | `AXInspectorSource.swift`, `AXInspectorSources.swift` |
| Sample app (fixture source) | `AXFixtureSource.swift` |
| B7-SIMAGENT's snapshot as the inspector's tree (pure) | `AXInspectorLiveMapping.swift` |
| Live source (the simulators) | `ycode/Sources/YcodeSimControl/AXInspectorLiveSource.swift` |
| The window's state (shared by both IDEs) | `AXInspectorModel.swift` |
| macOS window | `ycode/Sources/YcodeUI/AccessibilityInspector/*.swift` |
| Linux window | `ycode/Sources/ycode-ide/AccessibilityInspector{Window,Panes}.swift`, `ycode/Sources/YcodeIDEShell/ShellAXInspectorModel.swift` |
| Linux walk | `ycode/Sources/ycode-ide/ShellDriver+B7AXInspect.swift` |

Hook lines in other files: `CommandTable.swift` (the menu item after Device
Hub), `AppCommands.swift` (the action), `MenuBarDelegate.swift` (an
installed app of the same name is not listed twice),
`ShellAppModel+MenuActions.swift` (state and perform), `YcodeIDEApp.swift`
(the Linux window scene), `ShellDriver.swift` (`YCODE_IDE_B7AXINSPECT`),
`Package.swift` (`YcodeSimControl` depends on `YcodeAssetCatalog` for PNG
decoding), and the menu expectations in `MenuBarBehaviorTests`,
`MenuBarGoldenTests`, `B7FixWiringShellTests`.

## The data contract

`AXInspectorSource` (async): `targets()`, `snapshot(of:)` → `AXInspectorSnapshot`
(the element tree with label, value, hint, identifier, traits, frame in
screen points, is-accessibility-element, actions, text metrics, user input
labels, language, focus), `screenshot(of:)` → `AXPixels` (RGBA, scale),
`perform(_:on:target:)`, `settings(of:)`, `send(_:to:)` (settings words) and
`notifications(of:)`. The JSON form of a snapshot (`AXInspectorSnapshot.encoded()` /
`decode`) is lenient: unknown traits and missing fields are tolerated.

`AXInspectorSources.standard()`: the sample when `YCODE_AXINSPECT_FIXTURE=1`,
else the live source registered in `AXInspectorSources.live`, else none
("No running Ycode simulators"). Both IDEs register the live source
(`AXInspectorLiveSource.register()`) when the window first opens.

### The live source (B7-SIMAGENT's contract, `docs/beta7/b7-simagent.md` §1–§4)

| Inspector | From |
|---|---|
| Targets | ycrun's host (this machine on arm64 Linux, else the simulator host over ssh): its booted devices (`withStates`), each with the app whose UI agent is in front (`agent apps`: the active one, else the last to connect). Target id `<host>/<UDID>`. |
| Hierarchy | `agent act {"op":"snapshot"}` → `AXSnapshot`. The app is the root ("Application"); windows and elements follow in VoiceOver's order (§1.3). References `@eN` are the element ids. Roles: the snapshot's word with a capital ("navigationBar" → "NavigationBar"), "text" → "StaticText", "group"/"element" → "Other". Traits by name; `enabled: false` adds Not Enabled, `selected` adds Selected; a placeholder stands in for an empty value. Actions: `activate`, `increment`, `decrement`, `escape`, `magicTap`, `custom:<name>`. Guest ids are dropped. |
| Picture | the device's screenshot (PNG, decoded with `YcodeAssetCatalog.PNG`); scale = picture width ÷ the snapshot's screen width. |
| Activate and the other actions | `agent act {"op":"perform", …}` on the element's reference; scroll actions are `scroll` of the element's content by one page. The status line shows the agent's message ("Activate: …"); the window takes the screen again. |
| Settings and Dynamic Type | the device's settings commands (`--settings` for the state, `--accessibility`/`--ui` words to change). |
| Notifications | not in the contract: the section stays empty for live targets. |
| Text metrics (font size, lines) | not in the contract: the clipped-text and Dynamic Type checks work only from traits and frames on live targets. |

The home screen (SpringBoard) is not readable yet. When it is in front, or no
app with Ycode's UI agent runs, the window says: "The home screen can't be
inspected yet. Open an app with Ycode's UI agent (run it from Ycode, or
`ycrun ui launch <bundle id>`), then choose it again." Apps must be opened
with the agent after `ApplicationAccessibilityEnabled` is set (`ycrun ui
launch` does both); an app launched otherwise shows no elements.

## Running it

- Mac, focused tests:
  `swift test --skip-build --scratch-path <cache> --filter 'AXInspectorEngineTests|B7AXInspectUITests|B7AXInspectShellTests'`
  (after `swift build --build-tests`). `YCODE_AXINSPECT_SHOTS=<dir>` saves
  `mac-ax-*.png` and `mac-ax-report.html`.
- Linux walk: `YCODE_AXINSPECT_FIXTURE=1 YCODE_IDE_B7AXINSPECT=<prefix> ycode-ide`
  (without `YCODE_AXINSPECT_FIXTURE`: the live simulators). On the
  simulator host it runs on a headless Weston with SDL 3
  (`WAYLAND_DISPLAY=<socket> SDL_VIDEODRIVER=wayland
  LD_LIBRARY_PATH=<sdl3 dir> OV_SDL3_LIBRARY=<sdl3 dir>/libSDL3.so.0
  OV_MENU_BAR=inline OV_QUIT_AFTER=400`), or with no display at all
  (`OV_PLATFORM=headless OV_MENU_BAR=inline`). Writes `<prefix>-ax-*.png`
  and `<prefix>-ax-report.html`, prints one line per check and
  `axinspect: ok`. On SDL the Welcome window's menu popup does not open
  for the automation (no popup appears), so that walk opens the window
  through the menu item's action and says so; the headless back end and
  `B7FixWiringShellTests` check the menu path.
- Live test: `YCODE_AXINSPECT_LIVE=1 YCODE_AXINSPECT_REPORT=<dir> swift test
  --skip-build --filter AXInspectorLiveTests` on the simulator host with a
  booted device and an app opened with `ycrun ui launch <bundle id>`
  (ycrun's own settings in the environment).

## Live run (the Thor, iOS 27.1, iPhone 18 Pro, 2026-12-11)

Device `ycode-axinspect-1` inside the shared device slot; Settings opened
with `ycrun ui launch com.apple.Preferences`. The simulator ran from this
branch's release `ycode-simd` with the guest tools, shim and host libraries
B7-SIMAGENT built (copied) and the shared shader translator.

Run 2 (02:00–02:02, 1-minute load 41 before the test, 38 after; above 28,
so the times are upper bounds), `AXInspectorLiveTests` passed:

| step | result |
|---|---|
| targets and first snapshot | 2 772 ms: "ycode-axinspect-1 — Settings", iOS 27.1; 402×874 pt, 29 elements, 13 in VoiceOver order |
| screenshot | 1206×2622 px, scale 3 (matches the snapshot) |
| settings | reduce motion off, content size large |
| audit, all checks | 2 650 ms: 17 issues (2 Element description, 2 Hit region, 2 Contrast, 11 Traits) |
| Activate "General" | 4 998 ms: "Activate: activate on @e6 button \"General\"", the screen taken again |
| home button, then the window | 3 257 ms: "The home screen can't be inspected yet. …" |

The 11 Traits issues were Settings' rows (button and static text inside a
cell): the check now skips a cell's content (an engine test covers it); this
was not re-run live. The Linux IDE walk against the same device (headless
Weston, SDL 3) passed 14 checks: the live hierarchy and picture, hover and
click with the pointer, Next, the audit with capture and Show Element, the
report, Reduce Motion and Dynamic Type on the device (put back afterwards),
the calculator. Activate's check timed out in the walk (the walk waited 4 s;
the action took longer): the walk now waits up to a minute on live targets,
not re-run live. Run 1 (01:45, load 64) found two problems fixed for run 2:
the window drew nothing until the picture arrived, and the live test read the
screen before the app had gone to the background.

## What is left

- Accessibility notifications and text metrics from the guest agent (not in
  B7-SIMAGENT's contract yet), and SpringBoard as a target.
- The guest keys of the five disabled switches (spec §8 OPEN).
- Speech for Speak and Auto-navigate; the highlight inside the Device Hub's
  simulator view; Mac (macOS app) targets with Parent/child and Action
  audits; a separate inspector app if packaging later wants one.
