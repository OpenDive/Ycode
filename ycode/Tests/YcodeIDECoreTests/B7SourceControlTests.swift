import Foundation
import Testing
@testable import YcodeIDECore

/// Beta 7 source control (B7-SCM) in the shared model, on throwaway
/// repositories with a test identity (`SCMSandbox`).
struct B7SourceControlTests {
    typealias M = SourceControlRowMenu

    /// P-136: the current branch's menu has a disabled "Current location"
    /// header and a merge group with Merge from / into Branch….
    @Test func currentBranchMenuHasTheMergeSection() {
        let ctx = M.Context(currentBranch: "main", branches: ["main", "dev"])
        let items = M.items(forKey: "branch:main", in: ctx)
        #expect(items.first?.title == CurrentBranchMenuText.header && items.first?.isEnabled == false)
        #expect(items.first?.action == .currentLocation)
        let from = items.first { $0.action == .mergeFromBranch }, into = items.first { $0.action == .mergeIntoBranch }
        #expect(from?.title == "Merge from Branch…" && from?.isEnabled == true)
        #expect(into?.title == "Merge into Branch…" && into?.isEnabled == true)
        // No other branch, or a stopped merge: both disabled.
        let alone = M.items(forKey: "branch:main", in: M.Context(currentBranch: "main", branches: ["main"]))
        #expect(alone.filter { $0.action == .mergeFromBranch || $0.action == .mergeIntoBranch }.allSatisfy { !$0.isEnabled })
        let busy = M.items(forKey: "branch:main", in: M.Context(currentBranch: "main", integration: .merging(branch: "dev"), branches: ["main", "dev"]))
        #expect(busy.filter { $0.action == .mergeFromBranch || $0.action == .mergeIntoBranch }.allSatisfy { !$0.isEnabled })
        // Another branch keeps the reference's §1.1 menu.
        #expect(M.items(forKey: "branch:dev", in: ctx).first?.action == .checkout("dev"))
        #expect(CurrentBranchMenuText.intoMessage(target: "dev", current: "main").contains("\u{201C}main\u{201D}"))
    }

    /// P-136: Merge into Branch… checks out the chosen branch and merges
    /// the old current branch into it; tracked changes refuse it.
    @Test func mergeCurrentIntoAnotherBranch() throws {
        let box = try SCMSandbox("mergeinto")
        defer { box.cleanUp() }
        try box.commit("a.txt", "one\n", "Base")
        try box.git("branch", "dev")
        try box.commit("b.txt", "two\n", "On main")
        let repo = box.repository
        try box.write("a.txt", "edited\n")
        #expect(throws: GitRepository.GitError.self) { try repo.mergeCurrent(into: "dev") }
        try box.git("checkout", "--", "a.txt")
        #expect(throws: GitRepository.GitError.self) { try repo.mergeCurrent(into: "main") }
        let r = try repo.mergeCurrent(into: "dev")
        #expect(r == .fastForwarded)
        #expect(repo.currentBranch() == "dev")
        #expect(FileManager.default.fileExists(atPath: box.path("b.txt")))
    }

    /// P-133: a diff card's code is coloured per side; a removed line takes
    /// the old side's colours, an added line the new side's.
    @Test func diffCardSidesAreSyntaxColoured() {
        let diff = "@@ -1,2 +1,2 @@\n let a = 1\n-var b = 2\n+let b = 3\n"
        let lines = UnifiedDiffLines.parse(diff)
        let sides = DiffSyntaxSides(lines)
        #expect(sides.newLines == ["let a = 1", "let b = 3"] && sides.oldLines == ["let a = 1", "var b = 2"])
        let runs = sides.runs(fileName: "A.swift")
        #expect(runs.count == lines.count && runs[0].isEmpty)
        #expect(runs[2].first?.text == "var" && runs[2].first?.role == .keyword)
        #expect(runs[3].first?.text == "let" && runs[3].first?.role == .keyword)
        #expect(!CommitMode.entranceAnimates && CommitMode.placeholder == "Commit message (required)")
    }

    /// P-133 (`workflows-observed.md` §10): three single-frame steps, the
    /// scope titles, Stage All ↔ Unstage All, Amend's titles, the arrow.
    @Test func commitModeFacts() {
        #expect(CommitMode.entranceSteps.map(\.milliseconds) == [393, 668, 743] && CommitMode.entranceSettledMilliseconds == 784)
        #expect(CommitMode.entranceSteps.map(\.step) == [.navigator, .header, .cards])
        #expect(CommitMode.scopes == ["All Changes", "Unstaged", "Staged"])
        #expect(!CommitMode.escapeLeaves && !CommitMode.splitArrowEnabled)
        #expect(CommitMode.stageButtonTitle(unstaged: true, staged: false) == "Stage All")
        #expect(CommitMode.stageButtonTitle(unstaged: true, staged: true) == "Stage All")
        #expect(CommitMode.stageButtonTitle(unstaged: false, staged: true) == "Unstage All")
        #expect(CommitMode.commitTitle(amend: true) == "Amend" && CommitMode.commitTitle(amend: false) == "Commit")
        #expect(CommitMode.amendLabel(head: "0123456789") == "Amend \u{201C}0123456\u{201D}")
        #expect(CommitMode.insertedRow(dark: true) == 0x254231 && CommitMode.deletedRow(dark: true) == 0x4E2825)
        #expect(CommitMode.insertedRow(dark: false) == 0xD7FAE3 && CommitMode.deletedRow(dark: false) == 0xFDF1F0)
    }

    /// P-135: the change bar's menu, and one region staged, reverted or
    /// applied alone.
    @Test func changeBarMenuAndHunks() throws {
        let staged = SourceChangeRegion(kind: .modified, firstLine: 2, lineCount: 1, staged: true)
        let plain = SourceChangeRegion(kind: .modified, firstLine: 2, lineCount: 1, staged: false)
        let inserted = SourceChangeRegion(kind: .added, firstLine: 2, lineCount: 1, staged: false)
        #expect(ChangeBarMenu.items(for: plain).map(\.title) == ["Show Change", "Stage Change", "Discard Change"])
        #expect(ChangeBarMenu.items(for: plain).allSatisfy { $0.isEnabled })
        // A pure insertion has no Show Change (§11).
        #expect(ChangeBarMenu.items(for: inserted).map(\.title) == ["Stage Change", "Discard Change"])
        #expect(ChangeBarMenu.items(for: staged).map(\.isEnabled) == [true, false, false])

        let base = "a\nb\nc\nd\ne\nf\n"
        let text = "a\nB\nc\nd\nE1\nE2\nf\n"
        let h2 = try #require(ChangeHunk.at(line: 2, text: text, base: base))
        #expect(h2.applied(to: base, from: text) == "a\nB\nc\nd\ne\nf\n")
        #expect(h2.reverted(text, to: base) == "a\nb\nc\nd\nE1\nE2\nf\n")
        let h5 = try #require(ChangeHunk.at(line: 6, text: text, base: base))
        #expect(h5.removedLines(base: base) == ["e"])
        #expect(h5.reverted(text, to: base) == "a\nB\nc\nd\ne\nf\n")
        #expect(ChangeHunk.at(line: 3, text: text, base: base) == nil)
        // The one-edit form gives the same text.
        for (h, line) in [(h2, 2), (h5, 6)] {
            let e = h.revertEdit(of: text, base: base)
            let out = (text as NSString).replacingCharacters(in: e.range, with: e.replacement)
            #expect(out == h.reverted(text, to: base), "line \(line)")
        }
        // A deletion: the removed line comes back.
        let del = "a\nb\nd\ne\nf\n"
        let hd = try #require(ChangeHunk.at(line: 3, text: del, base: base))
        let ed = hd.revertEdit(of: del, base: base)
        #expect((del as NSString).replacingCharacters(in: ed.range, with: ed.replacement) == base)
        #expect(hd.applied(to: base, from: del) == del)
    }

    /// P-135: Stage Change writes only its region into the index.
    @Test func stageChangeStagesOneRegion() throws {
        let box = try SCMSandbox("stagechange")
        defer { box.cleanUp() }
        try box.commit("f.txt", "a\nb\nc\nd\ne\nf\n", "Base")
        let working = "a\nB\nc\nd\ne\nF\n"
        try box.write("f.txt", working)
        let repo = box.repository
        #expect(try repo.stageChange(of: box.path("f.txt"), line: 2, workingText: working))
        #expect(try box.git("show", ":f.txt") == "a\nB\nc\nd\ne\nf\n")
        #expect(try box.read("f.txt") == working)
        #expect(try repo.stageChange(of: box.path("f.txt"), line: 3, workingText: working) == false)
        // An executable keeps its mode.
        try box.commit("run.sh", "echo 1\n", "Script")
        try box.git("update-index", "--chmod=+x", "run.sh")
        try box.git("commit", "-q", "-m", "Mode")
        try box.write("run.sh", "echo 2\n")
        #expect(try repo.stageChange(of: box.path("run.sh"), line: 1, workingText: "echo 2\n"))
        #expect(try box.git("ls-files", "-s", "run.sh").hasPrefix("100755"))
    }

    /// P-135 (§11): Code Review's removed lines go above their new ones,
    /// with their original line numbers for assistive technologies and no
    /// visible label; the opening's steps (+179, +195, +437 ms), no fade.
    @Test func inlineRemovedBlocks() {
        let base = "a\nb\nc\nd\n", text = "a\nB\nc\n"
        let changes = CodeReviewModel.changes(LineDiff.sideBySide(LineDiff.diff(LineDiff.lines(base), LineDiff.lines(text))))
        let blocks = CodeReviewInline.blocks(changes: changes, baseline: base, lineCount: 3)
        // "d" was the last line: it goes after "c", not above it (B7-FIX-SCM).
        #expect(blocks == [.init(beforeLine: 2, lines: ["b"], oldStart: 2), .init(beforeLine: 4, lines: ["d"], oldStart: 4, afterLastLine: true)])
        #expect(CodeReviewInline.deletionAccessibilityValue(blocks[0]) == "Deletion at original lines 2 through 2")
        #expect(CodeReviewInline.deletionAccessibilityLabel == "Show Change Deletion")
        #expect(!CodeReviewInline.showsLabel)
        // B7-F14: one swap at about +180 ms, nothing in between.
        #expect(CodeReviewInline.openingProgress(elapsed: 0.17) == 0)
        #expect(CodeReviewInline.openingProgress(elapsed: 0.179) == 0)
        #expect(CodeReviewInline.openingProgress(elapsed: 0.18) == 1)
        #expect(CodeReviewInline.openingProgress(elapsed: 0.2) == 1)
        for ms in stride(from: 0, through: 500, by: 5) {
            let p = CodeReviewInline.openingProgress(elapsed: Double(ms) / 1000)
            #expect(p == 0 || p == 1, "no partial state at +\(ms) ms")
        }
        #expect(CodeReviewInline.insertedBand(dark: true) == 0x213C2D && CodeReviewInline.insertedBand(dark: false) == 0xE3FBEB)
        #expect(CodeReviewInline.deletedBand(dark: true) == 0x4E2825 && CodeReviewInline.deletedBand(dark: false) == 0xFDF2F0)
    }

    /// P-091: several files' Target Membership: on when every file is a
    /// member, off when none, mixed otherwise; a target is editable only
    /// when every file's membership is; a click on off or mixed adds all.
    @Test func multipleFileInspectorTargets() {
        func info(_ app: Bool, _ tests: Bool, editable: Bool = true) -> FileInspectorInfo {
            FileInspectorInfo(memberships: [
                TargetMembership(targetID: "A", name: "App", isMember: app, isEditable: editable),
                TargetMembership(targetID: "T", name: "AppTests", isMember: tests, isEditable: true),
            ])
        }
        let t = MultipleFileInspector.targets([info(true, false), info(true, true, editable: false)])
        #expect(t.map(\.name) == ["App", "AppTests"])
        #expect(t.map(\.state) == [.on, .mixed])
        #expect(t.map(\.isEditable) == [false, true])
        #expect(MultipleFileInspector.targets([info(false, false), info(false, false)]).map(\.state) == [.off, .off])
        #expect(MultipleFileInspector.newMembership(after: .mixed) && MultipleFileInspector.newMembership(after: .off))
        #expect(!MultipleFileInspector.newMembership(after: .on))
        #expect(MultipleFileInspector.membershipHelp("App").contains("these files"))
        #expect(MultipleFileInspector.targets([]).isEmpty)
        #expect(MultipleFileInspector.type(["Swift Source", "Swift Source"]) == "Default - Swift Source")
        #expect(MultipleFileInspector.type(["Swift Source", "Markdown Text"]) == "Multiple Values")
        #expect(MultipleFileInspector.sections == ["Identity and Type", "On Demand Resource Tags", "Target Membership", "Text Settings"])
        #expect(!MultipleFileInspector.removeEnabled && !MultipleFileInspector.editEnabled)
    }

    /// P-134: a commit's file diffs are hunks only (no `diff --git`,
    /// `---`, `+++` header), for the root commit too.
    @Test func commitFileDiffsAreHunksOnly() throws {
        let box = try SCMSandbox("filediffs")
        defer { box.cleanUp() }
        try box.commit("a.txt", "one\ntwo\n", "Base")
        try box.commit("a.txt", "one\n2\n", "Edit")
        let repo = box.repository
        let head = try box.git("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        let root = try box.git("rev-parse", "HEAD~1").trimmingCharacters(in: .whitespacesAndNewlines)
        for hash in [head, root] {
            let d = try #require(repo.fileDiffs(in: hash).first)
            #expect(d.path == "a.txt" && d.diff.hasPrefix("@@"))
            #expect(!d.diff.contains("+++") && !d.diff.contains("diff --git"))
        }
        let lines = UnifiedDiffLines.parse(try #require(repo.fileDiffs(in: head).first).diff)
        #expect(lines.map(\.kind) == [.hunk, .context, .removed, .added])
        #expect(CommitDiffs.hunks(of: "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b") == "@@ -1 +1 @@\n-a\n+b")
        #expect(CommitDiffs.hunks(of: "Binary files differ") == "")
    }
}
