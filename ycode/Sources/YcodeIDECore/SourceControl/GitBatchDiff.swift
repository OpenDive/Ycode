import Foundation

/// The commit view's diffs in one pass (B7-F14: entering commit mode
/// settles within about 800 ms; reading each file's diff with its own
/// git processes made it about 1700 ms). One `ls-files` for which paths
/// git tracks, one `diff` for all of them, split by file; an untracked
/// file is read as all added, as `diff(of:scope:)` does. A file the split
/// does not find falls back to `diff(of:scope:)`.
extension GitRepository {
    /// The hunks (from the first "@@") of each path's diff for `scope`,
    /// keyed by the path as given; "" for no difference.
    public func diffs(of paths: [String], scope: DiffScope) -> [String: String] {
        guard !paths.isEmpty else { return [:] }
        let rel = Dictionary(paths.map { (repoRelative($0), $0) }, uniquingKeysWith: { a, _ in a })
        let tracked = Set(((try? git(["ls-files", "-z", "--"] + rel.keys.sorted())) ?? "")
            .split(separator: "\0").map(String.init))
        var out: [String: String] = [:]
        for (r, path) in rel where !tracked.contains(r) {
            guard scope != .staged else { out[path] = ""; continue }
            let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            let lines = LineDiff.lines(text)
            out[path] = lines.isEmpty ? "" : "@@ -0,0 +1,\(lines.count) @@\n" + lines.map { "+" + $0 }.joined(separator: "\n")
        }
        let wanted = rel.keys.filter(tracked.contains).sorted()
        guard !wanted.isEmpty else { return out }
        let args: [String] = switch scope {
        case .all: headHash() == nil ? ["diff", "--cached"] : ["diff", "HEAD"]
        case .unstaged: ["diff"]
        case .staged: ["diff", "--cached"]
        }
        let text = (try? git(args + ["--no-color", "--no-ext-diff", "--no-renames", "-U3", "--"] + wanted)) ?? ""
        let split = Self.splitDiff(text)
        for r in wanted {
            guard let path = rel[r] else { continue }
            out[path] = split[r] ?? diff(of: path, scope: scope)
        }
        return out
    }

    /// A multi-file unified diff split by file: the repository-relative
    /// path (from "+++ b/…", or "--- a/…" for a deletion) to its hunks.
    /// A quoted path (git's quoting of unusual names) is left out, so its
    /// caller reads it alone.
    static func splitDiff(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        var current: String?
        var oldPath: String?
        var hunks: [Substring] = []
        func flush() {
            if let p = current ?? oldPath { out[p] = hunks.joined(separator: "\n") }
            current = nil
            oldPath = nil
            hunks = []
        }
        var inHunks = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("diff --git ") {
                flush()
                inHunks = false
                continue
            }
            if !inHunks {
                if line.hasPrefix("--- a/") { oldPath = String(line.dropFirst(6)) }
                if line.hasPrefix("+++ b/") { current = String(line.dropFirst(6)) }
                if line.hasPrefix("@@") { inHunks = true } else { continue }
            }
            hunks.append(line)
        }
        flush()
        // A trailing empty line from the final newline.
        return out.mapValues { $0.hasSuffix("\n") ? String($0.dropLast()) : $0 }
    }
}
