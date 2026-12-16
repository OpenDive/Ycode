# B7-F15-SCHEME: schemes, second pass (beta 7 fix round 2)

Scope: the five scheme items of the 2026-12-15 recheck (automatic
schemes, Shared after an edit, an empty new argument, the Arguments
lists' "+"/"−" labels, Test ▸ Info's columns). Clean room: facts from
`specs/`, `docs/`, Ycode's own code and the recheck's black-box
observations (level 3), plus one `xcodebuild -list` run on a copy of the
recheck's sample (below). Both IDEs use the same models.

The recheck's sample was copied to this workstream's scratch folder and
used only as a test corpus. A generated fixture with the same shape (a
macOS app with unit tests that have no `TestTargetID`, a framework, an
iOS app, only the shared `Parity.xcscheme`, the user's
`xcschememanagement.plist` with order hints) is built by each test from
`ycode new` plus target edits.

## What changed

| # | Item | Verdict | Cause and fix | Where |
|---|---|---|---|---|
| 1 | Automatic schemes | Fixed | Ycode autocreated schemes only for a project with **no** scheme files, listed the toolbar's schemes in file-discovery order (not by `orderHint`), made autocreated schemes the user's (Shared off, `xcuserdata` URL), and wrote every sibling the first time one was saved. Now `SchemeAutocreation` (new, `YcodeWorkspace`) gives every buildable target without a scheme an automatic one: a target has a scheme when a file has its name, builds it first or runs it; a test bundle also when a scheme tests it or it has a host, so test-only targets stay in their app's scheme. Automatic schemes are shared (`xcshareddata` URL, Shared checked), built from the target's defaults, and written only when the user changes one (only that file). The toolbar and Manage Schemes list in the same order (`orderHint`, then name) from `WorkspaceModel.orderedSchemes`; the toolbar leaves out hidden ones. Show writes only the plist. Autocreate schemes (already in both sheets) is read per workspace; off drops the automatic schemes from both lists; Autocreate Schemes Now writes them shared. `ycodebuild -list` uses the same rule. A new scheme, an imported one or a duplicate that would take an automatic scheme's place writes that automatic scheme first, so no listed scheme goes away. | `YcodeWorkspace/SchemeAutocreation.swift`, `YcodeIDECore/Model/WorkspaceModel+AutocreatedSchemes.swift`, `WorkspaceModel.swift` (init), `ManageSchemesModel.swift`, `NewScheme.swift`, `TestRowMenu.swift`, `WorkspaceModel+BuildInScheme.swift`, `YcodeXcodebuild/Containers.swift`, the reload hooks in both IDEs |
| 2 | Shared stays checked after an edit | Did not reproduce; covered | The edit → Close flow writes `Parity.xcscheme` back in `xcshareddata` with Shared checked in both IDEs, on the fixture and on a copy of the recheck's sample (`theRechecksSampleKeepsParityShared`, run with `YCODE_F15_SAMPLE`). No code path writes an existing shared scheme to `xcuserdata`; the only user-folder writers were the old autocreation and its sibling writes, both gone (item 1). The exact sequence the recheck used was not found; see "Left". | tests; spec §Writing |
| 3 | "+" then Escape leaves no empty argument | Fixed | Escape aborted the field's editing but kept the row "+" had added, so Close wrote `argument = ""`. Escape now removes a row left with every field empty (macOS `EditableListView.abortEditing`, Linux `cancelListEdit`); a row with text keeps it. The file stays byte for byte as it was. | `SchemeEditorController.swift`, `SchemeEditorShellModel.swift` |
| 4 | "+"/"−" accessibility labels | Fixed | The buttons had the generic image descriptions "Add items"/"Remove items". They now carry "Add argument" / "Remove argument" and "Add environment variable" / "Remove environment variable" (`SchemeEditorSpec.listButtonLabels`, both IDEs). | `SchemeEditorSpec.swift`, `SchemeEditorController.swift`, `ycode-ide/SchemeEditorSheet.swift` |
| 5 | Test ▸ Info's columns fit | Fixed (macOS); Linux already fit | macOS's `SchemeTable` always let column 0 flex; in Test ▸ Info that is Included, so the targets column was a fixed 60 pt and the name and Options were cut. `SchemeEditorSpec.flexibleColumn` names the title column (Targets, Test Preview, Test Plans) for both IDEs; macOS resizes it (last-column autoresizing), Included stays 78 pt. Linux's table already flexed the title; its empty-table header now uses the same rule. | `SchemeEditorSpec.swift`, `SchemeEditorTables.swift`, `SchemeEditorSheet.swift` |

## Decisions

- **Which targets get an automatic scheme** (where the brief doesn't
  settle it): matching is by target, not by name only, so renaming a
  scheme doesn't create a second one; a scheme is "made for" a target when
  its first build entry or its runnable is that target. Adding a target to
  another scheme's Build list (Build in Active Scheme) keeps the target's
  own scheme. A test bundle that has no host and no scheme testing it gets
  its own scheme, as `ycodebuild -list` already did.
- **Accessibility wording** for the variables list: "Add environment
  variable" / "Remove environment variable" (the list's own title; HIG
  labels name the thing acted on). The tooltips stay "Add items"/"Remove
  items".
- **Close keeps an empty row** added with "+" and not Escaped (B7-SCHEMES's
  observed Close behaviour); only Escape removes it.
- **`xcodebuild -list` evidence**: one run of `xcodebuild -list` on a copy
  of the sample listed Parity, ParityKit and ParityPhone, with and without
  the user's `xcuserdata`. That contradicts `info-commands.md` §2.1's
  "no scheme files at all" and is recorded there; `ycodebuild` follows it,
  so an automatic scheme builds on Linux and through the swift-build engine.

## Tests

| Test | Platform | Count |
|---|---|---|
| `YcodeIDECoreTests/SchemesF15Tests` | both (models) | 7 |
| `YcodeUITests/B7F15SchemeUITests` | macOS offscreen | 7 (one runs on the sample copy when `YCODE_F15_SAMPLE` is set) |
| `YcodeIDEShellTests/SchemesF15ShellTests` | both (Linux shell models) | 6 |
| `YcodeXcodebuildTests/ListAndErrorTests.listAddsSchemesForTargetsWithoutOne` | both | 1 |

Updated for the new behaviour: `SchemesB7Tests` (automatic schemes are
listed shared; Hide writes only the plist; the import source is saved
first), `SchemesB7ShellTests` and `B7SchemesUITests` (Escape drops the
empty row "+" added), `WorkflowsSchemesB4Tests` and `B7SchemesUITests`
(an edited automatic scheme is written to `xcshareddata`), the F14
fixtures (a hosted test bundle's default scheme comes from
`SchemeAutocreation`, not from the list).

Results (2026-12-15): Mac focused (every scheme, popover, toolbar,
template, `-list` suite) 311 passed; Linux on the arm64 host (the
models, shell, scheme and `-list` suites) 77 passed; Linux walk passed
(toolbar Parity, ParityKit, ParityPhone; all Shared; Escape leaves 0
rows; editing Parity writes only `xcshareddata/xcschemes/Parity.xcscheme`,
editing ParityKit adds only `ParityKit.xcscheme`).

Mac full YcodeUITests (under the full-suite lock, while three other
agents ran their focused suites): 1184 tests, 13 failed, all outside the
scheme code and nearly all time limits (simulator, headset, Device Hub,
debugger, coding assistant, completion); `test-run-check.py` reports the
failing run. The 13 rerun alone: all passed in 9.5 s.

Run: `swift build --build-tests --scratch-path <cache>` then
`swift test --skip-build --scratch-path <cache> --filter "SchemesF15Tests|SchemesF15ShellTests|B7F15SchemeUITests|ListAndErrorTests"`.

Linux walk: `YCODE_IDE_B7F15SCHEME=<prefix>` makes the sample-shaped
project next to the shots and writes `<prefix>-manage-schemes.png`,
`-arguments-plus.png`, `-arguments-escape.png`, `-arguments-verbose.png`,
`-test-info.png`; it prints the toolbar's schemes, the Manage Schemes
rows, the rows left after Escape, the files after editing Parity and
ParityKit. macOS shots: `ycode/.build-ide/b7-f15-scheme-shots/`.

## Hot-file hooks

- `ycode/Sources/ycode-ide/ShellDriver.swift`: `"YCODE_IDE_B7F15SCHEME",`
  in `switches` after the `YCODE_IDE_B7F14SCHEME` line, and the
  `YCODE_IDE_B7F15SCHEME` → `b7F15SchemeWalk` case after the
  `YCODE_IDE_B7F14SCHEME` case.
- `ycode/Sources/YcodeIDEShell/ShellPopoverModel.swift` and
  `ycode/Sources/YcodeUI/Window/WorkspaceWindowController+Choosers.swift`:
  one line each, the scheme list after New Scheme reads
  `shownSchemeNames()` instead of the scheme files.

## Left / candidates

- Item 2's original sequence: not found by reading or by the flow on the
  sample. If it comes back, note the exact clicks and keys (for example
  Tab or Space after typing, which could reach the Shared box) and the
  IDE.
- Automatic schemes in Swift packages' `.swiftpm` scheme folders are not
  listed (as before).
