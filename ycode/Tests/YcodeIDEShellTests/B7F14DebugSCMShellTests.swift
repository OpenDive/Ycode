import Foundation
import Testing
import YcodeBuild
@testable import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// An adapter with four threads, each with its own stack: thread 1 stops
/// in `main` (a user frame); the others are in system code.
final class FourStacksAdapter: DAPTransport, @unchecked Sendable {
    let file: String
    private var receiving: (@Sendable (Data?) -> Void)?
    private var decoder = DAPFraming.Decoder()
    private let lock = NSRecursiveLock()
    private var seq = 5000

    init(file: String) { self.file = file }

    func start(receiving: @escaping @Sendable (Data?) -> Void) throws { self.receiving = receiving }

    private func emit(_ msg: [String: JSON]) {
        seq += 1
        var m = msg
        m["seq"] = .number(Double(seq))
        receiving?(DAPFraming.frame(JSON.object(m).encoded()))
    }

    func send(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        for raw in decoder.append(data) {
            guard let req = try? JSON.decode(raw), req["type"]?.string == "request", let cmd = req["command"]?.string else { continue }
            let args = req["arguments"] ?? .null
            var body: JSON = [:]
            var after: [(String, JSON)] = []
            switch cmd {
            case "initialize": after = [("initialized", [:])]
            case "launch": after = [("process", ["systemProcessId": 4250])]
            case "setBreakpoints":
                let list = args["breakpoints"]?.array ?? []
                body = ["breakpoints": .array(list.enumerated().map { ["id": .number(Double($0.offset + 1)), "verified": true, "line": $0.element["line"] ?? 0] })]
            case "configurationDone": after = [("stopped", ["reason": "breakpoint", "threadId": 1, "hitBreakpointIds": [1]])]
            case "threads":
                body = ["threads": .array((1...4).map { ["id": .number(Double($0)), "name": .string("Thread \($0)")] })]
            case "stackTrace":
                let t = args["threadId"]?.int ?? 1
                if t == 1 {
                    body = ["stackFrames": [["id": 9, "name": "main", "line": 2, "column": 1, "source": ["path": .string(file)]],
                                            ["id": 10, "name": "start_thread", "line": 0, "column": 0],
                                            ["id": 11, "name": "__clone3", "line": 0, "column": 0]]]
                } else {
                    body = ["stackFrames": .array((0..<3).map { k in
                        ["id": .number(Double(t * 100 + k)), "name": .string(["__psynch_cvwait", "_pthread_cond_wait", "thread_start"][k]),
                         "line": 0, "column": 0]
                    })]
                }
            case "scopes": body = ["scopes": [["name": "Locals", "variablesReference": 5, "expensive": false]]]
            case "variables": body = ["variables": [["name": "count", "value": "2", "type": "Int", "variablesReference": 0]]]
            case "disconnect": after = [("terminated", [:])]
            default: break
            }
            emit(["type": "response", "request_seq": req["seq"]!, "command": .string(cmd), "success": true, "body": body])
            for (event, b) in after { emit(["type": "event", "event": .string(event), "body": b]) }
        }
    }

    func close() { receiving?(nil) }
}

/// B7-F14 on the Linux IDE's model (`docs/beta7/b7-f14-debugscm.md`).
@MainActor
@Suite(.serialized) struct B7F14DebugSCMShellTests {
    func model(_ g: GitPackage) async throws -> WorkspaceShellModel {
        let m = try WorkspaceShellModel(url: g.url, engine: ScriptedEngine(lines: [], issues: []))
        await m.sourceControl.idle()
        return m
    }

    func wait(_ what: String, _ timeout: Double = 10, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !done(), Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        #expect(done(), "timed out waiting for \(what)")
    }

    // MARK: Item 3: the Debug navigator

    /// Every thread of the paused process is listed with its frames, not
    /// only the stopped one; a run of system frames is one "…" row.
    @Test func everyThreadListsItsFrames() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        let main = pkg.path("Sources/Demo/main.swift")
        m.debug.gutterClick(file: main, line: 2)
        await m.session.debug(program: pkg.path(".build/debug/Demo"), adapter: FourStacksAdapter(file: main))
        await wait("the stop and the other stacks") { m.debug.isPaused && m.debug.threadStacks.count == 4 }
        let rows = m.debug.debugRows
        let threads = rows.filter { $0.kind == .thread }
        #expect(threads.count == 4 && threads.allSatisfy { $0.isExpandable && $0.isExpanded }, "\(threads.map(\.title))")
        let frames = rows.filter { $0.kind == .frame }.map(\.title)
        #expect(frames.contains("0 main") && frames.filter { $0 == "0 __psynch_cvwait" }.count == 3, "\(frames)")
        // The stopped thread: main, "…" for start_thread, then the last frame.
        let elided = rows.filter { $0.kind == .separator }
        #expect(elided.first?.title == "…" && elided.allSatisfy { $0.height == DebugNavigatorLayout.frameRowHeight })
        // A frame of another thread selects that thread.
        await m.session.selectFrame(301)
        await wait("thread 3") { m.debug.stoppedThread == 3 }
        #expect(m.debug.selectedFrameID == 301)
        m.perform(.stop)
        await wait("the end") { !m.debug.isDebugging }
    }

    // MARK: Item 2: the Condition field's completion

    @Test func conditionFieldCompletes() throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        let d = m.debug
        let main = pkg.path("Sources/Demo/main.swift")
        try "let counter = 1\nprint(counter)\n".write(toFile: main, atomically: true, encoding: .utf8)
        d.gutterClick(file: main, line: 2)
        d.editBreakpoint(file: main, line: 2, anchor: CGRect(x: 40, y: 16, width: 2, height: 16))
        d.editorCondition = "cou"
        #expect(d.conditionCompletion.isShown && d.conditionCompletion.visible.first == "counter")
        #expect(d.acceptConditionCompletion())
        #expect(d.editorCondition == "counter" && !d.conditionCompletion.isShown)
        d.editorCondition = "counter > 1 && tr"
        #expect(d.conditionCompletion.visible == ["true"])
        #expect(d.closeConditionCompletion() && !d.conditionCompletion.isShown)
        #expect(!d.closeConditionCompletion(), "Escape again closes the editor")
    }

    // MARK: Item 5: the Repositories navigator

    /// It opens collapsed; an option-click opens or closes a subtree; the
    /// open rows are reported for the workspace's user data.
    @Test func repositoriesOpenCollapsedAndRemember() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        try GitPackage.git(g.url, ["branch", "feature/observe"])
        try GitPackage.git(g.url, ["tag", "v1.0"])
        let m = try await model(g)
        let scm = m.sourceControl
        scm.mode = .repositories
        #expect(scm.rows.map(\.id) == ["repository"] && scm.rows[0].isExpandable && !scm.rows[0].isExpanded)
        var saved: Set<String>?
        scm.onRepositoriesExpansionChange = { saved = $0 }
        scm.setExpanded("repository", true)
        #expect(scm.rows.map(\.id) == ["repository", "group:Branches", "group:Recents", "group:Tags", "group:Stashes", "group:Remotes"])
        #expect(saved == ["repository"])
        // Option-click: the subtree.
        scm.setExpanded("group:Branches", true, recursive: true)
        #expect(scm.rows.contains { $0.id == "branch:feature/observe" }, "\(scm.rows.map(\.id))")
        scm.setExpanded("repository", false, recursive: true)
        #expect(scm.rows.map(\.id) == ["repository"] && saved?.isEmpty == true)
        scm.setExpanded("repository", true, recursive: true)
        #expect(scm.rows.contains { $0.id == "tag:v1.0" } && scm.rows.contains { $0.id == "branch:feature/observe" })
        // The Changes tree keeps its own state.
        scm.mode = .changes
        #expect(scm.collapsed == RepositoriesViewStyle.initiallyCollapsed)
        // The repository row's menu: the full set, with submenus.
        let menu = scm.menu(for: "repository")
        #expect(menu.contains { $0.title == "Branches" && $0.submenu?.isEmpty == false })
        #expect(menu.filter { !$0.isSeparator }.count > 10)
    }

    // MARK: Item 7: the change bar

    @Test func changeBarOpensAPopoverWithTheRangeOutlined() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        let m = try await model(g)
        let path = g.url.appendingPathComponent("README.md").path
        try "changed\n".write(toFile: path, atomically: true, encoding: .utf8)
        m.sourceControl.refresh()
        await m.sourceControl.idle()
        m.open(path)
        await wait("the change bars") { !m.sourceControl.changeRegions.isEmpty && m.sourceControl.changeRegionsPath == path }
        let first = try #require(m.sourceControl.changeRegions.first)
        #expect(m.changeBarPopoverRegion == nil)
        #expect(m.openChangeBarMenu(line: first.firstLine))
        #expect(m.codeReview.isChangeBarPopoverOpen && m.changeBarPopoverRegion == first)
        m.closeChangeBarPopover()
        #expect(m.changeBarPopoverRegion == nil)
        #expect(m.openChangeBarMenu(line: first.firstLine))
        m.performChangeBarAction(.stage, line: first.firstLine)
        #expect(!m.codeReview.isChangeBarPopoverOpen, "a command closes it")
    }

    // MARK: Item 4: commit mode's cards

    /// The cards are read from the command on, before the commit view's
    /// header step (+668 ms), so they are in when the view is.
    @Test func commitModeReadsTheCardsFromTheCommand() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        try "changed\n".write(to: g.url.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let m = try await model(g)
        let scm = m.sourceControl
        scm.refresh()
        await scm.idle()
        scm.reduceMotion = false
        scm.enterCommitMode()
        #expect(!scm.isInCommitMode && scm.cardsReadByEntrance, "read before the view")
        await wait("the entrance") { scm.entranceLog.count == 3 }
        await scm.idle()
        #expect(scm.isInCommitMode)
        #expect(scm.cards.map { ($0.path as NSString).lastPathComponent } == ["README.md"])
        #expect(!scm.cardsReadByEntrance)
    }

    /// The cards' diffs come from one git pass; the same hunks as one file
    /// at a time.
    @Test func batchDiffsMatchPerFileDiffs() async throws {
        let g = try GitPackage()
        defer { g.remove() }
        try "changed\n".write(to: g.url.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "new\nfile\n".write(to: g.url.appendingPathComponent("New.txt"), atomically: true, encoding: .utf8)
        let repo = try #require(GitRepository(containing: g.url))
        let paths = try repo.changes().map(\.path)
        #expect(paths.count == 2)
        let batch = repo.diffs(of: paths, scope: .all)
        for p in paths {
            let one = repo.diff(of: p, scope: .all)
            #expect(UnifiedDiffLines.parse(batch[p] ?? "") == UnifiedDiffLines.parse(one), "\(p)")
        }
    }
}
