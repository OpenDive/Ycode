import Foundation
import Testing
import YcodeBuild
@testable import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// An adapter that answers `threads` the way lldb-dap does right after the
/// first stop: the launch-time list (one thread) until the stopped
/// thread's stack has been asked for, then the four threads.
final class LateThreadsAdapter: DAPTransport, @unchecked Sendable {
    let file: String
    private var receiving: (@Sendable (Data?) -> Void)?
    private var decoder = DAPFraming.Decoder()
    private let lock = NSRecursiveLock()
    private var seq = 3000
    private var stackAsked = false
    private(set) var commands: [String] = []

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
            commands.append(cmd)
            var body: JSON = [:]
            var after: [(String, JSON)] = []
            switch cmd {
            case "initialize": after = [("initialized", [:])]
            case "launch": after = [("process", ["systemProcessId": 4243])]
            case "setBreakpoints":
                let list = args["breakpoints"]?.array ?? []
                body = ["breakpoints": .array(list.enumerated().map { ["id": .number(Double($0.offset + 1)), "verified": true, "line": $0.element["line"] ?? 0] })]
            case "configurationDone": after = [("stopped", ["reason": "breakpoint", "threadId": 1, "hitBreakpointIds": [1]])]
            case "threads":
                let all: [JSON] = (1...4).map { ["id": .number(Double($0)), "name": .string("Thread \($0)")] }
                body = ["threads": .array(stackAsked ? all : [all[0]])]
            case "stackTrace":
                stackAsked = true
                body = ["stackFrames": [["id": 9, "name": "main", "line": 2, "column": 1, "source": ["path": .string(file)]],
                                        ["id": 10, "name": "start_thread", "line": 0, "column": 0],
                                        ["id": 11, "name": "__clone3", "line": 0, "column": 0]]]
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

/// The Linux IDE's breakpoint menu, edit popover and Debug navigator
/// (P-125, P-126, P-128).
@MainActor
@Suite(.serialized) struct ShellB7DebugBkptTests {
    func model(_ pkg: TempPackage) throws -> WorkspaceShellModel {
        try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
    }

    func wait(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
        #expect(condition(), "timed out waiting for \(what)")
    }

    // MARK: P-125

    @Test func rowAndGutterMenusRunTheSharedTable() throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let d = try model(pkg).debug
        let main = pkg.path("Sources/Demo/main.swift")
        d.gutterClick(file: main, line: 1)
        d.gutterClick(file: main, line: 2)
        let row = try #require(d.breakpointRows.first { $0.location?.line == 2 })
        let ref = try #require(d.breakpointRef(row: row.id))
        #expect(ref == .line(file: main, line: 2))
        let menu = d.breakpointMenu(for: [ref])
        #expect(menu.map(\.title) == ["Edit Breakpoint…", "Disable Breakpoint", "Disable Other Breakpoints", "Disable Breakpoint Location",
                                      "Delete Breakpoint", "Delete Disabled Breakpoints", "Share Breakpoint", "Move Breakpoint To",
                                      "Breakpoints Navigator Help"])
        #expect(menu.first { $0.command == .moveTo }?.submenu.map(\.title) == ["User", "Demo"])
        #expect(menu.first { $0.command == .moveTo }?.submenu.map(\.glyph) == [.user, .project])
        // The gutter's own menu (§8).
        #expect(d.gutterBreakpointMenu(for: [ref]).map(\.title) == ["Edit Breakpoint…", "Disable Breakpoint", "Disable Other Breakpoints",
                                                                    "Delete Breakpoint", "Reveal in Breakpoints Navigator"])
        // Edit Breakpoint… from the row opens the popover at the row.
        d.performBreakpointMenu(.edit, refs: [ref], rowID: row.id)
        #expect(d.breakpointEditor?.target == .line(file: main, line: 2))
        d.closeBreakpointEditor()
        // From the gutter, at the arrow.
        let arrow = CGRect(x: 40, y: 16, width: 2, height: 16)
        d.performBreakpointMenu(.edit, refs: [ref], anchor: arrow)
        #expect(d.breakpointEditor?.anchor == arrow)
        d.closeBreakpointEditor()
        d.performBreakpointMenu(.disableOthers, refs: [ref])
        #expect(d.breakpoints.breakpoint(file: main, line: 1)?.isEnabled == false)
        #expect(d.breakpointMenu(for: [ref]).first { $0.command == .deleteDisabled }?.isEnabled == true)
        d.performBreakpointMenu(.share, refs: [ref])
        #expect(d.breakpoints.breakpoint(file: main, line: 2)?.isShared == true)
        #expect(d.breakpointMenu(for: [ref]).first { $0.command == .share }?.title == "Unshare Breakpoint")
        d.performBreakpointMenu(.deleteDisabled, refs: [ref])
        #expect(d.breakpoints.breakpoint(file: main, line: 1) == nil && d.breakpoints.breakpoint(file: main, line: 2) != nil)
        d.performBreakpointMenu(.delete, refs: [ref])
        #expect(d.breakpoints.all.isEmpty)
    }

    @Test func exceptionAndSymbolicRowsHaveTheMenu() throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let d = try model(pkg).debug
        #expect(d.isAddKindEnabled(.swiftError))
        d.add(.swiftError)
        // §8: the "+" menu's items are all enabled, always.
        #expect(d.isAddKindEnabled(.swiftError))
        d.add(.swiftError)
        #expect(d.breakpoints.exceptionFilters == ["swift_throw"])
        // §8: every kind is enabled; the last three add symbolic breakpoints on their hooks.
        #expect(d.isAddKindEnabled(.runtimeIssue) && d.isAddKindEnabled(.constraintError) && d.isAddKindEnabled(.testFailure))
        d.add(.testFailure)
        #expect(d.breakpoints.symbolic.map(\.name) == ["XCTFail"])
        d.add(.testFailure)
        #expect(d.breakpoints.symbolic.count == 1)
        d.performBreakpointMenu(.delete, refs: [.symbolic(index: 0)])
        let ref = try #require(d.breakpointRef(row: "exception:swift_throw"))
        d.performBreakpointMenu(.disable, refs: [ref])
        #expect(d.breakpoints.isEnabled(ref) == false && d.breakpoints.effectiveExceptionFilters.isEmpty)
        #expect(d.breakpointMenu(for: [ref])[1].title == "Enable Breakpoint")
        d.toggleBreakpointEnabled("exception:swift_throw")
        #expect(d.breakpoints.isEnabled(ref) == true)
        d.add(.symbolic)
        #expect(d.breakpointRef(row: "symbolic:0") == .symbolic(index: 0))
        d.performBreakpointMenu(.delete, refs: [.symbolic(index: 0)])
        #expect(d.breakpointEditor == nil && d.breakpoints.symbolic.isEmpty)
    }

    // MARK: P-126

    @Test func thePopoverHeaderNameAndStepper() throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try model(pkg)
        m.session.attachBreakpointFile(user: "tester")
        let d = m.debug
        let main = pkg.path("Sources/Demo/main.swift")
        d.gutterClick(file: main, line: 2)
        d.editBreakpoint(file: main, line: 2, anchor: CGRect(x: 40, y: 16, width: 2, height: 16))
        #expect(d.editorHeaderTitle == "Enable Breakpoint in main.swift:2")
        #expect(d.editorEnabled)
        d.editorEnabled = false
        #expect(d.breakpoints.breakpoint(file: main, line: 2)?.isEnabled == false)
        d.editorName = "loop_end"
        d.editorName = "loop end"   // refused: lldb's rule
        #expect(d.editorName == "loop_end")
        d.stepIgnoreCount(by: 1)
        d.stepIgnoreCount(by: 1)
        d.stepIgnoreCount(by: -5)
        #expect(d.editorIgnoreCount == "0")
        d.stepIgnoreCount(by: 3)
        #expect(d.breakpoints.breakpoint(file: main, line: 2)?.ignoreCount == 3)
        // The name is kept with the breakpoint (ycode-breakpoints.json).
        let reread = BreakpointPersistence(container: pkg.url, isPackage: true, user: "tester").load()
        #expect(reread.breakpoint(file: main, line: 2)?.name == "loop_end")
    }

    // MARK: P-128

    @Test func allThreadsShowAtTheFirstPause() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try model(pkg)
        let main = pkg.path("Sources/Demo/main.swift")
        m.debug.gutterClick(file: main, line: 2)
        let adapter = LateThreadsAdapter(file: main)
        await m.session.debug(program: pkg.path(".build/debug/Demo"), adapter: adapter)
        await wait("the stop") { m.debug.isPaused && !m.debug.variables.isEmpty }
        let rows = m.debug.debugRows
        #expect(rows.filter { $0.kind == .thread }.count == 4)
        // The stack is asked for before the threads (B7-F15: but for the
        // launch-time list read right after configurationDone).
        let first = adapter.commands.firstIndex(of: "stackTrace")!
        #expect(adapter.commands[..<first].filter { $0 == "threads" }.count <= 1)
        #expect(adapter.commands[first...].contains("threads"))
        // Compressed: the user frame and the outermost frame; frame 0 selected
        // (the stopped thread's rows come first; B7-F14: the other threads
        // list theirs too once read).
        #expect(Array(rows.filter { $0.kind == .frame }.map(\.title).prefix(2)) == ["0 main", "2 __clone3"])
        // §8: 22-pt frames, the last frame dimmed; B7-F14: a left-out run
        // is one "…" row as tall as a frame.
        #expect(rows.filter { $0.kind == .frame }.allSatisfy { $0.height == 22 })
        #expect(rows.first { $0.kind == .separator }?.height == 22)
        #expect(rows.first { $0.title == "2 __clone3" }?.isDimmed == true && rows.first { $0.title == "0 main" }?.isDimmed == false)
        #expect(m.debug.debugSelection == rows.first { $0.title == "0 main" }?.id)
        // Gauge rows: 33 points (§8) with a sparkline, Energy Impact as text.
        let gauges = rows.filter { $0.kind == .gauge }
        #expect(gauges.count == 5 && gauges.allSatisfy { $0.height == 33 && $0.sparkline != nil })
        #expect(gauges.first { $0.title == "Energy Impact" }?.trailing != nil)
        // The gauge toggle and View Process by Queue.
        m.debug.showsGauges = false
        #expect(!m.debug.debugRows.contains { $0.kind == .gauge })
        m.debug.processView = .byQueue
        #expect(m.debug.debugRows.contains { $0.id.hasPrefix("queue:") })
        m.perform(.stop)
        await wait("the end") { !m.debug.isDebugging }
    }
}
