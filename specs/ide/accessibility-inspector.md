# Accessibility Inspector

Ycode product: a separate executable `YcodeAccessibilityInspector` (Ycode
decision; it gets its own menu bar like the reference) with a library
`YcodeAccessibility` (target discovery, element model, audits, settings
back ends). Launched from Ycode ▸ Open Developer Tool ▸ Accessibility
Inspector. macOS and Linux builds are one to one in layout
(`specs/ide/cross-platform-parity.md`); only the back ends differ (§8).

The reference: `Accessibility Inspector.app` inside Xcode's
`Contents/Applications/`, bundle identifier
`com.apple.AccessibilityInspector`, version 5.0 (193.1), minimum macOS
14.0, opened from Xcode ▸ Open Developer Tool ▸ Accessibility Inspector.
It talks to devices through a bundled audit framework and an audit XPC
service.

## 1. Window

One main window, sized to a narrow inspector column (OPEN: default size;
default 340 × 640 points, resizable, minimum width 300).

Toolbar, left to right:

| Item | Behaviour |
|---|---|
| Target chooser (popup) | Lists the Mac first, then connected devices and booted simulators by name; while a device connects it reads "<name> (Connecting)". For the Mac, the popup's second level lists running apps; for a device, a separate **process** popup appears beside it. The first process entry is **All processes**, which follows the foreground app. "No target" when none. |
| **Target an element** (crosshair) | Toggles point inspection (⌥Space). While on, hovering (Mac) or the pointer over the device view picks the element under it; clicking (Mac) or tapping (device) selects it and ends the mode. |
| Section switcher | Three segments: **Inspection**, **Audit**, **Settings** (icons: magnifier, warning triangle, sliders; Ycode draws its own icons). |

Window ▸ **Show Color Contrast Calculator** (⌥⌘C) opens a separate
window (§6). File ▸ **Save Audit Report As…** (§4.4).
Inspection ▸ **Disable Auto-Interact into Elements** / **Enable
Auto-Interact into Elements** (toggle, §3.3), **Enable/Disable Point to
Inspect**, **Start/Stop inspection follows point** (the selection keeps
following the pointer without clicking), and a point-inspection mode
choice: **Inspect on next action only** (default) or **Inspect on all
actions**. View: **Show/Hide Element Class Name**, **Show/Hide Internal
Attributes**, **Show/Hide Elements Preview**. OPEN: exact menu titles
and key equivalents beyond ⌥Space, ⌃⌘←/→ and ⌥⌘C; default: the items
above in menus named File, Edit, View, Inspection, Window, Help.

The inspected element is outlined on the target (a green highlight on
the Mac or in the device's display; Ycode draws it as an overlay window
on the Mac and in the Ycode simulator view).

## 2. Targets

- **This Mac**: every running app with a user interface.
- **Devices**: connected iPhone, iPad, Apple Watch, Apple TV, and booted
  simulators (Apple Vision Pro: OPEN, default listed like the others) (the reference lists the device, then
  its processes). Process labels show the app name; Mac Catalyst apps
  carry a "Catalyst" marker.
- Changing the target clears the inspection, keeps audit results per
  target, and shows "Target application changed." as a transient note
  (OPEN placement; default under the toolbar for 3 s).
- Ycode back ends: §8.

## 3. Inspection section

### 3.1 Layout

A **preview** at the top (a snapshot of the selected element, with a
short spoken-style description under it; hideable), the navigation bar
(§3.3), then collapsible groups. Collapsed state is remembered per
platform; by default only **Basic** is open, for each of macOS, iOS,
watchOS and tvOS.

| Group | Contents |
|---|---|
| **Basic** | The properties assistive technologies read first: Label, Value, Traits (iOS family) or Role/Subrole/Role description (macOS), Identifier, Hint/Help, User Input Labels (iOS family), and an **Edit** control on settable values |
| **Actions** | One row per action the element supports, each with a **Perform** button: Activate (default action), Increment, Decrement, Scroll Left/Right/Up/Down, Escape, Magic Tap (iOS family), Show Menu, Press, Confirm, Cancel, Raise (macOS), plus each custom action by its name |
| **Element** | Detailed properties: class (when Show Element Class Name is on), frame shown as `x=… y=… w=… h=…`, activation point, language, enabled, focused, selected, is-accessibility-element, elements it links to (each with a button that moves the selection to that element), text range values shown as `loc=… len=…`, and with **Show Internal Attributes** the platform's remaining attributes |
| **Hierarchy** | The path from the application root to the element as a tree; selecting a row selects that element; a toggle shows its children |
| **Notifications** | The accessibility notifications the target app posts (layout changed, screen changed, announcement, value changed …) as a list with time and element; needs a single app as target ("target app required" otherwise) |

Values: strings plain; empty strings, arrays, dates, URLs and paths show
as "Empty …" placeholders; booleans True/False; elements as their
description; missing description as "<empty description>"; ignored
elements as "<ignored>". OPEN: exact rows, actions and order per
platform; default: the public attributes and actions of
`UIAccessibility` (iOS family) and of `NSAccessibility` (macOS), in the
order above. OPEN: whether **Show/Hide Elements Preview** controls this
preview or a preview in the audit list; default this preview.

### 3.2 Editing

Settable attributes (value of a slider, text of a field, …) have an
edit control; committing sets the attribute on the target and re-reads
it.

### 3.3 Navigation (VoiceOver order)

Buttons: **Previous**, **Auto-navigate** (play/stop; walks from the
current element to the end of the screen, speaking each), **Next**,
**Speak** (reads the selected element the way VoiceOver would), **Jump to
the first element**, **Jump to last element**. ⌃⌘← and ⌃⌘→ are previous
and next. With **Auto-Interact into Elements** on (default), next/previous
descend into containers; off, they visit siblings only.

## 4. Audit section

### 4.1 Running

With a target chosen, **Run Audit** and an **Options** menu appear. The
audit inspects the current screen of the target app and adds a result
named "Audit <n>" (numbered from 1 per target); while it runs the button
reads "Auditing…". Earlier results stay above it, collapsed; a clear
control asks "Clear results?" before removing them.

### 4.2 Audit types

Options menu check boxes (all on by default), by target platform:

| Type | Platforms | Finds | XCUI audit type (bit) |
|---|---|---|---|
| Element description | all | elements without a useful label (none, the image name, or redundant with the trait) | `sufficientElementDescription` (1<<3) |
| Hit region | all | interactive elements smaller than the minimum hit area (44 × 44 pt on iOS) | `hitRegion` (1<<2) |
| Contrast | all | text whose contrast ratio with its background is below the threshold | `contrast` (1<<0) |
| Element detection | all | visible content not reachable by assistive technologies | `elementDetection` (1<<1) |
| Clipped text | iOS, watchOS, tvOS | text truncated or clipped by its container | `textClipped` (1<<17) |
| Traits | iOS, watchOS, tvOS | missing or conflicting traits (a control without the button trait, …) | `trait` (1<<18) |
| Dynamic Type | iOS, watchOS, tvOS | text that does not scale with the content size category | `dynamicType` (1<<16) |
| Parent/child | macOS | elements whose parent/child links are inconsistent | `parentChild` (1<<33) |
| Action | macOS | elements whose actions are missing or do nothing | `action` (1<<32) |

The bit values are those of `XCUIAccessibilityAuditType` (all = every
bit set). The checks are the same ones `XCUIApplication`'s
`performAccessibilityAudit(for:_:)` runs in UI tests; Ycode shares one
implementation between the inspector and its UI test runner
(`specs/ide/testing.md`). OPEN: each check's exact thresholds; defaults:
44 pt hit region; contrast 4.5:1 for text under 18 pt regular / 14 pt
bold and 3:1 at or above it (Apple's Human Interface Guidelines and
WCAG 2 AA).

### 4.3 Results

- Result header: the name, then one count per issue type.
- Grouping: **Group by Audit** (default) or **Group by Screen** ("Screen
  <n>"). **Show/Hide Ignored Elements** includes or hides issues on
  elements the app marks as not accessibility elements.
- Issue row: an icon for the type, a one-line description (the compact
  description), the element (its label or class), a disclosure that
  shows the detailed description, a **Capture** button (screenshot of the
  screen with the element outlined in blue), and a **Fix suggestions**
  button (a popover with concrete advice). Single click highlights the
  element on the target; double click selects it in Inspection.
- Fix suggestion style: one or two short imperative lines naming a
  concrete change. Contrast suggestions name colors as hex sRGB values
  ("try text color <hex>", "or background color <hex>", or both) and a
  pass line: the smallest regular and bold point sizes that pass ("Passes
  <n>pt Regular and <m>pt Bold"), or that it passes for any size, or that
  it fails for all sizes. Other types: advice naming the API to use
  (set an accessibility label; make the hit area at least 44 × 44; use a
  text style that supports Dynamic Type; allow the label to wrap; add the
  button trait; …). OPEN: the exact sentences; Ycode writes its own
  wording in this style.

### 4.4 Report

File ▸ Save Audit Report As… writes one HTML file holding every result:
for each issue the type, description, detailed description, fix
suggestions and the capture. OPEN: the markup; default a self-contained
file (images as data URLs), one section per audit, one table row per
issue, headings "Issue:" and "Fix Suggestion:".

## 5. Settings section

Switches and sliders that change the **target device's own** accessibility
settings, live (the app reacts without relaunch):

| Setting | Control | Platforms |
|---|---|---|
| Invert colors | switch | all |
| Increase contrast | switch | all |
| Reduce transparency | switch | all |
| Reduce motion | switch | all |
| Full Keyboard Access | switch | all |
| Differentiate without color | switch | all |
| Grayscale | switch | iOS, watchOS, tvOS |
| Button shapes | switch | iOS, watchOS, tvOS |
| On/Off labels | switch | iOS, watchOS, tvOS |
| Bold text | switch | iOS, watchOS, tvOS |
| Dynamic Type | slider over the content size categories, extra-small … accessibility-extra-extra-extra-large (12 steps) | iOS, watchOS, tvOS |

Each control shows the device's current value when the section opens and
follows changes made elsewhere (the Settings app, the Simulator menu).
The setting stays changed after the inspector quits (OPEN; default as
stated, since it is the device's own setting). OPEN: whether a
second, generic slider exists for some platform (the reference has a
non-font slider view; default none) and whether the Dynamic Type slider
has 7 steps when larger accessibility sizes are off (default 12 always).

## 6. Color Contrast Calculator

A small window: two color wells (text and background) with eyedroppers,
the contrast ratio as a number with one decimal ("4.5:1" style), a font
size and weight choice, and a pass/fail line for that size against the
threshold of §4.2 plus the same "Passes …pt Regular and …pt Bold" line.
OPEN: the controls beyond the two colors and the ratio; default as
listed. The ratio is the WCAG 2 relative-luminance ratio of the sRGB
colors.

## 7. Behaviour details

- Point inspection on a device target maps the pointer over the device's
  screen (the Simulator window, or Ycode's simulator view) to device
  points.
- While a sheet or alert is up in the target app, inspection and audits
  work on it like any screen.
- Settings and audits need a target; without one their sections show
  "No target" and disable their controls.

## 8. Ycode back ends

| Target | Inspection and audit | Settings |
|---|---|---|
| This Mac (macOS) | Public Accessibility API: `AXUIElementCreateApplication`, attribute and action names, `AXUIElementCopyElementAtPosition` for point inspection, `AXObserver` for notifications; needs the Accessibility permission (the inspector asks once and explains) | Read through `NSWorkspace`'s `accessibilityDisplayShould…` properties; changing them is not public: the switches open the matching System Settings pane (Ycode decision) |
| This Linux machine | AT-SPI over D-Bus for running applications (Ycode decision; parity with the Mac target) | Read and set through the desktop's settings where they exist (high contrast, reduce motion, text scaling); others disabled |
| Ycode simulator devices (macOS and Linux hosts) | Through Ycode's guest agent (`specs/simulator/simulator-features.md` §6): it returns the element tree, attributes and actions of the foreground app and performs actions. OPEN: how the guest exposes another app's accessibility tree; until the dirty room records it, inspection and audit for simulator targets report "Inspection of this target is not available yet" | The guest-state writes of `simulator-features.md` §4 for Increase contrast, Reduce transparency, Reduce motion, Button shapes (Show Borders), Grayscale (color filter), Dynamic Type (text size). OPEN: the guest keys for Invert colors, Full Keyboard Access, Differentiate without color, On/Off labels and Bold text; until recorded, those switches are disabled for simulator targets |
| Physical devices, Apple's simulators | Not supported (Ycode decision); listed as unavailable | — |

The audit checks run on the element tree Ycode gets from the back end
(the same code for every target), plus a screenshot for the contrast
and clipping checks.

## Evidence

- §1 opening from Xcode, the target menu and separate process menu for
  devices, Target an element and ⌥Space, the three sections, the green
  highlight, Show Color Contrast Calculator ⌥⌘C, Save Audit Report As…,
  Disable Auto-Interact into Elements: Apple's documentation
  "Accessibility Inspector", "Inspecting the accessibility of the screens
  in your app", "Performing accessibility audits for your app", "Testing
  system accessibility features in your app"; WWDC16 session 407 and
  WWDC19 session 257 (level 1). Bundle identifier, version, minimum
  macOS, location, audit framework and XPC service, nib names (one per
  view: inspector sections, cells for text, actions, trees, value lists,
  editing, preview; audit issues and options popover; device settings
  checkbox, slider and font slider; color contrast; notifications;
  preferences), toolbar image resource names (magnifier, warnings,
  control, check), default-open Basic groups per platform
  (`DefaultPreferences.plist`), and the labels "All processes",
  "(Connecting)", "No target", "Catalyst", the View and Inspection item
  titles, "Audit <n>", "Screen <n>", "Group by …", "Show/Hide Ignored
  Elements", "Clear results?", "Auditing…", the value placeholders and
  the contrast suggestion forms: the app bundle's `Info.plist`, resource
  file names and its English localization's keys and short values,
  read as metadata (level 4; no strings file copied).
- §1 window size, menu placement of the View/Inspection items, key
  equivalents other than those named: OPEN (default as stated).
- §3 group names and purposes, navigation buttons and their keys,
  auto-navigate, speak, Perform buttons, Quick Look style preview:
  documentation and WWDC16/19 (level 1). Attribute rows per platform:
  OPEN; defaults from the public `UIAccessibility` and `NSAccessibility`
  references (level 1). Editing and linked-element buttons, Notifications
  group, value placeholders: level 4 (resource and label names).
- §4 Run Audit, Options, per-platform types, result counts, disclosure,
  click/double-click, Capture, Fix suggestions, HTML report: "Performing
  accessibility audits for your app" (level 1). Type bits: the public
  SDK header `XCUIAccessibilityAuditTypes.h` (level 1).
  `performAccessibilityAudit`: WWDC23 session 10035 and the XCUIAutomation
  reference (level 1). Grouping, ignored elements, numbering, suggestion
  forms: level 4. Thresholds: Human Interface Guidelines (Accessibility,
  Color and contrast; Buttons hit area) and WCAG 2 (level 1); the
  reference's exact thresholds: OPEN.
- §5 setting list and platforms: "Testing system accessibility features
  in your app" (level 1); slider views: level 4; live application:
  WWDC16 407 (level 1). Simulator mapping:
  `specs/simulator/simulator-features.md` (levels 3–4 from that spec).
- §6: WWDC19 257 and the documentation (level 1); nib name (level 4);
  controls beyond colors and ratio: OPEN.
- §8: Apple's public Accessibility (ApplicationServices `AXUIElement`)
  and `NSWorkspace` references (level 1); AT-SPI (freedesktop, level 1);
  the rest Ycode decisions (no level).
- Not done, by rule: the app was not launched or driven; no screenshots;
  no decompilation.
