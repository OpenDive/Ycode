import Foundation
import YcodeBuild
import YcodeIDECore

extension ShellAppModel {
    /// Product ▸ Archive (`distribution.md` §1): ycodebuild's archive action
    /// for the workspace's scheme, off the main thread; then the Organizer
    /// opens on the new archive. A failure becomes "Archive failed: …" in
    /// the issue navigator. `wait` runs it to the end first (walks, tests).
    @discardableResult
    public func archiveProduct(wait: Bool = false) -> Bool {
        guard let w = workspace, w.session.model.kind != .package, let scheme = w.scheme else { return false }
        let dir = organizer.archivesDirectory
        let before = Set(Organizer.archives(in: dir).map(\.url))
        let container = w.session.model.url
        let inv = ArchiveCommand.invocation(container: container, scheme: scheme)
        let home = dir.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
        let finish: @MainActor ((status: Int32, output: String)) -> Void = { [weak self] result in
            guard let self else { return }
            self.organizer.lastArchiveOutput = result.output
            guard result.status == 0 else {
                w.session.packageIssues = [Diagnostic(severity: .error, message: "Archive failed: \(result.output.split(separator: "\n").last ?? "")")]
                w.session.noteToolActivity(.finished("Archive Failed"))
                return
            }
            w.session.noteToolActivity(.finished("Archive Succeeded"))
            self.showOrganizer()
            if let new = Organizer.archives(in: dir).first(where: { !before.contains($0.url) }) { self.organizer.select(archiveAt: new.url) }
        }
        w.session.noteToolActivity(.building("Archiving \(scheme)"))
        if wait {
            finish(ArchiveCommand.run(inv, cwd: container.deletingLastPathComponent(), home: home))
            return true
        }
        Task {
            let result = await Task.detached { ArchiveCommand.run(inv, cwd: container.deletingLastPathComponent(), home: home) }.value
            finish(result)
        }
        return true
    }
}
