import AppKit
import YcodeIDECore
import YcodeWorkspace

/// The editor a window's scheme pop-up switched to last (tests).
@MainActor let switchedSchemeEditors = NSMapTable<WorkspaceWindowController, SchemeEditorController>.weakToWeakObjects()

// Edit Scheme… and Manage Schemes… for every scheme the toolbar lists,
// autocreated ones included (parity inventory P-108).
extension WorkspaceWindowController {
    /// A scheme editor for `scheme`, wired to this window: it reopens on
    /// the last action and tab, opens files, shows Manage Schemes, and
    /// reloads the scheme list when it writes an autocreated scheme or a
    /// duplicate.
    public func configuredSchemeEditor(_ scheme: Scheme) -> SchemeEditorController {
        let editor = SchemeEditorController(scheme: scheme, configurations: session.model.configurationNames)
        // The section and tab last shown in this workspace (B7-F14-SCHEME
        // item 3); test runs keep them per window.
        let workspace = session.model.url.path
        let defaults = SchemeEditorMemory.appDefaults
        editor.startSelection = SchemeEditorMemory.start(defaults: defaults, workspace: workspace, fallback: schemeEditorState.selection)
        editor.availableTargets = SchemeEditorController.buildableTargets(projects: session.model.projects, container: session.model.url)
        editor.runPlatforms = session.model.platforms(scheme: scheme.name)
        editor.onOpenFile = { [weak self] in self?.open(path: $0.path, line: nil) }
        editor.onSelect = { [weak self] a, t in
            self?.schemeEditorState.selection = (a, t)
            SchemeEditorMemory.save(action: a, tab: t, to: defaults, workspace: workspace)
        }
        editor.onManage = { [weak self, weak editor] in
            guard let self else { return }
            editor?.presentAsSheet(self.manageSchemesController())
        }
        editor.onAutocreatedSaved = { [weak self] _ in self?.reloadSchemeNames() }
        editor.onDuplicate = { [weak self] _ in self?.reloadSchemeNames() }
        // P-114: the sheet's scheme pop-up; P-115: Test ▸ Info's tests.
        editor.schemeNames = session.model.schemeNames
        editor.onSwitchScheme = { [weak self, weak editor] name in
            guard let self, let other = self.session.model.schemeForEditing(named: name) else { return }
            let next = self.configuredSchemeEditor(other)
            next.startSelection = (editor?.selectedAction ?? 1, editor?.selectedRunTab ?? 0)
            switchedSchemeEditors.setObject(next, forKey: self)
            guard let editor, editor.presentingViewController != nil else { return }
            editor.dismiss(nil)
            self.contentViewController?.presentAsSheet(next)
        }
        editor.discoveredTests = session.tests
        let model = session.model
        editor.testTargetOf = { t in
            model.targetName(compiling: t.file) ?? URL(fileURLWithPath: t.file).deletingLastPathComponent().lastPathComponent
        }
        return editor
    }

    /// Re-reads the scheme names after a scheme file was written: files
    /// and autocreated schemes, in order, the hidden ones left out.
    func reloadSchemeNames() { reloadVisibleSchemes() }
}

extension WorkspaceWindowController {
    /// The editor the scheme pop-up of an editor of this window switched to
    /// last.
    public var lastSwitchedSchemeEditor: SchemeEditorController? { switchedSchemeEditors.object(forKey: self) }
}
