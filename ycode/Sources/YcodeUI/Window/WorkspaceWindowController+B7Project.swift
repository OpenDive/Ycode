import AppKit
import YcodeIDECore
import YcodeWorkspace
import YcodeProject

/// Beta 7 (B7-PROJECT) window hooks for the project editor.
/// - P-090: the inspector shows the project document while the project
///   editor is open, and its Project Document edits go through the
///   window's in-memory project (so a later editor edit keeps them).
/// - P-103: the target menu's Build in Active Scheme reads the active
///   scheme's build entries and adds or removes the target there
///   (`WorkspaceModel.setSchemeBuilds`, as the Linux IDE's).
extension WorkspaceWindowController {
    func installB7Project() {
        inspector.onProjectDocumentEdit = { [weak self] url, change in self?.editProjectDocument(url, change) }
    }

    /// Applies a Project Document edit (Organization, Class Prefix,
    /// Compatibility, Minimize Project References) to the open project.
    func editProjectDocument(_ url: URL, _ change: (inout ProjectEditorModel) -> Void) {
        let path = url.path
        guard let proj = session.model.projects[path] else {
            try? ProjectDocumentInspectorModel.edit(url, change)
            return
        }
        var m = ProjectEditorModel(proj: proj, xcodeprojURL: url)
        change(&m)
        guard m.proj.serialized(projectName: m.projectName) != proj.serialized(projectName: m.projectName) else { return }
        projectChanged(path: path, m.proj)
        if let e = projectEditor, e.model.xcodeprojURL.path == path { e.reload(proj: m.proj) }
    }

    /// Wires a newly opened project editor (called by `openProjectEditor`).
    func wireB7ProjectEditor(_ c: ProjectEditorController) {
        // B7-F14-SETTINGS item 8: the jump bar reads "<Project> › <the
        // selected project or target>", never "No Selection".
        c.onSelectionChange = { [weak self, weak c] in
            guard let self, let c, self.projectEditor === c else { return }
            self.editor.jumpBar.symbolTitle = c.jumpBarItems.last
        }
        c.buildsInActiveScheme = { [weak self] target in
            guard let self else { return nil }
            return self.session.model.schemeBuilds(self.session.scheme, target: target)
        }
        c.setBuildsInActiveScheme = { [weak self, weak c] target, builds in
            guard let self, let c else { return }
            do {
                try self.session.model.setSchemeBuilds(self.session.scheme, target: target, project: c.model.xcodeprojURL.path, builds: builds)
            } catch {
                NSSound.beep()
            }
        }
    }
}
