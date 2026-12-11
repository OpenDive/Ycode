import Foundation
import Observation
import YcodeEditorKit
import YcodeIDECore

/// The assistant editor on the Linux IDE (P-067), as the AppKit editor
/// area's (`reference-ui-4.md` §16, `WorkspaceWindowController+Assistant`):
/// Editor ▸ Assistant (⌃⌥⌘↩) and the toolbar's Assistant segment add a
/// pane on the right whose file follows the primary editor's through the
/// assistant mode (Counterparts by default); the assistant's jump bar has
/// the mode pop-up (every mode of `AssistantModeCatalog`, the unavailable
/// ones disabled) and its close button. Manual keeps what was opened in it.
@MainActor
@Observable
public final class ShellAssistantEditor {
    /// The assistant's pane (nil: no assistant).
    public internal(set) var paneID: Int?
    public internal(set) var mode: AssistantMode = .counterparts
    /// The files the mode lists for the primary editor's file.
    public internal(set) var files: [String] = []

    public init() {}
}

extension WorkspaceShellModel {
    var workspaceFilePaths: [String] { root.allFiles.compactMap(\.path) }

    /// Whether the assistant is showing (its pane still open).
    public var isAssistantShown: Bool {
        guard let id = assistantEditor.paneID else { return false }
        return panes.panes.contains { $0.id == id }
    }

    public func isAssistantPane(_ pane: ShellEditorPane) -> Bool { assistantEditor.paneID == pane.id && isAssistantShown }

    /// Editor ▸ Assistant: shows the assistant on the right of the focused
    /// editor (Code Review ends, as on macOS), or hides it.
    public func toggleAssistantEditor() {
        if isAssistantShown {
            if let id = assistantEditor.paneID { closePane(id) }
            assistantEditor.paneID = nil
            return
        }
        assistantEditor.paneID = nil
        if codeReview.isOn { codeReview.stop() }
        sourceControl.hidePane()
        let p = panes
        if p.panes.count == 1 { p.sideBySide = true }
        let lane = p.panes[p.focused].lane
        var pane = ShellEditorPane(id: p.nextID, path: nil)
        p.nextID += 1
        let at = (p.panes.lastIndex { $0.lane == lane } ?? p.focused) + 1
        for i in p.panes.indices where p.panes[i].lane > lane { p.panes[i].lane += 1 }
        pane.lane = lane + 1
        p.panes.insert(pane, at: at)
        if at <= p.focused { p.focused += 1 }
        assistantEditor.paneID = pane.id
        syncAssistantPane()
    }

    /// Code Review ends the assistant (one editor mode at a time).
    func endAssistantForCodeReview() {
        guard isAssistantShown, let id = assistantEditor.paneID else { return }
        if panes.focusedPane.id == id, let other = panes.panes.first(where: { $0.id != id }) { focusPane(other.id) }
        closePane(id)
        assistantEditor.paneID = nil
    }

    /// The assistant's mode pop-up: every mode title, and the ones the
    /// primary file does not have.
    public var assistantModeTitles: [String] { AssistantModeCatalog.titles }
    public var disabledAssistantModeTitles: Set<String> {
        guard let path = primaryAssistantPath else { return Set(AssistantModeCatalog.titles) }
        return Set(AssistantModeCatalog.titles).subtracting(AssistantModeCatalog.enabled(for: path, hasLanguageService: false))
    }
    public var assistantModeTitle: String { AssistantModeCatalog.title(of: assistantEditor.mode) }

    /// Chooses the assistant's mode by its pop-up title.
    public func setAssistantMode(title: String) {
        guard let m = AssistantModeCatalog.fileMode(title) else { return }
        assistantEditor.mode = m
        syncAssistantPane()
    }

    /// The file the assistant follows: the primary (focused, non-assistant)
    /// pane's.
    var primaryAssistantPath: String? {
        let p = panes
        if let id = assistantEditor.paneID, p.focusedPane.id == id {
            return p.focused > 0 ? p.panes[p.focused - 1].path : p.panes.first { $0.id != id }?.path
        }
        return document?.path
    }

    /// The assistant follows the primary editor's file (called whenever
    /// the window's document changes, `syncFocusedPane`).
    func syncAssistantPane() {
        guard isAssistantShown, let id = assistantEditor.paneID, panes.focusedPane.id != id else { return }
        let a = assistantEditor
        guard let current = document?.path else { return }
        if !AssistantMode.available(for: current).contains(a.mode) { a.mode = .counterparts }
        let list = a.mode.files(for: current, in: workspaceFilePaths) { [weak self] p in
            self?.openDocuments[p]?.buffer.text ?? (try? String(contentsOfFile: p, encoding: .utf8))
        }
        if a.files != list { a.files = list }
        guard a.mode != .manual else { return }
        let target = list.first
        if let target { _ = loadDocument(target) }
        let p = panes
        if let i = p.panes.firstIndex(where: { $0.id == id }), p.panes[i].path != target { p.panes[i].path = target }
    }

    /// The document for `path`, opened without showing it (an assistant
    /// pane's file).
    @discardableResult
    func loadDocument(_ path: String) -> EditorDocument? {
        if let d = openDocuments[path] { return d }
        guard let d = EditorDocument.open(path: path, typingOptions: Preferences.shared.typingOptions).document else { return nil }
        openDocuments[path] = d
        followChanges(of: d)
        return d
    }
}
