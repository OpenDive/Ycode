import Foundation
import Testing
@testable import YcodeDebug
@testable import YcodeIDECore

/// An adapter that answers as lldb-dap 21 does around a launch or attach
/// (llvm-project `lldb/tools/lldb-dap/Handler`, Apache-2.0): at
/// `configurationDone` it keeps the process's thread list as a baseline and
/// resumes the process without a stop event; `threads` returns the baseline
/// once, and while the process runs it fails ("not stopped"); `pause` stops
/// the process whatever thread it names, then sends a `stopped` event.
private final class RunningAfterConfigurationAdapter: DAPTransport, @unchecked Sendable {
    private var receiving: (@Sendable (Data?) -> Void)?
    private var decoder = DAPFraming.Decoder()
    private let lock = NSRecursiveLock()
    private var seq = 4000
    private var baseline: [JSON]?
    private var running = false
    private var log: [String] = []

    var commands: [String] { lock.withLock { log } }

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
            log.append(cmd)
            var body: JSON = [:]
            var success = true
            var after: [(String, JSON)] = []
            let thread: JSON = ["id": 7, "name": "Thread 1 queue = com.apple.main-thread"]
            switch cmd {
            case "initialize": after = [("initialized", [:])]
            case "configurationDone":
                baseline = [thread]
                running = true   // resumed, and no event says so
            case "threads":
                if let b = baseline {
                    body = ["threads": .array(b)]
                    baseline = nil
                } else if running {
                    success = false
                    body = ["error": ["id": 1, "format": "not stopped"]]
                } else {
                    body = ["threads": [thread]]
                }
            case "pause":
                running = false
                after = [("stopped", ["reason": "pause", "threadId": 7])]
            case "stackTrace": body = ["stackFrames": [["id": 700, "name": "main", "line": 0, "column": 0]]]
            case "scopes": body = ["scopes": []]
            case "disconnect": after = [("terminated", [:])]
            default: break
            }
            var response: [String: JSON] = ["type": "response", "request_seq": req["seq"]!, "command": .string(cmd), "success": .bool(success), "body": body]
            if !success { response["message"] = "not stopped" }
            emit(response)
            for (event, b) in after { emit(["type": "event", "event": .string(event), "body": b]) }
        }
    }
}

/// Pause on a process that runs after its attach or launch (B7-CI-FLAKES):
/// lldb-dap has no thread list to give while the process runs, so Pause
/// names the thread the session kept from the baseline.
@MainActor
@Suite struct DebugPauseRunningTests {
    @Test func pauseStopsAProcessResumedAfterItsAttach() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-pause-running-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"P\")\n"
            .write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        let session = WorkspaceSession(model: try WorkspaceModel(url: dir))
        let adapter = RunningAfterConfigurationAdapter()
        await session.attach(to: "77", adapter: adapter)
        // The baseline was read after configurationDone; nothing stopped.
        #expect(await waitUntil(10) { adapter.commands.contains("configurationDone") && adapter.commands.filter { $0 == "threads" }.count == 1 })
        #expect(session.stoppedThread == nil)
        await session.continueOrPause()
        #expect(adapter.commands.contains("pause"), "Pause sent nothing: \(adapter.commands)")
        #expect(await waitUntil(10) { session.stoppedThread == 7 }, "\(adapter.commands)")
        session.stop()
        #expect(await waitUntil(10) { session.debugClient == nil })
    }
}
