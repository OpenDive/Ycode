# B7-F15-EDITOR: editor overlays, live issues, jump-bar keys, Find

Branch `b7-f15-editor` (base `0c1e9f40`). Clean room: this work read
`specs/`, `docs/`, Ycode's own code and the sample project named in the
brief (as a test corpus, copied to a scratch folder and never edited).

## Items

| Item | Shared rule | macOS | Linux | Verdict |
|---|---|---|---|---|
| 1. Overlays opaque over code | `EditorVeil.opaqueFill` (the editor's background at alpha 1) | The annotation box (tile and message) is drawn by `IssueAnnotationOverlay`, a click-through subview of the text view, above the text; the box fills with the opaque background first, then the band colour, so stale (grey) and note (blue) bands hide code too. The row tint and the underline stay under the text. Quick Help's popover body is `QuickHelpPopoverBody` (opaque, `PopoverMaterial.quickHelpBody`, the data tip's colour) and its scroll view draws that colour too. The sticky header fills with `EditorVeil.opaqueFill` with every theme. | Already opaque: the band is drawn after the text runs with an opaque hex colour, the sticky band with the palette's background, and Quick Help with `PopoverMaterial`. No change. | Fixed (macOS). Cause, see Readings. |
| 2. No false "No such module 'XCTest'" after ⌘B | `LiveErrorConfirmation` (below) | Shared | Shared | Fixed at the IDE side; not reproduced on this Mac (see Readings). |
| 3. No false "Cannot find 'Counter' in scope" at open | `LiveErrorConfirmation`: errors that no edit caused wait for a second check | Shared | Shared | Fixed at the IDE side; not reproduced on this Mac. |
| 4. SDK headers add no issues | `IssueScope` and `WorkspaceSession.isCheckedForIssues`: live issues count only for files inside the workspace's folders (a package's folder; a project's or workspace's folder and each project's folder) or listed in the navigator. `displayedIssues` filters with it (one-line hook). | Shared | Shared | Fixed. |
| 5. ⌃3 typed a digit; ⌃6 field clipped | `JumpBarMenuKeys` (⌃1–⌃6 from `CommandTable`); `JumpBarSegmentMenus.filterFieldFrame` | ⌃1–⌃6 reaching the text view (their menu item disabled) send the command when its menu has rows, else nothing; never the digit. The ⌃6 field row is resized, then the open menu is told (`itemChanged`) before rows are added; the field is centred in the 30-point row. | On Linux ⌃ and ⌘ are one key (Ctrl), so the menu bar takes Ctrl+1–6 as the navigators (⌘1–⌘6) first. When it does not, the editor no longer inserts the digit: Control alone with a digit goes to `jumpBarMenuRequests` (related, top level, group files, document items) or, for the history keys, does nothing. Walk: Ctrl+3 and Ctrl+6 leave the text unchanged. | Fixed. ⌃3 with no forward history opens nothing (spec), see Owner decisions. |
| 6. Find selects the first match after the caret | — | Typing in the Find field (and ⌘F with a query, ⌘E) selects the first match at or after the insertion point and scrolls to it; the line number and jump bar follow the selection; every match stays highlighted; the keyboard stays in the field. | Already did (`EditorFindBar.refresh` on each query change). | Fixed (macOS). |

### `LiveErrorConfirmation` (items 2 and 3)

sourcekit-lsp diagnoses a document as soon as it is opened, and again when
its server restarts (a scheme or destination change restarts it) or when
the build server reports changed targets. A check made before the build
server's arguments arrive uses fallback settings: no other file of the
target, no test frameworks. The rule now:

- Errors in diagnostics that no edit caused (opening the document, a
  restarted server's first check, a check the server made by itself) are
  not shown at once. Warnings show.
- The document is sent again, unchanged, after `lateRecheckDelay` (3 s)
  and when the server's work in progress ends. Its errors show when that
  check returns the same errors while the server is idle, or after
  `attemptsCap` (4) checks in any case. Different errors start over.
- Errors from a check of text the user edited (or a reload from disk)
  show at once, as before (with the typing hold, P-080).
- The late recheck counts this sending as its one sending, so a real
  error is still sent again once only (`LateArgumentsRecheckTests`).

Cost: a real error in a file that was just opened (not edited) shows
about 3 seconds after the first check instead of at once.

## Readings

- Item 1: `git log f57445e4..HEAD` has no change to the annotation, the
  sticky header, Quick Help or the popover code. The causes are older
  than that range: the annotation box was drawn in the text view's
  `drawBackground(in:)`, under the text, so on a wrapped line (the box
  sits on the first row, placed after the last row's end) and with the
  translucent stale and note colours the code showed through; the Quick
  Help body had no fill of its own, so the system popover material
  (translucent on current macOS) showed the code under it; the sticky
  header used the bars' translucent veil for a theme with its own
  background colour. On the sample (Counter.swift, dark) a one-row
  annotation looked opaque, as the box never met code there.
- Items 2 and 3: on the sample (scheme Parity, My Mac), opened the way
  the window opens it (language service with the built `ycode-bsp`,
  ParityApp.swift, ParityTests.swift and ContentView.swift open), no
  live error appeared in 60 s, after ⌘B (succeeded; 8 files compiled), or
  with NSString.h open. The build server's arguments for ParityTests.swift
  are the test target's (macOS SDK, `…/Developer/Library/Frameworks`)
  with and without scheme and destination. The installed swift-build
  helper on this Mac has no `swbuild`, so the build ran on the xcodebuild
  engine. Both messages are what sourcekit-lsp says with fallback
  settings, so the fix holds back unconfirmed errors instead of chasing a
  timing this Mac does not show.
- Item 4: a header outside the workspace (the SDK) was opened and its
  diagnostics published; with the fix it adds nothing to
  `displayedIssues`, the toolbar counts or the navigator.
- Item 5: the disabled View ▸ Editor item lets its key equivalent through
  to the text view, which inserted the digit.

## Tests

- `YcodeIDECoreTests/B7F15LiveIssueTests` (9): fallback error at open
  never shown (polled every 10 ms); a real error shows after the second
  check and is sent once; errors wait while the server is busy; an edit's
  errors show at once; a restarted server's fallback "No such module
  'XCTest'" never shown; an SDK header adds no issue; `IssueScope` roots;
  the confirmation rule.
- `YcodeIDECoreTests/B7F15JumpBarKeyTests` (2): ⌃1–⌃6 table; the filter
  field frame.
- `YcodeUITests/B7F15EditorUITests` (7): annotation box pixels on a
  wrapped line are the same in the whole window as in the overlay alone
  (nothing over it), its padding is the band colour and opaque, and code
  lies under it; Quick Help body opaque (module and scrolling symbol, dark
  and light); sticky fill opaque; ⌃1–⌃6 never type, a plain digit does;
  ⌃6 field whole; Find selects the first match after the caret, scrolls
  to it, line 4.
- Updated: `CouncilRound9FileTypeTests.markdownAndJSONGetNoDiagnosticsAndNoIssueCount`
  (a Swift file's error from opening shows after the recheck now).

Runs:

- macOS focused: `B7F15LiveIssueTests`, `LateArgumentsRecheckTests`,
  `CouncilRound9FileTypeTests`, `B7F14StaleIssuesShellTests`,
  `EditorServicesPreparationTests` (all pass); `B7F15EditorUITests`,
  `B7CarryUITests`, `B6OverlaysUITests`, `FindBarTests`,
  `MenuBarBehaviorTests` (all pass).
- Linux (arm64 host): `swift build --build-tests`, then the shared and
  shell suites above plus `B7F15JumpBarKeyTests` and `EditorFindTests`:
  22 tests in 8 suites and 6 in 4, all pass. Walk on a small package of
  the sample's shape: no error shown while the language service settled
  (40 s), Ctrl+3 and Ctrl+6 left the text unchanged, Find from the caret
  selected the next "return" (line 4).
- macOS full `YcodeUITests`: not run on this branch (the agent session ended); run on the merged main line.

## Hooks in shared files

- `WorkspaceSession.swift`: `displayedIssues` passes the live issues
  through `liveIssuesInScope` (one line).
- `SourceEditorController.swift` (macOS): `keyDown` asks
  `handleJumpBarMenuKey` first (one line); `textDidChange` redraws the
  annotation overlay (one line); `SourceTextView` installs and redraws
  the overlay (`issues` didSet, `needsDisplay`, `setNeedsDisplay`).
- `ycode-ide/SourceEditorView.swift`: `onJumpBarMenuKey` set in
  `onAppear` (one line).
- `ycode-ide/ShellDriver.swift`: the `YCODE_IDE_B7F15EDITOR` switch and
  its case line.

## Linux walk

`YCODE_IDE_B7F15EDITOR=<prefix>` (`ShellDriver+B7F15Editor.swift`), with
`YCODE_IDE_B7F15EDITOR_FILE` naming a source: errors ever shown while the
language service settles (40 s), the longest line and its bands, ⌃3 and
⌃6 (text unchanged, the request), Find from the caret.
