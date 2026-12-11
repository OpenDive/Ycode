// The live proof (docs/beta7/b7-simagent.md §6): on a running Ycode
// simulator device, open Settings, find an element by its label, tap it,
// type into the search field and check the result — once through `ycrun ui`
// and once through `ycrun mcp` with a small MCP client — timing every call.
//
// Runs only with YCODE_SIMAGENT_LIVE=1 on the simulator host:
//   YCODE_SIMAGENT_YCRUN   the ycrun to run (default: ycrun on the PATH)
//   YCODE_SIMAGENT_DEVICE  the device (default: booted)
//   YCODE_SIMAGENT_REPORT  a folder for the timings (JSON) and transcripts
// plus ycrun's own settings (YCODE_DATA, YCODE_SIM_LAUNCHER, YCODE_SIM_RUNTIME).

import Foundation
import Testing

private let live = ProcessInfo.processInfo.environment["YCODE_SIMAGENT_LIVE"] == "1"

/// One call and how long it took.
struct LiveStep: Codable {
    var route: String
    var call: String
    var ok: Bool
    var milliseconds: Double
    var message: String
}

/// The script both routes follow: (what it does, ycrun ui arguments, MCP tool and arguments, must succeed).
var liveScript: [(String, [String], String, [String: Any])] { [
    ("open Settings", ["launch", "com.apple.Preferences"], "device_launch_app", ["bundleID": "com.apple.Preferences"]),
    ("the screen as text", ["snapshot"], "ui_snapshot", [:]),
    ("find General by its label", ["wait", "General", "--timeout", "30"], "ui_wait", ["target": "General", "timeout": 30]),
    ("tap General", ["tap", "General"], "ui_tap", ["target": "General"]),
    ("wait for About", ["wait", "About", "--timeout", "15"], "ui_wait", ["target": "About", "timeout": 15]),
    ("back to Settings", ["tap", "--role", "button", "--label", "Settings"], "ui_tap", ["role": "button", "target": "Settings"]),
    ("type into the search field", ["type", "Wallpaper", "--into", "--role", "searchField"], "ui_type",
     ["text": "Wallpaper", "role": "searchField"]),
    ("the field holds the text", ["expect", "--role", "searchField", "--exact", "Wallpaper"], "ui_expect",
     ["role": "searchField", "condition": "text", "text": "Wallpaper", "exact": true]),
    // The answer names the search: a result, or "No Results for …" while the device's search index is still being built.
    ("the search answers", ["wait", "--contains", "Wallpaper", "--timeout", "15"], "ui_wait", ["contains": "Wallpaper", "timeout": 15]),
] }

@Suite(.enabled(if: live, "set YCODE_SIMAGENT_LIVE=1 on a simulator host with a booted device"), .serialized)
struct SimAgentLiveTests {
    let env = ProcessInfo.processInfo.environment
    var ycrun: String { env["YCODE_SIMAGENT_YCRUN"] ?? "ycrun" }
    var device: String { env["YCODE_SIMAGENT_DEVICE"] ?? "booted" }

    func save(_ steps: [LiveStep], _ name: String, transcript: String) {
        guard let dir = env["YCODE_SIMAGENT_REPORT"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? e.encode(steps).write(to: URL(fileURLWithPath: dir + "/\(name).json"))
        try? Data(transcript.utf8).write(to: URL(fileURLWithPath: dir + "/\(name).txt"))
    }

    static func run(_ argv: [String]) -> (Int32, String, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = argv
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try? p.run()
        let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self))
    }

    @Test func settingsThroughYcrunUI() {
        var steps: [LiveStep] = []
        var transcript = ""
        for (what, args, _, _) in liveScript {
            let t0 = Date()
            let (status, out, err) = Self.run([ycrun, "ui", "--device", device] + args)
            let ms = Date().timeIntervalSince(t0) * 1000
            let first = (out.split(separator: "\n").first.map(String.init) ?? err).trimmingCharacters(in: .whitespaces)
            steps.append(LiveStep(route: "ycrun ui", call: (["ycrun", "ui"] + args).joined(separator: " "), ok: status == 0, milliseconds: ms, message: first))
            transcript += "$ ycrun ui \(args.joined(separator: " "))   [\(Int(ms)) ms, exit \(status)]\n\(out)\(err)\n"
            #expect(status == 0, "\(what): \(err)\(out.prefix(400))")
            if status != 0 { break }
        }
        save(steps, "ycrun-ui", transcript: transcript)
    }

    @Test func settingsThroughMCP() throws {
        let client = try MCPTestClient(argv: [ycrun, "mcp", "--device", device])
        defer { client.close() }
        var steps: [LiveStep] = []
        var transcript = ""
        let t0 = Date()
        let initialize = try client.request("initialize", ["protocolVersion": "2025-06-18", "capabilities": [String: Any](),
                                                           "clientInfo": ["name": "ycode-simagent-test", "version": "1"]])
        steps.append(LiveStep(route: "mcp", call: "initialize", ok: initialize["result"] != nil, milliseconds: Date().timeIntervalSince(t0) * 1000, message: ""))
        try client.notify("notifications/initialized")
        let t1 = Date()
        let tools = ((try client.request("tools/list", [:])["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
        steps.append(LiveStep(route: "mcp", call: "tools/list", ok: !tools.isEmpty, milliseconds: Date().timeIntervalSince(t1) * 1000,
                              message: "\(tools.count) tools"))
        #expect(tools.count >= 15)
        for (what, _, tool, args) in liveScript {
            let t = Date()
            let reply = try client.request("tools/call", ["name": tool, "arguments": args])
            let ms = Date().timeIntervalSince(t) * 1000
            let result = reply["result"] as? [String: Any] ?? [:]
            let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "\(reply)"
            let ok = result["isError"] as? Bool == false
            steps.append(LiveStep(route: "mcp", call: tool, ok: ok, milliseconds: ms, message: String(text.split(separator: "\n").first ?? "")))
            transcript += "→ \(tool) \(args)   [\(Int(ms)) ms]\n\(text)\n\n"
            #expect(ok, "\(what): \(text.prefix(400))")
            if !ok { break }
        }
        save(steps, "mcp", transcript: transcript)
    }
}

/// A minimal MCP client over stdio: newline-delimited JSON-RPC to a child process.
final class MCPTestClient {
    let process = Process()
    let input = Pipe(), output = Pipe()
    var buffer = Data()
    var nextID = 1

    init(argv: [String]) throws {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = argv
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.standardError
        try process.run()
    }

    func send(_ o: [String: Any]) throws {
        var d = try JSONSerialization.data(withJSONObject: o)
        d.append(0x0A)
        input.fileHandleForWriting.write(d)
    }

    func notify(_ method: String) throws { try send(["jsonrpc": "2.0", "method": method]) }

    func readLine() -> Data? {
        while true {
            if let i = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<i]
                buffer.removeSubrange(buffer.startIndex...i)
                return Data(line)
            }
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { return nil }
            buffer.append(chunk)
        }
    }

    func request(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        let id = nextID
        nextID += 1
        try send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        while let line = readLine() {
            guard let o = try JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if (o["id"] as? Int) == id { return o }
        }
        throw MCPTestError(message: "the server closed its output")
    }

    func close() {
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
    }
}

struct MCPTestError: Error { var message: String }
