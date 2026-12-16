import AppKit
import YcodeIDECore
import YcodeWorkspace

// Manage Schemes… for this window (P-116): + opens New Scheme, Edit… the
// scheme editor, Close lists the shown schemes in the toolbar.
extension WorkspaceWindowController {
    func configuredManageSchemes() -> ManageSchemesController {
        let c = ManageSchemesController(model: ManageSchemesModel(model: session.model))
        c.onClose = { [weak self] in self?.reloadVisibleSchemes() }
        c.onEdit = { [weak self, weak c] scheme in
            guard let self else { return }
            let editor = self.configuredSchemeEditor(scheme)
            if let c, c.presentingViewController != nil { c.presentAsSheet(editor) }
        }
        c.onNew = { [weak self, weak c] in
            guard let self else { return }
            self.newScheme(nil)
            c?.model.reload()
            c?.reloadTable()
        }
        return c
    }

    /// The toolbar's schemes after Manage Schemes: its order, without the
    /// hidden ones; the active scheme stays when still listed.
    func reloadVisibleSchemes() {
        let names = session.model.visibleSchemeNames()
        if !names.isEmpty || session.model.kind != .package { session.model.schemeNames = names }
        if let s = session.scheme, !names.contains(s) { session.scheme = names.first }
        reloadSchemes()
    }
}
