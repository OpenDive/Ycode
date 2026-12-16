import Foundation
import Observation
import YcodeIDECore
import YcodeProject

/// The workspace window's project editors, by `.xcodeproj` path: a project
/// opened again shows the target and tab it showed last.
@MainActor
public final class ShellProjectEditors {
    var editors: [String: ProjectEditorShellModel] = [:]
    public init() {}
}

/// Selecting the project's row (or opening an `.xcodeproj`) shows the
/// project editor in the editor area, as the macOS window's
/// `openProjectEditor` does (P-107, L-150). Its edits are written at once
/// through the pbxproj writer; the navigator, the project's issues and the
/// source control status follow (the macOS `projectChanged`).
extension WorkspaceShellModel {
    /// Whether `path` opens in the project editor.
    public static func opensProjectEditor(_ path: String) -> Bool { (path as NSString).pathExtension == "xcodeproj" }

    /// The project editor for `path` (made once per window), or nil when
    /// the project can't be read.
    public func projectEditor(for path: String) -> ProjectEditorShellModel? {
        if let e = projectEditors.editors[path] {
            if let proj = session.model.projects[path], proj.objects != e.model.proj.objects { e.reload(proj: proj) }
            return e
        }
        let url = URL(fileURLWithPath: path)
        guard let proj = session.model.projects[path] ?? (try? PBXProj(contentsOf: url.appendingPathComponent("project.pbxproj"))) else { return nil }
        let e = ProjectEditorShellModel(path: path, proj: proj)
        e.onChange = { [weak self] edited in self?.projectEditorChanged(path: path, edited) }
        // Build in Active Scheme (P-103), as the macOS window wires it.
        e.buildsInActiveScheme = { [weak self] target in
            guard let self else { return nil }
            return self.session.model.schemeBuilds(self.session.scheme, target: target)
        }
        e.setBuildsInActiveScheme = { [weak self, weak e] target, builds in
            guard let self else { return }
            do { try self.session.model.setSchemeBuilds(self.session.scheme, target: target, project: path, builds: builds) } catch { e?.problem = "\(error)" }
        }
        projectEditors.editors[path] = e
        return e
    }

    /// The project editor shown in the focused pane, if any.
    public var shownProjectEditor: ProjectEditorShellModel? {
        if case .project(let e)? = structuredEditor { return e }
        return nil
    }

    /// An edit in the project editor: the project is written through the
    /// pbxproj writer (a project outside the workspace's projects straight
    /// to its file), then the navigator, issues and status follow.
    func projectEditorChanged(path: String, _ proj: PBXProj) {
        if session.model.projects[path] != nil {
            session.model.projects[path] = proj
            do { try session.model.saveProjects() } catch { projectEditors.editors[path]?.problem = "\(error)" }
            session.refreshProjectIssues()
            rebuildNavigatorTree()
        } else {
            let url = URL(fileURLWithPath: path)
            let file = url.appendingPathComponent("project.pbxproj")
            let text = proj.serialized(projectName: url.deletingPathExtension().lastPathComponent)
            do { try text.write(to: file, atomically: true, encoding: .utf8) } catch { projectEditors.editors[path]?.problem = "\(error)" }
        }
        sourceControl.refresh()
    }

    /// Opens the project in the project editor (the macOS
    /// `openProjectEditor`): the project row's selection, or File ▸ Open
    /// of an `.xcodeproj` inside a workspace.
    public func openProjectEditor(_ path: String) {
        open(path)
    }
}
