# Changelog

Notable changes to Ycode are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). The release workflow takes each release's notes from this file.

## [Unreleased]

### Added

- **Open HealthKit, workouts (R7):** the `HealthKit` package builds workouts with `HKWorkoutBuilder` (events,
  activities, statistics prorated to active time), saves and reads workout routes, heartbeat series and quantity series,
  and runs live `HKWorkoutSession`s with `HKLiveWorkoutBuilder` and a synthetic data source, on macOS and Linux.

### Fixed

- Removing a remote works with git older than 2.38, such as Ubuntu 22.04's 2.34, which refused it.
- On Linux, tooltips no longer appear after a click or stay over sheets and alerts. A click or a key cancels a tooltip
  that hasn't appeared yet, a sheet, alert, menu or popover that opens hides it, and while a sheet or alert is up only
  its own controls show tooltips.

## [1.0.0-beta.7] - 2026-12-16

Beta 7 takes an app the whole way. On an arm64 Linux machine, the Linux IDE creates a new iOS app, builds it with your
own SDK copy, signs it, and runs it on a Ycode simulator on the same machine, with its output in the console. Product ▸
Archive and the Organizer's Distribute App then archive it and export an `.ipa`, on both IDEs (an archive for App Store
Connect needs the device SDK; see Known limitations). Around that loop, the project editor, the scheme editor, the build
log, the debugger and source control gain their depth, and the Linux IDE gets its own project and scheme editors.
Ycode's simulators add the 27.2 runtimes and tvOS, and gain tools for agents, an Accessibility Inspector, a network
inspector, device pools, sharing by link and test runs.

### Added

- **An iOS app end to end on Linux:** see [docs/E2E-LINUX.md](docs/E2E-LINUX.md).
  - The destination menu lists this computer's own Ycode simulators, newest runtime first, and an iOS product opens on
    the newest iPhone. Run (⌘R) builds with your SDK copy, signs ad hoc, installs, launches, opens the simulator viewer
    and streams the app's output to the console. Stop saves the device, and a second Run rebuilds only what changed.
  - Settings ▸ Locations ▸ iOS Apps shows the iOS Simulator SDK, the linker and their status. A missing SDK is one issue
    that says how to fix it.
  - Ycode's own macro plug-ins let SwiftUI and SwiftData apps build on Linux: `@State`, `@Entry`, `#Preview`,
    `@Previewable`, `@Model`, `@Attribute`, `@Relationship`, `@Transient`, `@Query`, `@ModelActor`, and `#Predicate`,
    `#Expression` and `#bundle`. They ship in the Flatpak and the tarball.
- **Code signing without Apple's tools:** Ycode signs with its own signer on macOS and Linux, ad hoc or with a PKCS #12
  or PEM identity, with entitlements and the hardened runtime. An app signed on Linux passes the Mac's strict signature
  check.
  - Simulator builds are signed as a build step, with their entitlements. The build log has a Sign step, and signing
    problems are issues.
  - `ycode codesign` takes codesign's arguments, plus `--verify` and `--display`. A password comes from a file or an
    environment variable, never the command line.
  - Signing & Capabilities shows the real signing status on both IDEs: errors in red, warnings in yellow.
  - Provisioning profiles are read on Linux, too. On Linux, identities are kept encrypted, with their key in the desktop
    keyring or, if there is none, in a file only you can read.
- **Accounts:** one Accounts pane on both IDEs.
  - App Store Connect API keys: Ycode stores the key ID, the issuer ID and the file's path, not the private key.
  - Manage Certificates… imports a `.p12` (its password is asked for, never stored), creates Apple Development and Apple
    Distribution certificates, and removes them. Import Profiles… and Download Manual Profiles are there, too.
  - **Apple Account sign-in:** + ▸ Apple Account, then your password and a two-factor code. Your teams are listed and
    automatic signing works through Apple's developer services. The password is never stored. On Linux, sign-in uses an
    anisette server that you choose ([docs/APPLE-ACCOUNT-LINUX.md](docs/APPLE-ACCOUNT-LINUX.md)): the guide shows how to
    run your own macOS-backed server, the setup that completed sign-in on ARM64 Linux in our tests. The sheet starts with
    a public macOS-based server and warns about servers known to fail two-factor sign-in. This code is adapted from
    [xtool](https://github.com/xtool-org/xtool) (MIT), credited in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- **Automatic signing with an API key:** in the IDE's build, in `ycodebuild -allowProvisioningUpdates` and in the new
  `ycode provision` (with `--dry-run`). Ycode registers the bundle ID, turns on capabilities, creates a certificate,
  registers devices, and creates and installs a "Ycode Managed" profile. The Team pop-up lists your teams. It never
  removes a capability, and replaces only profiles that Ycode made.
- **Archive and distribute (both IDEs):** Product ▸ Archive for iOS opens the Organizer, which shows iOS App Archives
  with Distribute App, Validate App, an editable comment and Delete Archive… (to the Trash).
  - Distribute App offers App Store Connect, TestFlight Internal Only, Release Testing, Enterprise, Debugging and
    Custom, with Custom's pages for the destination, options and re-signing, then review, progress and result pages.
  - `ycodebuild -exportArchive` writes an `.ipa` for iOS. Uploads to App Store Connect use an API key only, with
    `--dry-run`, and raise the build number when needed.
- **The project editor on Linux:** the target list (+, −, Filter, Duplicate, Delete), every target tab, the project's
  Info, Build Settings and Package Dependencies tabs, a New Target sheet, the capability library and Signing's
  pop-ups. The File inspector edits the project document, and with several files selected shows "Multiple Values" and a
  Target Membership box per target.
- **The project editor (both IDEs):**
  - The target menu has Duplicate, Delete and Build in Active Scheme.
  - Build Phases edits Compiler Flags and gives Link Binary With Libraries Name and Status columns.
  - Build Rules lists the target's rules and the system rules, and Copy to Target makes a system rule your own.
  - A test bundle's General tab has a Testing section (Host Application). Localizations lists Base first, marks the
    default and has Set Default.
  - The capability library opens inside the workspace window on both IDEs, with a "Capabilities" filter (Return adds
    the selection), the first row selected, a detail pane for each capability, keys and App Sandbox's options. It lists
    every capability (owner decision 14); one that needs an Apple service writes its entitlements and says that Ycode
    can't register the service.
  - The project document's File inspector edits Organization and Class Prefix and has the Compatibility pop-up.
- **The scheme editor on Linux,** with Edit Scheme… and Manage Schemes… in the chooser and in Product ▸ Scheme.
- **Schemes (both IDEs):** the Test action's Info, Arguments, Options and Diagnostics tabs; Run's API Validation and
  Shader Validation; Profile's Options. The editor reopens on the last section and tab. Manage Schemes has Show, Shared,
  the order, +, −, Duplicate and Import…. Targets without a scheme get an automatic, shared scheme, written to disk only
  when you change it (Manage Schemes ▸ Autocreate Schemes, on by default). The Test navigator's row menu has Run Repeatedly… and its sheet.
- **Source control:** Integrate ▸ Commit… opens commit mode (All Changes, Unstaged, Staged and Amend). Selecting a
  commit in History shows its diffs inline. The change-bar menu has Show, Stage and Discard Change. A commit's details
  popover offers Show Commit, Open in Code Review and Email. The branch menu has Merge from Branch… and Merge into
  Branch…. The Linux IDE gains the Assistant editor, Code Review and Authors.
- **The debugger:**
  - Data tips: while paused, resting on a variable shows its value. Structs expand, with Quick Look and Print
    Description.
  - The paused debug bar's path is three pop-ups (process, thread with its stack, frame).
  - The breakpoint menus, the six kinds in the "+" menu and the breakpoint popover (Name, Condition, "times before
    stopping", Add Action; Escape closes it) follow Xcode. Exception breakpoints turn on and off.
  - The Issue navigator's filter options: Deprecation, Add Filter, Clear Recents.
  - On Linux: the whole debug bar, the variables menu (watchpoints, Edit Value…), read-only disassembly in the editor,
    and Clean Build Folder… with its confirmation.
- **Gauge:** Ycode ▸ Open Developer Tool ▸ Gauge on both IDEs. On Linux, Product ▸ Profile (⌘I) and Profile Without
  Building work on My Computer, with the timeline and the Call Tree, Flame Graph and Source views.
- **The build log (both IDEs):** a "Prepare build" section, readable step titles, status glyphs, each step's transcript
  inline, a filter, error and warning counts and a summary row. The Linux IDE shows the same Log page.
- **Simulator runtimes 27.2:** iOS 27.2 on iPhone Duo, iPhone 18 Pro and iPad Pro 13-inch (M5); watchOS 27.2 on Apple
  Watch Series 12, paired with an iPhone; visionOS 27.2 on Apple Vision Pro, which now reaches its home view.
- **tvOS:** tvOS 27.2 on Apple TV 4K (3rd generation) at 1080p or 4K, a tvOS App template that builds and runs, and an
  on-screen remote in the device window (View ▸ Hide Remote on macOS, More Actions ▸ Hide Remote on Linux). The arrow
  keys, Return, Escape and Space work the remote; `ycrun simctl remote` presses its buttons.
- **Tools for agents:** `ycrun ui` reads the screen of an app as text with stable references, then taps, types, swipes,
  scrolls, waits and checks by reference; it also launches apps, opens URLs, sends pushes and reads logs and crash
  reports. The same is offered as MCP tools through `ycrun mcp` and `ycode mcp`.
- **Accessibility Inspector (both IDEs):** Open Developer Tool ▸ Accessibility Inspector shows a simulator app's live
  hierarchy over its screen, runs seven kinds of audit and saves an HTML report, has a contrast calculator and actions,
  and changes the simulator's accessibility settings (contrast, transparency, motion, button shapes, grayscale, Dynamic
  Type).
- **Network inspector (both IDEs):** each app's HTTP and HTTPS traffic, without installing a certificate, with response
  mocking and HAR export. It opens from the Debug navigator's Network gauge; `ycrun net` and MCP tools do the same.
- **Device pools and saved states:** `ycrun pool`, `ycrun pause` / `resume`, `ycrun state` and `ycrun limits`, and in
  Device Hub Pause and Resume, Save State…, Restore State, Resource Limits… and a Pools section. A resumed device
  responds within a fraction of a second.
- **Share a device by link:** Device Hub's Share… or `ycrun share` makes a View Only or Full Control link that expires
  after 15 minutes to 7 days. The browser viewer shows the screen live and takes touches, keys and buttons. Sharing
  beyond this machine always uses TLS.
- **Tests on Ycode simulators:** ⌘U on both IDEs, `ycode test` and `ycrun test` run unit and UI tests on a Ycode
  simulator, with results in the test navigator and report, a result bundle, JUnit XML and a failing exit status.
- **CI on arm64 Linux:** a GitHub Action and recipes for shell and GitLab boot a Ycode simulator and run an app's tests.
  Apple's software is never cached; runtimes are fetched only if you opt in. See [docs/CI-LINUX.md](docs/CI-LINUX.md).
- **OpenViews tables:** sortable, resizable columns, outline rows, sections, context menus and multiple selection, which
  the Linux project and scheme editors use.

### Changed

- **Which iPhone a runtime offers:** iOS 27.0 offers iPhone 18 Pro, 27.1 iPhone Duo, and 27.2 both, with iPhone Duo
  first. `ycrun simctl create` refuses a device type the runtime doesn't have, and a device reports its real OS version.
- **Timings on a quiet host:** in the Linux walk, an incremental build took 2 s, signing and installing under a second,
  and Run to the app's first frame about 35 s from a saved device. A new project's first build takes several minutes,
  most of it building the macro plug-ins once. iPhone Duo on 27.2 reached its home screen in about 30 s, visionOS 27.2
  in about 46–56 s and tvOS in about 30 s.
- **Tests:** ⌘U shows the Test navigator; counts read "2 Tests, 1 Failing"; results are diamonds in the gutter that run
  the test on a click; the report opens on Failed Tests when one failed.
- **The scheme editor:** Escape and ⌘. close it as Close does; the first press only ends an edit in progress.
- **The project editor:** the tabs are small text buttons, Build Phases starts collapsed, and the target list is 163 pt
  wide with a faster slide (none with Reduce Motion). Turning off Hardened Runtime writes NO.
- **The debugger:** the paused line, the "(lldb)" prompt band, the Debug navigator's rows and the debug bar's buttons
  follow Xcode. "Debug session ended" appears when the session ends. Every thread starts expanded at a stop (owner
  decision); a thread you collapse stays collapsed while you step.
- **Live errors:** an error that appears when a file opens, before any edit, is shown only after a second check confirms
  it, and files outside the workspace (SDK headers) add no issues.
- **The build log:** it opens on Recent; a failed build shows a red Error image in the Report navigator.
- **Source control:** "No Changes" when there is nothing to commit; 5-pt rounded change bars; Code Review draws deleted
  lines inline; commit mode enters in three steps.
- **Linux menus:** Editor ▸ Minimap, Show All Issues, Jump to Next / Previous Change and Placeholder, Find and Select
  Next / Previous, Open using Tab, View ▸ Show / Hide Toolbar, and the Assistant, Code Review and Authors items now
  work.
- **Momentum scrolling on Linux** follows the display's refresh rate, up to 240 Hz.
- **`YCODE_PREVIEW_MACROS` is now `YCODE_SDK_MACROS`.**

### Fixed

- New Project ▸ iOS ▸ App, and apps that use `@State` or `@Query`, build on Linux.
- An app's output on Linux appears while it runs, not after the device stops, and IDE runs no longer end after 25
  minutes.
- ⌘B, ⌘R and ⌘U show their toolbar activity at once.
- Test failures are no longer counted a second time as errors.
- Ycode's own state and bookmark files no longer show as changes, and commits no longer show "No Author".
- Commit needs a message and staged changes, and nothing is staged for you.
- On Linux, diff headers no longer appear as rows, spaces in diffs are kept, and the change-bar menu opens for the bar
  you clicked.
- All threads show at the first pause, and long data tips scroll.
- The build log no longer shows wrong task names, duplicate steps or colour codes.
- Taps land correctly in letterboxed apps, accessibility is on for every app launch, and a relaunched app keeps its
  environment.
- tvOS's home screen no longer crash-loops, tvOS apps install and launch, and `ycrun simctl list` has no duplicate rows.
- A rare crash in the editor's structure header during a panel slide (macOS).
- After the beta 7 review: the Build Settings layout no longer collapses; dragging a file sets its target membership;
  errors left over after a revert clear; commit mode's side-by-side diffs and the Repositories menu work.
- No false "No such module 'XCTest'" after ⌘B and no false error right after opening a project.
- Issue annotations, Quick Help and the sticky header are drawn opaque over the code.
- ⌃1–⌃6 open their jump-bar menus and never type a digit; the ⌃6 menu's filter field is fully visible.
- Find selects the first match after the insertion point and scrolls to it.
- Editing a shared scheme keeps it in `xcshareddata`; an empty new argument is removed on Escape; the + and − buttons
  have accessibility labels; Test ▸ Info's columns fit.
- The Debug navigator lists every thread at the first stop; no stray row text shows in its filter field; data tips show
  a value or summary for every row; the breakpoint condition field completes the current stop's variables; History
  wraps commit messages.
- On Linux, Apple Account sign-in trusts Apple's root certificate only for Apple's hosts, provisions through Ycode's own
  WebSocket client, keeps its buttons visible in a scrolling sheet and shows short error messages.
- **Debugger:** Pause did nothing on a process that hadn't stopped yet (an attached or just-launched one); it now pauses
  it.
- **Device Hub:** a new hub window could show an older window's Pools view, so status changes never appeared in it.
- **Apple Account, command line:** `ycode provision` and `ycodebuild -allowProvisioningUpdates` now use the Apple
  Accounts signed in to Settings ▸ Accounts, as xcodebuild does. `ycode appleid teams` reads an account's teams again.
- **Apple Account on Linux:** an account could be saved with no teams, because Apple sent the teams list compressed and
  Ycode didn't unpack it. Requests to Apple now accept and unpack compressed answers. If teams still can't be read, the
  sign-in log says why.

### Known limitations

- **The loop's last steps:** on Linux, archives are simulator builds unless your SDK copy has the device platform; they
  export, but App Store Connect won't accept them. Installing on physical devices and notarization aren't there yet.
- **Apple Account sign-in** needs an anisette server. In our tests, sign-in completed (two-factor code, teams) with a
  self-run macOS-backed server and a current client profile, which is why the Server field starts with a local address;
  the public mac-ani server didn't finish two-factor sign-in for our account. Automatic signing through an Apple Account
  has been run once against Apple's servers on ARM64 Linux (a bundle ID, an Apple Development certificate and a
  development profile). The API-key route has also been run: a bundle ID, a development profile and a signed device
  build, plus a TestFlight upload.
- **tvOS:** the screen saver crashes at launch (the screen stays black until you press TV), and Settings ▸ Video and
  Audio crashes.
- **iPhone Duo on iOS 27.2:** the cover screen draws only its widgets and Safari, with a black wallpaper and no clock.
  The main screen, and the cover screen on 27.1, draw fully.
- **Saves on a busy host:** stopping a device soon after it boots, or on a heavily loaded machine, may save nothing, so
  the next Run boots cold. The default stop and restore timeouts are tight for such a host.
- **SwiftData:** `#Unique` and `#Index` expand to nothing, with a warning, so they don't reach the schema.
- **Agent tools and the Accessibility Inspector** can't read the home screen, alerts or the lock screen; only apps that
  Ycode launched.
- **Timings:** most simulator timings were measured on a busy, shared host and aren't representative; the figures above
  are from quiet runs.
- The network inspector doesn't record WebSockets, streams or background sessions; UI tests run one app launch per run.
- Simulators are slower than Apple's on a Mac, and parts are missing: see [docs/SIMULATOR.md](docs/SIMULATOR.md).

## [1.0.0-beta.6] - 2026-12-01

Beta 6 is about the editor in depth and its overlays, on both IDEs: folding, the minimap, several insertion points,
editor tabs and the Start Page, jump-bar menus and Related Items, the find bar, completion, Quick Help, rename and Open
Quickly. Device Hub on macOS now shows a live picture of the Mac's simulators. The Linux IDE gains the Bookmark navigator,
the Find navigator, a working File inspector and many more working menu items.

### Added

- **Folding on Linux:** fold regions, Fold and Unfold (⌃⌥← and ⌃⌥→, Methods with ⇧), Unfold All and the comment-block
  commands, the optional fold ribbon, and the folded `{ ••• }` token, as on macOS.
- **Several insertion points:** ⌃⇧-click adds an insertion point; ⌃⇧-click on one removes it. Typing, deleting, Paste and
  Cut act at every point as one undo step, the arrow keys move every point, and the status bar reads "N selected ranges".
  Editor ▸ Selection's commands work on Linux.
- **Rename mode:** Refactor ▸ Rename… opens its own tab with a toggle and a count for code, file names, comments, strings
  and other text, and excerpts of every affected file. The new name is typed in place.
- **⌘3 on Linux is the Bookmark navigator** (owner decision 13). Bookmarks are shared with macOS, and Linux's Symbol
  navigator is gone; symbol search stays in Open Quickly.
- **The Linux Find navigator:** modes, kinds and match styles, the case toggle, recent searches, scopes, bold matches, and
  Replace with a checkbox per row, previews and undo.
- **Linux menus:** Window ▸ Minimize, Zoom and Bring All to Front; Enter Full Screen; Show Fonts and Show Colors with
  font and colour panels; Show All; Editor ▸ Syntax Coloring. 63 of the 142 items that macOS enables and Linux didn't now
  work on Linux.
- **Device Hub's live picture (macOS):** a running Mac simulator shows a view-only live picture in the hub, refreshed
  about two to three times a second while you look at it. A click on it opens the simulator viewer, where you interact.

### Changed

- **Folding:** the folded token, the fold and unfold motion at the measured speeds, and the fold ribbon's hover capsule.
- **The minimap:** each MARK section has a bold title; resting on a landmark shows its name, a click scrolls there, and a
  drag moves the text by the pointer's travel.
- **Inline issues:** tinted bands from the line-number column, the message right-aligned with its icon, straight warning
  and dotted error underlines, and change bars. Issues follow your edits and clear when the file reloads from disk.
- **Editor tabs:** capsule tabs in a recessed track with × and pin buttons and a tooltip; the tab bar appears from the
  second tab. ⌘T adds a Start Page tab with a focused Open Quickly field and Recent Files (owner decision 16). An emptied
  pane shows the Start Page.
- **The jump bar:** every segment opens its menu. The document items (⌃6) have a filter field, kind tiles, flagged MARK
  titles, TODO rows and names with their argument labels. Related Items (⌃1) lists Recent Files, Locally Modified Files,
  Counterparts and the rest, and the assistant has a Counterparts mode menu.
- **Edited files:** the window title ends in "— Edited", and the navigator's "M" appears as soon as you edit.
- **The find bar:** Find/Replace, the count inside the field, Insert Pattern, Match Case and the match style, with a
  Replace row (⌥⌘F), at the measured slide speeds.
- **Completion:** the measured list, kind tiles and a detail pane with the declaration and summary; the list stays
  inside the editor; typing a type name and "(" shows its initializers' parameters.
- **Quick Help:** titles with argument labels, Relationships for types, the measured size, scrolling past it, and module
  help in the Quick Help inspector. It stays inside the editor.
- **Open Quickly:** results from the SDK, exact names first, a file and its same-named symbol in one row, and
  Objective-C SDK classes open their header.
- **Window size and motion:** the workspace window narrows to 410 pt on both IDEs; live resizes do less work per frame;
  scrolling's momentum is drawn on every screen refresh on macOS; tooltips show in windows that aren't in front.
- **UI fidelity:** council round 13 scored the IDEs 8.1, 8.5 and 8.4 against Xcode 27.1 (mean 8.33; round 12: 8.60),
  on a capture taken before two fix rounds. The Gemini judge moved to a new model this round, so its score isn't directly
  comparable; the other two judges' mean was 8.30 (round 12: 8.45). The fix rounds addressed the findings below; they were
  checked by tests and screenshots, not scored again.

### Fixed

- Clicks in the editor no longer open a jump-bar menu, which also broke ⌥-click Quick Help and ⌃⇧-click.
- ⌥⌘F opens Find and Replace.
- Rename finds every occurrence of a method.
- The completion list is no longer cut off at the window's bottom.
- The navigator no longer comes back narrow after ⌘0, and Run and Stop stay in the toolbar.
- The false "Cannot find … in scope" error no longer survives a successful build.
- On macOS, two panes on one file share one undo history.
- The Linux Edit menu names the step to undo ("Undo Typing").
- The toolbar's issue counts refresh when a build ends, and inline issues stay cleared after a file changes on disk.
- The line under the pinned scope headers is no longer drawn cut in half, and the current-line highlight follows the
  caret after edits above it.
- The status bar follows the focused editor, and insertion points keep their columns when moved up and down.
- The jump-bar menus draw their kind tiles and glyphs on macOS 27.

### Known limitations

- Device Hub's live picture of a Mac simulator is view-only; touches and keys go to the simulator viewer.
- On Linux, View ▸ Hide Toolbar and Hide Others aren't available, and the document-items filter is a popover.
- The macOS » menu lists each toolbar item once, where Xcode lists some halves separately.
- Physical devices are listed only, and signing and distribution are partial (on Linux, not there yet).
- Simulators are slower than Apple's on a Mac, and parts are missing: see [docs/SIMULATOR.md](docs/SIMULATOR.md).

## [1.0.0-beta.5] - 2026-11-24

Beta 5 is about motion, popovers and window layout: panels slide as Xcode's do, choosers and Quick Help are popovers,
toolbars and windows narrow the way Xcode's do, and the navigators gain their missing depth. Device Hub can now start
simulators on macOS and Linux, and `ycrun` is a new command-line tool for Ycode's simulators. The Linux IDE draws its
panel slides several times faster.

### Added

- **Device Hub starts simulators (#98)** on macOS and Linux, from Ycode ▸ Open Developer Tool ▸ Device Hub with or without
  a workspace, and from Product ▸ Destination ▸ Manage Devices… (⇧⌘2).
  - **Ycode's own simulators** run on a Linux simulator host and show their live screen in the hub.
  - **The Mac's own simulators** (the ones `xcrun simctl` lists) start, restart, shut down and erase from the hub. Their
    screen opens in the Mac's simulator viewer: Device Hub on Xcode 27, Simulator on Xcode 26. Screenshot saves each lit
    screen of a two-screen device.
- **`ycrun` (#98):** a simctl-style command-line tool for Ycode's simulators, on macOS and Linux.
  - It runs simulators locally on arm64 Linux with KVM, and through a simulator host from x86-64 Linux and macOS.
  - `ycrun remote setup` sets up that host, and the `ycrun simctl` verbs (create, boot, screenshot and more) follow simctl's
    names.
- **The live project warning (#108):** an unbuilt project whose `LastUpgradeCheck` is older than the IDE shows Xcode's
  "Update to recommended settings" warning in the toolbar, the Issue navigator and the jump bar. Its checklist sheet
  applies the changes. New projects from Ycode's templates don't show it.

### Changed

- **Motion (#100):**
  - The navigator, debug area and inspector slide with Xcode's timings, including a second ⌘0 and the toolbar's
    navigator button.
  - Outlines collapse with Left, and the navigator selector moves with the tab you click.
  - Tooltips appear after Xcode's delay, stay briefly when the pointer leaves, then fade. Only Ycode's tooltip shows.
- **Popovers (#106):**
  - The scheme and destination choosers are popovers with Xcode's rows and keys. The destination chooser opens on the
    current destination.
  - Quick Help is a popover at the symbol, and works on module names too.
  - Jump to Line, Quick Actions (two-line rows with glyphs) and Open Quickly are panels inside the window.
- **Window layout (#101):**
  - Windows narrow to about 503 pt with the inspector shown and 410 pt without. The navigator gives way to the editor
    during a live resize.
  - Toolbar items move into the » menu at Xcode's widths.
  - The navigator button and Run | Stop stay in the toolbar while the navigator is hidden.
  - Holding the mouse on Run shows its Run/Test/Profile/Analyze menu, and Stop is disabled when nothing runs.
- **Navigators (#102):** the filter, its empty state and options, the file context menu, drag and drop with an insertion
  line, and rename in place. A dragged file opens in the editor, and ⌘Z doesn't undo the move, as in Xcode.
- **Control states (#107):** hover, press and focus states for toolbar glass, choosers, tabs, pop-ups and sheet buttons, the
  inspector tabs' lens, and the jump bar's sticky declaration line.
- **New Project (#103):** the template chooser has keyboard navigation and a filter, and the options and save steps match
  Xcode's. Quick New Project (⇧⌘N) works with a workspace open.
- **Menus (#104):** the menus with no file open and with only Welcome open match Xcode's, and fewer items differ in when
  they are enabled.
- **Editor (#105):** documentation comments are laid out as Xcode's; Close Editor in a split; the remaining false "Cannot
  find … in scope" errors are gone; Editor Options on Linux.
- **The Linux IDE (#99):** panel slides draw at 26–59 frames per second instead of 6–11. Pop-ups, the file dialog, the
  on-demand menu bar and Settings' keys behave as on macOS.
- **UI fidelity:** council round 12 scored the IDEs 8.3, 8.6 and 8.9 against Xcode 27.1 (mean 8.60; round 11: 8.50). Beta
  4's workflows rose from 7.73 to 8.53; beta 5's own 15 checks scored 8.17. A fix round after the review addressed:
  - the navigator button while the navigator is hidden;
  - the narrow-window rules;
  - Quick Help on modules;
  - tooltips;
  - the destination chooser's first row;
  - Quick Actions rows;
  - the debug area's slide;
  - undo after a navigator move.

  The fix round was checked by tests and screenshots, not scored again.

### Fixed

- **Undo stays with its file:** ⌘Z after switching files no longer applies the previous file's edits to the file you
  switched to, on macOS. Each open file keeps its own undo history, an undone edit is no longer reverted by the disk
  check a second later, and two panes on one file share their text.
- **Hover highlights:** a toolbar chooser in a window opened after another was closed no longer loses its hover highlight.

### Known limitations

- Apple's simulators show their screen in Apple's viewer, not in Ycode's hub (a view-only live picture is planned for beta
  6). Ycode's hub can't send them touches.
- On Linux the window can still be narrowed below the editor's minimum, and the » menu combines a few rows that Xcode lists
  separately.
- Scrolling's momentum and live resize still trail Xcode's (moved to beta 6).
- Physical devices are listed only, and signing and distribution are partial (on Linux, not there yet).
- Simulators are slower than Apple's on a Mac, and parts are missing: see [docs/SIMULATOR.md](docs/SIMULATOR.md).

## [1.0.0-beta.4] - 2026-11-17

Beta 4 fixes the quick wins and broken workflows found in a full video comparison of both IDEs with Xcode 27.1
([docs/ROADMAP-1.0.md](docs/ROADMAP-1.0.md), [specs/ide/parity-inventory.md](specs/ide/parity-inventory.md)): menus and
their shortcuts, New Project, find, schemes, source control and the panes. It is the first of six betas planned before
1.0.0.

### Added

- **A plan to 1.0.0:** the parity inventory lists 220 differences from Xcode 27.1, each with what Xcode does and what each
  IDE does. The roadmap schedules them over betas 4–9 and a release candidate.
- **The Linux IDE, menus (#97):** submenus open when the pointer rests on a row for 0.2 s, menus may extend past the window,
  and shortcuts show ⌃ ⌥ ⇧ ⌘ glyphs as on macOS. Alerts take Return and Escape, and a window grows to show a larger sheet.
- **Option-key alternates and Quit and Keep Windows (#91):** the menus list their ⌥ and ⌃ alternates (Save As…, Clean Build
  Folder Immediately, the instruction steps, and others), and Quit and Keep Windows works.

### Changed

- **Menus (#91):** both IDEs' menu bars come from one table. A test compares the Linux menu model with the macOS menu bar item
  by item. Items are enabled when there is something to act on, with only Welcome open, with no editor, and with a file open.
  Integrate has no Cloud section; Ycode has no cloud service.
- **New Project (#94)** creates and opens a project end to end on both IDEs. The options step remembers the Organization
  Identifier, starts in Product Name and has help tags. ⇧⌘N works at Welcome, and Welcome opens on the screen of the window
  you were using. On macOS, File ▸ New ▸ Window opens a second window, and window tabs work.
- **Editor (#92):** the Find menu and find bar work with a file open; Quick Help shows formatted documentation; renaming
  edits in place; Editor Pane Below adds lanes; Add Editor and Editor Options have Xcode's items; files changed on disk
  reload; tabs are named with the extension; the fold ribbon is its own column.
- **Language service (#93):** completion opens while you type; issues on the line you are typing wait until you pause; issue
  messages read as Xcode shows them; files with errors are checked again once the language server finishes preparing.
- **Panes (#96):** the navigator keeps its selection after a file opens; ⌘1–⌘9 hide a navigator that is already shown;
  Settings drill-in pages have Back, and the Settings window resizes; editors' bottom bars sit above the status bar; a
  selected folder shows its File inspector; the Reports navigator has no Local/Cloud control.
- **Workflows (#95):** the Signing section names Ycode; the capability library closes on Escape or a click outside; Build
  Settings no longer widens the window; schemes Xcode creates automatically can be edited (also from Product ▸ Run… and
  the other "…" items); Escape in the scheme editor ends a field's editing first; Activate Console (⇧⌘C) gives the console
  the keyboard; the merge sheet's Cancel closes it at once; New Branch is a sheet with From and To.
- **Fix round after the review (#91–#96):** Escape closes the find bar and the line numbers move with the text when it
  opens; showing the coding assistant (⌘0) keeps the left area's width; the open file's row keeps its selection when you
  switch navigators and back; the Settings window widens as well as grows; the preview canvas hides beside editors that
  cannot preview (the project editor, property lists, asset catalogs) and returns with the next previewable file; while the
  debugger is paused the title area shows the app's mark instead of a spinner.
- **UI fidelity:** council round 11 scored the IDEs 7.9, 8.7 and 8.9 against Xcode 27.1 (mean 8.50; round 10: 8.73). The
  round added 15 checks of beta 4's own workflows (mean 7.73), which brought the mean down; the earlier areas held or rose
  (Welcome 8.10 → 8.97, the title icon and build ring 7.97 → 8.63, the coding assistant button 7.33 → 8.50, the watch at
  Physical Size 7.93 → 8.93). The fix round above came after the round and was checked by tests and screenshots, not
  scored again.

### Fixed

- A Linux simulator host restarted while a viewer was still connected no longer reports its control port as in use for a
  minute (`ycode-simhost check`). [docs/THOR-HOST.md](docs/THOR-HOST.md) describes setting up an arm64 Linux simulator host
  from an empty disk, including device templates that boot in about half the time of a first boot.
- Tests that wait on git end after 120 seconds instead of hanging; UI tests that change the app's appearance no longer run
  beside tests that check colours.

### Known limitations

- The Linux IDE has no project editor or scheme editor yet (beta 7), so the Signing, capability, Build Settings and scheme
  fixes are macOS only. About 150 menu items that work on macOS are still disabled on Linux because the feature behind them
  is not there yet; `ParityMenuCompareTests` lists them.
- The find bar is taller than Xcode's and keeps three pop-ups; scrolling's edge stretch and frame rate still differ from
  Xcode's at 120 Hz; 161 menu items differ from Xcode in when they are enabled.
- Moved to beta 5: the Stop button's disabled state (P-204), second windows on Linux (P-022), the rest of Editor Options on
  Linux (P-065), the remaining false live diagnostics (P-070) and a preview focus issue we could not reproduce (P-167).
- Physical devices are listed only, and signing and distribution are partial (on Linux, not there yet).
- Simulators are slower than Apple's on a Mac, and parts are missing: see [docs/SIMULATOR.md](docs/SIMULATOR.md).

## [1.0.0-beta.3] - 2026-11-14

The Linux IDE gains the Organizer, Interface Builder documents, SwiftUI previews and debugging on a simulator, and both IDEs
went through more rounds of UI fidelity review against Xcode 27.1. Simulators boot faster and are easier to set up and run
from the IDE. Ycode also has its own Objective-C runtime, the groundwork for running macOS programs on Linux.

### Added

- **The Linux IDE, Organizer (#77), Settings ▸ Accounts (#74) and conflict editor (#75):** Window ▸ Organizer lists archives
  and their details. Accounts is in Settings. A merge conflict opens the macOS IDE's merge alert and merge sheet; both IDEs
  also have Integrate ▸ Merge… and a branch row menu.
- **The Linux IDE, Interface Builder documents (#79) and SwiftUI previews (#78):** storyboards and xibs open in the Interface
  Builder editor, and SwiftUI previews show in the canvas. The Library has the full UIKit set (80 storyboard and 79 xib object
  kinds) with an Attributes inspector for each, in both IDEs (#84). UIKit previews run on a paired simulator host; the macOS
  IDE asks for a simulator instead of failing.
- **The Linux IDE, debugging on a simulator (#76):** Run on a simulator host on the same computer runs under the debugger, and
  Stop works during the build and the run. Run destinations are grouped by My Computer and each simulator host.
- **Simulators, setup and use (#80):** the setup windows are a paged assistant on macOS and Linux, with a checklist for
  what a first run needs. The device window has floating control capsules and inspector cards, shows boot progress and tells
  you when it restarts a running device. The aarch64 release's simulator tree now runs on a plain Ubuntu 24.04 host.
- **Simulators, UIKit look and feel (#83):** input keeps its timing, still screens are lossless, and a window at 1:1 scale is
  pixel-exact on macOS and Linux. 167 of 211 measured values match; the others are explained in the specification.
- **An Objective-C runtime of our own (#86):** written in Rust, with `objc_msgSend` and the method cache in arm64 assembly. It
  is faster than or tied with upstream objc4 on every benchmark in our suite. The Swift runtime, Concurrency and
  FoundationEssentials already run under `ycode-simd --macos`: groundwork for macOS programs on Linux (#87, beta 4), not yet
  a feature you can use.
- **File icons:** the project navigator, jump bar, merge sheet and Open Quickly show each language's official logo as a
  single-colour vector glyph, tinted per file type as Xcode tints its own glyphs and white on a focused selected row. The
  logos come from the MIT-licensed [devicon](https://github.com/devicons/devicon) set (see
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)); Swift shows its bird alone and Python its outline. Markdown, JSON,
  images and folders use Ycode's own glyphs. The project row and the toolbar's title area show a small Ycode mark, which
  becomes a progress ring that fills with the build's progress.
- **The Linux IDE, Open Quickly** (⇧⌘O), with the macOS IDE's layout.

### Changed

- **UI fidelity (#81):** a council of three independent judges scored the IDEs against Xcode 27.1 in rounds 3 to 10. Round 10
  scored 8.3, 9.0 and 8.9 (mean 8.73; round 8: 8.80, round 9: 8.43 with its new steps), and round 10's rows 236–252 were
  fixed afterwards. The rounds covered the merge sheet, Settings (the full Theme list, grouped cards, a 710 × 452 window),
  the device window (Zoom to Fit for every device, the iPad's tablet outline, an "iPadOS" subtitle, the Apple Watch drawn at
  its real case size with its crown and side button), the editor (scroll momentum and edge stretch, text wrapping, the
  minimap, the caret kept per file, symbol highlighting only in code), the issue capsule, the coding assistant button, Open
  Quickly, the jump bar, the inspector slide (the editor keeps its top line) and restoring panes, splits, expansion and the
  scroll position when you reopen a workspace.
- **The Linux IDE's chrome** is drawn as on macOS: a hidden title bar with the window's buttons, the menu bar on demand, and
  matching toolbar, debug area, Welcome window, Settings and wizard. The inspector slides with the macOS timing (see Known
  limitations for its frame rate).
- **Simulator boot (#44):** device runs now spin briefly on fine locks and raise host threads at fast traps. The home screen
  comes up in about 23.3 s (median) on our reference arm64 Linux host, 1.09 times Xcode's simulator, or about 18.6 s once
  adjusted for per-core speed. A stuck GPU submission no longer stops other clients, and the system UI never loses GPU access.
- **Linux builds:** `ycode build` builds Swift packages with SwiftPM, in the Flatpak too (#73), and
  `-showBuildSettings` works for package schemes (#72).

### Fixed

- **Previews:** they no longer crash after a project folder moves. The module cache is tied to the folder's real path, is
  emptied after a compiler crash, and the build is retried once.
- **Child processes:** every helper process Ycode starts uses close-on-exec pipes and no blocked signals, and a cancel or
  timeout stops the helper's whole process group. This fixes a Stop that left a child running and an assistant hang.
- **Asset compiler:** an app icon set without images warns instead of stopping `ycode`.
- **Markdown and JSON files** are no longer sent to the Swift language service, so opening one no longer shows a line-1 error
  and an error count. The File inspector shows their type ("Default - Markdown", "Default - JSON") and, for resource files,
  the Tags and Localization sections.
- **The Linux IDE, closing a window:** closing a second window (for example the runtime wizard) no longer crashes the
  windows still open with NVIDIA's driver on Wayland; all windows now share one Vulkan instance.

### Known limitations

- On Linux, the inspector slide and file selection draw fewer frames than on macOS, because the OpenViews window is rebuilt
  every frame: the slide shows two or three positions and selection takes about 0.3 s.
- Ycode shows no live warning on an unbuilt project where Xcode shows one, so the jump bars in a split editor shorten
  later than Xcode's.
- Scroll flicks: Xcode's overscroll and momentum differ between a Retina and a standard display for the same input, so
  Ycode's are not yet tuned to both; this is studied in beta 4.
- Selecting a file takes about 0.4 s to show it on a busy Mac, against about 0.2 s in Xcode. Markdown files open as text;
  Xcode renders them.
- On macOS the gap before the toolbar's overflow button is wider than Xcode's (Ycode keeps the system's overflow item and
  its animation). On Linux the Welcome window opens where the compositor puts it.
- Moved to the 1.0.0-beta.4 milestone: #90 Borrow xtool's iOS signing and device-install functions; #89 macOS apps on Linux,
  stage D (windows and Ycode's AppKit subset); #88 stage C (the process model); #87 stage B (Foundation command-line
  programs); #85 Simulator display stream over Wi-Fi; #64 and #63 hover, press and focus states; #58 and #57 Liquid Glass
  materials and scroll-edge effects; #54 OpenViews: the next milestones for the Linux IDE; #50 Remote simulator: debugging
  and an embedded device view from an x86-64 Linux PC; #43 Signing, distribution and physical devices.
- Simulators are still slower than Apple's on a Mac, and parts are missing: see [docs/SIMULATOR.md](docs/SIMULATOR.md).

## [1.0.0-beta.2] - 2026-11-05

The Linux IDE catches up with most of the macOS one: debugging, source control, tests, language features, the structured
editors, Settings and the coding assistant. Simulator runtimes can now be fetched and set up from the IDE, and the macOS
IDE looks closer to Xcode 27.1.

### Added

- **The Linux IDE, debugging:** Swift packages debug through `lldb-dap`: breakpoints in the gutter, the Debug and Breakpoint
  navigators, the variables view, the `(lldb)` console, the debug bar and the Debug menu (F6, F7 and F8 step). The
  breakpoint editor sets conditions, ignore counts, actions and automatic continue. There are also symbolic, Swift error and
  exception breakpoints, watch expressions, Edit Value, View Memory, and disassembly for frames without source.
- **The Linux IDE, source control:** the Source Control navigator, the commit editor and Integrate ▸ Commit…, branches,
  tags, stashes, history, push and pull, status letters in the project navigator and change bars in the gutter.
- **The Linux IDE, tests:** the Test navigator; running all tests, a suite or one test from the navigator or the gutter's
  diamonds; failures shown at their lines; and the Report navigator with each run's results. Works for Swift packages with
  XCTest or Swift Testing.
- **The Linux IDE, language features:** Quick Help (Alt-click, as a popover and in the inspector), Jump to Definition,
  rename, references, a two-level call hierarchy, the Symbol navigator, and the file's declarations in the jump bar, all
  through SourceKit-LSP.
- **The Linux IDE, editors and Settings:** the property list editor (XML, binary and OpenStep), the asset catalog and
  String Catalog editors, and the rest of Settings: General, Appearance with theme editing, Behaviors, Navigation,
  Notifications, Editing, Shortcuts, Source Control and Locations.
- **The Linux IDE, coding assistant:** the Coding Assistant pane, with the macOS IDE's conversations, providers and
  proposal review. An accepted change goes into the editor and stays unsaved until you save it.
- **Simulator runtimes:** a wizard lists the runtimes you have, gets one, copies it to a simulator host and prepares that
  host (macOS: Settings ▸ Components, the run destination menu and the first launch; Linux: Window ▸ Downloads and the first
  launch). It gets a runtime only when you ask, after showing the exact command: on a Mac with Xcode through
  `xcodebuild -downloadPlatform`, otherwise by downloading it from Apple itself, or from a copy exported on a Mac. The same
  from a terminal: `ycode runtime list|available|download|import|xcodebuild` and `ycode sim runtimes check|script`. See
  [docs/SIMULATOR-LINUX.md](docs/SIMULATOR-LINUX.md) §5.1.
- **Breakpoints, both IDEs:** actions that `lldb-dap` does not run itself (debugger commands, sounds, log messages with
  `%B` or `%H`, automatic continue) are now run by Ycode at the stop.
- **Packages:** Ycode is on [FlatPark](https://flatpark.org/apps/io.github.MarcoDotIO.Ycode/). Installed from there,
  `flatpak update` brings new releases.
- **Packages:** the Flatpak includes 7-Zip (`7zz`, built without its RAR code), which getting a runtime directly from
  Apple uses to read the runtime's disk image.
- **Project infrastructure:** a release checklist ([docs/RELEASING.md](docs/RELEASING.md)) with a check that the changelog
  and the Flatpak metadata agree, and a layout probe that measures the macOS IDE's spacing on any Mac
  ([docs/LAYOUT-PROBE.md](docs/LAYOUT-PROBE.md)).

### Changed

- **Packages:** the Flatpak is built on the freedesktop 26.08 runtime (glibc 2.44), and its tarballs need that runtime or a
  host with that glibc or newer.
- **The macOS IDE's look**, after side-by-side reviews against Xcode 27.1: the editor runs under the toolbar with blurred
  bars over the text, the default light theme takes measured colours (dark is unchanged), the navigator has Xcode's
  selection band and folder icons, the inspector is 260 points wide and slides with Xcode's timing, and the File
  inspector, the minimap (one bar per token), the Welcome window and the toolbar's overflow order follow Xcode's. The text
  springs back at the top, and a mouse wheel that scrolls by lines moves the text by the wheel's own distance. Stop, Go
  Back and Go Forward are disabled while they cannot act.
- **The macOS IDE, opening files:** a workspace gets one window, a file opened from elsewhere opens in its workspace's window
  with its navigator row selected, and images open in an image viewer with their own File inspector.
- **Asset catalogs:** removing a set or folder moves it to the trash instead of deleting it.
- **Language features:** after you change a project's or workspace's scheme or run destination, SourceKit-LSP restarts for
  it, so completion and live issues follow what you build.
- **The Linux IDE:** Ctrl+Y is Debug ▸ Deactivate Breakpoints, as ⌘Y is on macOS; Redo stays Ctrl+Shift+Z. Settings uses
  the macOS IDE's two-column layout, and a light or dark appearance chosen there covers the menu bar and pop-ups too.
  Pop-up menus stay inside the window, and Copy buttons and items (Quick Help, console rows, the runtime wizard) put their
  text on the system clipboard.

### Fixed

- **The Linux IDE:** Chinese, Japanese and Korean text was drawn as nothing on systems whose only CJK fonts are CFF (such as
  Noto Sans CJK).
- **The Linux IDE, input methods:** now tested with real ones, which beta 1 had not done: IBus and Fcitx 5, on X11 and
  Wayland, with Chinese (Cangjie 5, Pinyin) and dead keys (US international), in the source editor and in text fields.
  The candidate window now opens at the caret; before, it stayed where the caret was when the editor or field got focus.
  On X11 the text being composed now shows at the caret as on Wayland, instead of only in the input method's window.
  Keys that reach a text field while an input method composes no longer edit, submit or leave it.
- **The macOS IDE on other macOS versions:** on macOS 26 the navigator no longer floats as a panel inside the window; on
  macOS 15 the inspector is 260 points wide and the variables bar's controls sit inside it; on macOS 27.0 the toolbar's
  activity icon and the navigator filter's toggles are where they are on 27.2.
- **The macOS IDE:** a file opened while its workspace was still opening now waits for that workspace's window; a minimap
  without line wrapping no longer overflows; box-drawing, block and braille characters from a fallback font take one
  column each.
- **Both IDEs:** a module name after `import` is no longer coloured as a type; `.editorconfig` settings are found for files
  opened through a symbolic link; running one test of a Swift package no longer also runs tests whose names start with
  its name (`testAdd` ran `testAddsMore`); the console's Copy Row items no longer take output whose lines end in CRLF
  (a program run in a pseudo-terminal) as one row.
- **Packages:** after the Linux IDE's window closed, a helper process kept the Flatpak's instance running. The Flatpak ran
  none of the host's tools (Swift, git, SourceKit-LSP) when `~/.profile` had a line only bash can read, as swiftly's
  installer adds on systems where `sh` is dash; it now runs your own login shell. In the aarch64 package, `ycode-airc`
  (the simulator's Metal shader translator) could not load its bundled LLVM.
- **`ycodebuild` on Linux:** `-showBuildSettings` for a macOS or iOS project stopped with "Could not initialize build
  system" when Swift came from swiftly or ran through the Flatpak. It now prints the project's settings and warns that
  those that come from an SDK that is not installed (`ARCHS`, `SDK_*`, `PLATFORM_*`, the bundle layout) are left out.

### Known limitations

- The Linux IDE builds, runs, tests and debugs Swift packages only. It has no Interface Builder documents, SwiftUI
  previews, Organizer, Settings ▸ Accounts or source-control conflict editor yet, and it cannot debug on a simulator.
- Input methods on Linux: on X11, Fcitx 5 keeps the text being composed in its own window unless its XIM "on the spot"
  option is on, and an input method's own shortcuts come first (IBus Pinyin and Fcitx 5 take Ctrl+Shift+F, Find in
  Workspace).
- The macOS IDE's spacing is measured on macOS 27.2, 27.0, 26.6 and 15.6 and matches its specification, except that
  Device Hub's Hide Sidebar button on macOS 26 ends 5 points before the sidebar's edge instead of 7.
- Physical devices are listed only, and signing and distribution are partial (on Linux, not there yet).
- Simulators are slower than Apple's on a Mac, and parts are missing: see [docs/SIMULATOR.md](docs/SIMULATOR.md).

## [1.0.0-beta.1] - 2026-11-04

The first public beta, and the first release with installable packages. Everything below is new to users, since there were
no earlier releases. [The README](https://github.com/MarcoDotIO/Ycode#what-works-today) says how mature each part is.

### Added

- **Packages:** a macOS disk image, and Flatpak bundles for x86-64 and arm64 Linux.
- **Project files:** reading and writing `.pbxproj`, `.xcworkspace`, `.xcscheme` and `.xcconfig`, with byte-identical round
  trips on our test corpus, and build-setting resolution that matches `xcodebuild -showBuildSettings` on that corpus.
- **Command-line tools:** `ycode`, `ycodebuild` (an `xcodebuild`-compatible command line), asset catalog and String Catalog
  compilers, `ycode mcp` for coding agents, and Gauge (`ycode profile`).
- **The macOS IDE:** workspace window, navigators, source editor, build, run and debug, language features through
  SourceKit-LSP, plist, asset and String Catalog editors, Interface Builder documents, SwiftUI previews, tests, source control,
  a coding assistant and Settings. All experimental.
- **The Linux IDE:** the workspace window on OpenViews, our SwiftUI implementation. It can open projects, workspaces and
  packages, browse and search them, edit and save files (undo, find and replace, crash recovery), and build and run
  Swift packages, with build errors and SourceKit-LSP's live issues shown in the editor and code completion on
  request (Ctrl+Space). All experimental.
- **Simulators (experimental):** iOS, iPadOS and watchOS devices, and a partial visionOS, on arm64 Linux with KVM, with viewers
  for macOS and x86-64 Linux. You supply the simulator runtime; none of Apple's software is included.
- **Open frameworks (partial):** Contacts, EventKit, HealthKit, HomeKit, StoreKit, WeatherKit and SwiftUI as Swift packages
  that build on Linux, plus a USD library, and `ycode-scene`, the Scene Composer's command-line core.
- **Project infrastructure:** CI, a release workflow, a public-content scan, and community documents.

### Known limitations

- The Linux IDE has a Settings window, live issues and code completion from SourceKit-LSP, but no hover, Jump to
  Definition, source control or debugger interface yet. Input methods are wired up but untested with a real one.
- Spacing and control positions are tuned on macOS 27.2; earlier versions of macOS lay out some controls differently.
- Physical devices are listed only, and signing and distribution are partial.
- Simulators are slower than Apple's on a Mac, and parts are missing: see [docs/SIMULATOR.md](docs/SIMULATOR.md).

[Unreleased]: https://github.com/MarcoDotIO/Ycode/compare/v1.0.0-beta.5...HEAD
[1.0.0-beta.5]: https://github.com/MarcoDotIO/Ycode/releases/tag/v1.0.0-beta.5
[1.0.0-beta.4]: https://github.com/MarcoDotIO/Ycode/releases/tag/v1.0.0-beta.4
[1.0.0-beta.3]: https://github.com/MarcoDotIO/Ycode/releases/tag/v1.0.0-beta.3
[1.0.0-beta.2]: https://github.com/MarcoDotIO/Ycode/releases/tag/v1.0.0-beta.2
[1.0.0-beta.1]: https://github.com/MarcoDotIO/Ycode/releases/tag/v1.0.0-beta.1
