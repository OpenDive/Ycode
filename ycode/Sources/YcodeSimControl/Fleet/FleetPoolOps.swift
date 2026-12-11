// The pool operations (docs/beta7/b7-pool.md §1), for `ycrun pool` and both
// IDEs' Device Hub: bring a pool up (template, members), read its status,
// take, renew and release leases, bring it down.

import Foundation
import YcodeIDECore

public struct FleetPoolOps: Sendable {
    public var host: FleetHost
    /// Progress lines (standard error on the command line, the hub's banner).
    public var progress: @Sendable (String) -> Void

    public init(host: FleetHost, progress: @escaping @Sendable (String) -> Void = { _ in }) {
        self.host = host
        self.progress = progress
    }

    /// How long a template's first boot may take (a new device migrates its data first).
    public var templateBootTimeout: TimeInterval = 1500
    /// How long members may take to come up.
    public var membersTimeout: TimeInterval = 900
    /// A template is saved at least this long after its home screen (snapshot.md §12.3 says 60 s is safe; a busy host needs more).
    public var templateSettleSeconds = 120
    /// How long the template's stop may wait for the guest to go quiet before
    /// it saves (the launcher's `YCODE_WARM_STOP_DEADLINE_MS`; its default 15 s is too short on
    /// a busy host right after a first boot, when hundreds of threads still run).
    public var templateSaveDeadlineMilliseconds = 180_000

    // MARK: Up

    public struct UpRequest: Sendable {
        public var name: String
        public var type: YcodeSimulatorDeviceType
        public var runtime: SimRuntime
        public var count: Int
        public var ttl: Int
        public var fromState: String?
        public var limits: FleetLimits.DeviceLimits

        public init(name: String, type: YcodeSimulatorDeviceType, runtime: SimRuntime, count: Int, ttl: Int = 1800, fromState: String? = nil,
                    limits: FleetLimits.DeviceLimits = .init()) {
            self.name = name
            self.type = type
            self.runtime = runtime
            self.count = count
            self.ttl = ttl
            self.fromState = fromState
            self.limits = limits
        }
    }

    public struct UpResult: Equatable, Sendable {
        /// The template: booted cold (seconds to its save), or taken from a saved state.
        public var templateSeconds: Double
        public var templateFromState: Bool
        /// Seconds from the start of the members' boots to each one's ready state.
        public var membersSeconds: Double
        public var status: FleetPoolStatus
        /// Host paths the relocation rewrote per member, and other fields naming the template (guest paths).
        public var relocated: Int
        public var untouched: Int
    }

    /// The template device of a pool (ycrun's own, not listed).
    public func template(_ name: String, type: YcodeSimulatorDeviceType, runtime: SimRuntime) -> SimDevice {
        host.device(directory: name + "-template", name: name + " template", type: type, runtime: runtime)
    }

    public static let maxCount = 32

    public func up(_ q: UpRequest) throws -> UpResult {
        try FleetName.validate(q.name, what: "Pool")
        guard (1...Self.maxCount).contains(q.count) else { throw YcrunError.usage("--count is 1 to \(Self.maxCount)") }
        guard q.runtime.platform == q.type.platform, q.type.runs(onRuntimeVersion: q.runtime.version) else {
            throw YcrunError("Incompatible device: \(q.type.name) does not run on \(q.runtime.name)")
        }
        var h = host
        let P = h.poolDirectory(q.name)
        let exists = h.ctx.shell.run("[ -e \(shq(P)) ]", timeout: 30)
        if exists.ok { throw YcrunError("A pool named \(q.name) exists on \(h.ctx.label): `ycrun pool status \(q.name)`, or `ycrun pool down \(q.name)` first") }
        let state = try q.fromState.map { try FleetStates.find($0, host: h) }
        if let state, !state.hasSnapshot {
            throw YcrunError("\(state.name) has no saved run (its device was not saved at its last stop), so devices made from it would boot cold")
        }
        // Admission for every device at once (the template only when it boots).
        let members = (1...q.count).map { FleetMember.directory(pool: q.name, index: $0) }
        var admitted = members.map { h.device(directory: $0, name: $0, type: q.type, runtime: q.runtime) }
        if state == nil { admitted.append(template(q.name, type: q.type, runtime: q.runtime)) }
        try FleetLimits.admit(admitted, ctx: h.ctx, env: h.env, limits: q.limits)

        // The members are created devices of the host, so every ycrun verb and the IDEs see them.
        var created = h.env.store.createdDevices(of: h.ctx.entry)
        created.removeAll { members.contains($0.directoryName) }
        for (i, dir) in members.enumerated() {
            created.append(RemoteCreatedDevice(name: FleetMember.name(pool: q.name, index: i + 1), typeID: q.type.id, runtimeRoot: q.runtime.root, directoryName: dir))
        }
        do { try h.env.store.saveCreatedDevices(created, of: h.ctx.entry) } catch { throw YcrunError("cannot save the pool's devices: \(error)") }
        h = try h.refreshed()

        var setup = "set -e; P=\(shq(P)); mkdir -p \"$P/members\"; printf '%s' \(shq(FleetPool.confText(name: q.name, type: q.type, runtime: q.runtime, count: q.count, ttl: q.ttl))) > \"$P/pool.conf\"; "
        for (i, dir) in members.enumerated() {
            setup += "mkdir -p \"$P/members/\(i + 1)\"; echo \(shq(dir)) > \"$P/members/\(i + 1)/device\"; echo preparing > \"$P/members/\(i + 1)/state\"; "
        }
        if !q.limits.isEmpty {
            setup += "mkdir -p \(shq(h.limitsDirectory)); "
            for dir in members { setup += "printf '%s' \(shq(q.limits.fileText)) > \(shq(FleetLimits.limitsFile(directory: dir, ctx: h.ctx))); " }
        }
        try h.run(setup, what: "make the pool's records")

        // The template.
        let t = template(q.name, type: q.type, runtime: q.runtime)
        let tinfo = try h.warmInfo(t)
        if tinfo.timeoutMS < 4 * 3_600_000 {
            progress("Note: runs on \(h.ctx.label) stop after \(FleetDuration.text(tinfo.timeoutMS / 1000)) (YCODE_SIM_TIMEOUT_MS in ycode-sim.conf); "
                     + "a pool restarts a ready device whose run ended, at the next pool command.")
        }
        if q.count > tinfo.slots {
            progress("Note: the launcher on \(h.ctx.label) has \(tinfo.slots) boot slots and a running device holds one for its whole run, "
                     + "so only \(tinfo.slots) of the \(q.count) devices run at once (YCODE_SIM_SLOTS in ycode-sim.conf raises it).")
        }
        let started = Date()
        if let state {
            progress("Template: from the saved state \(state.name)")
            try FleetStates.restore(state, into: t, host: h)
        } else {
            try bootAndSaveTemplate(t, info: tinfo)
        }
        let templateSeconds = Date().timeIntervalSince(started)
        try h.run("SR=\(shq(tinfo.snapshots)); c=\"$SR/current\"; id=$(sed -n 3p \"$c/ycode-warm.stamp\" 2>/dev/null); "
                  + "[ -n \"$id\" ] && [ \"$(cat \"$SR/device-sync\" 2>/dev/null)\" = \"$id\" ] || { echo 'the template has no saved run'; exit 1; }; "
                  + "rm -rf -- \(shq(P))/template.snapshot; cp -al \"$c\" \(shq(P))/template.snapshot 2>/dev/null || cp -a --reflink=auto \"$c\" \(shq(P))/template.snapshot",
                  timeout: 600, what: "keep the template's saved run")

        // Each member: its own relocated saved run and reset script.
        var relocated = 0, untouched = 0
        for (i, dir) in members.enumerated() {
            let n = i + 1
            guard let d = h.ctx.devices.first(where: { $0.directory == dir }) else { throw YcrunError("the pool's device \(dir) is not listed") }
            let info = try h.warmInfo(d)
            let m = P + "/members/\(n)"
            let out = try h.run("m=\(shq(m)); rm -rf -- \"$m/snapshot\" \"$m/snapshot.tmp\"; "
                                + "{ cp -al \(shq(P))/template.snapshot \"$m/snapshot.tmp\" 2>/dev/null || cp -a --reflink=auto \(shq(P))/template.snapshot \"$m/snapshot.tmp\"; } && "
                                + "\(shq(info.simd)) --relocate-snapshot \(shq(P))/template.snapshot \"$m/snapshot.tmp\" \(shq(t.path)) \(shq(d.path)) && "
                                + "mv \"$m/snapshot.tmp\" \"$m/snapshot\"", timeout: 600, what: "relocate the template's saved run for \(d.name)")
            if let line = out.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("relocated: ") }) {
                let nums = line.split(separator: " ").compactMap { Int($0.trimmingCharacters(in: .punctuationCharacters)) }
                if nums.count >= 2 { relocated = nums[0]; untouched = nums[1] }
            }
            let script = FleetPool.resetScript(pool: q.name, member: n, device: d, template: t, info: info,
                                               id: "ycrun-pool-\(q.name)-\(n)", host: h)
            let w = h.ctx.shell.run("cat > \(shq(m + "/reset.sh"))", input: Data(script.utf8), timeout: 60)
            guard w.ok else { throw YcrunError("could not write \(d.name)'s reset script: \(SimctlFormat.lastLines(w))") }
        }
        progress("Starting \(q.count) device\(q.count == 1 ? "" : "s") from the template")
        let membersStart = Date()
        try h.run(FleetPool.locked(pool: q.name, host: h) + "for m in \"$P\"/members/*; do spawn_reset \"$m\"; done",
                  what: "start the pool's devices")
        let status = try waitUntilSettled(q.name, timeout: membersTimeout) { s in
            progress("  \(s.summary)")
        }
        return UpResult(templateSeconds: templateSeconds, templateFromState: state != nil, membersSeconds: Date().timeIntervalSince(membersStart),
                        status: status, relocated: relocated, untouched: untouched)
    }

    /// Boots the template cold, waits until it has settled at its home screen, and stops it with a save.
    func bootAndSaveTemplate(_ t: SimDevice, info: FleetHost.WarmInfo) throws {
        let h = host
        progress("Template: booting \(t.name) (a new device sets itself up first: several minutes)")
        let env = ["YCODE_WARM_STOP_DEADLINE_MS": String(templateSaveDeadlineMilliseconds),
                   "YCODE_WARM_STOP_TIMEOUT_S": String(templateSaveDeadlineMilliseconds / 1000 + 90)]
        let r = h.ctx.shell.run(h.startCommand(t, environment: env), timeout: 60)
        guard r.ok else { throw YcrunError("could not start the template: \(SimctlFormat.lastLines(r))") }
        let start = Date()
        var lastNote = Date.distantPast
        try h.waitBooted(t, timeout: templateBootTimeout) { elapsed in
            if Date().timeIntervalSince(lastNote) > 30 { lastNote = Date(); progress("  booting, \(Int(elapsed)) s") }
        }
        let home = Date()
        progress("Template: home screen after \(Int(home.timeIntervalSince(start))) s; letting it settle")
        let settled = Date().addingTimeInterval(300)
        while !h.ctx.shell.run("[ -f \(shq(info.runs + "/settled")) ]", timeout: 30).ok {
            guard Date() < settled else { throw YcrunError("the template did not settle at its home screen") }
            h.env.sleep(2)
        }
        let more = TimeInterval(templateSettleSeconds) - Date().timeIntervalSince(home)
        if more > 0 { h.env.sleep(more) }
        progress("Template: saving")
        let grace = templateSaveDeadlineMilliseconds / 1000 + 120
        let stop = h.ctx.shell.run(YcrunDeviceFiles.stopCommand(pidFile: h.ctx.pidFile(t), grace: grace), timeout: TimeInterval(grace + 60))
        guard stop.ok, !stop.text.contains("YCRUN-KILLED") else { throw YcrunError("the template did not stop with a save: \(SimctlFormat.lastLines(stop))") }
        let saved = Date().addingTimeInterval(300)
        let check = "SR=\(shq(info.snapshots)); id=$(sed -n 3p \"$SR/current/ycode-warm.stamp\" 2>/dev/null); [ -n \"$id\" ] && [ \"$(cat \"$SR/device-sync\" 2>/dev/null)\" = \"$id\" ]"
        while !h.ctx.shell.run(check, timeout: 30).ok {
            guard Date() < saved else { throw YcrunError("the template's save did not finish (see \(h.ctx.logFile(t)))") }
            h.env.sleep(2)
        }
    }

    /// Polls the pool until no member is preparing, booting or resetting.
    func waitUntilSettled(_ pool: String, timeout: TimeInterval, each: (FleetPoolStatus) -> Void) throws -> FleetPoolStatus {
        let deadline = Date().addingTimeInterval(timeout)
        var last = ""
        while true {
            let s = try status(pool)
            if s.summary != last { last = s.summary; each(s) }
            let busy = s.members.contains { [.preparing, .booting, .resetting].contains($0.state) }
            if !busy || Date() > deadline { return s }
            host.env.sleep(2)
        }
    }

    // MARK: Status, leases, down

    public func names() throws -> [String] {
        FleetPool.parseNames(try host.run(FleetPool.listCommand(host: host), timeout: 60, what: "list the pools"))
    }

    public func status(_ pool: String) throws -> FleetPoolStatus {
        let r = host.ctx.shell.run(FleetPool.statusCommand(pool: pool, host: host), timeout: 60)
        if r.status == 7 { throw YcrunError("No pool named \(pool) on \(host.ctx.label) (`ycrun pool list` lists them)") }
        guard r.ok, let s = FleetPool.parseStatus(r.text) else { throw YcrunError("could not read the pool \(pool): \(SimctlFormat.lastLines(r))") }
        return s
    }

    /// Leases a ready device; with `wait`, waits up to that many seconds for one.
    public func take(_ pool: String, ttl: Int?, wait: TimeInterval, client: String) throws -> (FleetPool.Lease, SimDevice) {
        let deadline = Date().addingTimeInterval(wait)
        let who = String(client.map { $0.isWhitespace ? "_" : $0 }.prefix(64))
        while true {
            let r = host.ctx.shell.run(FleetPool.takeCommand(pool: pool, host: host, id: FleetPool.newLeaseID(), ttl: ttl, client: who.isEmpty ? "-" : who), timeout: 60)
            if r.status == 7 { throw YcrunError("No pool named \(pool) on \(host.ctx.label)") }
            if r.ok, let lease = FleetPool.parseLease(r.text) {
                let d = host.ctx.devices.first { $0.directory == lease.directory }
                    ?? host.device(directory: lease.directory, name: FleetMember.name(pool: pool, index: lease.member), type: .simdDefault,
                                   runtime: SimRuntime(platform: "iOS", version: nil, root: ""))
                return (lease, d)
            }
            guard r.status == 4 else { throw YcrunError("could not take a device from \(pool): \(SimctlFormat.lastLines(r))") }
            guard Date() < deadline else {
                throw YcrunError("No device of \(pool) is ready" + (wait > 0 ? " within \(Int(wait)) s" : "") + " (`ycrun pool status \(pool)`; --wait <seconds> waits)")
            }
            host.env.sleep(1)
        }
    }

    public func renew(_ pool: String, lease: String, ttl: Int?) throws -> Date {
        let r = host.ctx.shell.run(FleetPool.renewCommand(pool: pool, host: host, id: lease, ttl: ttl), timeout: 60)
        if r.status == 6 { throw YcrunError("No lease \(lease) in \(pool) (it ended or expired)") }
        guard r.ok, let line = r.text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("YCRUN-RENEWED ") }),
              let e = line.split(separator: " ").last.flatMap({ Double($0) }) else { throw YcrunError("could not renew \(lease): \(SimctlFormat.lastLines(r))") }
        return Date(timeIntervalSince1970: e)
    }

    /// Returns a lease; with `wait`, waits until its device is ready again and returns the reset's milliseconds.
    @discardableResult
    public func release(_ pool: String, lease: String, wait: Bool) throws -> (member: Int, resetMilliseconds: Int?) {
        let r = host.ctx.shell.run(FleetPool.releaseCommand(pool: pool, host: host, lease: lease), timeout: 60)
        if r.status == 6 { throw YcrunError("No lease \(lease) in \(pool) (it ended or expired)") }
        guard r.ok, let line = r.text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("YCRUN-RELEASED ") }),
              let n = Int(line.split(separator: " ")[1]) else { throw YcrunError("could not release \(lease): \(SimctlFormat.lastLines(r))") }
        guard wait else { return (n, nil) }
        let deadline = Date().addingTimeInterval(membersTimeout)
        while Date() < deadline {
            host.env.sleep(0.5)
            let s = try status(pool)
            guard let m = s.members.first(where: { $0.index == n }) else { break }
            if m.state == .ready { return (n, m.lastResetMilliseconds) }
            if m.state == .failed { throw YcrunError("\(FleetMember.name(pool: pool, index: n)) did not come back (see \(host.poolDirectory(pool))/members/\(n)/reset.log)") }
        }
        throw YcrunError("\(FleetMember.name(pool: pool, index: n)) was not ready again within \(Int(membersTimeout)) s")
    }

    public func down(_ pool: String) throws {
        let s = try status(pool)
        guard let type = SimDeviceTypes.named(s.typeID) else { throw YcrunError("the pool names an unknown device type \(s.typeID)") }
        let rt = SimRuntime(platform: type.platform, version: s.runtimeVersion, root: s.runtimeRoot)
        var devices = s.members.map { m in
            host.ctx.devices.first { $0.directory == m.directory } ?? host.device(directory: m.directory, name: m.directory, type: type, runtime: rt)
        }
        let t = template(pool, type: type, runtime: rt)
        devices.append(t)
        let warm = try? host.warmInfo(t)
        try host.run(FleetPool.downCommand(pool: pool, host: host, devices: devices, warm: warm), timeout: 900, what: "bring the pool down")
        var created = host.env.store.createdDevices(of: host.ctx.entry)
        let dirs = Set(devices.map(\.directory))
        created.removeAll { dirs.contains($0.directoryName) }
        do { try host.env.store.saveCreatedDevices(created, of: host.ctx.entry) } catch { throw YcrunError("cannot save the devices: \(error)") }
    }
}
