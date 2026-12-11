import Foundation

/// The change bar's menu (P-135; parity 2026-11-15, B-S-063): a click on a
/// bar in the gutter opens Show Change, Stage Change and Discard Change for
/// that bar's region. Show Change opens Code Review on it; Stage Change
/// writes only that region into the index; Discard Change returns only that
/// region of the editor's text to the index version (an edit the user can
/// undo). Both IDEs build the menu from this.
public enum ChangeBarMenu {
    public enum Action: Equatable, Sendable { case show, stage, discard }

    public struct Item: Equatable, Sendable {
        public var title: String
        public var action: Action
        public var isEnabled: Bool
    }

    public static let showTitle = "Show Change"
    public static let stageTitle = "Stage Change"
    public static let discardTitle = "Discard Change"

    /// The items for a bar (`workflows-observed.md` §11): a modified line
    /// has Show Change, Stage Change and Discard Change; a pure insertion
    /// only Stage Change and Discard Change. A deletion marker's menu was
    /// not observed (here: as a modified line's). A staged region has
    /// nothing left to stage or discard against the index.
    public static func items(for region: SourceChangeRegion) -> [Item] {
        let rest = [Item(title: stageTitle, action: .stage, isEnabled: !region.staged),
                    Item(title: discardTitle, action: .discard, isEnabled: !region.staged)]
        return region.kind == .added ? rest : [Item(title: showTitle, action: .show, isEnabled: true)] + rest
    }
}

/// One region of a file's change against a base text (the index), and the
/// two texts that applying or reverting only that region gives.
public struct ChangeHunk: Equatable, Sendable {
    public var change: ReviewChange

    /// The change of `text` against `base` that covers `line` (a deletion
    /// counts for the line it sits before); nil when none does.
    public static func at(line: Int, text: String, base: String) -> ChangeHunk? {
        let changes = CodeReviewModel.changes(LineDiff.sideBySide(LineDiff.diff(LineDiff.lines(base), LineDiff.lines(text))))
        let hit = changes.first { c in
            c.newCount == 0 ? max(1, c.newStart) == line : (line >= c.newStart && line < c.newStart + c.newCount)
        }
        return hit.map { ChangeHunk(change: $0) }
    }

    /// `base` with this region taken from `text` (Stage Change's new index
    /// contents). The base's final newline is kept.
    public func applied(to base: String, from text: String) -> String {
        let b = LineDiff.lines(base), t = LineDiff.lines(text)
        let c = change
        let o0 = min(max(0, c.oldStart - 1), b.count), o1 = min(b.count, o0 + c.oldCount)
        let n0 = min(max(0, c.newStart - 1), t.count), n1 = min(t.count, n0 + c.newCount)
        let lines = Array(b[..<o0]) + Array(t[n0..<n1]) + Array(b[o1...])
        return Self.join(lines, finalNewline: base.isEmpty ? text.hasSuffix("\n") : base.hasSuffix("\n"))
    }

    /// `text` with this region returned to `base` (Discard Change's new
    /// editor text). The text's final newline is kept.
    public func reverted(_ text: String, to base: String) -> String {
        let b = LineDiff.lines(base), t = LineDiff.lines(text)
        let c = change
        let o0 = min(max(0, c.oldStart - 1), b.count), o1 = min(b.count, o0 + c.oldCount)
        let n0 = min(max(0, c.newStart - 1), t.count), n1 = min(t.count, n0 + c.newCount)
        let lines = Array(t[..<n0]) + Array(b[o0..<o1]) + Array(t[n1...])
        return Self.join(lines, finalNewline: text.isEmpty ? base.hasSuffix("\n") : text.hasSuffix("\n"))
    }

    /// Discard Change as one edit of `text`: the UTF-16 range of the
    /// region's lines (with their line breaks) and the base lines that
    /// replace it, so the editor can apply it as an undoable change.
    public func revertEdit(of text: String, base: String) -> (range: NSRange, replacement: String) {
        let ns = text as NSString
        var starts = [0]
        var i = 0
        while i < ns.length {
            if ns.character(at: i) == 10 { starts.append(i + 1) }
            i += 1
        }
        func offset(_ line: Int) -> Int { line - 1 < starts.count ? starts[max(0, line - 1)] : ns.length }
        let n0 = max(1, change.newStart)
        let a = min(offset(n0), ns.length), b = min(offset(n0 + change.newCount), ns.length)
        var removed = removedLines(base: base)
        var replacement = removed.isEmpty ? "" : removed.joined(separator: "\n") + "\n"
        // At the end of a text without a final newline, keep it without one.
        if b == ns.length, !text.hasSuffix("\n"), !replacement.isEmpty, change.newCount > 0 {
            replacement.removeLast()
        } else if a == ns.length, a > 0, !text.hasSuffix("\n"), !removed.isEmpty {
            removed.insert("", at: 0)
            replacement = removed.joined(separator: "\n")
        }
        return (NSRange(location: a, length: b - a), replacement)
    }

    /// The removed lines of the region (Code Review draws them above the
    /// new ones, P-135).
    public func removedLines(base: String) -> [String] {
        let b = LineDiff.lines(base)
        let o0 = min(max(0, change.oldStart - 1), b.count), o1 = min(b.count, o0 + change.oldCount)
        return Array(b[o0..<o1])
    }

    static func join(_ lines: [String], finalNewline: Bool) -> String {
        lines.isEmpty ? "" : lines.joined(separator: "\n") + (finalNewline ? "\n" : "")
    }
}

extension GitRepository {
    /// Stage Change (P-135): writes `contents` as the index version of
    /// `path` (a blob, then the index entry with the file's mode), leaving
    /// the working copy alone.
    public func writeIndexContents(_ contents: String, of path: String) throws {
        guard let rel = relative(path) else { throw GitError(description: "The file is not in this repository.") }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-stage-\(UUID().uuidString)")
        try contents.write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let hash = try git(["hash-object", "-w", "--path=" + rel, "--", tmp.path]).trimmingCharacters(in: .whitespacesAndNewlines)
        let staged = (try? git(["ls-files", "-s", "--", rel])) ?? ""
        let mode = staged.split(separator: " ").first.map(String.init) ?? "100644"
        _ = try git(["update-index", "--add", "--cacheinfo", "\(mode),\(hash),\(rel)"])
    }

    /// Stage Change for the region at `line` of the working text: the index
    /// version (or HEAD's, for a file not in the index) with that region
    /// applied. False when no change covers the line.
    @discardableResult
    public func stageChange(of path: String, line: Int, workingText: String) throws -> Bool {
        let base = contents(of: path, at: nil) ?? headContents(of: path) ?? ""
        guard let hunk = ChangeHunk.at(line: line, text: workingText, base: base) else { return false }
        try writeIndexContents(hunk.applied(to: base, from: workingText), of: path)
        return true
    }
}
