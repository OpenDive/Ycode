import Foundation
import YcodeIDECore

/// Menu-bar items the Linux IDE performs since beta 7's fix round
/// (B7-FIX-WIRING), each enabled and checked as the macOS IDE validates it
/// (`WorkspaceWindowController+EditorMenu.swift`, `+MenuWiring.swift`):
///
/// - Editor ▸ Assistant (⌃⌥⌘↩): the assistant editor, checked while shown.
/// - Editor ▸ Code Review (⌥⇧⌘↩): for the open file in a repository,
///   checked while on.
/// - Editor ▸ Authors (⌃⇧⌘A): the authors column, for a source file in a
///   repository, checked while shown.
/// - File ▸ Add Package Dependencies…: the project editor's Add Package
///   sheet on the workspace's first project, as the macOS window's
///   `packageProjectPath`; nothing for a package.
/// - Ycode ▸ Open Developer Tool ▸ Gauge: the profiler's window.
/// - Debug ▸ View Debugging ▸ Capture View Hierarchy: the debug bar's
///   Debug View Hierarchy note, while debugging (`MenuStateRules`).
///
/// `ShellMenuModel` asks this layer before the others.
extension ShellAppModel {
    /// The items of this layer that carry a check mark.
    public static let wiringToggles: Set<String> = ["toggleAssistant:", "toggleComparison:", "toggleAuthors:"]

    /// Whether an item of this layer can be chosen now, and its check mark;
    /// nil for an action this layer leaves to the others.
    public func wiringMenuState(_ action: String) -> (enabled: Bool, checked: Bool)? {
        if action == "showGauge:" { return (true, false) }
        guard let w = workspace else { return nil }
        let repository = w.sourceControl.repository != nil
        switch action {
        case "toggleAssistant:": return (true, w.isAssistantShown)
        case "toggleComparison:":
            let on = w.codeReview.isOn
            return (on || (w.document != nil && repository), on)
        case "toggleAuthors:": return (w.editor != nil && w.structuredEditor == nil && repository, w.authors.isShown)
        case "addPackageDependencies:": return (true, false)
        case "captureViewHierarchy:": return (w.debug.isDebugging, false)
        default: return nil
        }
    }

    /// Performs an item of this layer; false when it is not one (or is
    /// disabled).
    public func performWiringMenuAction(_ action: String) -> Bool {
        guard let state = wiringMenuState(action) else { return false }
        guard state.enabled else { return true }
        switch action {
        case "showGauge:": showGauge()
        case "toggleAssistant:": workspace?.toggleAssistantEditor()
        case "toggleComparison:": workspace?.toggleCodeReview()
        case "toggleAuthors:": workspace?.toggleAuthors()
        case "addPackageDependencies:": workspace?.addPackageDependencies()
        case "captureViewHierarchy:": workspace?.captureViewHierarchy()
        default: return false
        }
        return true
    }
}

extension WorkspaceShellModel {
    /// File ▸ Add Package Dependencies…: the first project in the project
    /// editor with its Add Package sheet. False for a package, or a
    /// project that can't be read (the macOS window beeps).
    @discardableResult
    public func addPackageDependencies() -> Bool {
        guard containerKind != .package, let path = session.model.projects.keys.sorted().first,
              let editor = projectEditor(for: path) else { return false }
        openProjectEditor(path)
        editor.showAddPackage()
        return true
    }

    /// Debug ▸ View Debugging ▸ Capture View Hierarchy: the debug area
    /// shown, and the bar's Debug View Hierarchy note asked for
    /// (`ShellDebugModel.barNote`; the bar shows it).
    public func captureViewHierarchy() {
        guard debug.isDebugging else { return }
        isDebugAreaShown = true
        debug.barNote = "debugViewHierarchy:"
    }
}
