// The client side of Ycode's agent tools (docs/beta7/b7-simagent.md §4):
// sends the device's control socket the `agent …` commands that ycode-simd's
// UI host answers (ycode-simd/UIAgentHost.swift), on this machine or on the
// simulator host over ssh, as every other ycrun verb reaches a device
// (`<launcher's ycode-simd> --device D --control …`). `ycrun ui`, `ycrun mcp`
// and `ycode mcp`'s simulator tools use it.

import Foundation
import YcodeIDECore
import YcodeSimFeatures

public struct SimAgentClient {
    public var env: YcrunEnvironment
    public var request: SimPlacementRequest
    /// The device: `booted` (the first booted), a UDID or a name.
    public var device: String

    public init(env: YcrunEnvironment, request: SimPlacementRequest = SimPlacementRequest(), device: String = "booted") {
        self.env = env
        self.request = request
        self.device = device
    }

    /// The host and the device. `booted` asks the host for the devices'
    /// states. A device the host's settings do not list (started by the
    /// launcher or ycode-simd directly) is found by its folder: a path, a
    /// folder name under `<data>/devices`, or the UDID its run recorded
    /// (docs/beta7/b7-simfix.md §4).
    public func target() throws -> (SimHostContext, SimDevice) {
        let simctl = Simctl(env: env, request: request)
        let ctx = try simctl.context()
        if device != "booted", case .found(let d) = SimHostContext.find(device, in: ctx.devices) { return (ctx, d) }
        if device != "booted", let d = folderDevice(in: ctx) { return (ctx, d) }
        let d: SimDevice
        do {
            d = try simctl.device(device, in: ctx)
        } catch let e as YcrunError where device != "booted" {
            throw YcrunError(e.description + " " + Self.notFoundHelp(data: ctx.data))
        }
        guard d.state == .booted else { throw YcrunError("\(d.name) is not running (\(d.state.rawValue)); boot it with `ycrun simctl boot \(device)`") }
        return (ctx, d)
    }

    static func notFoundHelp(data: String) -> String {
        "ycrun looks for a device among its host's devices (`ycrun simctl list`), the device folders in \(data)/devices "
            + "(by folder name or the UDID their run recorded) and at a device folder's path. For a device another launcher or "
            + "ycode-simd started elsewhere, pass its folder: --device /path/to/device."
    }

    /// The shell lines that list candidate device folders on the host:
    /// `<tag>\t<absolute path>\t<device type>\t<recorded UDID>`, tag `A` for
    /// the argument as a path, `N` for `<data>/devices/<argument>`, `L` for
    /// every folder in `<data>/devices`. A device folder has the
    /// `ycode-device-type` (first boot) or `ycode-udid` (every run) record.
    static func folderListing(_ arg: String, data: String) -> String {
        "f() { [ -d \"$2\" ] && { [ -e \"$2/ycode-device-type\" ] || [ -e \"$2/ycode-udid\" ]; } && "
            + "printf '%s\\t%s\\t%s\\t%s\\n' \"$1\" \"$(cd \"$2\" && pwd)\" \"$(head -n1 \"$2/ycode-device-type\" 2>/dev/null)\" "
            + "\"$(head -n1 \"$2/ycode-udid\" 2>/dev/null)\"; }; "
            + "d=\(shq(data + "/devices")); a=\(shq(arg)); case \"$a\" in */*) f A \"$a\";; esac; f N \"$d/$a\"; "
            + "for p in \"$d\"/*; do f L \"$p\"; done; true"
    }

    /// The device folder the listing gives for `arg`: the path, else the
    /// folder name, else a recorded or computed UDID.
    static func folderMatch(_ arg: String, listing: String) -> (path: String, typeID: String, udid: String)? {
        let rows = listing.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
            .filter { $0.count == 4 && $0[1].hasPrefix("/") }
            .map { (tag: $0[0], path: $0[1], typeID: $0[2], udid: $0[3].isEmpty ? SimDevice.udid(path: $0[1]) : $0[3]) }
        let hit = rows.first { $0.tag == "A" } ?? rows.first { $0.tag == "N" }
            ?? rows.first { $0.udid.caseInsensitiveCompare(arg) == .orderedSame || SimDevice.udid(path: $0.path).caseInsensitiveCompare(arg) == .orderedSame }
        return hit.map { ($0.path, $0.typeID, $0.udid) }
    }

    /// A device the host's settings do not list, found by its folder.
    func folderDevice(in ctx: SimHostContext) -> SimDevice? {
        let r = ctx.shell.run(Self.folderListing(device, data: ctx.data), timeout: 60)
        guard r.ok, let m = Self.folderMatch(device, listing: r.text) else { return nil }
        let type = YcodeSimulatorDeviceType.named(m.typeID) ?? .simdDefault
        let runtime = ctx.runtimes.first { $0.platform == type.platform } ?? ctx.runtimes.first
            ?? SimRuntime(platform: type.platform, version: nil, root: "")
        let name = (m.path as NSString).lastPathComponent
        return SimDevice(name: name, udid: m.udid, directory: name, path: m.path, type: type, runtime: runtime, state: .booted,
                         isCreated: false, host: ctx.label, isLocal: ctx.entry.isLocal)
    }

    /// base64url without padding (no spaces or shell characters on the control line).
    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// One control command; the text after "ok".
    public func control(_ words: [String], timeout: TimeInterval) throws -> String {
        let (ctx, d) = try target()
        return try Self.control(words, ctx: ctx, device: d, timeout: timeout)
    }

    public static func control(_ words: [String], ctx: SimHostContext, device d: SimDevice, timeout: TimeInterval) throws -> String {
        let cmd = "exec \(shq(ctx.settings.simdPath)) --device \(shq(d.path)) --control" + words.map { " " + shq($0) }.joined()
        let r = ctx.shell.run(cmd, timeout: timeout)
        let text = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "ok" { return "" }
        if text.hasPrefix("ok ") { return String(text.dropFirst(3)) }
        if text.hasPrefix("error: ") { throw YcrunError(String(text.dropFirst(7))) }
        if r.status == 69 { throw YcrunError("\(d.name) is not running on \(ctx.shell.title)") }
        if r.status == 255 { throw YcrunError("cannot reach \(ctx.shell.title) with ssh: \(r.errorText.trimmingCharacters(in: .whitespacesAndNewlines))") }
        throw YcrunError(text.isEmpty ? SimctlFormat.lastLines(r) : text)
    }

    /// Runs one UI action on the device; the result carries the next screen.
    public func act(_ action: AXAction) throws -> AXActionResult {
        let words = ["agent", "act", Self.base64URL(try action.jsonData())]
        let wait: TimeInterval
        switch action {
        case .wait(_, let t): wait = t
        case .scrollTo(_, _, let n): wait = Double(n) * 6
        default: wait = 0
        }
        let text = try control(words, timeout: 120 + wait)
        do {
            return try JSONDecoder().decode(AXActionResult.self, from: Data(text.utf8))
        } catch {
            throw YcrunError("the device's answer is not a result: \(text.prefix(200))")
        }
    }

    func object(_ text: String) throws -> [String: Any] {
        guard let o = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw YcrunError("the device's answer is not JSON: \(text.prefix(200))")
        }
        return o
    }

    /// The apps whose UI agent is connected.
    public func apps() throws -> [String: Any] { try object(try control(["agent", "apps"], timeout: 60)) }

    /// Opens an app (system or installed) with the UI agent, relaunching it
    /// (ycode-simd turns application accessibility on first and keeps the
    /// run's launch environment; docs/beta7/b7-simfix.md §2–§3).
    public func launch(_ bundleID: String, url: String? = nil) throws -> [String: Any] {
        var words = ["agent", "launch", bundleID]
        if let url { words.append(Self.base64URL(Data(url.utf8))) }
        return try object(try control(words, timeout: 900))
    }

    public func terminate(_ bundleID: String) throws -> [String: Any] {
        try object(try control(["agent", "terminate", bundleID], timeout: 120))
    }

    public func openURL(_ url: String) throws -> [String: Any] {
        try object(try control(["agent", "openurl", Self.base64URL(Data(url.utf8))], timeout: 120))
    }

    public func push(_ bundleID: String, payload: Data) throws -> [String: Any] {
        guard (try? JSONSerialization.jsonObject(with: payload)) is [String: Any] else { throw YcrunError.usage("the payload must be a JSON object") }
        return try object(try control(["agent", "push", bundleID, Self.base64URL(payload)], timeout: 120))
    }

    /// The device's log files: the apps' output, crash reports.
    public func logFiles() throws -> [String: Any] { try object(try control(["agent", "logs"], timeout: 60)) }

    /// The device's run log (the launcher's and the simulator's output) on its host.
    public func runLog() throws -> (SimHostContext, String) {
        let (ctx, d) = try target()
        return (ctx, ctx.logFile(d))
    }

    /// The last `lines` lines of files on the device's host.
    public func tail(_ paths: [String], lines: Int) throws -> String {
        let (ctx, _) = try target()
        guard !paths.isEmpty else { return "" }
        let r = ctx.shell.run("tail -n \(max(1, lines)) " + paths.map(shq).joined(separator: " ") + " 2>/dev/null", timeout: 60)
        return r.text
    }

    /// The text of one file on the device's host.
    public func read(_ path: String) throws -> String {
        let (ctx, _) = try target()
        let r = ctx.shell.run("cat \(shq(path))", timeout: 60)
        guard r.ok else { throw YcrunError("cannot read \(path): \(r.errorText.trimmingCharacters(in: .whitespacesAndNewlines))") }
        return r.text
    }

    /// The screen as a PNG.
    public func screenshot() throws -> Data {
        let (ctx, d) = try target()
        let r = ctx.shell.run(ctx.remote(d).screenshotCommand(display: "active"), timeout: 120)
        guard r.ok, r.output.starts(with: [0x89, 0x50, 0x4E, 0x47]) else {
            throw YcrunError("no picture from \(d.name): \(r.errorText.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return r.output
    }

    /// A settings command (`location …`, `ui appearance …`), as `ycrun simctl` runs it.
    public func settings(_ verb: String, _ words: [String]) throws -> String {
        let (ctx, d) = try target()
        let r = ctx.shell.run("exec \(shq(ctx.settings.simdPath)) --device \(shq(d.path)) --\(verb)" + words.map { " " + shq($0) }.joined(), timeout: 120)
        let text = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard r.ok else { throw YcrunError(text.isEmpty ? SimctlFormat.lastLines(r) : SimctlFormat.reply(text)) }
        return SimctlFormat.reply(text)
    }
}
