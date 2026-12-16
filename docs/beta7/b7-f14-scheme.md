# B7-F14-SCHEME: schemes (beta 7 fix round)

Scope: the eight scheme items of the 2026-12-14 fix round (the scheme
editor, Manage Schemes, the scheme model and `.xcscheme` reading and
writing, Build in Active Scheme). Clean room: facts from `specs/`
(`specs/ide/schemes.md`, `specs/formats/xcode-xml.md`), `docs/`, Ycode's own
code and the fix round's black-box observations (level 3). Both IDEs use
the same models; each item has a macOS offscreen test and a Linux shell
model test.

## What changed

| # | Item | Fix | Where |
|---|---|---|---|
| 1 | Never rewrite a scheme the user didn't change | Cause: `Scheme.serialized()` used the canonical writer, so every file not in Xcode's exact layout (another tool's, hand-edited) was rewritten when the editor saved; some setters also rebuilt references or added empty elements when nothing changed. Now the reader records each element's byte ranges, attribute spans, gaps and end tag (`XMLOrigin`), and `XcodeXML.writePreservingSource` copies unchanged elements verbatim, replaces changed values in place, and writes new parts in the file's own layout (indent unit, attribute placement, quotes, self-closing majority). `setRunnable`/`setMacroExpansion` to the same target and an action element that would stay empty write nothing. | `YcodeWorkspace/XcodeXML.swift`, `XcodeXMLPreserving.swift`, `Scheme.swift`, `SchemeEditing.swift`, `SchemeOptions.swift` |
| 2 | Manage Schemes lists every scheme with stored values | Did not reproduce with the three-scheme test project (shared + two user schemes, one written by another tool; Show off in `xcschememanagement.plist`): both IDEs list all three with the stored Show, Shared and Container. Covered by new tests; spec states the sources. | tests only |
| 3 | Editor reopens on the last section and tab, per workspace | The memory was per window plus one global preference. It is now kept per workspace path (`SchemeEditorMemory.load/save(…workspace:)`, `start`), test runs still per window. Did not reproduce a reopen on Run › Info with the window's memory; the per-workspace key is what the item asks for. | `YcodeIDECore/Schemes/SchemeEditorMemory.swift`, `WorkspaceWindowController+SchemeEditing.swift`, `WorkspaceShellModel+Schemes.swift` |
| 4 | Build lists every target; all columns visible | Cause: only `BuildActionEntries` were listed, so test targets that only the Test action builds were missing; and the fixed column widths (517 + 4 × 58 + 62) were wider than the pane, clipping Archive. `SchemeEditorSpec.buildRows` adds the Test action's testables without an entry (Test on and fixed); turning another action on writes an entry. The Targets column now takes the remaining width (min 120), the five action columns are fixed. | `SchemeEditorSpec.swift`, `SchemeEditorController.swift`, `SchemeEditorTables.swift`, `SchemeEditorShellModel.swift`, `SchemeEditorSheet.swift` |
| 5 | Shared box reflects storage and moves the file | Did not reproduce: the box shows the folder and moving keeps the bytes (now byte-stable for foreign files too). Covered by new tests. | tests only |
| 6 | "+" adds a row and starts editing | macOS: the new row's text field becomes first responder with its text selected (`EditableListView.beginEditing(row:)`); before, the row was added and selected but not in editing. Linux already started editing; test added. | `SchemeEditorController.swift` |
| 7 | macOS Run › Options without iOS rows; neutral tab selection | `SchemeEditorSpec.runOptions(platforms:)` leaves out Core Location (Allow Location Simulation, Default Location), App Data, Routing App Coverage File and Distribution when every target of the scheme is macOS (`WorkspaceModel.platforms(scheme:)`). The tab strip uses `.systemGray` for the selected segment (as the project editor's tabs, P-101). Linux's segmented control already draws the neutral grey. | `SchemeEditorSpec.swift`, `SchemeEditorController.swift`, `SchemeEditorShellModel.swift` |
| 8 | Build in Active Scheme shows its checkmark | Cause: `schemeBuilds` read only `BuildActionEntries`, so a test target the scheme builds for testing showed no checkmark. It now reads the same rows as the Build table. | `YcodeIDECore/Model/WorkspaceModel+BuildInScheme.swift` |

## Decisions (HIG / Ycode conventions where the reference isn't settled)

- Which Run › Options rows are iOS-only is Ycode's reading: Core Location,
  App Data, Routing App Coverage File and Distribution are left out for a
  macOS-only scheme; Background Asset Packs, Foundation Models availability,
  XPC Services, Persistent State and Document Versions stay. A scheme with
  targets on several platforms keeps every row.
- New parts of a foreign scheme take that file's layout; a file Ycode or
  Xcode wrote gets exactly the canonical layout (`xcodeLayoutEditsMatchTheCanonicalWriter`).
- An implicit test-target row (from the Test action) can't be removed from
  Build in Active Scheme or the Build table; it goes away when the testable
  is removed from the Test action.

## Tests

| Test | Platform | Count |
|---|---|---|
| `YcodeWorkspaceTests/SchemeByteStabilityTests` | both | 6 |
| `YcodeUITests/B7F14SchemeUITests` | macOS offscreen | 9 |
| `YcodeIDEShellTests/SchemesF14ShellTests` | both (Linux shell models) | 9 |

Without the fixes (checked by reverting them in place and rebuilding):
4 of 6 `SchemeByteStabilityTests` fail; 5 of 9 `B7F14SchemeUITests` fail
(items 1 twice, 4, 6, 7); on the Linux models items 1 (twice) and 4 fail
(that run stopped at item 4's missing row, since guarded). The item 8
check for a test target was added after that run; it asserts exactly what
the `schemeBuilds` change does. Items 2, 3 (reopening in the same window)
and 5 pass without changes.

Mac full `YcodeUITests` (under the full-suite lock): 1158 tests in 272
suites, `test-run-check.py` OK (every run finished, every suite ran).
One failure came from this change, `WorkflowsSchemesB4Tests` checking
Allow Location Simulation on the macOS Hello project; it now checks an
iOS scheme's rows (passes). The other five failures
(`slideFramesLeaveTheWholeLayoutForTheEnd`, `remoteSimulatorSortsWithTheSimulatorsByRuntime`,
`typingAnOpeningParenthesisAfterATypeShowsItsParameterLists`,
`aDeviceYcrunBootedIsRunningAndShutDownSendsSIGTERMToItsPid`,
`anAgentsEditIsAProposalAndTheToolAnswersAfterTheReview`) also fail in the
other fix-round workstreams' full runs the same night, so they come from the
base, not this branch. `SchemeEditorR35Tests` now expects the Test action's
AppTests row.

Linux (Thor, arm64): the full suite, 1658 tests in 13 runs, passes
(`SchemesF14ShellTests` included); the first run found the new walk switch
missing from `ShellDriver.switches` (`B7FixWiringShellTests`), now listed.
Linux walk output: every scheme listed with its stored values, "2 targets
Parity, ParityTests (test)", macOS run rows without the iOS ones, "+"
editing row 0, bytes unchanged after every pane, reopened on Test ›
Options, Shared moved the file.

Run: `swift build --build-tests --scratch-path <cache>` then
`swift test --skip-build --scratch-path <cache> --filter "B7F14SchemeUITests|SchemesF14ShellTests|SchemeByteStabilityTests"`.

Linux walk: `YCODE_IDE_B7F14SCHEME=<prefix>` makes the three-scheme macOS
project with the `ycode new` generator next to the shots and writes
`<prefix>-manage-schemes.png`, `-build.png`, `-run-options.png`,
`-run-arguments-plus.png`, `-reopened.png`, `-shared.png`; it prints
"b7f14scheme bytes: unchanged" after opening every pane and closing.
macOS shots: `ycode/.build-ide/b7-f14-scheme-shots/`.

## Hot-file hooks

- `ycode/Sources/ycode-ide/ShellDriver.swift`: one line after the
  `YCODE_IDE_B7SCHEMES` case, `YCODE_IDE_B7F14SCHEME` → `b7F14SchemeWalk`;
  and one line `"YCODE_IDE_B7F14SCHEME",` in `switches`, after the line
  holding `"YCODE_IDE_B7SCHEMES"`.

## Left / candidates

- Schemes of Swift packages (`.swiftpm/xcode/xcshareddata/xcschemes`) are
  not listed in Manage Schemes (the package kind has no scheme containers).
- Two schemes with the same name in different projects of a workspace are
  addressed by name in Manage Schemes (Show/Shared toggles pick the first).
