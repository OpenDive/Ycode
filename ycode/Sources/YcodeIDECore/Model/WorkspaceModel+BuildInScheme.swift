import Foundation
import YcodeProject
import YcodeWorkspace

// The project editor's target menu ▸ Build in Active Scheme (P-103): the
// active scheme's Build targets, read and changed as the scheme editor's
// Build table changes them (`specs/ide/schemes.md`; reference-ui-5.md
// §11.3). Both IDEs' project editors use these.

extension WorkspaceModel {
    /// Whether the scheme named `scheme` builds the target named `target`;
    /// nil when there is no such scheme (no active scheme: the item is
    /// disabled).
    public func schemeBuilds(_ scheme: String?, target: String) -> Bool? {
        guard let s = schemeForEditing(named: scheme) else { return nil }
        // The rows the scheme editor's Build table shows, the Test action's
        // test targets included (B7-F14-SCHEME items 4, 8).
        return SchemeEditorSpec.buildRows(s).contains { $0.reference.blueprintName == target }
    }

    /// Adds the target of the project at `project` to the scheme's Build
    /// targets (a test bundle for Test only, as the scheme editor's "+"),
    /// or removes it, and writes the scheme; an autocreated scheme gets
    /// its file (no other scheme is written). True when the file changed.
    @discardableResult
    public func setSchemeBuilds(_ scheme: String?, target: String, project: String, builds: Bool,
                                user: String = NSUserName()) throws -> Bool {
        guard var s = schemeForEditing(named: scheme), let proj = projects[project],
              let t = proj.targets.first(where: { $0.string("name") == target }) else { return false }
        if builds {
            let ref = Self.buildable(t, proj, URL(fileURLWithPath: project).lastPathComponent)
            s.addBuildEntry(ref, actions: Self.isTestBundle(t) ? [.testing] : Set(Scheme.Action.allCases))
        } else {
            s.removeBuildEntry(blueprintIdentifier: t.id)
        }
        return try s.save()
    }
}
