// The device side of Ycode's agent tools (docs/beta7/b7-simagent.md §3, §4):
// the host end of the UI agent's channel (AXAgentChannel), the device
// backend of the action driver (AXDriver: touches, keys and buttons go to
// the HID path the viewer's input takes), and the `agent …` commands of the
// control socket:
//
//   agent act <base64url JSON AXAction>   runs one action; the reply is
//                                         "ok <AXActionResult JSON>" (one line;
//                                         the result's "ok" says whether it held)
//   agent apps                            the apps whose agent is connected (JSON)
//   agent launch <bundle id> [<base64url URL>]   opens the app with the UI agent
//                                         inserted (relaunching it, with the run's launch
//                                         environment and application accessibility on),
//                                         waits for its agent
//   agent terminate <bundle id>           ends the app (ylaunch kill)
//   agent openurl <base64url URL>         the frontmost app opens the URL
//   agent push <bundle id> <base64url JSON payload>   a notification for the app
//   agent logs                            the device's log files (host paths, JSON)
//
// The library is staged into DEV/data/Library/Ycode/lib and inserted into the
// app ycode-simd launches (`DeviceLayout.stageUIAgent`); `YCODE_SIM_UI_AGENT=0`
// leaves it out.

#if os(Linux) && arch(arm64)
import Foundation
import YcodeDarwinKernel
import YcodeDisplayStream
import YcodeHostServices
import YcodeSimFeatures

extension DeviceLayout {
    var uiAgentHostPath: String { data + "/Library/Ycode/lib/" + AXAgentChannel.libraryName }
    /// ylaunch for `agent launch` on a device booted without an app (the
    /// run's own copy is staged only with --install-app or --launch).
    var uiAgentYlaunchHostPath: String { data + "/Library/Ycode/lib/ylaunch" }
    /// Where `agent launch` points the app's standard output and error (guest paths).
    static func uiAgentOutputGuestPath(_ bundleID: String, err: Bool) -> String {
        "/tmp/ycode-ui-" + bundleID.filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" } + (err ? ".err" : ".out")
    }

    /// Stages the UI agent (when the guest tools have it) and returns the
    /// launched app's environment that inserts it.
    func stageUIAgent(_ source: String?) -> [String] {
        guard ProcessInfo.processInfo.environment["YCODE_SIM_UI_AGENT"] != "0", let source else { return [] }
        do {
            guard try stageImage(source, to: uiAgentHostPath, mode: 0o755) else { return [] }
            let ylaunch = (source as NSString).deletingLastPathComponent + "/ylaunch"
            if ylaunchPath == nil, FileManager.default.fileExists(atPath: ylaunch) { _ = try stageImage(ylaunch, to: uiAgentYlaunchHostPath, mode: 0o755) }
        } catch {
            stderrLine("ycode-simd: ui agent: not staged: \(error)")
            return []
        }
        return ["DYLD_INSERT_LIBRARIES=" + guestPath(uiAgentHostPath)]
    }
}

final class UIAgentHost: HostChannelServer, AXDeviceBackend, @unchecked Sendable {
    static let verb = "agent"
    /// The run's host (the display server's input sink comes after the control socket).
    nonisolated(unsafe) static var current: UIAgentHost?

    /// Viewer input → guest (InputBridge.swift); set once the display server runs.
    weak var input: GuestInputSink?
    /// The bridge this host made when the device runs without a display server.
    private var ownInput: HIDInputBridge?

    /// The display panel's size in points (portrait), which touches are
    /// in: the HID bridge's current panel, else the device type's screen.
    private var panelSize: (width: Double, height: Double)?

    /// The display server's input, else a bridge of the agent's own on the
    /// device's HID service (devices booted without a viewer, `ycrun simctl boot`).
    func attach(display: GuestInputSink?, config: ExecConfiguration, hid: HIDHostService?) {
        if let screen = config.device?.deviceType.screen { panelSize = (screen.pointWidth, screen.pointHeight) }
        if let display { input = display; return }
        guard let hid, let device = config.device else { log("agent: no HID service; touches and keys are not available"); return }
        let screen = device.deviceType.screen
        let bridge = HIDInputBridge(hid: hid, pointWidth: screen.pointWidth, pointHeight: screen.pointHeight)
        bridge.family = WatchInputCommand.buttonFamily(device.deviceType)
        bridge.pixelScale = Double(screen.scale)
        ownInput = bridge
        input = bridge
    }
    weak var session: DeviceSession?
    let dev: String
    let data: String
    let udid: String
    /// The library's guest path when it is staged.
    let libraryGuestPath: String?
    /// ylaunch for runtime launches (host path).
    let ylaunchHostPath: String
    /// The run's launch environment (`DeviceLayout.appEnvironment`: what a
    /// normal launch of the app gets).
    let launchEnvironment: [String]
    /// The settings controller's control commands (SimSettings.swift).
    let settingsCommand: (([String]) -> String)?
    let log: (String) -> Void

    private struct Agent {
        let connection: HostChannelConnection
        var pid: Int
        var bundleID: String
        var name: String
        var state: String
        var helloAt: Double
        var buffer: [UInt8] = []
    }

    private let lock = NSLock()
    private var agents: [ObjectIdentifier: Agent] = [:]
    private var pending: [Int: (semaphore: DispatchSemaphore, reply: [String: Any]?)] = [:]
    private var nextID = 1
    private var touchSequence: UInt32 = 0x4000_0000
    /// Application accessibility is on in this run (`enableAccessibility`).
    private var accessibilityOn = false
    lazy var driver = AXDriver(backend: self, device: udid)

    init(device: DeviceLayout, session: DeviceSession?, settings: (([String]) -> String)? = nil, log: @escaping (String) -> Void) {
        dev = device.dev
        data = device.data
        udid = device.udid
        libraryGuestPath = FileManager.default.fileExists(atPath: device.uiAgentHostPath) ? device.guestPath(device.uiAgentHostPath) : nil
        ylaunchHostPath = device.uiAgentYlaunchHostPath
        launchEnvironment = device.appEnvironment
        settingsCommand = settings
        self.session = session
        self.log = log
        HostStreamSockets.serve(paths: AXAgentChannel.guestPaths, with: self)
        Self.current = self
    }

    // MARK: HostChannelServer

    func channelOpened(_ connection: HostChannelConnection) {
        lock.withLock {
            agents[ObjectIdentifier(connection)] = Agent(connection: connection, pid: Int(connection.pid), bundleID: "?", name: "",
                                                         state: "active", helloAt: now())
        }
    }

    func channel(_ connection: HostChannelConnection, received bytes: [UInt8]) {
        let key = ObjectIdentifier(connection)
        var frames: [[String: Any]] = []
        lock.withLock {
            guard var a = agents[key] else { return }
            a.buffer += bytes
            do { frames = try AXAgentChannel.takeFrames(&a.buffer) } catch {
                log("ui agent: pid \(a.pid): bad frame (\(error)); closing")
                a.buffer = []
                connection.close()
            }
            agents[key] = a
        }
        for f in frames { receive(f, from: key) }
    }

    func channelClosed(_ connection: HostChannelConnection) {
        let gone = lock.withLock { agents.removeValue(forKey: ObjectIdentifier(connection)) }
        if let gone { log("ui agent: \(gone.bundleID) (pid \(gone.pid)) disconnected") }
    }

    private func receive(_ m: [String: Any], from key: ObjectIdentifier) {
        if let event = m["event"] as? String {
            lock.withLock {
                guard var a = agents[key] else { return }
                if event == "hello" {
                    a.pid = m["pid"] as? Int ?? a.pid
                    a.bundleID = m["bundleID"] as? String ?? a.bundleID
                    a.name = m["name"] as? String ?? a.name
                    a.helloAt = now()
                }
                if let s = m["state"] as? String { a.state = s }
                agents[key] = a
                if event == "hello" { log("ui agent: \(a.bundleID) (pid \(a.pid)) connected, \(a.state)") }
            }
            // An app launched another way (`ycrun simctl launch`) has the agent
            // too: turn accessibility on for the apps launched after it (a
            // running app does not pick it up; `agent launch` relaunches).
            if event == "hello", !lock.withLock({ accessibilityOn }) {
                DispatchQueue.global().async { [weak self] in _ = self?.enableAccessibility() }
            }
            return
        }
        guard let id = m["id"] as? Int else { return }
        lock.withLock {
            guard let p = pending[id] else { return }
            pending[id] = (p.semaphore, m)
            p.semaphore.signal()
        }
    }

    // MARK: Requests

    /// The app the screen shows: the active agent that said hello last.
    private func frontmost(bundleID: String? = nil) -> Agent? {
        lock.withLock {
            let all = agents.values.filter { $0.bundleID != "?" && (bundleID == nil || $0.bundleID == bundleID) }
            return all.filter { $0.state == "active" }.max { $0.helloAt < $1.helloAt } ?? all.max { $0.helloAt < $1.helloAt }
        }
    }

    private func request(_ message: [String: Any], to agent: Agent, timeout: Double) throws -> [String: Any] {
        let sem = DispatchSemaphore(value: 0)
        let id: Int = lock.withLock {
            defer { nextID += 1 }
            pending[nextID] = (sem, nil)
            return nextID
        }
        var m = message
        m["id"] = id
        guard let frame = AXAgentChannel.frame(m), agent.connection.send(frame) else {
            _ = lock.withLock { pending.removeValue(forKey: id) }
            throw AXDriverError("\(agent.bundleID)'s UI agent is not connected any more")
        }
        let answered = sem.wait(timeout: .now() + timeout) == .success
        let reply = lock.withLock { pending.removeValue(forKey: id)?.reply }
        guard answered, let reply else {
            throw AXDriverError("\(agent.bundleID) did not answer within \(Int(timeout)) s (is its main thread busy?)")
        }
        if reply["ok"] as? Bool == false {
            throw AXDriverError(reply["error"] as? String ?? "\(agent.bundleID)'s agent refused \(message["op"] ?? "")")
        }
        return reply
    }

    private func requireAgent(_ bundleID: String? = nil) throws -> Agent {
        if let a = frontmost(bundleID: bundleID) { return a }
        throw AXDriverError(bundleID.map { "\($0) has no UI agent connected: open it with `ycrun ui launch \($0)`" }
            ?? "no app with Ycode's UI agent is running on this device: launch one (`ycrun ui launch <bundle id>`, or `ycrun simctl launch`)")
    }

    // MARK: AXDeviceBackend

    func rawSnapshot(timeout: Double) throws -> AXSnapshot {
        let a = try requireAgent()
        let reply = try request(["op": "snapshot"], to: a, timeout: timeout)
        var s = try AXAgentChannel.snapshot(in: reply)
        s.device = udid
        // A letterboxed app's frames are in its own smaller screen; touches
        // are the panel's (AXPlacement.swift).
        if let p = (input as? HIDInputBridge)?.panel() {
            s = s.placed(onPanelWidth: p.pointWidth, height: p.pointHeight)
        } else if let p = panelSize {
            s = s.placed(onPanelWidth: p.width, height: p.height)
        }
        if s.app.state == "background" || a.state == "background" {
            // Its windows are not on the screen: what is in front (the home
            // screen, an app without the agent) is not read.
            s.elements = []
            s.focused = nil
            s.keyboardShown = false
            s.notes.append("\(s.app.name ?? s.app.bundleID) is in the background: the home screen or an app without Ycode's UI agent is in front, and its elements are not read")
        }
        return s
    }

    private func nextSequence() -> UInt32 {
        lock.withLock {
            touchSequence &+= 1
            return touchSequence
        }
    }

    private func deliver(_ event: DisplayInput) throws {
        guard let input else { throw AXDriverError("this device takes no input (it runs without a display server or HID bundle)") }
        guard input.deliver(event) else { throw AXDriverError("the device dropped the input (its HID bundle is not registered yet)") }
    }

    func touch(_ steps: [AXTouchStep]) throws {
        for s in steps {
            sleep(s.delay)
            let phase: TouchPhase = switch s.phase {
            case .began: .began
            case .moved: .moved
            case .ended: .ended
            }
            try deliver(.touch(sequence: nextSequence(), contacts: [TouchContact(finger: 0, phase: phase, x: Float(s.x), y: Float(s.y))]))
        }
    }

    func key(usage: UInt16, down: Bool) throws {
        try deliver(.key(sequence: nextSequence(), down: down, usagePage: 7, usage: usage))
    }

    func button(_ button: AXButton, down: Bool) throws {
        let b: DisplayButton
        switch button {
        case .home: b = .home
        case .lock: b = .lock
        case .volumeUp: b = .volumeUp
        case .volumeDown: b = .volumeDown
        case .side: b = .side
        case .action: b = .action
        case .siri: throw AXDriverError("the Siri button is not supported (Siri does not run on Ycode's simulator)")
        }
        guard input?.buttons.contains(b) ?? false else { throw AXDriverError("this device has no \(button.rawValue) button") }
        try deliver(.button(sequence: nextSequence(), button: b, down: down))
    }

    func perform(_ action: String, guestID: String) throws {
        _ = try request(["op": "perform", "action": action, "element": guestID], to: try requireAgent(), timeout: 15)
    }

    func insertText(_ text: String) throws {
        _ = try request(["op": "insertText", "text": text], to: try requireAgent(), timeout: 15)
    }

    func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    // MARK: Control commands

    static func base64URLDecode(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }

    static func json(_ o: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// The reply to an `agent …` command (control socket, one line).
    func handle(_ words: [String]) -> String {
        guard words.count >= 2 else { return "error: agent act|apps|launch|terminate|openurl|push|logs …" }
        do {
            switch words[1] {
            case "act":
                guard words.count == 3, let data = Self.base64URLDecode(words[2]) else { return "error: agent act <base64url JSON action>" }
                let action = try AXAction.decode(data)
                var result = driver.run(action)
                result.snapshot = result.snapshot?.withoutGuestIDs
                result.element?.guestID = nil
                return "ok " + result.jsonString()
            case "apps":
                let list = lock.withLock { agents.values.map { ["bundleID": $0.bundleID, "name": $0.name, "pid": $0.pid, "state": $0.state] as [String: Any] } }
                return "ok " + Self.json(["apps": list, "library": libraryGuestPath.map { $0 as Any } ?? NSNull()])
            case "launch":
                guard words.count >= 3 else { return "error: agent launch <bundle id> [<base64url URL>]" }
                let url = words.count > 3 ? Self.base64URLDecode(words[3]).map { String(decoding: $0, as: UTF8.self) } : nil
                return "ok " + Self.json(try launch(words[2], url: url))
            case "terminate":
                guard words.count == 3 else { return "error: agent terminate <bundle id>" }
                guard let session else { return "error: no device session" }
                let r = try session.runYlaunch("ui-kill", ["kill", words[2]], tool: ylaunchHostPath)
                let last = r.output.split(separator: "\n").last.map(String.init) ?? "ylaunch exit \(r.status)"
                return r.status == 0 ? "ok " + Self.json(["result": last]) : "error: " + last
            case "openurl":
                guard words.count == 3, let d = Self.base64URLDecode(words[2]) else { return "error: agent openurl <base64url URL>" }
                _ = try request(["op": "openURL", "url": String(decoding: d, as: UTF8.self)], to: try requireAgent(), timeout: 30)
                return "ok " + Self.json(["opened": String(decoding: d, as: UTF8.self)])
            case "push":
                guard words.count == 4, let d = Self.base64URLDecode(words[3]),
                      let payload = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                    return "error: agent push <bundle id> <base64url JSON payload>"
                }
                let r = try request(["op": "push", "payload": payload], to: try requireAgent(words[2]), timeout: 30)
                return "ok " + Self.json(["delivered": r["done"] ?? true])
            case "logs":
                return "ok " + Self.json(logFiles())
            default:
                return "error: agent: unknown command \(words[1])"
            }
        } catch {
            return "error: " + ((error as? AXDriverError)?.description ?? "\(error)")
        }
    }

    /// Opens `bundleID` with the agent inserted and waits for its hello.
    func launch(_ bundleID: String, url: String?) throws -> [String: Any] {
        guard let session else { throw AXDriverError("no device session") }
        guard let lib = libraryGuestPath else {
            throw AXDriverError("the UI agent is not staged in this device (no \(AXAgentChannel.libraryName) in the guest tools)")
        }
        let since = now()
        let accessibility = enableAccessibility()
        var args = ["open", bundleID, "--relaunch"] + AXAgentChannel.launchEnvironment(launchEnvironment, library: lib).flatMap { ["--env", $0] }
        args += ["--stdout", DeviceLayout.uiAgentOutputGuestPath(bundleID, err: false),
                 "--stderr", DeviceLayout.uiAgentOutputGuestPath(bundleID, err: true)]
        if let url { args += ["--url", url] }
        let r = try session.runYlaunch("ui-open", args, tool: ylaunchHostPath)
        let line = r.output.split(separator: "\n").last { $0.hasPrefix("ylaunch: launched ") || $0.hasPrefix("ylaunch: error") }
        guard r.status == 0, let line, line.hasPrefix("ylaunch: launched ") else {
            throw AXDriverError("could not open \(bundleID): \(line.map(String.init) ?? "ylaunch exit \(r.status)")")
        }
        let pid = Int(line.split(separator: " ").last ?? "") ?? 0
        let deadline = now() + 60
        while now() < deadline {
            if let a = frontmost(bundleID: bundleID), a.pid == pid || pid == 0 {
                var out: [String: Any] = ["bundleID": bundleID, "pid": a.pid, "agent": true, "milliseconds": Int((now() - since) * 1000)]
                if let accessibility { out["note"] = accessibility }
                return out
            }
            sleep(0.1)
        }
        return ["bundleID": bundleID, "pid": pid, "agent": false, "milliseconds": Int((now() - since) * 1000),
                "note": "the app runs but its UI agent did not connect within 60 s"]
    }

    /// Before the run's own app opens (`DeviceSession.runApps`, --launch
    /// and a test run's app): application accessibility on, when the app
    /// gets the agent. The device's boot resets the preference (live: it
    /// was 0 after the home screen even when written before the boot), and
    /// a running app does not pick it up, so it is set right before a launch.
    func beforeAppLaunch() {
        guard libraryGuestPath != nil, let why = enableAccessibility() else { return }
        log("ui agent: " + why)
    }

    /// Turns on application accessibility through the settings controller
    /// (`AXAgentChannel.accessibilitySettings`); nil when done, else why not.
    @discardableResult
    func enableAccessibility() -> String? {
        guard let settingsCommand else { return "application accessibility was not turned on: no settings controller" }
        for words in AXAgentChannel.accessibilitySettings {
            let reply = settingsCommand(words)
            guard reply.hasPrefix("ok") else {
                log("ui agent: \(words.prefix(2).joined(separator: " ")): \(reply)")
                return "application accessibility was not turned on (\(reply)): SwiftUI may list no elements"
            }
        }
        let first = lock.withLock { () -> Bool in
            defer { accessibilityOn = true }
            return !accessibilityOn
        }
        if first { log("ui agent: application accessibility on") }
        return nil
    }

    /// The device's log files the tools read (host paths; they live in DEV).
    func logFiles() -> [String: Any] {
        let tmp = data + "/tmp"
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: tmp)) ?? []
        let appLogs = names.filter { $0.hasPrefix("ycode-ui-") || $0 == "ycode-app.out" || $0 == "ycode-app.err" }.sorted().map { tmp + "/" + $0 }
        var crashes: [String] = []
        for dir in [data + "/Library/Logs/DiagnosticReports", data + "/Library/Logs/CrashReporter"] {
            for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".ips") || f.hasSuffix(".crash") {
                crashes.append(dir + "/" + f)
            }
        }
        return ["app": appLogs, "crashes": crashes.sorted(), "device": dev]
    }
}
#endif
