import Foundation
import YcodeEditorKit
import YcodeIDECore

/// Menu-bar items the Linux IDE performs since beta 7 (B7-CARRY), whose
/// features merged in beta 6 (`docs/beta6/b6-linux.md`, "Waiting for
/// another workstream's feature"), each enabled and checked as the macOS
/// IDE validates it (`WorkspaceWindowController+MenuParity.swift`,
/// `+EditorCommands.swift`, `+MenuBar.swift`, `+FindBar.swift`):
///
/// - Editor ▸ Minimap (⌃⇧⌘M): the shared setting (`Preferences.showMinimap`)
///   the Linux editor draws by; checked while it is on.
/// - Editor ▸ Show All Issues (⌃⌘L): the editors' inline issues on or off
///   (the title stays, P-007).
/// - Navigate ▸ Jump to Next / Previous Change (⌃\ / ⌃|): the caret to the
///   next change bar's first line (`SourceChanges.step`), wrapping.
/// - Navigate ▸ Jump to Next / Previous Placeholder (⌃/ / ⌃?): the next
///   `<#…#>` selected (`Placeholders.next`), wrapping.
/// - Find ▸ Find and Select Next / Previous (⌥⌘G / ⌥⇧⌘G): the next find
///   match added to the selection.
/// - Navigate ▸ Open using Tab (⌥⌘,): as Open in New Tab.
/// - View ▸ Editor ▸ Show Related Items, Group Files, Document Items: always
///   enabled, as macOS.
/// - View ▸ Show / Hide Toolbar (⌥⌘T): the workspace window's toolbar bands.
///
/// `menuCoverageState` and `performMenuCoverage` ask here first.
extension WorkspaceShellModel {
    /// View ▸ Show / Hide Toolbar: the window's toolbar bands are shown.
    public var isToolbarShown: Bool {
        get { menuCoverage.isToolbarShown }
        set { menuCoverage.isToolbarShown = newValue }
    }

    /// Editor ▸ Show All Issues: the editors draw their inline issues.
    public var showsInlineIssues: Bool {
        get { menuCoverage.showsInlineIssues }
        set { menuCoverage.showsInlineIssues = newValue }
    }

    /// The issues the focused editor draws: none while Show All Issues is off.
    public var shownEditorIssues: [Int: EditorLineIssue] { showsInlineIssues ? editorIssues : [:] }

    /// The state of a beta 7 item; nil for an action this layer leaves to
    /// the others.
    func carryMenuState(_ action: String, tag: Int) -> (enabled: Bool, checked: Bool)? {
        let source = editor != nil && structuredEditor == nil
        switch action {
        case "toggleMinimap:": return (source, source && Preferences.shared.showMinimap)
        case "toggleInlineIssues:": return (source, false)
        case "jumpToNextChange:", "jumpToPreviousChange:": return (source, false)
        case "jumpToNextPlaceholder:", "jumpToPreviousPlaceholder:": return (source, false)
        case "findAndSelectNext:", "findAndSelectPrevious:": return (source, false)
        case "openUsingTab:": return (true, false)
        case "showRelatedItemsMenu:", "showGroupFilesMenu:", "showDocumentItemsMenu:": return (true, false)
        case "toggleToolbarShown:": return (true, false)
        default: return nil
        }
    }

    /// Performs a beta 7 item; false when it is not one.
    func performCarryMenuAction(_ action: String, tag: Int) -> Bool {
        switch action {
        case "toggleMinimap:": Preferences.shared.showMinimap.toggle()
        case "toggleInlineIssues:": showsInlineIssues.toggle()
        case "jumpToNextChange:", "jumpToPreviousChange:": jumpToChange(forward: action == "jumpToNextChange:")
        case "jumpToNextPlaceholder:", "jumpToPreviousPlaceholder:": jumpToPlaceholder(backward: action == "jumpToPreviousPlaceholder:")
        case "findAndSelectNext:", "findAndSelectPrevious:": findAndSelect(forward: action == "findAndSelectNext:")
        case "openUsingTab:": openInNewEditorTab(selectedNavigatorFile ?? document?.path)
        case "showRelatedItemsMenu:", "showGroupFilesMenu:", "showDocumentItemsMenu:":
            guard let k = ShellJumpBarMenuRequests.kind(action) else { return false }
            jumpBarMenuRequests.open(k)
        case "toggleToolbarShown:": isToolbarShown.toggle()
        default: return false
        }
        return true
    }

    /// The change regions of the open file (the source-control model's).
    var openFileChangeRegions: [SourceChangeRegion] {
        guard let path = document?.path, sourceControl.changeRegionsPath == path else { return [] }
        return sourceControl.changeRegions
    }

    /// Navigate ▸ Jump to Next / Previous Change: the caret to the start of
    /// the next (or previous) change, wrapping; false with no change.
    @discardableResult
    public func jumpToChange(forward: Bool) -> Bool {
        guard let b = editor?.buffer, let path = document?.path,
              let r = SourceChanges.step(from: b.caretLine + 1, in: openFileChangeRegions, forward: forward) else { return false }
        let line = min(max(r.firstLine, 1), max(b.document.lineCount, 1))
        open(path, line: line)
        b.setCaret(b.document.lineStart(line - 1))
        return true
    }

    /// Navigate ▸ Jump to Next / Previous Placeholder: selects the next (or
    /// previous) placeholder, wrapping; false when the file has none.
    @discardableResult
    public func jumpToPlaceholder(backward: Bool) -> Bool {
        guard let b = editor?.buffer, let r = Placeholders.next(from: b.selection.nsRange, in: b.text, backward: backward) else { return false }
        b.setSelection(EditorSelection(r))
        revealKeepingSelections()
        return true
    }

    /// Find ▸ Find and Select Next / Previous: the next find match after the
    /// selections (before them, going back), wrapping, added to them; false
    /// when every match is selected or there is none.
    @discardableResult
    public func findAndSelect(forward: Bool) -> Bool {
        guard let b = editor?.buffer else { return false }
        var candidates = findBar.matches
        if candidates.isEmpty, !findBar.query.isEmpty {
            var f = EditorFind()
            f.query = findBar.query
            f.options = findBar.options
            f.update(text: b.text, from: b.selection.range.lowerBound)
            candidates = f.matches
        }
        guard let next = Self.nextRange(candidates, after: b.selectionRanges, forward: forward) else { return false }
        b.setSelections(ranges: b.selectionRanges.filter { $0.length > 0 } + [next], primary: next)
        revealKeepingSelections()
        return true
    }

    /// The candidate after the selections (before them, going back),
    /// wrapping, that is not selected yet (the macOS editor's
    /// `addToSelection`).
    nonisolated static func nextRange(_ candidates: [NSRange], after ranges: [NSRange], forward: Bool) -> NSRange? {
        let chosen = Set(ranges.filter { $0.length > 0 }.map { "\($0.location):\($0.length)" })
        let free = candidates.filter { !chosen.contains("\($0.location):\($0.length)") }
        guard !free.isEmpty else { return nil }
        if forward {
            let end = ranges.map { NSMaxRange($0) }.max() ?? 0
            return free.first { $0.location >= end } ?? free[0]
        }
        let start = ranges.map(\.location).min() ?? 0
        return free.last { NSMaxRange($0) <= start } ?? free[free.count - 1]
    }

    /// Scrolls the editor to its primary selection, keeping every selection.
    func revealKeepingSelections() {
        guard let b = editor?.buffer, let path = document?.path else { return }
        let ranges = b.selectionRanges, primary = b.selection.nsRange
        open(path, line: b.caretLine + 1)
        b.setSelections(ranges: ranges, primary: primary)
    }
}
