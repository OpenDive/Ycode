import Foundation
import YcodeBuild

/// Which files the live check reports issues for (B7-F15-EDITOR, item 4):
/// the workspace's own. A file opened from outside it (an SDK header that
/// Jump to Definition or Open Quickly opened, a file of another folder)
/// is read and navigated, but the language server's diagnoses of it are
/// not issues of the workspace: they add nothing to the toolbar's counts,
/// the Issue navigator or the editor's annotations. Shared by both IDEs
/// through `displayedIssues`.
public enum IssueScope {
    /// The folders whose files belong to a workspace: a package's folder; a
    /// project's or workspace's enclosing folder and the folder of each of
    /// its projects (a workspace may name projects anywhere).
    public static func roots(container: URL, kind: WorkspaceModel.ContainerKind, projectPaths: [String]) -> [String] {
        var out = [kind == .package ? container.path : container.deletingLastPathComponent().path]
        out += projectPaths.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path }
        var seen = Set<String>()
        return out.map(IssueMerge.canonicalPath).filter { seen.insert($0).inserted }
    }

    /// Whether `path` lies inside one of `roots` (canonical paths).
    public static func isInside(_ path: String, roots: [String]) -> Bool {
        let p = IssueMerge.canonicalPath(path)
        return roots.contains { r in p == r || p.hasPrefix(r.hasSuffix("/") ? r : r + "/") }
    }
}

extension WorkspaceSession {
    /// Whether the live check's issues for `path` count: the file is inside
    /// the workspace's folders, or the navigator lists it (a reference to a
    /// file elsewhere).
    public func isCheckedForIssues(_ path: String) -> Bool {
        let roots = IssueScope.roots(container: model.url, kind: model.kind, projectPaths: Array(model.projects.keys))
        if IssueScope.isInside(path, roots: roots) { return true }
        let p = IssueMerge.canonicalPath(path)
        return model.root.allFiles.contains { $0.path.map(IssueMerge.canonicalPath) == p }
    }

    /// The live issues that count (`isCheckedForIssues`), one answer per file.
    func liveIssuesInScope(_ live: [Diagnostic]) -> [Diagnostic] {
        var answers: [String: Bool] = [:]
        return live.filter { d in
            guard let f = d.location?.file else { return true }
            if let a = answers[f] { return a }
            let a = isCheckedForIssues(f)
            answers[f] = a
            return a
        }
    }
}
