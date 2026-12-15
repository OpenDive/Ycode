import Foundation
import Testing
import YcodeBuild
@testable import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// As lldb-dap: `configurationDone` keeps the launch-time thread list (one
/// thread) for the next `threads` request; later ones get the six threads
/// a SwiftUI app has at a breakpoint in its `body` (B7-F15, item 1).
final class ShellLaunchBaselineAdapter: DAPTransport, @unchecked Sendable {
    let file: String
    private var receiving: (@Sendable (Data?) -> Void)?
    private var decoder = DAPFraming.Decoder()
    private let lock = NSRecursiveLock()
    private var seq = 7000
    private var baseline: [JSON]?

    init(file: String) { self.file = file }
    func start(receiving: @escaping @Sendable (Data?) -> Void) throws { self.receiving = receiving }
    func close() { receiving?(nil) }

    private func emit(_ m: [String: JSON]) {
        seq += 1
        var m = m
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
            case "launch": after = [("process", ["systemProcessId": 4251])]
            case "setBreakpoints":
                body = ["breakpoints": .array((args["breakpoints"]?.array ?? []).map { ["id": 1, "verified": true, "line": $0["line"] ?? 0] })]
            case "configurationDone":
                baseline = [["id": 1, "name": "Thread 1"]]
                after = [("stopped", ["reason": "breakpoint", "threadId": 1, "hitBreakpointIds": [1]])]
            case "threads":
                let names = ["Thread 1 queue = com.apple.main-thread", "Thread 2", "Thread 3", "Thread 4", "Thread 5",
                             "Thread 6 name = com.apple.NSEventThread"]
                body = ["threads": .array(baseline ?? names.enumerated().map { ["id": .number(Double($0.offset + 1)), "name": .string($0.element)] })]
                baseline = nil
            case "stackTrace":
                let t = args["threadId"]?.int ?? 1
                body = t == 1
                    ? ["stackFrames": [["id": 9, "name": "ParityApp.body.getter", "line": 2, "column": 1, "source": ["path": .string(file)]],
                                       ["id": 10, "name": "main", "line": 0, "column": 0]]]
                    : ["stackFrames": [["id": .number(Double(t * 100)), "name": "__workq_kernreturn", "line": 0, "column": 0]]]
            case "scopes": body = ["scopes": [["name": "Locals", "variablesReference": 5, "expensive": false]]]
            case "variables": body = ["variables": [["name": "count", "value": "2", "type": "Int", "variablesReference": 0]]]
            case "next": after = [("stopped", ["reason": "step", "threadId": 1])]   // a step stops again
            case "disconnect": after = [("terminated", [:])]
            default: break
            }
            emit(["type": "response", "request_seq": req["seq"]!, "command": .string(cmd), "success": true, "body": body])
            for (event, b) in after { emit(["type": "event", "event": .string(event), "body": b]) }
        }
    }
}

/// B7-F15 on the Linux IDE's model (`docs/beta7/b7-f15-debugscm.md`).
@MainActor
@Suite(.serialized) struct B7F15DebugSCMShellTests {
    func wait(_ what: String, _ timeout: Double = 10, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !done(), Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        #expect(done(), "timed out waiting for \(what)")
    }

    /// Item 1: the first stop lists every thread at once, not lldb-dap's
    /// launch-time list.
    @Test func theFirstStopListsEveryThread() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        let main = pkg.path("Sources/Demo/main.swift")
        m.debug.gutterClick(file: main, line: 2)
        var first: Int?
        m.session.observe { change in
            if change == .debugState, first == nil, m.session.stoppedThread != nil, !m.session.threads.isEmpty { first = m.session.threads.count }
        }
        await m.session.debug(program: pkg.path(".build/debug/Demo"), adapter: ShellLaunchBaselineAdapter(file: main))
        await wait("the stop and every stack") { m.debug.isPaused && m.debug.threadStacks.count == 6 }
        #expect(first == 6, "the first stop showed \(String(describing: first)) threads")
        let threads = m.debug.debugRows.filter { $0.kind == .thread }.map(\.title)
        #expect(threads.count == 6 && threads.last?.hasSuffix("com.apple.NSEventThread") == true, "\(threads)")
        m.perform(.stop)
        await wait("the end") { !m.debug.isDebugging }
    }

    /// Item 4: the Condition field offers the variables of a stop that
    /// came after the editor opened (the list was built once, with the
    /// variables of the moment).
    @Test func conditionCompletesTheVariablesOfALaterStop() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        let main = pkg.path("Sources/Demo/main.swift")
        m.debug.gutterClick(file: main, line: 2)
        m.debug.editBreakpoint(file: main, line: 2, anchor: nil)
        m.debug.editorCondition = "Gre"
        #expect(m.debug.conditionCompletion.visible == ["Greeting"], "the file's names before a stop")
        m.debug.editorCondition = ""
        await m.session.debug(program: pkg.path(".build/debug/Demo"), adapter: ShellLaunchBaselineAdapter(file: main))
        await wait("the stop's variables") { m.session.variables.contains { $0.name == "count" } }
        #expect(m.debug.breakpointEditor != nil)
        m.debug.editorCondition = "cou"
        #expect(m.debug.conditionCompletion.visible.first == "count", "\(m.debug.conditionCompletion.visible)")
        m.perform(.stop)
        await wait("the end") { !m.debug.isDebugging }
    }

    /// Owner decision (specs/ide/workflows-observed.md, "Debug navigator"):
    /// every thread starts expanded; a collapsed one stays collapsed across
    /// a step.
    @Test func threadsStartExpandedAndACollapseSurvivesAStep() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        let main = pkg.path("Sources/Demo/main.swift")
        m.debug.gutterClick(file: main, line: 2)
        await m.session.debug(program: pkg.path(".build/debug/Demo"), adapter: ShellLaunchBaselineAdapter(file: main))
        await wait("the stop and every stack") { m.debug.isPaused && m.debug.threadStacks.count == 6 }
        func expanded() -> [String: Bool] {
            Dictionary(uniqueKeysWithValues: m.debug.debugRows.filter { $0.kind == .thread && $0.id.hasPrefix("thread:") }.map { ($0.id, $0.isExpanded) })
        }
        #expect(expanded().count == 6 && expanded().values.allSatisfy { $0 }, "\(expanded())")
        m.debug.setDebugRowExpanded("thread:3", false)
        let stops = m.session.stopCount
        await m.session.step("over")
        await wait("the next stop") { m.session.stopCount > stops && m.debug.isPaused && m.debug.threadStacks.count == 6 }
        let e = expanded()
        #expect(e["thread:3"] == false && e.filter { $0.key != "thread:3" }.values.allSatisfy { $0 }, "\(e)")
        m.perform(.stop)
        await wait("the end") { !m.debug.isDebugging }
        #expect(!m.debug.collapsedDebugRows.contains("thread:3"), "a new session starts expanded")
    }
}
