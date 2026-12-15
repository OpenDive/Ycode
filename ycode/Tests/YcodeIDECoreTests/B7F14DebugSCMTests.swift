import Foundation
import Testing
@testable import YcodeDebug
@testable import YcodeIDECore

/// B7-F14 (`docs/beta7/b7-f14-debugscm.md`): the shared rules for the
/// debugger UI and source control fixes, which both IDEs draw.
@Suite struct B7F14DebugSCMTests {
    // MARK: Breakpoints

    /// A double click on a marker: its first press toggled the breakpoint;
    /// the second puts it back (and opens the editor). A double click that
    /// made the breakpoint does not remove it.
    @Test func doubleClickKeepsTheBreakpoint() {
        var c = BreakpointGutterClicks()
        func double(_ line: Int) -> Bool { c.doubleClicked(line: line) }
        c.clicked(line: 5, hadBreakpoint: true)
        #expect(double(5))
        #expect(!double(5), "once")
        c.clicked(line: 5, hadBreakpoint: false)   // the first press made it
        #expect(!double(5))
        c.clicked(line: 5, hadBreakpoint: true)
        #expect(!double(6), "another line")
        c.clicked(line: 5, hadBreakpoint: true)
        c.reset()
        #expect(!double(5))
    }

    /// The Condition field's completion: frame variables, the file's names,
    /// then the literals; prefix matches first, then substring matches;
    /// accepting replaces the word typed.
    @Test func conditionCompletion() {
        var c = BreakpointConditionCompletion(variables: ["count", "total"],
                                              fileText: "let counter = 0\nfunc recount(_ x: Int) { if x > 2 { return } }\n")
        #expect(Array(c.candidates.prefix(2)) == ["count", "total"])
        #expect(c.candidates.contains("counter") && c.candidates.contains("recount") && !c.candidates.contains("func") && !c.candidates.contains("if"))
        #expect(Array(c.candidates.suffix(4)) == ["self", "true", "false", "nil"])
        c.update(text: "x > 1 && cou", caret: 12)
        #expect(c.isShown && c.wordStart == 9)
        #expect(c.visible == ["count", "counter", "recount"], "\(c.visible)")
        c.move(1)
        #expect(c.current == "counter")
        let r = c.accept(text: "x > 1 && cou", caret: 12)
        #expect(r?.text == "x > 1 && counter" && r?.caret == 16 && !c.isShown)
        // Nothing typed, or no match: no list.
        c.update(text: "x > ", caret: 4)
        #expect(!c.isShown)
        c.update(text: "zzz", caret: 3)
        #expect(!c.isShown)
        #expect(BreakpointConditionCompletion.listHeight(count: 20) == Double(BreakpointConditionCompletion.maxRows) * 20 + 4)
    }

    // MARK: Data tips

    /// The tip is opaque, just below the word (its first row's text under
    /// the word), above only without room below; the rows name the type.
    @Test func dataTipSitsJustBelowTheWord() {
        #expect(DataTipLayout.isOpaque && !DataTipLayout.hasArrow && DataTipLayout.showsType)
        let rows = [DataTipRow(id: "count", level: 0, name: "count", type: "Int", value: "2", reference: 0, isExpanded: false)]
        #expect(rows[0].text == "count: Int = 2")
        let word = CGRect(x: 200, y: 100, width: 40, height: 16)
        let visible = CGRect(x: 0, y: 0, width: 800, height: 600)
        let (edge, f) = DataTipLayout.tipFrame(word: word, body: CGSize(width: 120, height: 37), rows: rows, visible: visible)
        #expect(edge == .below)
        #expect(f.minY == word.maxY + 2, "just below, not lines lower: \(f)")
        #expect(f.minY >= word.maxY, "never over the word's line")
        #expect(f.minX + CGFloat(DataTipLayout.textX(level: 0, in: rows)) == word.minX, "the text starts under the word")
        // Near the bottom: above the word.
        let low = CGRect(x: 200, y: 580, width: 40, height: 16)
        let (e2, f2) = DataTipLayout.tipFrame(word: low, body: CGSize(width: 120, height: 37), rows: rows, visible: visible)
        #expect(e2 == .above && f2.maxY == low.minY - 2)
        // Near the right edge: inside the editor.
        let right = CGRect(x: 790, y: 100, width: 8, height: 16)
        let (_, f3) = DataTipLayout.tipFrame(word: right, body: CGSize(width: 120, height: 37), rows: rows, visible: visible)
        #expect(f3.maxX <= visible.maxX - 4)
        // An aggregate: name and type, its summary when it says more (its
        // members' summary until then, B7-F15).
        let s = DataTipRow(id: "stats", level: 0, name: "stats", type: "Demo.Stats", value: "Demo.Stats", reference: 7, isExpanded: false)
        #expect(s.text == "stats: Demo.Stats")
        let a = DataTipRow(id: "a", level: 0, name: "a", type: "[Int]", value: "3 values", reference: 8, isExpanded: false)
        #expect(a.text == "a: [Int] = 3 values")
        // lldb's "<no-type>" is not shown.
        #expect(DataTipRow(id: "x", level: 0, name: "x", type: "<no-type>", value: "1", reference: 0, isExpanded: false).text == "x = 1")
    }

    // MARK: Debug navigator

    /// Every thread's frames are listed; a run of frames without symbols
    /// is one "…" row as tall as a frame.
    @Test func compressedRunsAreOneRow() {
        #expect(!DebugNavigatorLayout.expandsOnlyStoppedThread)
        #expect(DebugNavigatorLayout.separatorRowHeight == DebugNavigatorLayout.frameRowHeight)
        #expect(DebugNavigatorLayout.elidedFramesTitle == "…")
        func f(_ i: Int, _ name: String, file: String?) -> StackFrame {
            var j: [String: JSON] = ["id": .number(Double(i)), "name": .string(name), "line": 1]
            if let file { j["source"] = ["path": .string(file)] }
            return StackFrame(.object(j))
        }
        let frames = [f(0, "work", file: "/p/a.swift"), f(1, "sys1", file: nil), f(2, "sys2", file: nil), f(3, "main", file: "/p/main.swift"),
                      f(4, "start", file: nil)]
        let rows = DebugPresentation.compressedFrames(frames) { $0.file != nil }
        // 0 work, "…" (sys1, sys2), 3 main, 4 start (the outermost, kept).
        #expect(rows.count == 4 && rows[1] == .separator && !rows.dropFirst(2).contains(.separator), "\(rows)")
    }

    // MARK: Repositories navigator

    /// Nothing is open at first; an option-click opens or closes the row
    /// and every row under it; the saved form is sorted.
    @Test func repositoriesExpansion() {
        #expect(RepositoriesExpansion.initial.isEmpty)
        var e = RepositoriesExpansion.toggled([], key: "repository", on: true, recursive: false, descendants: ["group:Branches", "group:Tags"])
        #expect(e == ["repository"])
        e = RepositoriesExpansion.toggled(e, key: "repository", on: true, recursive: true, descendants: ["group:Branches", "group:Tags"])
        #expect(e == ["repository", "group:Branches", "group:Tags"])
        e = RepositoriesExpansion.toggled(e, key: "repository", on: false, recursive: true, descendants: ["group:Branches", "group:Tags"])
        #expect(e.isEmpty)
        #expect(RepositoriesExpansion.saved(["b", "a"]) == ["a", "b"])
    }

    /// The repository row's menu has the full set: new branch and tag,
    /// switch and merges, fetch, pull and push, then a submenu per group
    /// with each child's own commands, then the remotes.
    @Test func repositoryRowMenuHasTheFullSet() {
        let ctx = SourceControlRowMenu.Context(currentBranch: "main", remotes: ["origin"], repositoryName: "Demo", stashes: ["stash@{0}"],
                                               remoteURLs: ["https://example.invalid/demo.git"], branches: ["main", "feature"], tags: ["v1.0"])
        let items = SourceControlRowMenu.items(forKey: "repository", in: ctx)
        #expect(items.filter { !$0.isSeparator }.count > 10, "\(items.map(\.title))")
        let titles = items.map(\.title)
        for t in ["Branches", "Tags", "Remotes", "Stashes", "Switch to Branch", "Fetch Changes", "Pull…"] { #expect(titles.contains(t), "\(t)") }
        let branches = try? #require(items.first { $0.title == "Branches" }?.submenu)
        #expect(branches?.first?.title == "main" && branches?.first?.submenu?.isEmpty == false)
        let all = SourceControlRowMenu.actions(items)
        #expect(all.contains(.addRemote) && all.contains(.fetch(remote: "origin")) && all.contains(.checkout("feature")))
        #expect(all.contains(.newBranch(from: nil)) && all.contains(.newTag(at: nil)))
        // An empty group's submenu is off.
        let bare = SourceControlRowMenu.items(forKey: "repository", in: .init(currentBranch: "main", branches: ["main"]))
        #expect(bare.first { $0.title == "Stashes" }?.isEnabled == false)
    }

    // MARK: Change bar

    /// The popover is anchored to the bar; the outline covers the changed
    /// lines across the text.
    @Test func changeBarPopoverGeometry() {
        let region = SourceChangeRegion(kind: .modified, firstLine: 3, lineCount: 2, staged: false)
        #expect(ChangeBarPopover.items(for: region).map(\.title) == ["Show Change", "Stage Change", "Discard Change"])
        let size = ChangeBarPopover.bodySize(count: 3)
        #expect(size.height == 3 * 22 + 12)
        #expect(ChangeBarPopover.row(atY: 7, count: 3) == 0 && ChangeBarPopover.row(atY: 30, count: 3) == 1 && ChangeBarPopover.row(atY: 2, count: 3) == nil)
        let o = ChangeBarPopover.outline(region: region, firstTop: 32, lastBottom: 64, textWidth: 500)
        #expect(o == .init(x: 2, y: 32, width: 496, height: 32))
        #expect(ChangeBarPopover.lines(of: region) == 3...4)
        let deleted = SourceChangeRegion(kind: .deleted, firstLine: 5, lineCount: 0, staged: false)
        #expect(ChangeBarPopover.outline(region: deleted, firstTop: 64, lastBottom: 64, textWidth: 500).height == ChangeBarPopover.deletionOutlineHeight)
        let a = ChangeBarPopover.anchor(bar: .init(x: 3, y: 10, width: 5, height: 2))
        #expect(a.height == 6 && a.y == 8)
    }

    // MARK: Commit view

    /// The card's diff side by side: old lines left, new right, each with
    /// its numbers; a band per change; no "@@" text; hunks start level.
    @Test func sideBySideColumns() {
        let unified = """
        @@ -1,4 +1,4 @@
         a
        -b
        +B
        +B2
         c
        @@ -10,2 +11,1 @@
         x
        -y
        """
        let lines = UnifiedDiffLines.parse(unified)
        let d = SideBySideDiff(lines)
        #expect(!d.left.contains { $0.text.hasPrefix("@@") } && !d.right.contains { $0.text.hasPrefix("@@") })
        #expect(d.left.map(\.number) == [1, 2, 3, nil, nil, 10, 11])
        #expect(d.right.map(\.number) == [1, 2, 3, 4, nil, 11, nil])
        #expect(d.left.count == d.right.count && d.rowCount == 7)
        #expect(d.left[4].isGap && d.right[4].isGap)
        #expect(d.left[1].isChanged && d.left[1].text == "b" && d.right[1].isChanged && d.right[2].text == "B2")
        #expect(d.bands == [.init(left: 1..<2, right: 1..<3), .init(left: 6..<7, right: 6..<6)])
        let e = SideBySideDiff.bandEdges(d.bands[0], rowHeight: 10)
        #expect(e.leftTop == 10 && e.leftBottom == 20 && e.rightTop == 10 && e.rightBottom == 30)
    }

    /// A multi-file diff split by file (a new, a changed and a deleted file).
    @Test func splitsAMultiFileDiff() {
        let text = """
        diff --git a/A.swift b/A.swift
        index 1..2 100644
        --- a/A.swift
        +++ b/A.swift
        @@ -1 +1 @@
        -a
        +b
        diff --git a/New.swift b/New.swift
        new file mode 100644
        --- /dev/null
        +++ b/New.swift
        @@ -0,0 +1 @@
        +n
        diff --git a/Gone.swift b/Gone.swift
        deleted file mode 100644
        --- a/Gone.swift
        +++ /dev/null
        @@ -1 +0,0 @@
        -g

        """
        let s = GitRepository.splitDiff(text)
        #expect(s["A.swift"] == "@@ -1 +1 @@\n-a\n+b")
        #expect(s["New.swift"] == "@@ -0,0 +1 @@\n+n")
        #expect(s["Gone.swift"] == "@@ -1 +0,0 @@\n-g")
    }

    // MARK: History inspector

    @Test func historyRowLook() {
        #expect(HistoryInspectorLook.initials("Ada Lovelace") == "AL")
        #expect(HistoryInspectorLook.initials("ycode") == "Y")
        #expect(HistoryInspectorLook.avatarSize == 24 && HistoryInspectorLook.messageLineLimit >= 2)
        #expect(AuthorsColumn.messageWraps)
    }
}
