// `ycrun pool …`, `ycrun pause|resume <device>`, `ycrun state …`, `ycrun limits …`
// (docs/beta7/b7-pool.md, docs/YCRUN.md "Fleets"): the command line of the
// fleet operations. Placement options (`--local`, `--remote`, `--host <name>`)
// work as for `simctl`, before the verb or right after it.

import Foundation
import YcodeBuild
import YcodeIDECore

public struct Fleet {
    public var env: YcrunEnvironment
    public var request: SimPlacementRequest

    public init(env: YcrunEnvironment, request: SimPlacementRequest = SimPlacementRequest()) {
        self.env = env
        self.request = request
    }

    public static let tools: Set = ["pool", "pause", "resume", "state", "limits"]

    public static let help = """
        usage: ycrun pool up <pool> --device-type <type> [--runtime <runtime>] --count <n> [--ttl <time>] [--from-state <state>]
                                    [--memory <size>] [--cpus <n>]     clone and boot n devices from a template
               ycrun pool take <pool> [--ttl <time>] [--wait <seconds>] [--client <name>] [-j]
                                                                   lease a ready device: prints "<lease> <UDID>"
               ycrun pool renew <pool> <lease> [--ttl <time>]      extend a lease
               ycrun pool release <pool> <lease | device> [--wait] return a device; it is reset to the template
               ycrun pool status [<pool>] [-j] | list | down <pool>
               ycrun pause <device> | resume <device>              stop and continue a running device (ycrun's own)
               ycrun state save <device> <name> [--overwrite] | restore <name> <device> | create <name> <device name>
               ycrun state list [-j] | delete <name>               saved device states
               ycrun limits [-j] | set <device> [--memory <size>] [--cpus <n>] | clear <device> | check <device>…
               ycrun limits admission [--min-free-memory <size>] [--device-memory <size>] [--max-load <per CPU>] [--on | --off]

        Times: 90s, 30m, 2h. Sizes: 512M, 8G. Devices: `booted`, a UDID or a name, as for simctl.
        docs/YCRUN.md "Fleets" has the details.
        """

    // MARK: Dispatch

    public func run(_ tool: String, _ arguments: [String]) -> Int32 {
        var a = arguments
        var req = request
        while let f = a.first {
            switch f {
            case "--local": req.local = true; a.removeFirst()
            case "--remote": req.remote = true; a.removeFirst()
            case "--host" where a.count > 1: req.host = a[1]; a.removeFirst(2)
            default: break
            }
            if a.first == f { break }
        }
        if a.first == "help" || a.first == "--help" || a.first == "-h" {
            env.out(Self.help)
            return YcrunExit.ok
        }
        do {
            let host = try FleetHost(env: env, placement: try env.decide(req).placement)
            switch tool {
            case "pool": try pool(a, host)
            case "pause": try pauseOrResume(a, host, pause: true)
            case "resume": try pauseOrResume(a, host, pause: false)
            case "state": try state(a, host)
            case "limits": try limits(a, host)
            default: throw YcrunError.usage(Self.help)
            }
            return YcrunExit.ok
        } catch let e as YcrunError {
            env.err("ycrun \(tool): \(e.description)")
            return e.status
        } catch {
            env.err("ycrun \(tool): \(error)")
            return YcrunExit.failure
        }
    }

    /// Options with values (`--name value`) and flags, the rest positional.
    struct Options {
        var values: [String: String] = [:]
        var flags: Set<String> = []
        var positional: [String] = []

        init(_ a: [String], values names: Set<String>, flags known: Set<String>) throws {
            var i = 0
            while i < a.count {
                let x = a[i]
                if names.contains(x) {
                    guard i + 1 < a.count else { throw YcrunError.usage("\(x) needs a value") }
                    values[x] = a[i + 1]
                    i += 2
                    continue
                }
                if known.contains(x) { flags.insert(x) } else if x.hasPrefix("-") && x.count > 1 {
                    throw YcrunError.usage("unknown option \(x)")
                } else { positional.append(x) }
                i += 1
            }
        }

        func seconds(_ k: String) throws -> Int? {
            guard let v = values[k] else { return nil }
            guard let s = FleetDuration.seconds(v) else { throw YcrunError.usage("\(k) takes a time such as 90s, 30m or 2h") }
            return s
        }

        func size(_ k: String) throws -> UInt64? {
            guard let v = values[k] else { return nil }
            guard let b = FleetLimits.bytes(v), b >= 64 << 20 else { throw YcrunError.usage("\(k) takes a size such as 512M or 8G") }
            return b
        }
    }

    func device(_ arg: String, _ host: FleetHost) throws -> SimDevice {
        switch SimHostContext.find(arg, in: host.ctx.withStates()) {
        case .found(let d): return d
        case .invalid(let why): throw YcrunError(why)
        }
    }

    func json(_ o: Any) { env.out(SimctlFormat.json(o)) }

    static func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: d)
    }

    static func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

    // MARK: pool

    func pool(_ a: [String], _ host: FleetHost) throws {
        guard let verb = a.first else { throw YcrunError.usage(Self.help) }
        let rest = Array(a.dropFirst())
        let ops = FleetPoolOps(host: host, progress: { [env] in env.err($0) })
        switch verb {
        case "up":
            let o = try Options(rest, values: ["--device-type", "--runtime", "--count", "--ttl", "--from-state", "--memory", "--cpus"], flags: [])
            guard o.positional.count == 1, let typeArg = o.values["--device-type"], let countArg = o.values["--count"], let count = Int(countArg) else {
                throw YcrunError.usage("pool up <pool> --device-type <type> [--runtime <runtime>] --count <n> [--ttl <time>] [--from-state <state>]")
            }
            guard let type = SimDeviceTypes.named(typeArg) else { throw YcrunError("Invalid device type: \(typeArg) (`ycrun simctl list devicetypes` lists them)") }
            let runtime = try Self.runtime(o.values["--runtime"], for: type, host.ctx)
            var limits = FleetLimits.DeviceLimits(memory: try o.size("--memory"))
            if let c = o.values["--cpus"] { guard let v = Double(c), v > 0 else { throw YcrunError.usage("--cpus takes a number") }; limits.cpus = v }
            let r = try ops.up(.init(name: o.positional[0], type: type, runtime: runtime, count: count, ttl: try o.seconds("--ttl") ?? 1800,
                                     fromState: o.values["--from-state"], limits: limits))
            env.out("Pool \(r.status.name) is up: \(r.status.summary)")
            env.err(String(format: "Template %@ in %.0f s; devices ready %.0f s after their start; each device's saved run relocated (%d host paths)",
                           r.templateFromState ? "from a saved state" : "booted and saved", r.templateSeconds, r.membersSeconds, r.relocated))
        case "take":
            let o = try Options(rest, values: ["--ttl", "--wait", "--client"], flags: ["-j", "--json"])
            guard o.positional.count == 1 else { throw YcrunError.usage("pool take <pool> [--ttl <time>] [--wait <seconds>] [--client <name>] [-j]") }
            let wait = try o.values["--wait"].map { v -> TimeInterval in
                guard let s = FleetDuration.seconds(v) else { throw YcrunError.usage("--wait takes seconds") }
                return TimeInterval(s)
            } ?? 0
            let started = Date()
            let (lease, d) = try ops.take(o.positional[0], ttl: try o.seconds("--ttl"), wait: wait,
                                          client: o.values["--client"] ?? env.environment["USER"] ?? "-")
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            if o.flags.contains("-j") || o.flags.contains("--json") {
                json(["lease": lease.id, "pool": o.positional[0], "device": d.name, "udid": d.udid, "expires": Self.iso(lease.expires), "milliseconds": ms] as [String: Any])
            } else {
                env.out("\(lease.id) \(d.udid)")
                env.err("Leased \(d.name) until \(Self.time(lease.expires)) (\(FleetDuration.text(Int(lease.expires.timeIntervalSinceNow.rounded())))); took \(ms) ms")
            }
        case "renew":
            let o = try Options(rest, values: ["--ttl"], flags: [])
            guard o.positional.count == 2 else { throw YcrunError.usage("pool renew <pool> <lease> [--ttl <time>]") }
            let e = try ops.renew(o.positional[0], lease: o.positional[1], ttl: try o.seconds("--ttl"))
            env.out("\(o.positional[1]) until \(Self.time(e))")
        case "release":
            let o = try Options(rest, values: [], flags: ["--wait"])
            guard o.positional.count == 2 else { throw YcrunError.usage("pool release <pool> <lease | device> [--wait]") }
            var lease = o.positional[1]
            if !lease.hasPrefix("lease-"), case .found(let d) = SimHostContext.find(lease, in: host.ctx.devices) { lease = d.directory }
            let started = Date()
            let (n, ms) = try ops.release(o.positional[0], lease: lease, wait: o.flags.contains("--wait"))
            let name = FleetMember.name(pool: o.positional[0], index: n)
            if o.flags.contains("--wait") {
                env.out("\(name) is ready again" + (ms.map { String(format: " (reset in %.1f s)", Double($0) / 1000) } ?? ""))
                env.err(String(format: "release to ready: %.1f s", Date().timeIntervalSince(started)))
            } else {
                env.out("\(name) is being reset to the template")
            }
        case "status":
            let o = try Options(rest, values: [], flags: ["-j", "--json"])
            let names = o.positional.isEmpty ? try ops.names() : o.positional
            let all = try names.map { try ops.status($0) }
            if o.flags.contains("-j") || o.flags.contains("--json") {
                json(["pools": all.map { Self.statusJSON($0, host) }])
            } else if all.isEmpty {
                env.out("No pools on \(host.ctx.label). `ycrun pool up` makes one.")
            } else {
                for s in all { printStatus(s, host) }
            }
        case "list":
            for n in try ops.names() { env.out(n) }
        case "down":
            guard rest.count == 1 else { throw YcrunError.usage("pool down <pool>") }
            try ops.down(rest[0])
            env.out("Pool \(rest[0]) is down: its devices, saved runs and records are gone")
        default:
            throw YcrunError.usage("unknown verb `pool \(verb)`\n" + Self.help)
        }
    }

    static func runtime(_ arg: String?, for type: YcodeSimulatorDeviceType, _ ctx: SimHostContext) throws -> SimRuntime {
        if let arg {
            guard let r = ctx.runtimes.first(where: { $0.matches(arg) }) else {
                throw YcrunError("Invalid runtime: \(arg) (`ycrun simctl list runtimes` lists \(ctx.label)'s)")
            }
            return r
        }
        let compatible = ctx.runtimes.filter { $0.platform == type.platform && type.runs(onRuntimeVersion: $0.version) }
        guard let r = compatible.max(by: { DestinationCatalog.compareVersions($0.version ?? "0", $1.version ?? "0") == .orderedAscending }) else {
            throw YcrunError("\(ctx.label) has no \(type.platform) runtime that runs \(type.name); add one with `ycrun remote setup`.")
        }
        return r
    }

    func printStatus(_ s: FleetPoolStatus, _ host: FleetHost) {
        env.out("Pool \(s.name) (\(s.typeName), \(s.runtimeVersion.map { "\(SimDeviceTypes.named(s.typeID)?.platform ?? "iOS") \($0)" } ?? s.runtimeRoot)): "
                + "\(s.summary); leases \(FleetDuration.text(s.ttl))")
        for m in s.members {
            var line = "    \(FleetMember.name(pool: s.name, index: m.index)) (\(SimDevice.udid(path: host.devicePath(m.directory)))) \(m.state.rawValue)"
            if m.isPaused { line += ", paused" }
            if let id = m.leaseID, let e = m.expires {
                line += " \(id)" + (m.client.map { " (\($0))" } ?? "") + ", \(FleetDuration.text(Int(e.timeIntervalSinceNow.rounded()))) left"
            }
            if m.isRunning { line += ", \(FleetLimits.text(m.pss)) PSS" }
            if let ms = m.lastResetMilliseconds { line += String(format: ", last reset %.1f s", Double(ms) / 1000) }
            env.out(line)
        }
        let pss = s.members.reduce(UInt64(0)) { $0 + $1.pss }
        env.out(String(format: "    devices %@ PSS in all; host %@ available, load %.1f on %d CPUs", FleetLimits.text(pss), FleetLimits.text(s.memAvailable), s.load1, s.cpus))
    }

    static func statusJSON(_ s: FleetPoolStatus, _ host: FleetHost) -> [String: Any] {
        [
            "name": s.name, "deviceTypeIdentifier": s.typeID, "runtimeRoot": s.runtimeRoot, "runtimeVersion": s.runtimeVersion ?? "",
            "count": s.count, "leaseSeconds": s.ttl, "created": iso(s.created),
            "host": ["memAvailable": s.memAvailable, "load1": s.load1, "cpus": s.cpus] as [String: Any],
            "devices": s.members.map { m -> [String: Any] in
                var o: [String: Any] = ["index": m.index, "name": FleetMember.name(pool: s.name, index: m.index),
                                        "udid": SimDevice.udid(path: host.devicePath(m.directory)), "state": m.state.rawValue,
                                        "running": m.isRunning, "paused": m.isPaused, "pss": m.pss, "rss": m.rss]
                if let id = m.leaseID { o["lease"] = id }
                if let e = m.expires { o["expires"] = iso(e) }
                if let c = m.client { o["client"] = c }
                if let r = m.lastResetMilliseconds { o["lastResetMilliseconds"] = r }
                return o
            },
        ]
    }

    // MARK: pause, resume

    func pauseOrResume(_ a: [String], _ host: FleetHost, pause: Bool) throws {
        guard a.count == 1 else { throw YcrunError.usage("\(pause ? "pause" : "resume") <device>") }
        let d = try device(a[0], host)
        if pause {
            let t = try FleetPause.pause(d, host: host)
            env.out("Paused \(d.name)")
            env.err("\(t.processes) processes, \(t.threads) threads stopped in \(FleetPause.text(microseconds: t.stoppedMicroseconds))")
        } else {
            let t = try FleetPause.resume(d, host: host)
            env.out("Resumed \(d.name)")
            env.err("running again in \(FleetPause.text(microseconds: t.stoppedMicroseconds)); its control socket answered "
                    + "\(FleetPause.text(microseconds: t.answeredMicroseconds)) after the resume; paused \(FleetDuration.text(t.pausedSeconds))")
        }
    }

    // MARK: state

    func state(_ a: [String], _ host: FleetHost) throws {
        guard let verb = a.first else { throw YcrunError.usage(Self.help) }
        let rest = Array(a.dropFirst())
        switch verb {
        case "save":
            let o = try Options(rest, values: [], flags: ["--overwrite"])
            guard o.positional.count == 2 else { throw YcrunError.usage("state save <device> <name> [--overwrite]") }
            let d = try device(o.positional[0], host)
            let r = try FleetStates.save(d, as: o.positional[1], overwrite: o.flags.contains("--overwrite"), host: host)
            env.out("Saved \(d.name) as \(o.positional[1])" + (r.hasSnapshot ? " (with its saved run: a restore resumes it)" : " (data only: a restore boots it cold)"))
            env.err(String(format: "%@ copy of %@ in %.1f s; saved run %@ (linked)", r.reflink ? "reflink" : "full", FleetLimits.text(r.deviceBytes),
                           Double(r.milliseconds) / 1000, FleetLimits.text(r.snapshotBytes)))
        case "restore":
            guard rest.count == 2 else { throw YcrunError.usage("state restore <name> <device>") }
            let s = try FleetStates.find(rest[0], host: host)
            let d = try device(rest[1], host)
            let (snap, ms) = try FleetStates.restore(s, into: d, host: host)
            env.out("Restored \(s.name) into \(d.name)" + (snap ? "; its next boot resumes the saved run" : "; its next boot is a cold boot"))
            env.err(String(format: "in %.1f s", Double(ms) / 1000))
        case "create":
            guard rest.count == 2 else { throw YcrunError.usage("state create <name> <new device name>") }
            let s = try FleetStates.find(rest[0], host: host)
            guard let type = SimDeviceTypes.named(s.typeID) else { throw YcrunError("unknown device type \(s.typeID)") }
            guard let rt = host.ctx.runtimes.first(where: { $0.root == s.runtimeRoot }) else {
                throw YcrunError("\(s.name)'s runtime is not set up on \(host.ctx.label) any more")
            }
            let dir = RemoteCreatedDevice.directoryName(deviceName: host.ctx.settings.deviceName, typeID: type.id,
                                                        runtimeTag: RemoteSimulatorTarget.runtimeTag(root: rt.root, version: rt.version))
            var created = env.store.createdDevices(of: host.ctx.entry)
            created.append(RemoteCreatedDevice(name: rest[1], typeID: type.id, runtimeRoot: rt.root, directoryName: dir))
            do { try env.store.saveCreatedDevices(created, of: host.ctx.entry) } catch { throw YcrunError("cannot save the device: \(error)") }
            let h = try host.refreshed()
            guard let d = h.ctx.devices.first(where: { $0.directory == dir }) else { throw YcrunError("the new device is not listed") }
            _ = try FleetStates.restore(s, into: d, host: h)
            env.out(d.udid)
        case "list":
            let o = try Options(rest, values: [], flags: ["-j", "--json"])
            let list = try FleetStates.list(host: host)
            if o.flags.contains("-j") || o.flags.contains("--json") {
                json(["states": list.map { s -> [String: Any] in
                    ["name": s.name, "device": s.deviceName, "deviceTypeIdentifier": s.typeID, "runtimeRoot": s.runtimeRoot,
                     "runtimeVersion": s.runtimeVersion ?? "", "created": Self.iso(s.created), "hasSavedRun": s.hasSnapshot,
                     "deviceBytes": s.deviceBytes, "savedRunBytes": s.snapshotBytes]
                }])
            } else if list.isEmpty {
                env.out("No saved states on \(host.ctx.label). `ycrun state save <device> <name>` saves one.")
            } else {
                for s in list {
                    env.out("\(s.name): \(s.deviceName) (\(SimDeviceTypes.named(s.typeID)?.name ?? s.typeID), \(s.runtimeVersion ?? "?")), "
                            + "saved \(Self.iso(s.created)), \(FleetLimits.text(s.deviceBytes))" + (s.hasSnapshot ? " + saved run" : ""))
                }
            }
        case "delete":
            guard rest.count == 1 else { throw YcrunError.usage("state delete <name>") }
            try FleetStates.delete(rest[0], host: host)
            env.out("Deleted \(rest[0])")
        default:
            throw YcrunError.usage("unknown verb `state \(verb)`\n" + Self.help)
        }
    }

    // MARK: limits

    func limits(_ a: [String], _ host: FleetHost) throws {
        let verb = a.first ?? ""
        let rest = Array(a.dropFirst())
        let dir = host.limitsDirectory
        switch verb {
        case "", "-j", "--json":
            let r = FleetLimits.parseReport(try host.run(FleetLimits.reportCommand(ctx: host.ctx), timeout: 60, what: "read the host's limits"))
            if verb.isEmpty {
                env.out(String(format: "Host: %@ of %@ memory available, load %.1f on %d CPUs; per-device limits %@",
                               FleetLimits.text(r.memAvailable), FleetLimits.text(r.memTotal), r.load1, r.cpus,
                               r.cgroups ? "apply (systemd user scopes, cgroups v2)" : "cannot apply here (no systemd user manager with cgroups v2)"))
                env.out("Admission: " + (r.admission.enabled
                    ? "a device starts while \(FleetLimits.text(r.admission.reserve)) stays free after its share (\(FleetLimits.text(r.admission.deviceMemory)) without a limit) "
                        + String(format: "and the load is at most %.2f per CPU", r.admission.maxLoadPerCPU)
                    : "off"))
                let names = Dictionary(uniqueKeysWithValues: host.ctx.devices.map { ($0.directory, $0.name) })
                for (d, l) in r.limits.sorted(by: { $0.key < $1.key }) { env.out("    \(names[d] ?? d): \(l.summary)") }
            } else {
                json(["memAvailable": r.memAvailable, "memTotal": r.memTotal, "load1": r.load1, "cpus": r.cpus, "cgroups": r.cgroups,
                      "admission": ["enabled": r.admission.enabled, "minFreeMemory": r.admission.reserve, "deviceMemory": r.admission.deviceMemory,
                                    "maxLoadPerCPU": r.admission.maxLoadPerCPU] as [String: Any],
                      "devices": r.limits.mapValues { l -> [String: Any] in
                          var o: [String: Any] = [:]
                          if let m = l.memory { o["memory"] = m }
                          if let c = l.cpus { o["cpus"] = c }
                          return o
                      }] as [String: Any])
            }
        case "set":
            let o = try Options(rest, values: ["--memory", "--cpus"], flags: [])
            guard o.positional.count == 1, o.values["--memory"] != nil || o.values["--cpus"] != nil else {
                throw YcrunError.usage("limits set <device> [--memory <size>] [--cpus <n>]")
            }
            let d = try device(o.positional[0], host)
            let file = FleetLimits.limitsFile(directory: d.directory, ctx: host.ctx)
            var l = FleetLimits.DeviceLimits.parse(host.ctx.shell.run("cat \(shq(file)) 2>/dev/null", timeout: 30).text)
            if let m = try o.size("--memory") { l.memory = m }
            if let c = o.values["--cpus"] { guard let v = Double(c), v > 0 else { throw YcrunError.usage("--cpus takes a number") }; l.cpus = v }
            try host.run("mkdir -p \(shq(dir)) && printf '%s' \(shq(l.fileText)) > \(shq(file))", what: "save the limits")
            env.out("\(d.name): \(l.summary)" + (d.state == .shutdown ? "" : " (from its next start)"))
        case "clear":
            guard rest.count == 1 else { throw YcrunError.usage("limits clear <device>") }
            let d = try device(rest[0], host)
            try host.run("rm -f \(shq(FleetLimits.limitsFile(directory: d.directory, ctx: host.ctx)))", what: "clear the limits")
            env.out("\(d.name): no limits" + (d.state == .shutdown ? "" : " (from its next start)"))
        case "admission":
            let o = try Options(rest, values: ["--min-free-memory", "--device-memory", "--max-load"], flags: ["--on", "--off"])
            var adm = FleetLimits.parseReport(host.ctx.shell.run(FleetLimits.reportCommand(ctx: host.ctx, directories: ["-"]), timeout: 60).text).admission
            if let m = try o.size("--min-free-memory") { adm.reserve = m }
            if let m = try o.size("--device-memory") { adm.deviceMemory = m }
            if let l = o.values["--max-load"] { guard let v = Double(l), v > 0 else { throw YcrunError.usage("--max-load takes a number") }; adm.maxLoadPerCPU = v }
            if o.flags.contains("--on") { adm.enabled = true }
            if o.flags.contains("--off") { adm.enabled = false }
            try host.run("mkdir -p \(shq(dir)) && printf '%s' \(shq(adm.fileText)) > \(shq(dir + "/admission.conf"))", what: "save the admission rules")
            env.out(adm.fileText.trimmingCharacters(in: .newlines))
        case "check":
            guard !rest.isEmpty else { throw YcrunError.usage("limits check <device>…") }
            let list = try rest.map { try device($0, host) }
            try FleetLimits.admit(list, ctx: host.ctx, env: YcrunEnvironment.withoutOverride(env))
            env.out("\(list.count == 1 ? list[0].name : "\(list.count) devices") may start now")
        default:
            throw YcrunError.usage("unknown verb `limits \(verb)`\n" + Self.help)
        }
    }
}

extension YcrunEnvironment {
    /// The same environment without `YCRUN_ADMISSION=off` (`limits check` always checks).
    static func withoutOverride(_ e: YcrunEnvironment) -> YcrunEnvironment {
        var c = e
        c.environment["YCRUN_ADMISSION"] = nil
        return c
    }
}
