// Device fleet operations for CI and agents (docs/beta7/b7-pool.md): warm
// pools with leases, pause and resume, saved device states and per-device
// resource limits. Everything runs on the simulator host through the same
// shell as the other ycrun verbs (`SimShell`: this machine or key-only ssh),
// built on the launcher's warm boot (scripts/ycode-sim.sh, snapshot.md §12):
// a device's saved run is restored in place, and a snapshot moved to
// another device directory (`ycode-simd --relocate-snapshot`) restores
// there. This file: the host's folders, the launcher's warm-boot answers,
// and starting a device as `ycrun simctl boot` does.

import Foundation
import YcodeIDECore

/// A simulator host ready for fleet commands.
public struct FleetHost: Sendable {
    public var env: YcrunEnvironment
    public var ctx: SimHostContext
    /// Where the host is (to read its devices again after ycrun changed them).
    public var placement: SimPlacement

    public init(env: YcrunEnvironment, ctx: SimHostContext, placement: SimPlacement) {
        self.env = env
        self.ctx = ctx
        self.placement = placement
    }

    public init(env: YcrunEnvironment, placement: SimPlacement) throws {
        self.init(env: env, ctx: try env.context(placement), placement: placement)
    }

    /// The same host with its devices read again (after created devices changed).
    public func refreshed() throws -> FleetHost { try FleetHost(env: env, placement: placement) }

    // MARK: Folders on the host

    /// `<data>`: the host's data folder.
    public var data: String { ctx.data }
    /// `<data>/ycrun`: ycrun's own files.
    public var root: String { ctx.stateDirectory }
    /// `<data>/ycrun/pools/<pool>`: a pool's records (pool.conf, members/, the template's snapshot).
    public func poolDirectory(_ pool: String) -> String { root + "/pools/" + pool }
    /// `<data>/ycrun/states/<name>`: a saved device state (state.conf, device/, snapshot/).
    public func stateDirectory(_ name: String) -> String { root + "/states/" + name }
    /// `<data>/ycrun/limits`: per-device limits and the host's admission rules.
    public var limitsDirectory: String { root + "/limits" }
    /// `<data>/devices/<directory>`.
    public func devicePath(_ directory: String) -> String { data + "/devices/" + directory }
    /// `<data>/ycrun/<directory>.paused`: the time a device was paused (it is paused while the file exists).
    public func pausedFile(_ directory: String) -> String { root + "/" + directory + ".paused" }

    // MARK: Devices

    /// A device by its directory: the host's own entry when it has one, else a
    /// device ycrun keeps for itself (a pool's template).
    public func device(directory: String, name: String, type: YcodeSimulatorDeviceType, runtime: SimRuntime) -> SimDevice {
        if let d = ctx.devices.first(where: { $0.directory == directory }) { return d }
        let path = devicePath(directory)
        return SimDevice(name: name, udid: SimDevice.udid(path: path), directory: directory, path: path, type: type, runtime: runtime,
                         state: .shutdown, isCreated: true, host: ctx.label, isLocal: ctx.entry.isLocal)
    }

    /// The IDE's simulator object for a device, with warm boot on (pools and
    /// saved states need the launcher's saved runs).
    public func remote(_ d: SimDevice) -> RemoteSimulator {
        var settings = ctx.settings
        settings.warmBoot = true
        let target = settings.target(directory: d.directory)
            ?? RemoteSimulatorTarget(runtimeRoot: d.runtime.root, runtimeVersion: d.runtime.version, deviceType: d.type,
                                     deviceDirectoryName: d.directory, isPrimary: false, customName: d.name)
        return RemoteSimulator(settings: settings, target: target)
    }

    /// Starts a device detached, as `ycrun simctl boot` does (Simctl.startCommand):
    /// its own session, its output in `<data>/ycrun/<device>.log`, its pid in
    /// `.pid`, with the device's resource limits. Exit status 3: already running.
    public func startCommand(_ d: SimDevice, environment: [String: String] = [:]) -> String {
        let pid = shq(ctx.pidFile(d)), log = shq(ctx.logFile(d))
        let environment = Self.fleetEnvironment.merging(environment) { $1 }
        let exports = environment.sorted { $0.key < $1.key }.map { "export \($0.key)=\(shq($0.value)); " }.joined()
        let launch = FleetLimits.wrap(exports + remote(d).startCommand, directory: d.directory, ctx: ctx)
        return "mkdir -p \(shq(ctx.stateDirectory)) && "
            + "if [ -f \(pid) ] && kill -0 \"$(cat \(pid))\" 2>/dev/null; then exit 3; fi; "
            + "nohup setsid sh -c \(shq(launch)) > \(log) 2>&1 < /dev/null & echo $! > \(pid); echo \"YCRUN-PID $!\""
    }

    /// The launcher's watchdogs for devices ycrun's fleet starts, roomier than
    /// its defaults: on a busy shared host (load 90–150 on 14 CPUs) a restored
    /// guest took more than 90 s to draw its first new frame and a stop more
    /// than 15 s to go quiet, so the launcher ended good runs and skipped saves.
    public static let fleetEnvironment = [
        "YCODE_WARM_FRAME_TIMEOUT_S": "300",
        "YCODE_WARM_STOP_DEADLINE_MS": "90000",
        "YCODE_WARM_STOP_TIMEOUT_S": "180",
    ]

    /// Ends a device's run without a save: SIGKILL to its whole session (the
    /// launcher, ycode-simd and the launcher's helpers), waiting until it is
    /// gone; the pid file goes. A paused device is ended too.
    public static func killCommand(pidFile: String, pausedFile: String) -> String {
        let pid = shq(pidFile)
        return "p=$(cat \(pid) 2>/dev/null); if [ -n \"$p\" ] && kill -0 \"$p\" 2>/dev/null; then "
            + "kill -KILL -\"$p\" 2>/dev/null || kill -KILL \"$p\"; i=0; "
            + "while [ $i -lt 300 ] && { kill -0 \"$p\" 2>/dev/null || pgrep -s \"$p\" >/dev/null 2>&1; }; do sleep 0.1; i=$((i+1)); done; fi; "
            + "rm -f \(pid) \(shq(pausedFile))"
    }

    // MARK: The launcher's warm boot

    /// What the launcher would use for a device's run (`YCODE_WARM_QUERY=1`):
    /// the snapshot fingerprint and the device's snapshot and run folders.
    public struct WarmInfo: Equatable, Sendable {
        public var fingerprint: String
        /// `<launcher data>/snapshots/<device>` (current/, device-sync, device-ino, .lock).
        public var snapshots: String
        /// `<launcher data>/runs/<device>` (frames, logs, the settled marker).
        public var runs: String
        /// The ycode-simd the launcher runs (`--relocate-snapshot`).
        public var simd: String
        /// How long a run may last before the launcher stops it (`YCODE_SIM_TIMEOUT_MS`).
        public var timeoutMS: Int
        /// Boot slots (`YCODE_SIM_SLOTS`): a running device holds one for its whole run.
        public var slots: Int

        public init(fingerprint: String, snapshots: String, runs: String, simd: String, timeoutMS: Int, slots: Int = 3) {
            self.fingerprint = fingerprint
            self.snapshots = snapshots
            self.runs = runs
            self.simd = simd
            self.timeoutMS = timeoutMS
            self.slots = slots
        }
    }

    public static func parseWarmInfo(_ text: String) -> WarmInfo? {
        var v: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("YCODE-WARM ") {
            let parts = line.dropFirst("YCODE-WARM ".count).split(separator: " ", maxSplits: 1).map(String.init)
            if parts.count == 2 { v[parts[0]] = parts[1] }
        }
        guard let fp = v["fingerprint"], fp.count == 64, let s = v["snapshots"], let r = v["runs"], let simd = v["simd"] else { return nil }
        return WarmInfo(fingerprint: fp, snapshots: s, runs: r, simd: simd, timeoutMS: Int(v["timeout-ms"] ?? "") ?? 1_500_000,
                        slots: Int(v["slots"] ?? "") ?? 3)
    }

    /// The query: the device's start command with `YCODE_WARM_QUERY=1`. The
    /// launcher answers and exits before it takes the device lock or a boot
    /// slot; one without warm boot answers "unavailable" (status 3) and
    /// starts nothing.
    public func warmQueryCommand(_ d: SimDevice) -> String {
        "grep -q YCODE_WARM_QUERY \(shq(ctx.settings.simdPath)) || { echo 'YCODE-WARM old launcher'; exit 4; }; "
            + "export YCODE_WARM_QUERY=1; " + remote(d).startCommand
    }

    public func warmInfo(_ d: SimDevice) throws -> WarmInfo {
        let r = ctx.shell.run(warmQueryCommand(d), timeout: 120)
        if let info = Self.parseWarmInfo(r.text) { return info }
        if r.status == 4 {
            throw YcrunError("\(ctx.label)'s simulator launcher is older than this ycrun (no pool support): update its tree with `ycrun remote setup`.")
        }
        if r.status == 3 || r.text.contains("YCODE-WARM unavailable") {
            throw YcrunError("warm boot is not available on \(ctx.label) (it needs warm boot on, python3 with PIL, and a ycode-simd that saves at a stop); "
                             + "pools and saved states are built on it")
        }
        throw YcrunError("could not ask \(ctx.label)'s launcher about \(d.name): \(SimctlFormat.lastLines(r))")
    }

    // MARK: Running commands

    /// Runs a command on the host; a failure throws with the output's last lines.
    @discardableResult
    public func run(_ command: String, timeout: TimeInterval = 120, what: String) throws -> String {
        let r = ctx.shell.run(command, timeout: timeout)
        if r.status == 255 && !ctx.entry.isLocal {
            throw YcrunError("cannot reach \(ctx.shell.title) with ssh: \(r.errorText.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        guard r.ok else { throw YcrunError("could not \(what) on \(ctx.shell.title): \(SimctlFormat.lastLines(r))") }
        return r.text
    }

    /// The device's state, asked now.
    public func state(_ d: SimDevice) -> SimDeviceState { ctx.withStates([d]).first?.state ?? .shutdown }

    /// Waits until a device is booted (its launcher says the home screen shows).
    public func waitBooted(_ d: SimDevice, timeout: TimeInterval, progress: ((TimeInterval) -> Void)? = nil) throws {
        let start = Date()
        while Date().timeIntervalSince(start) < timeout {
            switch state(d) {
            case .booted: return
            case .shutdown:
                throw YcrunError("\(d.name) stopped while booting:\n" + ctx.shell.run("tail -n 15 \(shq(ctx.logFile(d)))", timeout: 30).text)
            case .booting:
                progress?(Date().timeIntervalSince(start))
                env.sleep(2)
            }
        }
        throw YcrunError("\(d.name) did not finish booting within \(Int(timeout)) s")
    }
}

/// Names ycrun accepts for pools and saved states: letters, digits, `-`, `_`, `.`, at most 48.
public enum FleetName {
    public static func validate(_ s: String, what: String) throws {
        guard !s.isEmpty, s.count <= 48, !s.hasPrefix("."), !s.hasPrefix("-"),
              s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }) else {
            throw YcrunError.usage("\(what) names use letters, digits, '-', '_' and '.' (at most 48, not starting with '.' or '-'): \(s)")
        }
    }
}

/// Durations on the command line: `90`, `90s`, `30m`, `2h`, `1d`.
public enum FleetDuration {
    public static func seconds(_ s: String) -> Int? {
        guard let last = s.last else { return nil }
        let unit: Int
        var digits = s
        switch last {
        case "s": unit = 1
        case "m": unit = 60
        case "h": unit = 3600
        case "d": unit = 86400
        default: unit = 1; digits = s + "s"
        }
        guard let n = Int(digits.dropLast()), n > 0 else { return nil }
        return n * unit
    }

    /// "1 h 5 min", "45 s".
    public static func text(_ seconds: Int) -> String {
        if seconds < 0 { return "expired" }
        if seconds < 60 { return "\(seconds) s" }
        if seconds < 3600 { return "\(seconds / 60) min" + (seconds % 60 == 0 ? "" : " \(seconds % 60) s") }
        return "\(seconds / 3600) h" + (seconds % 3600 / 60 == 0 ? "" : " \(seconds % 3600 / 60) min")
    }
}
