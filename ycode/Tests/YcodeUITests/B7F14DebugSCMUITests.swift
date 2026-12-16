import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeUI

/// B7-F14 on macOS (`docs/beta7/b7-f14-debugscm.md`): the debugger UI and
/// source control fixes, in offscreen windows on throwaway repositories.
@MainActor
@Suite(.serialized) struct B7F14DebugSCMUITests {
    typealias Base = B7SCMUITests

    func window(_ dir: URL, open file: String? = nil) async throws -> WorkspaceWindowController {
        try await Base().window(dir, open: file)
    }

    func pump(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func shot(_ wc: WorkspaceWindowController, _ name: String) { Base().shot(wc, "f14-" + name) }
    func shot(_ v: NSView, _ name: String) {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build-ide/b7-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        v.layoutSubtreeIfNeeded()
        guard v.bounds.width > 0, v.bounds.height > 0, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("mac-f14-\(name).png"))
    }

    // MARK: Item 2: breakpoints

    /// A double click on a breakpoint marker opens the editor with the
    /// breakpoint still enabled: the first press toggled it, the second
    /// puts it back.
    @Test func doubleClickOnAMarkerKeepsItEnabled() async throws {
        let dir = try Base.repository("bpdouble", files: ["Sources/App/main.swift": "let a = 1\nlet b = 2\nprint(a + b)\n"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try await window(dir, open: "Sources/App/main.swift")
        let e = wc.editor
        let g = e.gutter
        let file = dir.appendingPathComponent("Sources/App/main.swift").path
        g.onClick?(2)   // a breakpoint on line 2
        pump()
        #expect(wc.session.breakpoints.breakpoint(file: file, line: 2)?.isEnabled == true)
        let row = try #require(g.visibleLines().first { $0.line == 2 }?.rect)
        let p = g.convert(NSPoint(x: g.breakpointRect(rowRect: row).midX, y: row.midY), to: nil)
        let window = try #require(g.window)
        func event(_ type: NSEvent.EventType, _ count: Int, _ n: Int) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: n, clickCount: count, pressure: 1))
        }
        var edited: [Int] = []
        let edit = g.onEdit
        g.onEdit = { edited.append($0) }   // (the popover itself: B7DebugBkptUITests)
        // The first press: its tracking loop takes the mouse-up from the queue.
        NSApp.postEvent(try event(.leftMouseUp, 1, 2), atStart: false)
        g.mouseDown(with: try event(.leftMouseDown, 1, 1))
        pump()
        #expect(wc.session.breakpoints.breakpoint(file: file, line: 2)?.isEnabled == false, "a single click disables it")
        // The second press of the double click: back on, then the editor.
        g.mouseDown(with: try event(.leftMouseDown, 2, 3))
        pump()
        #expect(edited == [2])
        #expect(wc.session.breakpoints.breakpoint(file: file, line: 2)?.isEnabled == true, "not toggled off")
        g.onEdit = edit
    }

    /// The editor's Condition field completes names like the source editor.
    @Test func conditionFieldCompletes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-f14-cond-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("main.swift").path
        try "let counter = 1\nprint(counter)\n".write(toFile: file, atomically: true, encoding: .utf8)
        var store = BreakpointStore()
        store.toggleExistence(file: file, line: 2)
        let bp = try #require(store.breakpoint(file: file, line: 2))
        let c = BreakpointEditorController(breakpoint: bp)
        c.frameVariables = ["count"]
        _ = c.view
        c.conditionField.stringValue = "cou"
        c.conditionTyped()
        #expect(!c.completionList.isHidden && c.completionList.names == ["count", "counter"])
        c.view.layoutSubtreeIfNeeded()
        // Under the field, as wide.
        let field = c.conditionField.convert(c.conditionField.bounds, to: c.view)
        #expect(abs(c.completionList.frame.width - field.width) < 0.5 && c.completionList.frame.maxY <= field.minY)
        shot(c.view, "condition-completion")
        let tv = NSTextView()
        #expect(c.control(c.conditionField, textView: tv, doCommandBy: #selector(NSResponder.moveDown(_:))))
        #expect(c.completionList.selected == 1)
        #expect(c.control(c.conditionField, textView: tv, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(c.conditionField.stringValue == "counter" && c.completionList.isHidden && c.breakpoint.condition == "counter")
        // Without the list, Return is the field's own.
        #expect(!c.control(c.conditionField, textView: tv, doCommandBy: #selector(NSResponder.insertNewline(_:))))
    }

    // MARK: Item 3: the Debug navigator

    /// Every thread with its frames; a run of left-out frames is one "…" row.
    @Test func everyThreadListsItsFrames() {
        func frame(_ id: Int, _ name: String, _ file: String?) -> StackFrame {
            var j: [String: JSON] = ["id": .number(Double(id)), "name": .string(name), "line": 1]
            if let file { j["source"] = ["path": .string(file)] }
            return StackFrame(.object(j))
        }
        func thread(_ id: Int) -> DebugThread { DebugThread(.object(["id": .number(Double(id)), "name": .string("Thread \(id)")])) }
        let stopped = [frame(9, "main", "/p/main.swift"), frame(10, "start_thread", nil), frame(11, "__clone3", nil)]
        let other = [frame(200, "__psynch_cvwait", nil), frame(201, "_pthread_cond_wait", nil)]
        let tree = DebugNavigatorRows.debugTree(process: nil, threads: [thread(1), thread(2)], stoppedThread: 1, frames: stopped,
                                                threadStacks: [2: other], byQueue: false)
        #expect(tree.count == 2 && tree.allSatisfy { !$0.children.isEmpty })
        #expect(tree[0].children.map(\.title) == ["0 main", "…", "2 __clone3"])
        #expect(tree[0].children[1].rowHeight == 22 && !tree[0].children[1].isSeparator)
        #expect(tree[1].children.map(\.title) == ["0 __psynch_cvwait", "1 _pthread_cond_wait"])
        #expect(tree[1].children.compactMap(\.frameID) == [200, 201])
    }

    // MARK: Item 4: commit mode

    /// The commit view's cards are side by side (old left, new right, the
    /// bands between), with no "@@" text; the data is read from the command.
    @Test func commitCardsAreSideBySide() async throws {
        let dir = try Base.repository("f14commit")
        defer { try? FileManager.default.removeItem(at: dir) }
        try "let greeting = \"Hi\"\nprint(greeting)\nlet added = 2\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        // (Reduce Motion as the other commit-mode suites set it: the
        // setting is shared by suites that run at the same time.)
        SourceControlCoordinator.entranceReducesMotion = true
        defer { SourceControlCoordinator.entranceReducesMotion = nil }
        let wc = try await window(dir)
        let c = try #require(wc.sourceControl.enterCommitMode())
        // The read started with the command (not at the navigator step,
        // +393 ms) and was handed to the commit view when it was made.
        #expect(wc.sourceControl.commitPrefetch == nil)
        await wc.sourceControl.idle()
        await c.idle()
        #expect(c.loadedFromCommand)
        pump()
        let card = try #require(c.cards.first)
        let old = try #require(card.oldBody)
        let new = card.body.string, left = old.string
        #expect(!new.contains("@@") && !left.contains("@@"))
        #expect(left.contains("greeting = \"Hello\"") && !left.contains("let added"))
        #expect(new.contains("greeting = \"Hi\"") && new.contains("let added"))
        #expect(card.bands?.bands.isEmpty == false)
        // The changed rows are tinted across each side's width.
        #expect((old as? SideBySideTextView)?.tintedRows == [0] && (card.body as? SideBySideTextView)?.tintedRows == [0, 2])
        card.layoutSubtreeIfNeeded()
        #expect(old.frame.maxX <= (card.bands?.frame.minX ?? 0) + 0.5 && (card.bands?.frame.maxX ?? 0) <= card.body.frame.minX + 0.5)
        // As wide as the window's pixel grid allows: Auto Layout puts each
        // edge on a whole device pixel, so when the width left for the two
        // sides is an odd number of pixels one side gets the extra one. On
        // a 1x display (the hosted CI runners) that pixel is a whole point,
        // which `< 1` rejected (B7-CI-FLAKES).
        let pixel = 1 / (card.window?.backingScaleFactor ?? 2)
        #expect(abs(old.frame.width - card.body.frame.width) <= pixel + 0.001, "old \(old.frame.width), new \(card.body.frame.width), pixel \(pixel)")
        shot(wc, "commit-side-by-side")
    }

    // MARK: Item 5: the Repositories navigator

    /// It opens collapsed, an option-click opens a whole subtree, and the
    /// open rows are kept in the workspace's user state.
    @Test func repositoriesOpenCollapsedAndRemember() async throws {
        let dir = try Base.repository("f14repos")
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try Base.git(dir, "branch", "feature/observe")
        _ = try Base.git(dir, "tag", "v1.0")
        let wc = try await window(dir)
        wc.showNavigator(1)
        wc.sourceControl.setMode(.repositories)
        await wc.sourceControl.idle()
        pump()
        let nav = wc.navigator
        #expect(nav.shownSourceControlKeys == ["repository"], "\(nav.shownSourceControlKeys)")
        // Option-click (recursive): every row under it opens.
        #expect(nav.setSourceControlRowExpanded(key: "repository", true, recursive: true))
        #expect(nav.shownSourceControlKeys.contains("branch:feature/observe") && nav.shownSourceControlKeys.contains("tag:v1.0"),
                "\(nav.shownSourceControlKeys)")
        let saved = Set(wc.userState.sourceControlExpandedRows ?? [])
        #expect(saved.contains("repository") && saved.contains("group:Branches") && saved.contains("group:Tags"))
        // A refresh keeps them; closing recursively closes the subtree.
        wc.sourceControl.scheduleRefresh()
        await wc.sourceControl.idle()
        pump()
        #expect(nav.shownSourceControlKeys.contains("tag:v1.0"))
        #expect(nav.setSourceControlRowExpanded(key: "repository", false, recursive: true))
        #expect(nav.shownSourceControlKeys == ["repository"] && (wc.userState.sourceControlExpandedRows ?? []).isEmpty)
        // The repository row's menu: the full set, with submenus.
        let menu = wc.sourceControl.rowMenuItems(forKey: "repository")
        #expect(menu.filter { !$0.isSeparatorItem }.count > 10)
        #expect(menu.first { $0.title == "Branches" }?.submenu?.items.isEmpty == false)
        #expect(menu.first { $0.title == "Remotes" }?.submenu?.items.contains { $0.title == "Add Remote…" } == true)
    }

    // MARK: Item 6: the History inspector

    @Test func historyRowsHaveABadgeAndWrap() {
        let commit = GitRepository.Commit(hash: "abcdef1234567890abcdef1234567890abcdef12", authorName: "Ada Lovelace", authorEmail: "ada@ycode.invalid",
                                          date: Date(), subject: String(repeating: "A long commit message that wraps ", count: 4), body: "",
                                          branches: [], tags: [], signature: "N")
        let row = HistoryInspectorRow(commit: commit, target: NSObject(), action: #selector(NSObject.description), tag: 0)
        row.frame = NSRect(x: 0, y: 0, width: 260, height: 100)
        row.layoutSubtreeIfNeeded()
        #expect(row.fittingSize.height >= 41)
        #expect(row.avatar.initials == "AL" && row.avatar.frame.width == 24)
        #expect(row.messageLabel.maximumNumberOfLines == HistoryInspectorLook.messageLineLimit && row.messageLabel.lineBreakMode == .byWordWrapping)
        shot(row, "history-row")
    }

    // MARK: Item 7: the change bar

    /// A click on a change bar opens a popover anchored to the bar and
    /// outlines the changed range while it is open.
    @Test func changeBarOpensAPopover() async throws {
        let dir = try Base.repository("f14bar")
        defer { try? FileManager.default.removeItem(at: dir) }
        try "let greeting = \"Hi\"\nprint(greeting)\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        let wc = try await window(dir, open: "Sources/App/main.swift")
        let e = wc.editor
        await e.sourceChangesIdle()
        let first = try #require(e.sourceChanges.first)
        let menu = try #require(wc.popUpChangeBarMenu(line: first.firstLine, in: e))
        #expect(menu.items.map(\.title) == ["Show Change", "Stage Change", "Discard Change"])
        let p = wc.changeBarPresentation
        #expect(p.isOpen)
        #expect(p.content?.buttons.map(\.title) == ["Show Change", "Stage Change", "Discard Change"])
        let outline = try #require(p.outline)
        let line = try #require(e.textView.lineRect(first.firstLine))
        #expect(outline.superview === e.textView && abs(outline.frame.minY - line.minY) < 0.5 && outline.frame.width > 100)
        // Anchored to the bar (in the gutter's change column).
        #expect(p.anchor.minX < e.gutter.leftInset && p.anchor.height >= 6)
        shot(wc, "change-bar-popover")
        p.close()
        #expect(!p.isOpen && outline.superview == nil)
    }
}
