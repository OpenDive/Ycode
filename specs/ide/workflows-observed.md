# Workflows: facts observed for beta 7 (2026-12-03)

This spec gives the values that beta 7's workstreams need for the project, scheme, build, test, debug and source-control workflows. They come from one black-box capture of the reference IDE (Xcode 27.1) on 2026-12-03 and from the Xcode half of council round 14 the same afternoon: a 1400 × 880 workspace window on the built-in display at 2x and 120 Hz, in Xcode's dark appearance, with light values where noted. The sample was a small workspace with a macOS app target, a host-less unit-test target, a framework target and an iOS app target, a shared scheme, a short git history, Team None and My Mac as the only run destination. Names such as "Parity" below are the sample's names; read them as "the project" or "the target".

When this spec and the parity inventory disagree on one of these values, this spec wins. Each section ends with the inventory rows whose values change.

Sizes are in points and colours are sRGB hex sampled at 2x. Translucent (glass) surfaces are marked "translucent": their sampled value depends on what lies beneath. Timings are from 120 Hz screen recordings, measured from the input event, and are good to one frame (±8 ms). The host load stayed below 20 throughout. Label, menu, help and placeholder texts are quoted exactly, as interop facts; "…" is the ellipsis character and "..." three periods, where the capture could tell them apart.

## 1. Scheme editor (P-114, P-115)

### The sheet

- **Size and place.** A sheet of **1029 × 504 pt**, centred in the window both ways.
- **Action list.** A left column **199 pt** wide, background **#242628**, with a 1-pt divider **#3E4042**; it cannot be resized. The content side is **#1E1F20**.
  - Six rows of **34 pt**, in this order, each with a 20 × 20 coloured glyph, a title line (17 pt) and a subtitle line (16 pt), and a collapsed disclosure triangle at the left:

    | Title | Subtitle |
    |---|---|
    | Build | "2 targets" (the number of targets in the Build table) |
    | Run | the build configuration, "Debug" |
    | Test | "Debug" |
    | Profile | "Release" |
    | Analyze | "Debug" |
    | Archive | "Release" |

  - The selected row is filled **#007AFF** over its full 34-pt height, with white text.
- **Header.** A path bar with the "Active Scheme" pop-up (the scheme's name and an 18 × 18 scheme glyph, 76 × 23 pt). A 1-pt separator **#353536** below it.
- **Tab chooser.** A row 29 pt tall with 22-pt toggles, **centred over the content column**. The selected tab is a pill **#335174**.
- **Footer.** A 1-pt separator **#353536**, then left to right: **"Duplicate Scheme"** (146 × 23, fill #2F3030), **"Manage Schemes..."** (three periods, 146 × 23), the checkbox **"Shared"** (on for a shared scheme, fill #067DFF), and at the right **"Close"** (96 × 34, the default button, #007AFF).
- **Forms.** Labels are right-aligned to a column; controls start 5 pt to its right. Pop-ups are 288 × 18 on the Info tabs and 316 × 18 on Run Options; pop-up fill #2F3030.

### Which section it opens on

- The sheet opens on the **section and tab last shown**, and this is kept **across sheet closes and across Xcode launches** (three observations in a row: Profile ▸ Info, then Test ▸ Info, then Run ▸ Arguments).
- The expanded or collapsed state of the groups on a tab is also kept (one observation: Environment Variables stayed expanded).
- **Close, Escape and ⌘.** each close the sheet. **Close keeps edits** (see "+" below). Whether Escape and ⌘. keep or discard edits was not observed.

### Tabs per section

| Section | Tabs |
|---|---|
| Build | none |
| Run | Info, Arguments, Options, Diagnostics |
| Test | Info, Arguments, Options, Diagnostics |
| Profile | Info, Arguments, Options (no Diagnostics) |
| Analyze | not observed |
| Archive | none |

### Build

- **"Build Order"**: radio buttons **"Dependency Order"** (selected; help "Build targets in parallel according to dependency order") and **"Manual Order (Deprecated)"** (help "Build targets serially in the order listed in the scheme"), with "(Deprecated)" in secondary grey.
- **"Build Options"**: "Find Implicit Dependencies", on (help "Find additional target dependencies by inspecting build settings and product references in build phases.").
- **"Override Architectures"**: pop-up **"Use Target Settings"** (158 × 20; help "Determines which architectures are considered when building this scheme.") with an 11 × 11 "More Info" button.
- **"Build Debugging"**: "Task Backtraces", off (help "Enable task backtraces to record why tasks ran in an incremental build."); "Modules Report", off (help "Emit a report describing module variants compiled during the build.").
- **Targets table**: a 28-pt header with columns **"Targets"** (517), **"Analyze"**, **"Test"**, **"Run"**, **"Profile"** (58 each) and **"Archive"** (62); rows 20 pt. The app target has all five on. The test target has only **Test** on; its unchecked boxes are drawn dimmed.
- Below: "Add Target" and "Remove Selected Targets" (26 × 36 each) and a 182 × 24 search field with the placeholder **"Filter"**.

### Test (P-115)

- **Info.**
  - "Build Configuration" "Debug"; "Debugger": "Debug executable", on.
  - "Debug Process As": two **disabled** radio buttons, "Me (" + the current account name + ")" (selected) and "root".
  - "LLDB Init File": a 286 × 21 field with the placeholder **"$(SRCROOT)/LLDBInitFile"** and a folder button.
  - A tests outline with a 28-pt header **"Included"** (78) and **"Test Preview"** (733). The test bundle row is **42 pt** with the subtitle **"Execute Swift Testing in parallel"** and an "Options..." button at its right; class and test rows are **26 pt**. Every row has a 14 × 14 Included checkbox, on.
  - Below: "Add test target" (help "Add Test Target"), "Remove test targets" (help "Remove selected Test Target(s)", disabled with no selection), a button **"Convert to use Test Plans…"** (157 × 20), and a 202 × 23 filter (help "Show test target and tests matching content").
- **Arguments.** The checkbox **"Use the Run action's arguments and environment variables"** is on by default, and while it is on, both tables, their + / − and the "Expand Variables Based On" pop-up are **disabled**. The groups are "Arguments Passed On Launch" and "Environment Variables" as in Run.
- **Options**, top to bottom:
  - "App Language" "System Language".
  - "App Region" "System Region".
  - "UI Testing": "Automatically capture", on, with a pop-up "screen recording", then indented "Delete if test succeeds", on.
  - "Attachments": "Delete if test succeeds", on.
  - "Code Coverage": "Gather coverage for", off, with a disabled pop-up "all targets" and the grey note "Requires recompilation".
- **Diagnostics**, rows every 22 pt:
  - "Runtime Sanitization" (grey "Requires recompilation" under the label): "Address Sanitizer", indented "Detect use of stack after return" (disabled), "Thread Sanitizer" with an 18 × 18 info button, "Undefined Behavior Sanitizer". All off.
  - "Runtime API Checking": "Main Thread Checker" on, "Thread Performance Checker" on.
  - "Memory Management": "Malloc Scribble", "Malloc Guard Edges", "Guard Malloc", "Zombie Objects", "Malloc Stack Logging". All off.
  - Test has **no** Metal or Core AI groups.

### Run

- **Info**: not observed.
- **Arguments.**
  - "Arguments Passed On Launch": an empty table shows the centred placeholder **"No Arguments"** on #1E1F1F. "+" ("Add items", 26 × 19) is enabled; "−" ("Remove items") is **disabled while the table is empty** and enabled once a row exists.
  - "Environment Variables" (collapsed by default on first view): columns blank (checkbox), **"Name"** (151) and **"Value"** (575); the placeholder **"No Environment Variables"**.
  - Below both groups: **"Expand Variables Based On"** with a pop-up naming the target (288 × 20, project glyph).
- **"+" under Arguments Passed On Launch.**
  1. The first "+" inserts a row at the **top** of the table, **selected and already in editing**: the checkbox is on (17 × 17, its cell filled with the selection colour #0058D1), and the text field (field #1E1E1E, blue focus ring) has the caret. "No Arguments" disappears.
  2. Typing goes straight into that field.
  3. A second "+" **commits the first row** (its text is drawn as plain text) and **appends** a new row below it, also selected, checked and in editing.
  - Rows are **19 pt** with 1-pt separators #343535.
  - After Close and reopening, both rows are still there, **the empty one too**; the first row is selected in the unfocused colour #464646.
- **Options**, top to bottom (a scrolling area):
  - "Core Location": "Allow Location Simulation" on; "Default Location" "None".
  - "App Data" "None".
  - "Routing App Coverage File" "None".
  - "GameKit Configuration": "Enable Debug Mode" off.
  - "StoreKit Configuration" "None".
  - "GPU Frame Capture" "Automatically".
  - "Persistent State": "Launch app without state restoration" off.
  - "Document Versions": **"Allow debugging when browsing versions"** on (help "Set the user default 'NSDocumentRevisionsDebugMode' to YES. Xcode can be brought forward for debugging.").
  - "Working Directory": "Use custom working directory:" off, with a disabled field (placeholder **"$(BUILT_PRODUCTS_DIR)"**) and a folder button.
  - "Background Asset Packs": a field with the placeholder "None" and a folder button.
  - "Localization Debugging": "Show non-localized strings" off.
  - "App Language" "System Language"; "App Region" "System Region".
  - "Distribution" "App Store".
  - "Simulated Apple Foundation Models Availability" "Off".
  - "XPC Services": "Debug XPC services used by app" on.
  - "View Debugging": "Enable user interface debugging" on.
  - "Queue Debugging": "Enable backtrace recording" off.
  - "Console" "Xcode".
- **Diagnostics** (scrolls):
  - "Runtime Sanitization" and "Runtime API Checking" as in Test.
  - "Memory Management": "Hardware Memory Tagging" (help "Detect and diagnose heap memory errors."), indented "Fall back to Guard Malloc" (disabled), the static text "Not checking allocations.", then "Malloc Scribble", "Malloc Guard Edges", "Zombie Objects", "Malloc Stack Logging", "Memory Graph on Resource Exception". All off. **No "Guard Malloc" checkbox** here (Test has one).
  - "Metal": "API Validation" on, with a "?" help link; indented "Include load and store actions" and "Log non-fatal actions", off. "Shader Validation" off, with a "?" link. A **disabled** radio group "Validation": "Raise Runtime Issues on Error" (selected) and "Abort on Error". A **disabled** button **"Set Breakpoint"** (98 × 20; help "Create an Xcode breakpoint for shader issues"). "Log allocation stack traces" on, disabled. "Detect GPU stack overflow" on, disabled. "Metal Performance HUD" off. "Log Graphics Overview" off.
  - "Core AI": "Include Model Debug Information" off, with a "?" link.

### Profile

- **Info**: "Build Configuration" "Release"; "Executable" a pop-up showing the app with its icon; "Instrument" "Ask on Launch".
- **The Executable menu** is 300 pt wide, with 22-pt items and 11-pt separators and no key equivalents: "None" ┃ each app product of the workspace with its icon (the current one checked) ┃ "Ask on Launch", "Other..." (three periods). It opens with the checked item over the pop-up.
- **Options**:
  - "Testability": "Enable testability when profiling tests" on.
  - "Persistent State": "Launch app without state restoration" off.
  - "Document Versions": **"Allow debugging when using document Versions Browser"** on. The help text is the same as Run's, but the label differs.
  - "Working Directory": "Use custom working directory:" off, with a disabled field.
- **Arguments**: not observed.

### Archive

- No tab chooser. "Build Configuration" "Release"; "Archive Name", a field showing the scheme's name in placeholder grey; "Options": "Reveal Archive in Organizer" on, "Allow Archiving for Simulator" off.

### Inventory

- **P-114**: the sheet is **1029 × 504**, not 503. The other values in the row stand.
- **P-115**: confirmed. Two additions: Test ▸ Arguments defaults to using the Run action's arguments, with everything below disabled; and Profile's Document Versions label differs from Run's.

## 2. Manage Schemes (P-116)

- **The sheet**: **768 × 429**, centred. Background #1F1F20; table #1E1F1F; header separator #383939; row separators #393A3A.
- **At the top**: the checkbox **"Autocreate schemes"** (on), and at the right the button **"Autocreate Schemes Now"** (182 × 26).
- **The table**: a 28-pt header with **"Show"** (58), **"Scheme"** (343), **"Container"** (290) and **"Shared"** (57); rows **24 pt**.
  - Every scheme row has Show on, an editable name cell, a Container pop-up with the project glyph and up/down chevrons reading **"<project> project"** (289 × 18), and Shared.
  - With no row selected, no row is highlighted.
- **The bottom bar**, left to right: "New Scheme" (+) and "Delete Scheme" (−), 26 × 36 each (− dimmed with no selection); an action menu button (an ellipsis in a circle, 30 × 36); a 182 × 24 filter with the placeholder **"Filter"**; at the right **"Edit…"** (98 × 26, **disabled** with no selection, fill #272728) and **"Close"** (98 × 26, default, #007AFF).
- **The action menu, with no row selected**: 171 pt wide, items 22 pt, separators 11 pt, no key equivalents. It drops down from its button and may extend below the sheet.
  1. "Show Schemes" (disabled), "Hide Schemes" (disabled)
  2. "Share Schemes" (disabled), "Un-share Schemes" (disabled)
  3. "Duplicate" (disabled), **"Import..."** (enabled, three periods), "Export..." (disabled), "Convert to use Test Plans…" (disabled)
- **Filtering**: typing "Kit" leaves only the rows whose name contains it. A 17 × 17 clear button appears, the field's glyph turns **#007AFF**, and the field fill changes from **#2A2A2A** (empty) to **#353536** (with text).

### Inventory

- **P-116**: confirmed. The action menu with a row selected, and the Tab order, were not observed again.

## 3. Build Rules (P-105)

- **The bar**: "Add build rule button" (32 × 32; help "Add a custom build rule"); a segmented filter **"All"** (30 × 20, selected, fill #A2A2A2) and **"Custom"** (56 × 20, #303030), with **no "Target" segment**; at the right a 252 × 22 search field (help "Show build rules with matching content"). "All" is selected on arrival. The editor is #262626, with 1-pt separators #3D3C3D.
- **System rules**: under "All", each rule is an **expanded group, 686 × 86**, with a bold title, a "Process:" row and a "Using:" row, and a **"Copy to Target"** button (108 × 30) at the right.
  - Process shows the file type's description. Its accessibility value adds the file-type identifier and the patterns.
  - Using shows the tool's name. Its help text gives the tool's identifier.
- **The same 42 rules, in the same order**, are listed for the app target, the unit-test target and the framework target. The table gives each rule's title, file type, patterns and tool, all interop identifiers. "—" in the patterns column means the rule has no pattern.

  | # | Title | File type | Patterns | Using |
  |---|---|---|---|---|
  | 1 | Compile Reality Assets | folder.rkassets | *.rkassets | com.apple.build-tasks.compile-rk-assets.xcplugin |
  | 2 | Compile SceneKit Shaders | wrapper.scncache | *.scncache | com.apple.build-tasks.compile-scenekit-shadercache |
  | 3 | Compile Skybox | file.skybox | *.skybox | com.apple.build-tasks.compile-skybox.xcplugin |
  | 4 | Compress PNG Files | image.png | *.png | com.apple.build-tasks.copy-png-file |
  | 5 | Copy SceneKit Assets | wrapper.scnassets | *.scnassets | com.apple.build-tasks.copy-scenekit-assets |
  | 6 | Copy Tiff File | image.tiff | *.tiff *.tif | com.apple.build-tasks.copy-tiff-file |
  | 7 | Generate SpriteKit Texture Atlas | folder.skatlas | *.atlas | com.apple.build-tasks.generate-texture-atlas.xcplugin |
  | 8 | Asset Catalog Compiler | folder.assetcatalog | *.xcassets | com.apple.compilers.assetcatalog |
  | 9 | Asset Catalog Compiler | folder.imagecatalog | *.imagecatalog | com.apple.compilers.assetcatalog |
  | 10 | Asset Catalog Compiler | folder.stickers | *.xcstickers | com.apple.compilers.assetcatalog |
  | 11 | Asset Catalog Compiler | folder.iconcomposer.icon | *.icon | com.apple.compilers.assetcatalog |
  | 12 | CoreML Model Compiler | file.mlmodel | *.mlmodel *.mlkitmodel | com.apple.compilers.coreml |
  | 13 | CoreML Model Compiler | folder.mlpackage | *.mlpackage | com.apple.compilers.coreml |
  | 14 | Iconutil | folder.iconset | *.iconset | com.apple.compilers.iconutil |
  | 15 | IOKit Interface Generator | sourcecode.iig | *.iig | com.apple.compilers.iig |
  | 16 | Instruments Package Builder | com.apple.instruments.package-definition | *.instrpkg | com.apple.compilers.instruments-package-builder |
  | 17 | Intent Definition Compiler | file.intentdefinition | *.intentdefinition | com.apple.compilers.intents |
  | 18 | Metal Compiler | sourcecode.metal | *.metal | com.apple.compilers.metal |
  | 19 | Metal Linker | compiled.air | *.air | com.apple.compilers.metal-linker |
  | 20 | MiG | sourcecode.mig | *.defs *.mig | com.apple.compilers.mig |
  | 21 | Data Model Compiler (MOMC) | wrapper.xcdatamodeld | *.xcdatamodeld | com.apple.compilers.model.coredata |
  | 22 | Data Model Compiler (MOMC) | wrapper.xcdatamodel | *.xcdatamodel | com.apple.compilers.model.coredata |
  | 23 | Core Data Mapping Model Compiler (MAPC) | wrapper.xcmappingmodel | *.xcmappingmodel | com.apple.compilers.model.coredatamapping |
  | 24 | Process XCAppExtensionPoints | text.plist.xcappextensionpoints | *.xcappextensionpoints | com.apple.compilers.process-xcappextensionpoints |
  | 25 | Reference Object Compiler | file.referenceobject | *.referenceobject | com.apple.compilers.referenceobject |
  | 26 | Process SceneKit Document | text.xml.dae | *.dae | com.apple.compilers.scntool |
  | 27 | XCStrings Compiler | text.json.xcstrings | *.xcstrings | com.apple.compilers.xcstrings |
  | 28 | Interface Builder XIB Compiler | file.xib | *.xib | com.apple.xcode.tools.ibtool.compiler |
  | 29 | Interface Builder NIB Postprocessor | wrapper.nib | *.nib *.nib~ | com.apple.xcode.tools.ibtool.postprocessor |
  | 30 | Interface Builder Storyboard Compiler | file.storyboard | *.storyboard | com.apple.xcode.tools.ibtool.storyboard.compiler |
  | 31 | Interface Builder Storyboard Linker | wrapper.storyboardc | *.storyboardc | com.apple.xcode.tools.ibtool.storyboard.linker |
  | 32 | Interface Builder Storyboard Postprocessor | wrapper.storyboardc | *.storyboardc | com.apple.xcode.tools.ibtool.storyboard.postprocessor |
  | 33 | Copy Plist File | text.plist | *.plist *.dict | Copy Plist File (builtin-copyPlist) |
  | 34 | Copy Plist File | file.bplist | — | Copy Plist File (builtin-copyPlist) |
  | 35 | Copy Strings File | text.plist.strings | *.strings | Copy Strings File (builtin-copyStrings) |
  | 36 | Copy Strings File | text.plist.stringsdict | *.stringsdict | Copy Strings File (builtin-copyStrings) |
  | 37 | AI Model Compiler | folder.aimodel | *.aimodel | AI Model Compiler (aimodelc) |
  | 38 | Documentation Compiler | folder.documentationcatalog | *.docc | Documentation Compiler ($(DOCC_EXEC)) |
  | 39 | DTrace | sourcecode.dtrace | *.d | DTrace (/usr/sbin/dtrace) |
  | 40 | Swift Compiler | sourcecode.swift | *.swift | Swift Compiler ($(SWIFT_EXEC)) |
  | 41 | System C rule | sourcecode.c | — | Default Compiler (com.apple.compilers.gcc) |
  | 42 | System Assembler rule | sourcecode.asm | *.s | Default Compiler (com.apple.compilers.gcc) |

  The displayed Process value is the file type's description, for example "Swift source files", "Metal shader source files", "Reality Assets" or "SceneKit shader cache". Where the type has no description, the identifier itself is shown, for example "image.png", "folder.assetcatalog" or "text.plist".
- **Adding a rule.** The add button inserts a new expanded group **at the top** of the list, titled **"Files '' using Script"**. Its controls:
  - "Process": a pop-up **"Source files with names matching:"** (262 × 24) and a pattern field to its right.
  - "Using": a pop-up **"Custom script:"** and the checkbox **"Run once per architecture"**, on.
  - A script editor whose initial text is **"# Type a script or drag a script file from your workspace to insert its path."**
  - The checkbox **"Use discovered dependency file:"**, off, with a field.
  - Four tables, each with + / −: **"Input Files"**, **"Input File Lists"**, **"Output Files"** (which has an extra **"Compiler Flags"** column, 150 pt) and **"Output File Lists"**.
  - A trash button at the group's right edge.
- **What a new rule saves.** The project file gets a `PBXBuildRule` object with:
  - `compilerSpec = com.apple.compilers.proxy.script`
  - `fileType = pattern.proxy`
  - empty `inputFiles` and `outputFiles`
  - `isEditable = 1`
  - `script` set to the initial text above plus a newline.

  The target's `buildRules` list refers to it.
- **Undo.** ⌘Z right after adding a rule did **not** remove it; the rule stayed in the saved project.
- **Related.** The File inspector for a folder has, under Identity and Type, a **"Build Rules"** pop-up reading **"Apply to Each File"**.

### Inventory

- **P-105**: confirmed and completed: the rule list above, its expanded-group look and the add-rule form.

## 4. Project editor details (P-102, P-103, P-104, P-106, P-090, P-091, P-097)

### Chrome (P-102)

- **The project and targets list** is **163 pt** wide. A PROJECT group holds the project; a TARGETS group holds every target, each with its glyph. Rows are **23 pt** and group headers **31 pt**. The bottom bar has "Add target" and "Delete the selected targets" (26 × 36 each) and a 103 × 24 filter.
- **Target tabs**: one row of 20-pt toggles, in this order and these widths: **"General"** 57, **"Signing & Capabilities"** 131, **"Resource Tags"** 93, **"Info"** 36, **"Build Settings"** 89, **"Build Phases"** 84, **"Build Rules"** 74.
- **The PROJECT entry** has only three tabs: **"Info"** 36, **"Build Settings"** 89, **"Package Dependencies"** 138.

### Targets list motion and menu (P-103)

- **Hiding and showing the list.** The first change comes **+27 ms** after the click. The content then moves for **≈ 250 ms** (10 % at +77 ms, 100 % at +325 ms), drawing a new position every **16.7 ms** (every second refresh). Hiding and showing take the same time and are both close to linear; an ease-in-out curve fits the hide best.
- **A target row's context menu**: "Duplicate", "Delete" ┃ "✓ Build in Active Scheme".

### Build Phases (P-104)

- **The bar**: "+" is a menu button "Add build phase button" (32 × 32; help "Add a new build phase"), at the top left. A 252 × 22 search field sits at the top right (help "Show build phases with matching content").
- **Phases open collapsed**, each a group 686 × 39 with a bold title and a count.
  - **App target**: "Target Dependencies (0 items)", "Run Build Tool Plug-ins (0 items)", "Compile Sources (n items)", "Link Binary With Libraries (0 items)", "Copy Bundle Resources (0 items)". Only the last three have a trash button (14 × 10, glyph #9D9D9D).
  - **Framework target**: Target Dependencies, Run Build Tool Plug-ins, **"Headers (0 items)"**, Compile Sources, Link Binary With Libraries, Copy Bundle Resources. Headers and the three after it have a trash button.
- **The "+" menu** opens below the button. It is 258 pt wide, with 24-pt items, an 11-pt separator, a translucent body (about #3E3E3E–#474747) and no key equivalents:
  1. "New Copy Files Phase", "New Run Script Phase"
  2. "New Headers Phase", "New Copy Bundle Resources Phase", "New Compile Sources Phase", "New Link Binary With Libraries Phase", "New Build Carbon Resources Phase"

  For the app target, the last four are disabled: **a phase the target already has is disabled**. New Headers Phase is enabled.
- **Expanded Compile Sources.** The table has a 28-pt header with **"Name"** (412) and **"Compiler Flags"** (122). Rows are **22 pt** with 1-pt separators #3B3B3B, with no alternating stripes, on #262626; the header's bottom line is #404040.
  - Each row has the file glyph, the name and a grey **"…in <target>"** suffix. The Compiler Flags cell is empty.
  - Rows are sorted by name.
  - Below the table: "add" ("Add items") and "remove" ("Remove items", disabled with no selection).
- **Expanded Link Binary With Libraries.** Columns **"Name"** (412) and **"Status"** (122). The empty table shows the centred grey (#9D9D9D) placeholder **"Add frameworks & libraries here"**. Beside + / − is the static text **"Drag to reorder linked binaries"**.

### Info and General (P-106)

- **Project Info.**
  - **"Configurations"**: an outline with sortable headers **"    Name"** (with four leading spaces, 338) and **"Based on Configuration File"** (296). Rows are 19 pt: "Debug" and "Release", each with a collapsed disclosure and **"No Configurations Set"**.
    - Below the outline: "Add Configuration" (a menu button) and "Remove Configuration" (disabled).
    - Then **"Use"**, a pop-up "Release" (help "Building this project with the xcodebuild command-line tool will build this configuration by default."), and **"for command-line builds"**.
    - Then the checkbox **"Parallelize build for command-line builds"** (on) with the grey suffix **"(does not apply when using schemes)"**.
  - **"Localizations"**: a table with **"Localization"** (233), **"Default"** (53) and **"Resources"** (348). Rows: "Base" with "0 Files Localized", and "English", ✓ Default, "0 Files Localized".
    - Below it: "Add Localization" (a menu button), "Remove Localization" (disabled) and **"Set Default"** (72 × 18, disabled).
    - Then the checkbox **"Use Base Internationalization"**, on (help "Choosing this option moves the interface files from the development region into the Base localization folder.").
- **Target Info (macOS app).**
  - An expanded section **"Custom macOS Application Target Properties"** with a Key / Type / Value table. Rows are about 18 pt; keys and types have up/down chevrons; Type "String" is drawn dimmed.
  - The table is narrower than the section, so long values are clipped.
  - Keys in order: "Bundle version string (short)", "Bundle identifier", "Bundle name", "InfoDictionary version", "Default localization", "Executable file", "Bundle OS Type code", "Bundle version".
  - Then collapsed sections, each with a count: **"Document Types (0)"**, **"Exported Type Identifiers (0)"**, **"Imported Type Identifiers (0)"**, **"URL Types (0)"**, **"Services (0)"**. Nothing follows Services.
- **App target General**, in this order:
  - **"Supported Destinations"**: a table "Destination" / "SDK" ("Mac" / "macOS"), with "Add Destination" (a menu button) and "Remove Destination" (disabled).
  - **"Minimum Deployments"** (with an info button): "macOS", a combo field "15.0".
  - **"Identity"**:
    - "App Category", a pop-up "None".
    - "Display Name", with the placeholder "Display Name".
    - "Bundle Identifier", static text with an arrow button.
    - "Version" and "Build", with placeholders "Version" and "Build".
    - Small "+" buttons right of the fields.
  - **"App Icons and Launch Screen"**: "App Icon", with the placeholder "App Icon"; "App Icons Source": "Include all app icon assets", off.
  - **"Frameworks, Libraries, and Embedded Content"**: a table "Name" (374) / "Embed" (151) with the placeholder **"Add frameworks, libraries, and embedded content here"**.
  - **"Development Assets"**: the placeholder **"Add development assets here"**.
  - **"Supported Intents"**: a column "Class Name" with the placeholder **"Add intents eligible for in-app handling here"**. The buttons are "Add supported intent" and "Remove select intent from the list of supported intents".
- **Unit-test target General**, in this order:
  - "Supported Destinations", as above.
  - **"Deployment Info"** (the app calls this "Minimum Deployments"): "macOS", a combo "15.0" with a chevron toggle and a small "+".
  - **"Testing"**: "Host Application", a pop-up "None" (277 × 24); the checkbox **"Allow testing Host Application APIs"**, off and **disabled**.
  - **"Frameworks and Libraries"**: a table "Name" (374) / "Embed" (151) with the placeholder **"Add frameworks and libraries here"**; "−" is disabled.
  - The test target has **no** Identity, App Icons and Launch Screen, Development Assets or Supported Intents section.

### File inspector (P-090, P-091)

- **The project document** (the project row selected):
  - **"Identity and Type"**: "Name" (the project's name); "Location", a disabled pop-up; "Full Path" (the absolute path, with a reveal arrow); "Working Copy" (with an arrow); "Relative Path" (the project file's name).
  - **"Project Document"**, in this order: **"Compatibility"**, a pop-up "Xcode 16.0"; **"Encoding"**: the checkbox **"Minimize Project References"**, on; **"Decoding"**: the checkbox **"Strictly Validate"**, off; **"Organization"**, an empty field; **"Class Prefix"**, an empty field. **No control is labelled "Project Format".**
  - **"Text Settings"**: "Indent Using" "Spaces" and "Widths" 4 / 4 with steppers (captions "Tab" and "Indent"), all disabled, with the note **"Indentation settings provided by EditorConfig"**.
- **The Compatibility menu**: "Xcode 12.0", "Xcode 13.0", "Xcode 14.0", "Xcode 15.0", "Xcode 15.3", **"Xcode 16.0" ✓**, "Xcode 16.3", "Xcode 26.3", "Xcode 27.0". It has no separators and no key equivalents, is 183 pt wide with 22-pt items, and opens with the checked item over the pop-up. The highlighted item is #007AFF.
- **Two Swift files selected** (P-091):
  - **"Identity and Type"**:
    - "Name": an empty field drawn with the placeholder **"Multiple Values"**.
    - "Type": drawn as **"Default - Swift Source"**.
    - "Location": "Relative to Group" (disabled), with a folder button.
    - "Full Path": **"Multiple Values"**.
    - "Working Copy": shown.
    - "Relative Path": **"Multiple Values"**.
  - **"On Demand Resource Tags"**: a disabled field reading **"Only resources are taggable"**.
  - **"Target Membership"**: one row with a checkbox (on), the target's glyph, its name and "Default". The buttons:
    - "Add" (help "Choose which targets include these files")
    - "Remove" (help "Remove these files from selected targets", disabled)
    - "Edit" (help "Edit target membership options", disabled)
  - **"Text Settings"**: "Text Encoding" drawn as **"No Explicit Encoding"**, "Line Endings" as **"No Explicit Line Endings"**, then the disabled indentation controls and the EditorConfig note.
- **The "Choose Targets" sheet** (Target Membership's "+"): **432 × 266**, centred.
  - The title "Choose Targets" and a 250 × 24 search field.
  - An outline of **32-pt** rows, one per target: a checkbox ("Added to Target"), the target's glyph and its name.
  - "Cancel" and "Save" (74 × 24 each; Save is the default).

### Signing & Capabilities (P-097)

- **The bar**: **"+ Capability"** (76 × 18), then a segmented control **"All"** (selected) / **"Debug"** / **"Release"**.
- **"Signing"** section (with a signature glyph):
  - The checkbox **"Automatically manage signing"**, on, with the note **"Xcode will create and update profiles, app IDs, and certificates."**
  - **"Team"**, a pop-up "None" (271 × 22).
  - **"Bundle Identifier"**, a field (271 × 24).
  - A nested rounded **"macOS"** group with its own disclosure: **"Provisioning Profile"** **"None Required"**; **"Signing Certificate"**, a **pop-up** **"Sign to Run Locally"**.
  - With Team None there is **no warning**.
- With no capability added, a centred grey line: **"Add capabilities by clicking the "+" button above."**

### Inventory

- **P-102 (correction)**: the targets list is **163 pt**, not 133. The "Signing & Capabilities" tab is **131 pt**, not 114. The other values stand.
- **P-103 (correction)**: the slide starts at **+27 ms** and moves for **≈ 250 ms** (to +325 ms) in both directions. The row's −32 → +251 ms (hide) and −19 → +260 ms (show) are replaced.
- **P-104, P-106, P-090, P-091, P-097**: confirmed and completed. P-090's "format compatibility" control is labelled **"Compatibility"**; its items are listed above.

## 5. The capability library and lists (P-099)

- **The window.** The library is a **separate dialog window**, not a sheet: **681 × 504**, about centred horizontally in the workspace window.
  - It opens in one step, and **Escape closes it**.
  - It **keeps its filter text** between openings.
- **The top bar**:
  - a filter glyph (34 × 34);
  - an untitled search field (557 × 36) with the large grey placeholder **"Capabilities"**, which has the caret on open;
  - two toggles, **"Switch to Icon View"** and **"Hide Details"** (18 × 18 each).

  A 1-pt divider #4D4D4E sits below the bar.
- **The list**: **272 pt** wide, rows **48 pt**. Each row has an icon (about 34 × 24) and a title (truncated with "…", for example "Account Creation Requires Pho…").
  - **The first row is selected on open**. The selection is a rounded fill **#2E4661**, inset 10 pt from both list edges.
  - A vertical divider #4C4C4D separates the list from the detail pane; the background is about #383839.
- **The detail pane**: 370 pt wide, with an image (71 × 62, centred), a **bold centred title** and a left-aligned description below. Scrolling the list does not change it.
- **The banner**: below a 1-pt divider #4C4C4E, a warning image (34 × 34) and two lines: **"Error Loading Capabilities"** (bold) and **"No development team is set. Select a team in the Signing & Capabilities editor."** The list is complete even with this banner.
- **Adding and removing.**
  - Typing "Hardened Runtime" in the filter and pressing Return adds that capability. The library closes, and an expanded **"Hardened Runtime"** section appears under Signing, with a trash button ("Delete") at its right edge.
  - The section lists **"Runtime Exceptions"**: "Allow Execution of JIT-compiled Code", "Allow Unsigned Executable Memory", "Allow DYLD Environment Variables" and "Disable Executable Memory Protection", all off, each with a grey description. Resource-access groups follow.
  - No account was needed.
- **What adding and removing save.**
  - Adding sets **`ENABLE_HARDENED_RUNTIME = YES`** in the target's Debug and Release build settings.
  - The trash button removes the section, and the tab shows the "Add capabilities…" line again. It sets **`ENABLE_HARDENED_RUNTIME = NO`**; the key is not deleted.
  - ⌘Z right after adding did not remove the capability.
  - The first save of the generated sample project reordered object entries within their sections; nothing else changed apart from the edits.

### The lists (interop facts)

Owner decision 14 is **still open**. The lists below are what the reference offers. They do not decide which capabilities Ycode lists.

**Placement (owner decision, 2026-12-15):** in Ycode the library opens **inside the workspace window** (an in-window panel) on both macOS and Linux, not as a separate window. Its contents follow the window description above: filter field with the caret on open, first row selected with the rounded selection fill, detail pane with a centred bold title and a description, Return adds the selected capability.

**macOS app target: 80 entries, in this order.**
Account Creation Requires Phone Number; App Attest Opt-In; App Data; App Groups; App Sandbox; App Transport Security Exception; Apple Events; Apple Pay; Associated Domains; AutoFill Credential Provider; Bluetooth; Bluetooth (While In Use); Calendars; Calendars (Write Only); Camera; Claim USB Accessory; ClassKit; Communication Notifications; Contacts; Custom Network Protocol; Declared Age Range; Desktop Folder; Documents Folder; Downloads Folder; Driver Extension; DriverKit Allow Any UserClient (development); DriverKit Family MIDI (development); EnergyKit; EnergyKit LoadEvents; Enhanced Security; File Provider Domain; File Provider Presence; FileProvider Testing Mode; Focus Status; FSKit Module; FSKit Mounter; Game Center; Game Controllers; Group Activities; Hardened Runtime; Head Pose; iCloud; iCloud Extended Share Access; Keychain Sharing; Local Network; Location (Always); Location Push Service Extension; Managed App Installation UI; Maps; Matter Allow Setup Payload; MDM Managed Associated Domains; Media Extension Format Reader; Media Extension Video Decoder; Media Library; Messages Collaboration; Microphone; Motion; Nearby Interaction; Nearby Interaction Allow Once; Network Extensions; Network Topology Observation; Network Volumes; Personal VPN; Photo Library; Push Notifications; Reminders; Removable Volumes; Sensitive Content Analysis; Shared with You; Sign In with Apple; Spatial Audio Profile; Speech Recognition; Suggested Actions; Sustained Execution; System Administration; System Extension; Time Sensitive Notifications; Virtualization; VMNet; WeatherKit.

**iOS app target: 124 entries seen, in this order.**
5G Network Slicing; Access Wi-Fi Information; Accessibility Merchant API Control; Accessory Data Provider; Accessory Setup Extension; Accessory Transport Extension; Accessory Transport Security; Account Creation Requires Phone Number; App Attest; App Attest Opt-In; App Groups; App Transport Security Exception; Apple Pay; Associated Domains; AutoFill Credential Provider; Background GPU Access; Background Modes; Bluetooth; Bluetooth (While In Use); Calendars; Calendars (Write Only); Camera; Carrier-Constrained Network Category and Optimized; ClassKit; Communication Notifications; Contacts; Critical Messaging; Data Protection; Declared Age Range; Default Calling App; Default Carrier Messaging App; Default Dialer App; Default Messaging App; Default Navigation App; Default Translation App; Device Discovery Pairing Access; Digital Credentials API - Mobile Document Provider; Driver Extension; DriverKit Communicates with Drivers; DriverKit Family MIDI (development); EnergyKit; EnergyKit LoadEvents; Enhanced Security; Extended Virtual Addressing; Face ID; Fall Detection Notifications; Family Controls (Development); Family Controls App and Website Usage; FileProvider Testing Mode; FinanceKit Transaction Picker UI; Fonts; Foveated Streaming Session; Game Center; Game Controllers; GameKit Friend List; Group Activities; Head Pose; HealthKit; HealthKit Estimate Recalibration; HomeKit; Hotspot; iCloud; iCloud Extended Share Access; ID Verifier - Display Only; Increased Debugging Memory Limit; Increased Memory Limit; Inter-App Audio; Journaling Suggestions; Keychain Sharing; Local Network; Location (Always); Location (When In Use); Location Push Service Extension; Low-Latency Streaming; Manage Thread Network Credentials (development); Managed App Installation UI; Maps; Matter Allow Setup Payload; MDM Managed Associated Domains; Media Library; Media Sharing Extension; Messages Collaboration; Microphone; Motion; Multipath; Multitasking Camera Access; Nearby Interaction; Nearby Interaction Allow Once; Network Extensions; Network Topology Observation; NFC Scan; NFC Tag Reading; Personal VPN; Photo Library; Photo Library (Add Only); Push Notifications; Push to Talk; Reminders; Sensitive Content Analysis; SensorKit Reader Access; Shallow Depth and Pressure; Shared with You; Side Button Access; Sign In with Apple; SIM Inserted for Wireless Carriers; Siri; Spatial Audio Profile; Speech Recognition; StoreKit External Purchases or Offers; Suggested Actions; Sustained Execution; System Extension; Tap to Share; Time Sensitive Notifications; Trust Insights; User Tracking; VoIP; Wallet; Wallet Financial Data; Wallet Identity.

**The iOS list may be incomplete after "Wallet Identity".** The list's scroll bar was not at its end on the last page captured. Entries that sort after "Wallet Identity" (for example "WeatherKit", which the macOS list has) may be missing. A later reopening showed the kept filter text and "No Matches", so the end could not be checked again.

### Inventory

- **P-099**: confirmed: a dialog window about 680 × 500, 48-pt rows, a borderless "Capabilities" search, a centred bold detail title, and a bold-headed warning banner. The macOS count is exactly **80**; the iOS count is **at least 124**. The row's "in and out in one frame" was not timed again. The row stays an owner decision (14).

## 6. Tests (P-117, P-118, P-119)

### The run

- **Before a run**, the gutter shows **hollow outline diamonds** on the test class's line and on each test function's line.
- **The activity text during ⌘U**, in order:
  1. "Build", "Building…", "Planning deferred tasks"
  2. "Building • n/m", with the counts rising
  3. "Configuring Debugger Actions"
  4. "Testing…"
  5. **"Test Completed • Today at <time>"**

  The text's width animates between states.
- **The navigator switch.** The Test navigator replaces the Project navigator **while the tests run**: about 0.7 s after "Testing…" appears and about 0.5 s before "Test Completed".
- **The toolbar after a run with one failure**: an "Issues" button (help "Show Issues", 53 × 30) with a warning badge, and a **"Failed Tests"** button (help "Show Test Failures", 55 × 30) with a red badge "1".
  - With the inspector shown, the toolbar is narrower: "Errors", "Issues" and "Failed Tests" show **icons only, without counts** (about 33 × 30 each).
  - Pressing "Failed Tests" switches to the **Issue navigator with "Only errors" on**, listing the failing test.

### Marks in the editor (P-118)

- **Result marks** sit in the line-number gutter. Each is a **17 × 18** diamond with a white glyph; they are not buttons.

  | Line | Mark | Colour | Accessibility text |
  |---|---|---|---|
  | A passing test | white check | green **#34C759** | "Passed" |
  | A failing test | white × | red **#FF383C** | "Failed" |
  | The class | white glyph | red **#FF383C** | "Subset ran with one or more failures" |

- **The failure band.** The failing assertion's line gets a one-line (18-pt) band that also covers the line-number column. It is dark **#4E2825** and light **#FDF2F0**.
- **The failure annotation** runs at the line's end, up to about 8 pt before the minimap. It is dark **#723A35**, with a 1-pt **#6C3732** divider at its left and text **#F9F1F0**; light, it is **#F8D2CC** with a **#FE383C** icon.
  - It holds a 15 × 15 test-failure icon (a red diamond with a white ×) and the message, for example "<File>.swift:9 XCTAssertEqual failed: ("6") is not equal to ("5") - …".
  - **Its width follows the free space** (260 pt with the navigator shown, 550 pt with it hidden), and the message truncates with "…".

### Test navigator (P-118, P-117)

- **Rows** are **22 pt**, indented 14 pt per level, on #28292A:
  - the project, with the secondary text **"2 Tests, 1 Failing"**;
  - the test target, with the same secondary text;
  - the class;
  - one row per test.
- **Status images** (16 × 16) sit at the right: the failing subset red **#FF4F44**, Passed green **#3CE155**, Failed a red ×.
- **The bottom bar**: a "+" menu button (help "Add a new test target or class"); a filter (help "Show tests with matching criteria") with the checkboxes "Show Only Included Tests" and "Recent Tests" (help "Show only recent tests and open documents").
- **A test row's context menu** (P-117). It is 388 pt wide, with 24-pt items, and its top-left is at the click point. The clicked row gets a blue rounded outline. The test's name sits in **curly single quotes**:
  1. "Run ‘test()’", "Run ‘test()’ Without Building", "Run ‘test()’ Repeatedly…", "Run ‘test()’ Repeatedly Without Building…", "Profile ‘test()’"
  2. "Copy Test Link"
  3. "Exclude ‘test()’"
  4. "Jump to Report"
  5. "Reveal in Project Navigator"
  6. "Test Navigator Help" (disabled)
- **The "Run … Repeatedly" sheet**: **482 × 265**, centred, background #1F1F21.
  - The title **"Run ‘test()’ Repeatedly"** (bold, no ellipsis).
  - **"Stop After:"**: radio buttons **"Failure"** (selected, #107DFF), **"Success"** and **"Maximum Repetitions"**.
  - **"Maximum Repetitions:"**: a field **"100"** (73 × 26) with a stepper. The field has the focus on open, with its text selected (#3F638B on a #171718 field).
  - **"Options:"**: the checkboxes **"Pause on Failure"** (on) and **"Relaunch Tests for Each Repetition"** (off).
  - Labels are right-aligned to a column, with controls 6 pt to its right.
  - A 1-pt separator #3A3A3C, then **"Cancel"** (100 × 23, #303031) and **"Run"** (100 × 23, default, #007AFF). Cancel closes the sheet.

### Test report (P-119)

- **The Report navigator** has a segmented control **"Local"** (selected, #007AFF) / **"Cloud"**. Under the scheme's row is a row "<project>/<scheme>" with the children **"Insights"**, **"Tests"** (with a failure badge when a test failed), **"Log"** and **"Build"**. The selected row is #007AFF.
- **The editor**:
  - The editor group's title is the result bundle's name, **"Test-<scheme>-<yyyy.MM.dd_HH-mm-ss>-<UTC offset>.xcresult"**.
  - The jump bar reads "<project>" › "<project>/<scheme>" › "Tests".
  - A lock button at the jump bar's end has the help "“<bundle>” is currently locked because it is a remote resource."
- **The Tests page**:
  - **A header** 73 pt tall on #262626, with a 1-pt separator #404040 below it. It holds a 26 × 26 icon, the scheme's name (large, bold), and a line with a small failure icon: **"1 failed and 1 passed · Test plan with 1 test target"**.
  - **Filter pop-ups**, each 16 pt tall with a chevron: **"Failed Tests (1)"**, **"Failed Runs (1)"**, the device (a Mac model and macOS version), **"Test Scheme Action"** and **"Untagged Tests"**. A 202 × 22 search field with the placeholder **"Filter"** sits at the right.
  - **A table** with sortable headers **"Test"** and **"Duration"** (28 pt, #2E2E2E). Rows are 24 pt (the message row 26 pt) and alternate **#262626 / #303030**. The stripes continue below the data as empty rounded rows.
  - Rows: target › class › the failing test with its duration ("0.53s") › the failure message with its file and line.
  - **With "Failed Tests" active, the passing test is not listed.**
- **The summary page** (the "<project>/<scheme>" row):
  - "Ran for <n> seconds";
  - a ring **"2 Tests"** with Passed 1 / Failure 1;
  - "Devices & Configurations", device › "Test Scheme Action", with green and red bars;
  - **"Test Failures"**, "1 total failure", listing the failing test.

### Inventory

- **P-118 (correction)**: the result marks are **diamonds** (17 × 18, green ✓ / red ×, and red on the class line), **not circles**. The rest of the row stands.
- **P-117, P-119**: confirmed. The Repeatedly sheet and the report's header and summary are added above.

## 7. Build log (P-122) and build start timing (P-209)

### Report navigator and log (P-122)

- **The Report navigator after builds**: the scheme's group row, then one 22-pt row per build, **newest first**. Each row has a hammer glyph, "Build" and a grey date ("Today, <time>"). A failed build has a **red "Error" image** at the row's end. The bottom bar has an untitled "+" menu button and the filter "Show reports with matching name" with the checkbox "Recent reports filter" (help "Show only recent reports").
- **The editor**: the group is titled **"Build <scheme> - Log"**, and the jump bar reads "<project>" › "Build" › "No Selection".
- **The scope bar** is 27 pt with a separator #3D3C3D. Its toggles are 19 pt high, and the selected ones are a **#335273** pill (light **#D1E7FF** with blue text):
  - **"All"** (help "Show results for all builds") and **"Recent"** (help "Show results for the last build"), **"Recent" selected**;
  - a separator;
  - **"All Messages"** (help "Show all build messages, including issues and errors"), **"All Issues"** (help "Show all build issues, including errors"), **"All Issues" selected**, and **"Errors Only"** (help "Show only build errors").
  - At the right: **"Export…"** (66 × 22; help "Save this report to a file Copy this report to the clipboard (hold Option)") and a 177 × 24 filter with the placeholder **"Filter"**.
- **The log** is on #262626 (light #FFFFFF), with no stripes.
  - **A successful build** is one **42-pt** row: a green **#30D158** check circle (23 × 23), a bold line **"Build succeeded   <date>   <n> seconds"** (three spaces between the fields), and a grey line **"No issues"**.
  - **A failed build** is a tree:
    1. a 35-pt row: the target's glyph with a red badge, the bold line **"Build target <target>"**, and a second line **"Project <project> | Configuration Debug | Destination My Mac | SDK macOS 27.0"**;
    2. an 18-pt step row "Compiling <file>" with its grey duration ("0.1 seconds");
    3. under it, the 18-pt task row "Compile <file>" with its duration;
    4. 18-pt message rows with 10 × 10 warning and error icons;
    5. a 42-pt footer: a red octagon with a white × (24 × 24), **"Build failed   <date>   <n> seconds"**, and grey **"1 error, 1 warning"**.

    Step rows carry right-aligned counters ("⚠ 1  ✖ 1") and a transcript button (33 × 13, fill #323232, a "≡" glyph).
  - With the default scope (Recent, All Issues), no "Prepare build" section was shown.
- **The toolbar status**: **"Build Succeeded • Today at <time>"** or **"Build Failed • Today at <time>"**. After a failed build the toolbar shows "Errors" (help "Show Errors", ✖ count) and "Issues" (⚠ count).
- **Light**: the navigator is #EDEDEE and the selected report row about #0070F5, with a white error badge.

### Time to the first toolbar change (P-209)

This is measured from the key to the first changed frame in the toolbar's status area, ±8 ms, at a load of 5–10:

| Action | First change |
|---|---|
| ⌘B | **46 ms**; **60 ms** (a file with an error) |
| ⌘R | **57 ms** |
| ⌘U | **100 ms** (a 3-px strip at the Stop button); **347 ms** (first change in the status text) |

### Inventory

- **P-209 (correction)**: the reference's first toolbar change comes at **≈ 46–60 ms for ⌘B, 57 ms for ⌘R and 100–347 ms for ⌘U**. The row's +241 ms (⌘B ring), +441 ms (⌘R) and +435 ms (⌘U ring) are replaced; those were later visual states, not the first change. Ycode's ≈ 2 s gap therefore remains a defect, and is larger than the row says.
- **P-122**: confirmed: the log opens on Recent, has a filter field, and a failed build gets an error badge. The default scope also selects **All Issues**. The row's "Prepare build" section was not seen under that scope.

## 8. Debugger (P-124 to P-129)

### Pausing

- **The status text** after ⌘R: "Build" → "Debugging <scheme>" → **"Paused <scheme>"**; after stopping, **"Finished running <scheme>"**.
- **The pause.** The Debug navigator replaces the Project navigator **in the same frame** as the program-counter highlight appears (about 2.8 s after ⌘R in this sample).
- **The PC line** (P-127):
  - The band is dark **#263D28** and light **#E5F8E5**. It runs from the right of the gutter to the annotation and is 18 pt tall.
  - The annotation is dark **#305833** (text #E8F9E8) and light **#BCEABC**. It reads **"Thread 1: breakpoint 1.1 (1)"** in full and has a green "≡" drag handle (15 × 15) at its left.
- **The breakpoint marker** is a blue **#007AFF** arrow-shaped tag (33 × 18) over the line number, in both appearances.
- **The jump bar** ends at the paused function, with its kind tile.

### Debug bar (P-129)

- A bar **36 pt** tall, **#252525**, with 30 × 36 buttons, in this order (help texts quoted):
  1. "Breakpoints" (help "Deactivate Breakpoints")
  2. "continue" (help "Continue program execution")
  3. "step over" (help "Step Over / Step Over Instruction (Hold Control) / Step Over Thread (Hold Control-Shift)")
  4. "step in" (help "Step Into / Step Into Instruction (Hold Control) / Step Into Thread (Hold Control-Shift)")
  5. "step out" (help "Step Out")
  6. "thread gallery" (help "Enable Backtrace in Editor")
  7. "Debug View Hierarchy"
  8. "Debug Memory Graph"
  9. "Environment Overrides"
  10. "Simulate Location" (a menu button)
- **The frame path**: help "Choose stack frame (hold Command to show full backtrace)". It has three **pop-up segments**: the process, "Thread 1" and the frame ("0 static <Type>.<func>()").
  - The thread segment opens a menu of every thread ("Thread 1", "Thread 2", …). Each 22-pt row has a thread icon and a submenu chevron, and the first row is highlighted.
- **At the right**: "Line: <n>  Col: <n>", the branch pop-up (help "Shows a list of available branches") and "Hide the Debug Area".
- **After stopping**, the bar collapses to the Breakpoints button, Line/Col, the branch and the area toggle.

### Debug area and console (P-127)

- The debug area measured **100 pt** below the bar in this capture. The variables view and the console are split by a 1-pt splitter.
- **Variables view**: an outline of **22-pt** rows. Names are bold, then the type and value. Kind badges: "A" (purple) for self, "L" (green) for locals. A struct row has a disclosure.
  - Its bottom bar has a pop-up **"Auto"**, "Quick Look" and "Print Description" (30 × 36 each), and a 182 × 24 filter with the placeholder **"Filter"**.
- **Console**:
  - **While paused**, the prompt line "(lldb) " sits on a band **#305833** (text #E8F9E8).
  - **After a command**, the command and its output move into a history area above, on **#243825**, with a 1-pt divider **#212121**, and a fresh prompt follows below. Example output: **"(Parity.Point)  (x = 3, y = 4)"**, with two spaces between the type and the value.
  - **After stopping**, the history ends with **"Debug session ended with code 9: killed"** on #243825.
  - The console's bottom bar has "Quick Look", "Metadata Options", a 182 × 24 filter, "Clear Console" and two pane-layout toggles.

### Data tips (P-124)

- **A local** (for example an Int): a popover containing a one-row variables outline whose value field reads the value. It is 68 × 48 for a short value.
- **A struct**: a popover with a disclosure, the name, and Quick Look (eye) and Print Description ("i") icons.
- **The hovered word** gets a grey **#808080 dashed outline box** in a small separate window over the token.
- The popover is **translucent glass** (about #434343 over the editor). It appears **below** the token, with its arrow pointing up.
- **Timing** (two runs): the first change comes **+535 / +547 ms** after the pointer arrives. Opacity is 10 % at +620 / +615 ms and 90 % at +730 / +740 ms, and full at **+753 / +752 ms**. The fade takes about **200 ms** (10–90 % ≈ 120 ms); the best named curve is "ease".

### Breakpoints (P-125, P-126)

- **The gutter marker's context menu** (P-125): about 224 pt wide, rows about 24 pt, translucent (about #3F3F3F):
  1. "Edit Breakpoint…", "Disable Breakpoint", "Disable Other Breakpoints", "Delete Breakpoint"
  2. "Reveal in Breakpoints Navigator"
  3. "AutoFill" ›

  There is **no "Move Breakpoint To"** in this menu.
- **The edit popover** (P-126): **476 × 220**, opening **below the line**, centred horizontally on the gutter marker, with its arrow up. It is translucent (about #3F3F3F).
  - A header checkbox **"Enable Breakpoint in <File>:<line>"** (on, fill #0983FF).
  - **"Name"**: a field (345 × 21) with the small-print hint **"A breakpoint name cannot start with numbers or contain any white space."**
  - **"Condition"**: a one-line source field.
  - **"Ignore"**: a field "0" (31 × 24) with a stepper and the text **"times before stopping"**.
  - **"Action"**: a one-row table holding the button **"Add Action"** (92 × 22, #58595A).
  - **"Options"**: the checkbox **"Automatically continue after evaluating actions"**, off.
  - Fields are #525252. Labels are right-aligned to a column, with controls 5 pt to its right.
  - **Focus on open is in Condition.** Tab goes Condition → Ignore (its text selected) → a stop with no visible ring (probably the Action control) → Name → Condition.
  - **Escape closes it.**
- **The Breakpoint navigator** (⌘8):
  - **Rows**: the project, with "1 Breakpoint"; the file; then "<function> <line>" with a grey " ID 1.1" and the enabled-state tag (help "Double click to edit a breakpoint").
  - **The bottom bar**: a menu button **"Create breakpoint"** and the filter "Show breakpoints with matching content" with the checkboxes "Modified breakpoints" and "Enabled breakpoints".
  - **The "+" menu opens upward**, 198 pt wide, with 24-pt items, all enabled, no separators and no key equivalents: "Swift Error Breakpoint", "Exception Breakpoint…", "Symbolic Breakpoint…", "Runtime Issue Breakpoint…", "Constraint Error Breakpoint", "Test Failure Breakpoint".
  - **A row's context menu** (one breakpoint, about 232 pt wide). The clicked row gets a blue rounded outline.
    1. "Edit Breakpoint…", "Disable Breakpoint", "Disable Other Breakpoints" (disabled), "Disable Breakpoint Location" (disabled)
    2. "Delete Breakpoint", "Delete Disabled Breakpoints" (disabled)
    3. "Share Breakpoint", "Move Breakpoint To" ›
    4. "Breakpoints Navigator Help"
  - **"Move Breakpoint To"** opens a submenu (about 88 pt wide) with **"User"** (a user glyph) and the **project's name** (the project glyph).

### Debug navigator (P-128)

- **The process row**: an icon, the process name and "PID <n>". At the right are a toggle **"Hide Debug Gauges"** (18 × 11) and a pop-up **"View Process by Thread"** (help "View process in different ways", 27 × 26).
- **Gauge rows are 33 pt**: "CPU" (a percentage), "Memory" ("Zero KB"), "Energy Impact" ("Very High"), "Disk" ("Zero KB/s"), "Network" ("Zero KB/s").
- **Threads**: "Thread 1" with **"Queue: com.apple.main-thread (serial)"**, truncated in the middle when narrow.
  - Its frames are **22-pt** rows, and **frame 0 is selected**.
  - Compressed frames are separated by a 2-pt dotted separator row, and the last frame ("start") is dimmed.
  - The other threads are collapsed.
  - **Ycode (owner decision, 2026-12-15):** Ycode shows the other threads **expanded**, unlike the reference.
- **The filter bar**: "Show matching content based on filter string", with the checkboxes "Show compressed stack frames" (on), "Show only interesting content" (off) and "Show only running blocks" (on).
- **After stopping**, the navigator shows the centred text **"No Debug Session"**.

### The Debug menu while paused (P-129)

1. "Continue" ⌃⌘Y; "Continue To Current Line" ⌃⌘C; "Step Over" F6; "Step Over Instruction" ⌃F6; "Step Over Thread" ⌃⇧F6; "Step Into" F7; "Step Into Instruction" ⌃F7; "Step Into Thread" ⌃⇧F7; "Step Out" F8
2. "Step Over and Follow Program Counter", "Step Into and Follow Program Counter", "Step Out and Follow Program Counter"
3. "Deactivate Breakpoints" ⌘Y
4. "Breakpoints" ›:
   - "Delete Breakpoint at Current Line" ⌘\
   - "Disable Breakpoints at Current Line"
   - "Create Column Breakpoint" (disabled), "Delete Column Breakpoints at Current Line" (disabled)
   - "Create Swift Error Breakpoint", "Create Exception Breakpoint…", "Create Symbolic Breakpoint…" ⌥⌘\, "Create Test Failure Breakpoint"
   - "Delete All Breakpoints"
5. "Console" ›:
   - "Copy Row with Visible Metadata" ⌥⇧C, "Copy Row with All Metadata", "Copy Row without Metadata"
   - ┃ "Jump To Source" ⌥⇧⌘J
   - ┃ "Hide Similar Items" › and "Show Similar Items" ›, each with "Type '-'", "Process '-'", "PID '-'", "Library '-'", "Subsystem '-'", "Category '-'", "TID '-'"
   - ┃ "Clear Console" ⌘K, "Reload Console" ⌥⌘K, "Select Last Output" ⌥⇧⌘A

   The copy rows, Jump To Source, the Similar Items entries and Select Last Output are disabled in this state.
6. "Debug Workflow" ›: "Navigate to Source File when Process Pauses", "Synchronize Insertion Point to Program Counter", "Always Show Disassembly", "Show Library Info…", "View Memory" ⌃⌥⇧⌘M, "Interrupt Debugger Operation" ⌃C
7. "Attach to Process by PID or Name…", "Attach to Process" › (first "Getting Process List…"), "Detach from <process>", "Debug Executable…", "Debug Crash Log…" (disabled)
8. "Capture GPU Workload" (disabled), "Simulate Location", "Induce Device Conditions" (disabled)
9. "View Debugging" ›:
   - "Capture View Hierarchy"
   - ┃ "Show View Frames", "Show Alignment Rectangles", "Show View Drawing", "Show Responsive Scrolling Status"
   - ┃ "Configure Environment Overrides…", "Disable All Environment Overrides" (disabled)
   - ┃ "Rendering" ›, nine disabled items: "Color Blended Layers", "Color Hits Green and Misses Red", "Color Copied Images", "Color Layer Formats", "Color Immediately", "Color Misaligned Images", "Color Offscreen-Rendered Yellow", "Color Compositing Fast-Path Blue", "Flash Updated Regions"
   - "Appearance" ›: "System Appearance" ┃ "Light", "Dark", "High Contrast Light", "High Contrast Dark"
10. "StoreKit" ›: "Manage Transactions..." ┃ seven disabled transaction items; "GameKit" ›: "Manage Game Progress...".

The Debug menu has **no Memory Graph item**; Memory Graph is only the debug-bar button.

### Inventory

- **P-124 (correction)**: the data tip starts at **+535–547 ms** and is fully shown at **+752 ms**, a fade of about 200 ms ("ease"). The row's "+708 → +833 ms after ≈ 630 ms" is replaced.
- **P-125 (correction)**: with one breakpoint, the row menu's items are **singular**: "Disable Breakpoint", "Delete Breakpoint", "Share Breakpoint", "Move Breakpoint To". It also has "Disable Breakpoint Location" (disabled). The gutter marker has its own, shorter menu (above). The plural forms in the row are not what one breakpoint shows.
- **P-126**: confirmed. Focus starts in **Condition**. The Tab cycle above matches the row's cycle, starting one step later.
- **P-127**: in this capture the debug area was **100 pt** tall under the 36-pt bar (#252525), where the row has 62 pt. The height is user-adjustable, so treat 100 pt as this window's state, not a correction. The prompt band is **#305833**.
- **P-128 (correction)**: gauge rows are **33 pt**, not ≈ 28. This sample paused with three threads, frames 0, 1, a dotted separator, then the last frame. Thread and frame counts depend on the program.
- **P-129**: confirmed: the three path pop-ups; Debug View Hierarchy and Debug Memory Graph are enabled buttons.

## 9. Issue navigator (P-046)

- **Rows** are **22 pt**, on #28292A (light #EDEDEE):
  - The project's row: the project glyph, its name, and grey (#757677) **"1 issue"**. Under it, with no disclosure, a yellow **#FFE014** triangle and **"Update to recommended settings"**.
  - A target's row: its name and **"2 issues"**. Under it is the file's row (the Swift glyph with a 10 × 10 error badge, and the file's base name).
  - Message rows are **54 pt** (three 18-pt lines): an 18 × 18 icon (warning #FFE014, error ✖ #FF4F44) and the text (#E9E9E9), **wrapped and cut after three lines with "…"**.
  - A test target's group lists a failing test as "<test>(): <message>", with a test-failure badge.
- **The bottom bar** has **no "+"**. The filter (help "Show issues with matching name") is **276 pt** wide, wider than other navigators' 241. Its checkboxes are "Show only latest issues" (help "Show only issues from open documents and recently built sources") and "Only errors" (help "Show only errors"). The field shows a clock icon and a circled "!" at its right.
- **The filter menu** opens **upward** from the field's left icon. It is 138 pt wide, with 22-pt items and 11-pt separators:
  1. "Additional Filtering" (a disabled header), "Deprecation" (indented)
  2. "Add Filter" (a disabled header), then two token rows: an "ISSUE KIND" token with "Build", and a "≠ DEPRECATION" token
  3. "Clear Recents" (disabled)
- **Selecting "Update to recommended settings"** opens the project editor on the PROJECT entry and presents the **project-upgrade sheet**:
  - **581 × 364**, centred.
  - A scrolling checklist. Group headers are 18 pt, each with a checkbox: "Asset Catalog" (off), "Build Settings" (on), "Localization" (on). Item rows have a checkbox, a bold title and a grey description, 30 pt for one line and 44 pt for two.
  - Titles in order:
    - "Enable Generated Asset Symbol Extensions";
    - for each target, "Target '<name>' - Enable Weak References in Manual Retain Release" (once for "Debug" and once for "Release") and "Target '<name>' — Enable Dead Code Stripping";
    - for the framework target also "Target '<name>' - Enable Module Verifier";
    - "Project '<name>' - Enable Recommended Warnings" (a tall row with a bullet list);
    - "Project '<name>' — Enable Dead Code Stripping";
    - "Enable User Script Sandboxing";
    - "Project '<name>' — Enable String Catalog Symbol Generation".
  - **The dashes differ**: the weak-reference, module-verifier and recommended-warnings items use a hyphen-minus; the dead-code and string-catalog items use an em dash.
  - The descriptions name the build settings **`CLANG_ENABLE_OBJC_WEAK`**, **`DEAD_CODE_STRIPPING`** and **`ENABLE_USER_SCRIPT_SANDBOXING`**, for example "… to "YES" for the "Debug" configuration."
  - The buttons are **"Cancel"** (84 × 23) and **"Perform Changes"** (130 × 23, default).

### Inventory

- **P-046**: confirmed, with the filter menu, the 276-pt filter and the upgrade sheet added. The wrapped messages are cut at three lines at the default width. The narrowed-navigator case was not observed.

## 10. Source control (P-049, P-093, P-133, P-134, P-136)

### Changes view (P-049)

- **A segmented control** **"Changes"** (selected, #057FFF) / **"Repositories"** (#424344), with the help texts "Show the Changes navigator" and "Show the Repositories navigator".
- **With changes**:
  - a 19-pt header row with the project's name in bold grey and the branch's name in grey;
  - a 22-pt **"Uncommitted Changes"** row with a ± document glyph and the count;
  - one child row per changed file, named without its extension ("project" for the project file, the scheme's name for a shared scheme). Each child has a 16 × 15 **"M"** badge:
    - unstaged: an outlined M with a stroke **#23B2FF** (help "No changes staged");
    - staged: a filled **#0091FF** square with a white M (help "All changes staged, ready to commit").
- **The filter**: "Filter Changes Navigator", 241 × 30. A 17 × 17 cancel button appears once it has text.
- **With no changes** (right after a commit): the rows go and the navigator shows the centred grey text **"No Changes"**.

### Commit mode (P-133)

- **Entering it.** Integrate ▸ Commit… (⌥⌘C) turns the editor into a view titled **"Local Changes"**. **There is no animation**; the view changes in three single-frame steps:
  - **+393 ms**: the navigator switches to Changes.
  - **+668 ms**: the commit header and scope bar appear.
  - **+743 ms**: the file cards and diffs appear.
  - Everything has settled by +784 ms.
- **The header** is translucent: #262626 over neutral content, #2D2626 over red rows.
  - At the left: a 32 × 32 avatar (a generic silhouette), the committer's name (bold) and e-mail below it.
  - At the right:
    - a button **"Amend “<short hash of HEAD>”"**;
    - a switch (32 × 18; off: track #3A3A3A with a white knob; on: #067CFD);
    - a split button **"Commit"**: a 79 × 20 main segment and a 17 × 20 arrow segment, ending 11 pt from the editor's right edge, with or without the inspector.
  - Below a 1-pt separator (about #414141): the message area, with the placeholder **"Commit message (required)"** in a proportional font.
- **The scope bar**: three toggles, **"All Changes"**, **"Unstaged"** and **"Staged"** (22 pt; the selected one is #335273 with white text; light #D1E7FE). At the right is **"Stage All"** (72 × 22, #363636). Separators #414141 and #404041 bound the bar.
- **File cards**:
  - Each changed file is a card with a 9-pt frame #353535 (light card #EDEEEE).
  - The card's header row is 36 pt, #333333, with a disclosure, the file's glyph and the title "<group> / <file>". At the header's right are "Expand All" (help "Expand File") and the M badge.
  - The body is an embedded source view with a gutter, line numbers and a change gutter (solid bars: #1B558A fill, 1-pt #0091FF edge).
  - Inserted rows are **#254231** (light #D7FAE3) and deleted rows **#4E2825** (light #FDF1F0). Unchanged context collapses to small fold markers between hunks.
  - A shared scheme's card was collapsed on arrival.
- **Enabled states**:
  - The main Commit segment is **disabled until there is a message and staged changes**. When enabled, its fill stays #363636 and only the label brightens.
  - The **arrow segment stayed disabled in every state seen**.
- **Stage All**:
  - every M badge turns filled;
  - with Unstaged selected, the editor shows the centred text **"No Changes"**;
  - the button becomes **"Unstage All"** (88 × 22), which undoes it.
- **Amend on**:
  - the message fills with the previous commit's message;
  - the main segment is titled **"Amend"** and is enabled;
  - the arrow segment is also titled "Amend" and stays disabled.

  Amend off restores "Commit" and the empty placeholder.
- **Escape does not leave commit mode**. Selecting a file in the Project navigator does not leave it either.
- **Committing.** Pressing Commit makes the commit. Measured from the click:
  - **≈ +0.15 s**: the editor switches in one frame to a centred spinner, with the jump bar "#<short hash> › No Selection".
  - **≈ +0.3 s**: the Changes navigator empties to "No Changes".
  - **≈ +0.5 s**: the commit header appears, with a spinner in the card.
  - **≈ +0.55 s**: the diff is drawn.

  Nothing slides or fades.
- **After the commit**, the editor is titled with the short hash and shows a read-only commit view:
  - the identity, the date ("<Mon d, yyyy> at <h:mm AM/PM>") and a hash badge " <short hash> " at the right;
  - the message;
  - file cards with a plain grey "M" and no change gutter, scope bar or Stage button.

### Repositories and branches (P-136)

- **Option-clicking a disclosure expands everything**. Rows are 22 pt: the repository with its current branch in grey; **"Branches"** › each branch (a branch glyph); **"Recents"**; **"Tags"**; **"Stashes"**; **"Remotes"**.
- **The filter** is "Lookup branches, tags, and remote branches", 276 × 30, with **no "+"**.
- **The current branch's context menu** was seen in **two forms** on the same row. Its top-left is at the click point; it is about 271 pt wide with 24-pt items, and the row gets a blue rounded outline. Quotes are curly.
  - **Form A** (council round 14):
    1. "Current location" (a disabled header), "New Branch from “main”…", "Rename “main”…", "Tag “main”…"
    2. "Merge from Branch…", "Merge into Branch…" (disabled)
    3. "New “<project>” Remote…", "Add Existing Remote…" (both disabled)
    4. "View on Host…" (disabled)
    5. "Apply Stashed Changes…", "Export Stashed Changes as Patch File…" (both disabled)
    6. "Delete…" (disabled)
  - **Form B** (the earlier run):
    1. "Switch to “main”…", "New Branch from “main”…", "Rename “main”…", "Tag “main”…"
    2. "Merge “main” into “main”…" (enabled), then the same text again, disabled
    3. "New “<project>” Remote…" (disabled), "Add Existing Remote…" (disabled)
    4. "View on Host…" (disabled)
    5. "Apply Stashed Changes…" (disabled), "Export Stashed Changes as Patch File…" (disabled)
    6. "Delete…"

  Which repository state selects which form was not established.

### Branch history (P-134)

- **Selecting a branch** opens its history. The editor is titled with the project's name, and the jump bar reads "<project>" › "Branches" › "<branch>".
- **The scope toggles** are 24 pt; the selected one is a #335273 pill:
  - **"All"** (selected; help "Show all history.")
  - **"Last 24 Hours"** (help "Show history from the most recent 24 hours.")
  - **"Last 7 Days"** (help "Show history from the most recent 7 days.")
  - **"Last 30 Days"** (help "Show history from the most recent 30 days.")

  A 302 × 24 filter with the placeholder **"Filter"** and a filter drop-down sits at the right. A separator #3D3C3C runs below the bar.
- **The table** is on #262626, with **41-pt rows** and **no separators**, newest first. Each row has:
  - a 19 × 19 avatar;
  - the author (bold);
  - the message on a second line;
  - at the right, a hash badge (about #2C2C2C) above a grey date ("Today", or "M/D/YY").

  The branch tip's row has a purple **#744A90** branch badge (a glyph and the branch's name) after the author.
- **Clicking a row**:
  - The row is selected (#0058D0).
  - The editor **splits horizontally**: the history stays above, a 1-pt splitter #484848 follows, and a commit view sits below. The commit view has its own 37-pt jump bar ("Commit" › "<project>" › "No Selection"), the same header as the post-commit view, the message, and the file cards.
  - The inspector gains a fourth tab, **"Source Control Inspector"** (help "Show the Source Control inspector"), and the four tabs narrow to 61–62 pt each. Its groups:
    - **"Branch"**: Name, Remote, Remote Branch (empty without a remote);
    - **"Commit"**: Identifier (the full hash, wrapping), Date, Author (a button), Verification "Commit unverified", Branches (a one-row table);
    - **"Commit Message"**;
    - **"Files"**: each file with its status letter (help "Modified").

### History inspector (P-093)

- **The inspector tabs** (82 × 28 each): "File Inspector", **"History Inspector"**, "Quick Help Inspector". While the inspector is open, the toolbar's Editor Mode segmented control collapses to a single pop-up (50 × 38).
- **Rows** are **41 pt** on **#28292A**, with 1-pt separators **#424344**. Each row has the author (bold), the message, a short date ("1/15/26", right-aligned, #757677) and a short hash in a rounded badge (#2E2F30) at the top right.
- **Hover**: **no visible highlight**.
- **Clicking a row**:
  - The row is selected: fill #203955, 1-pt #007AFF lines at its top and bottom, and the badge #263E5A.
  - A popover (**326 × 245**, translucent, about #494949) opens **to the left of the inspector**, with its arrow pointing right at the row. It contains:
    - a 286 × 30 search field with the placeholder **"Actions"** and the caret in it;
    - a card: a 44 × 44 avatar, the author, the short hash (whose accessibility value is the full hash plus "Unverified"), the date "<Mon d, yyyy> at <h:mm AM/PM>" and the message;
    - 24-pt action rows: **"Show Commit"** (selected, #007AFF), **"Open in Code Review"** and **"Email <author>"**.
- **View ▸ Inspectors**, with the inspector hidden, lists "File", "History", "Quick Help" and "Show Inspector", with no "Hide Inspector".

### Inventory

- **P-049 (correction)**: a repository with nothing to commit shows the centred grey text **"No Changes"** in the Changes view, not an empty list. Seen right after a commit; a freshly opened clean repository was not observed.
- **P-093 (correction)**: hovering a row shows **no highlight**. The rest of the row stands; the click popover is added above.
- **P-133 (correction)**: entering commit mode takes **three single-frame steps at +393, +668 and +743 ms**, not one frame at +270 ms. The split button's menu arrow stayed **disabled** in every state seen.
- **P-134**: clicking a commit splits the editor, with the commit's file cards below the history, and adds the Source Control inspector. The fill timing (+884 → +1009 ms in the row) was not re-measured.
- **P-136**: the row's reference column matches **form A**. Form B also occurs on the current branch, in a state not yet identified.

## 11. Change bars, Code Review and Authors (P-135, P-073)

### Change bars (P-135)

- **At rest**: bars are **5 pt wide** with rounded ends, in the change gutter just right of the line numbers. They are dark **#1B518A** with a 1-pt **#0088FF** edge, and light **#1D94FE**. A modified line and an inserted block look the same; the height is 18 pt per line.
- **A deletion** is a **5 × 5 circle** (the same fill and ring), centred on the boundary between the two lines around it.
- **Clicking a bar** opens a **popover-style menu** to the left of the gutter, over the navigator. It has a rounded translucent body (about #434445) and an arrow on its right edge pointing at the clicked point. While it is open, the change's lines are outlined with a 1-pt **#0088FF** rectangle from the bar to the editor's right edge (before the minimap). Items are 24 pt:
  - **A modified line**: **"Show Change"** (eye glyph, highlighted #007AFF on open, a "⌘" glyph at the right), **"Stage Change"**, **"Discard Change"** (trash glyph).
  - **An inserted block**: only **"Stage Change"** (highlighted on open) and **"Discard Change"**. There is **no "Show Change"** for a pure insertion.

### Code Review (P-135)

- **Opening it** (⌥⇧⌘↩): the first change comes at **+179 ms**. At +195 ms one frame makes about half the change (the deleted lines are inserted and the lines below move down). The rest arrives in small steps until **+437 ms** (bands and inline highlights). Nothing slides or fades.
- **Deleted lines** are drawn **inline, above the lines that replaced them**, as separate read-only areas with their own gutter and **no line numbers**. Their accessibility text is "Show Change Deletion", "Deletion at original lines <n> through <m>".
- **Band colours**:

  | Band | Dark | Light |
  |---|---|---|
  | Deleted line | **#4E2825** | **#FDF2F0** |
  | Inserted or changed line | **#213C2D** | **#E3FBEB** |
  | Changed range within a line | **#264F38** | **#BAF8D1** |

  The bands span the full width, gutter included. The minimap shows the same red and green bands. In commit mode's cards, inserted rows use #254231 instead.
- **Change bars in Code Review** are **striped** (diagonal, about a 3-pt period, #0088FF / #1B518A), and their heights include the deleted rows.
- **The status bar** gains, left to right:
  - "Previous Change" (‹);
  - a dimmed **"<n> changes"**;
  - "Next Change" (›);
  - a button **"Uncommitted Changes"**;
  - a disabled ⇆ separator;
  - a button **"Last Commit"**.

  Line/Col and the branch move left to make room. The bar is #252525.

### Authors (P-073)

- **The column**: Editor ▸ Authors shows a column at the **right** of the text, ending at the minimap, **250 pt** wide. It is **#313131** with a 1-pt **#505050** left border; the text area stays as it was.
- **Block boundaries** are 1-pt horizontal lines across the whole editor, gutter included: #484848 over the text and #505050 in the column.
- **Each block** is one button whose height is its line span (18 pt per line).
  - A committed block's first line has the author (#DFDFDF) at the left and the date ("Jan 1, 2026" style, #DFDFDF) right-aligned. Its second line is the message (#A2A2A2).
  - An uncommitted block reads **"• Not Committed"** (#A2A2A2).
- **Hover**: the block under the pointer fills **#393939**. There is no tooltip or popover after 2 s.
- **Click**: **every block of the same commit** is selected (**#27405A**); uncommitted blocks keep #313131. A details popover opens to the **left** of the column. It is the same 326 × 245 popover as the History inspector's (§10): an "Actions" field, the commit card, and "Show Commit", "Open in Code Review", "Email <author>".

### Inventory

- **P-135 (correction)**: Code Review opens from **+179 ms to +437 ms**, not +150 → +433. Deleted lines carry no visible "Uncommitted change" label; they are identified by their band and the accessibility text above. The changes control reads "‹ n changes ›" and shows only in Code Review. The change-bar menu is as above.
- **P-073 (correction)**: the column is **250 pt**, not ≈ 210. A block's details open on a **click** (all blocks of the commit selected), not on hover.
- **`editor-depth-observed.md` §10 (correction)**: the light change bar is **#1D94FE**. The #ABCFFD given there is the bar's edge pixel only.

## 12. Inventory values replaced by this spec

| Row | Old value | New value | Section |
|---|---|---|---|
| P-114 | sheet 1029 × 503 | 1029 × 504 | §1 |
| P-102 | targets list 133 pt; "Signing & Capabilities" tab 114 pt | 163 pt; 131 pt | §4 |
| P-103 | slide −32 → +251 ms (hide), −19 → +260 ms (show) | first change +27 ms, moves ≈ 250 ms to +325 ms, both ways | §4 |
| P-118 | green ✓ / red ✕ circles | 17 × 18 diamonds (green #34C759 ✓, red #FF383C ×) | §6 |
| P-209 | ⌘B +241 ms, ⌘R +441 ms, ⌘U +435 ms | ⌘B 46–60 ms, ⌘R 57 ms, ⌘U 100–347 ms to the first toolbar change | §7 |
| P-124 | fade +708 → +833 ms after ≈ 630 ms | first change +535–547 ms, full at +752 ms (≈ 200 ms "ease") | §8 |
| P-125 | plural item titles | singular with one breakpoint; also Disable Breakpoint Location; the gutter menu is separate | §8 |
| P-128 | ≈ 28-pt gauge rows | 33-pt gauge rows | §8 |
| P-049 | clean repository: empty list | centred "No Changes" | §10 |
| P-093 | hover lightens a row | no hover highlight | §10 |
| P-133 | one frame at +270 ms | three single-frame steps at +393, +668 and +743 ms | §10 |
| P-135 | +150 → +433 ms; "Uncommitted change" label | +179 → +437 ms; no visible label | §11 |
| P-073 | column ≈ 210 pt; details on hover | 250 pt; details on click | §11 |

## Evidence

Every claim is **level 3**: black-box observation of Xcode 27.1 (27A9269) on 2026-12-03, on the built-in display at 2x and 120 Hz, in a 1400 × 880 window, mostly dark with a light pass. The capture used stills, HEVC recordings at 120 Hz (timings from per-frame change detection, ±8 ms), accessibility-tree reads for sizes, labels, help texts, values and enabled states, and colour samples at 2x.

The file-format effects (the `PBXBuildRule` keys and values and `ENABLE_HARDENED_RUNTIME`) were read from the project file Xcode saved. That is **level 2**: a file format studied as Xcode writes it.

No binary was read for this spec, and nothing in it rests on level 4 or 5 evidence.

## Not observed

- **The Commit split button's menu**: its arrow segment stayed disabled in every state seen.
- **Scheme editor**:
  - the Run Info tab, Profile Arguments and the Analyze section;
  - whether Escape or ⌘. keeps or discards edits;
  - how the argument rows are written to the scheme file.
- **Manage Schemes**: the action menu with a row selected; the Tab order.
- **Build Rules**: the "Custom" view; whether Edit ▸ Undo from the menu removes a new rule or capability (⌘Z did not).
- **The iOS capability list after "Wallet Identity"**; the capability library's opening and closing motion.
- **Tests**: the open menus of the test report's filter pop-ups.
- **Debugger**:
  - a data tip's expanded struct contents;
  - the "View Process by Thread" pop-up's items.
- **Change bars and Authors**:
  - a deletion marker's menu;
  - the actions of the Authors and History popovers (Show Commit and the others were not pressed).
- **Issue navigator**: a narrowed Issue navigator.
- **Source control**:
  - commit mode's "Staged" view;
  - a freshly opened clean repository;
  - which state gives each form of the current-branch menu;
  - the history's inline-diff fill timing.
