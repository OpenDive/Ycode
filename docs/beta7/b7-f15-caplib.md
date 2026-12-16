# B7-F15-CAPLIB: the capability library (beta 7 fix round, second pass)

Branch `b7-f15-caplib`, based on `f503cc38`. Clean room: only `specs/`
(`workflows-observed.md` §5 and its 2026-12-15 placement decision),
Ycode's own code and Apple's public documentation (Bundle Resources ▸
Entitlements, App Sandbox, Hardened Runtime, Information Property List,
MediaExtension, "Enabling enhanced security for your app") were read.

## What changed

1. **In-window on both platforms.** Linux no longer opens the library in a
   window of its own: `CapabilityLibraryLayer` (`ycode-ide`) draws the same
   681 × 504 panel centred inside the workspace window, with the macOS
   panel's 18-pt corner radius, a shadow and a 1-px edge. Escape closes
   it, a click outside it closes it, adding closes it, and the filter text
   is kept between openings. The `Window` scene, `CapabilityLibraryWindow.swift`
   and the project editor's `onChange` hook are gone. macOS keeps its
   borderless panel attached to the workspace window (`CapabilityLibraryPanel`),
   centred over it, which is the in-window panel the decision describes;
   `CapabilityCatalog.isSeparateWindow` is now `false` (`isInWindowPanel`).
2. **Filter field.** Borderless, placeholder "Capabilities", caret in it on
   open (both, unchanged); typing filters; Return adds the selection and
   closes the library; **"No Matches"** now stands centred in the list when
   nothing matches (both). On Linux the first row is selected again after
   "No Matches" (it stayed empty before).
3. **Selection and glyphs.** The first row is selected on open, drawn as a
   rounded fill (radius 6) inset 10 pt from the list's edges: #2E4661 in
   dark (§5), #D5DEEA in light (Ycode's own: the same muted blue, light).
   The system blue highlight and white selected text are gone; the row's
   text and badge keep their colours (`CapabilityRowView.interiorBackgroundStyle
   == .normal` on macOS, `CapabilityCatalog.selectionFill(dark:)` on both).
   The badge palette was rebalanced: 69 % of the macOS list's badges were
   blue or indigo (the fallback colour was indigo). Blue is now networking
   and cloud only; the fallback is grey, and personal data (purple), files
   (brown), location (mint), Siri/notifications (indigo), devices and energy
   (green) have their own colours. Under a third of either list is blue.
4. **Detail pane.** Centred badge image, bold centred title, and a
   **left-aligned** description across the pane (macOS centred it before;
   Linux already left-aligned it). Every listed capability has its own
   one-sentence description, written by Ycode (`CapabilityDefinition.summary`
   and `CapabilityCatalog.listedOnlySummaries`).
5. **The first row couldn't be added.** The cause: the first row of the
   macOS list ("Account Creation Requires Phone Number") was one of 86
   names that the reference lists but Ycode's catalog had no payload for,
   so `canAdd` was false. `CapabilityPayloads.swift` gives 72 of them their
   payload from Apple's public documentation: the entitlement key and value
   type from its page (Boolean YES, an empty or documented array, an empty
   string), or, for privacy capabilities (Camera, Contacts, Desktop Folder,
   Location …), the Information Property List usage key as an empty
   `INFOPLIST_KEY_*` setting the user fills in (as Background Modes does).
   Every row of the macOS list adds except 5, and every row of the iOS list
   except 11 (below). Return, a double-click and `add(_:)` all work for the
   first row.

### Names still without a payload (owner/spec decision)

No public page names what these write, so they stay listed with
`notYetSupportedNote` and cannot be added (`CapabilityCatalog.payloadUnknown`):
App Attest Opt-In, App Transport Security Exception, Bluetooth (While In
Use), FSKit Mounter, Network Topology Observation (macOS list); Device
Discovery Pairing Access, FinanceKit Transaction Picker UI, Increased
Debugging Memory Limit, Media Sharing Extension, NFC Scan, Shallow Depth and
Pressure, SIM Inserted for Wireless Carriers, Tap to Share, VoIP (iOS list).
Making them addable needs a level-2/3 observation of what the reference
writes for each (a dirty-room spec addition to §5). "MDM Managed Associated
Domains" uses `com.apple.developer.associated-domains.mdm-managed`, named in
Apple's device-management material; its own Bundle Resources page wasn't
reachable.

## Files

- New: `ycode/Sources/YcodeIDECore/Project/CapabilityPayloads.swift`,
  `ycode/Sources/ycode-ide/CapabilityLibraryLayer.swift`,
  `ycode/Sources/ycode-ide/ShellDriver+B7F15CapLib.swift`,
  `ycode/Tests/YcodeUITests/B7F15CapLibUITests.swift`,
  `ycode/Tests/YcodeIDEShellTests/B7F15CapLibShellTests.swift`.
- Changed: `CapabilityCatalog.swift`, `CapabilityBadges.swift`,
  `CapabilityLibraryController.swift`, `ProjectEditorProjectTabs.swift`
  (the Linux library view), `ProjectEditorView.swift` (hook removed),
  `ProjectEditorShellModel+Sheets.swift` (reselect after "No Matches").
- Removed: `ycode/Sources/ycode-ide/CapabilityLibraryWindow.swift`.
- Hot shared files, one-line hooks: `WorkspaceView.swift`
  (`.overlay { CapabilityLibraryLayer(model: model) }`), `ShellDriver.swift`
  (the `YCODE_IDE_B7F15CAPLIB` switch and its `case` line). `YcodeIDEApp.swift`
  lost the capability library's `Window` scene (10 lines removed), and
  `ShellDriver+B7F14Settings.swift` lost its window screenshot line.
- Tests updated for the new behaviour: `B7F14SettingsUITests` (selected row
  style `.normal`), `B7ProjectModelTests` (the first row is addable; App
  Attest Opt-In is the unaddable example), `B7ProjectEditorShellTests`
  (the first unaddable listed name).

## How to run

- Mac: `swift build --build-tests --scratch-path <cache>`, then
  `swift test --skip-build --scratch-path <cache> --filter B7F15CapLib`.
  `YCODE_B7F15_SAMPLE=<copy of the recheck sample folder>` adds the sample
  project's test (the Parity macOS target's first row adds). Shots go to
  `ycode/.build-ide/b7f15-caplib-shots/`.
- Linux: `YCODE_IDE_B7F15CAPLIB=<prefix> ycode-ide <Parity.xcodeproj>` on a
  headless compositor: states `open`, `no-matches`, `camera`,
  `added-first`, `light`.

## Results

- Reproduced on the recheck's sample (a copy): the Parity macOS target's
  first row, "Account Creation Requires Phone Number", had `canAdd == false`
  before the change; now it adds (`theSampleProjectsFirstRowAdds`, Mac,
  and the Linux walk's `added-first` state).
- Mac focused: `B7F15CapLibUITests` 8 tests (with `YCODE_B7F15_SAMPLE`; 7
  without), `B7F15CapLibShellTests` 3 tests, all passed. Related suites
  (`ProjectEditorUITests`, `B7ProjectEditorUITests`, `B7F14Settings*`,
  `WorkflowsProjectEditorB4Tests`, `B7ProjectModelTests`,
  `B7ProjectEditorShellTests`, capability tests): 26 + 5 + 17 + 18 + 1
  tests, all passed.
- Linux (Thor, arm64, scoped): `B7F15CapLib|B7ProjectEditorShell|B7F14SettingsShell|B7ProjectModel`:
  20 tests in 3 suites and 18 tests in 1 suite, all passed.
- Linux walk (`YCODE_IDE_B7F15CAPLIB`, headless compositor, 1400 × 900
  window, the sample project): one window; the panel at 359,198, 681 × 504
  (centred); the selection fill at 369,237, 252 × 44 (10 pt in); "No
  Matches" centred in the list; the first row added and the library closed.
- `ycode/scripts/lint.sh`: 0 violations.

Screenshots (scratch, not committed):
`_agents/scratch/2026-12-15-b7-f15-caplib/shots/mac-*.png` (macOS) and
`shots-linux/caplib-{open,no-matches,camera,added-first,light}.png` (Linux).

## Candidates (not done here)

- The 14 `payloadUnknown` names need a spec of what the reference writes.
- The Linux bar's two toggles draw a grey capsule behind their glyphs
  even when off (Toggle `.button` style); the macOS toggles are bare.
- The macOS library is a borderless child panel (as Open Quickly); if the
  owner wants it to be a view inside the window's own view tree, that's a
  change to the window controller (a hot file).
