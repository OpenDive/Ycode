import Foundation

/// The per-user interface state an IDE keeps inside the repository, which
/// source control never lists as a change.
///
/// Per-user state lives in the container's user data,
/// `xcuserdata/<user>.xcuserdatad/` (`navigators.md` §Bookmarks,
/// `WorkspaceUserState`; packages: `.swiftpm/xcode/xcuserdata/…`). A
/// repository made by the reference has no `.gitignore` (`templates.md`
/// §Create), and its first commit leaves out its own interface-state file,
/// so that file is untracked; the reference's Changes view still lists only
/// the project and scheme changes (`workflows-observed.md` §10). Ycode's
/// own state files are left out of the status, Stage All and Stash the same
/// way, whether or not a `.gitignore` names them.
public enum OwnUserStateFiles {
    /// The file names, inside any `xcuserdata/<user>.xcuserdatad/`: Ycode's
    /// interface state and bookmarks, and the reference's interface state.
    public static let names = ["ycode-ui-state.json", "ycode-bookmarks.json", "UserInterfaceState.xcuserstate"]

    /// git pathspecs that keep every path but these files (git's
    /// `gitglossary` "pathspec": the `exclude` and `glob` magic, level 1).
    public static var excludingPathspecs: [String] {
        ["."] + names.map { ":(exclude,glob)**/xcuserdata/*.xcuserdatad/\($0)" }
    }

    /// Whether a repository-relative or absolute path is one of these files.
    public static func contains(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard parts.count >= 3, let name = parts.last, names.contains(String(name)) else { return false }
        return parts[parts.count - 2].hasSuffix(".xcuserdatad") && parts[parts.count - 3] == "xcuserdata"
    }
}
