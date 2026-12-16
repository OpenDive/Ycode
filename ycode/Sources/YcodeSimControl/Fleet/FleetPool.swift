// Warm device pools (docs/beta7/b7-pool.md §1). A pool is N devices of one
// type and runtime, cloned from a template, booted and waiting at the home
// screen. `take` leases one at once; `release` returns it and puts it back
// to the template's state: its run is ended without a save, its directory
// replaced by a copy of the template's (made ahead, while it was leased) and
// its saved run by the template's, relocated to its own path; the launcher
// then restores it in place, which takes seconds instead of a boot.
//
// Everything a pool knows lives on its host, under
// `<data>/ycrun/pools/<pool>` (pool.conf, the template's saved run, and per
// member: state, lease, its own relocated saved run and its reset script),
// and every change is made under the pool's lock (`flock`), so several
// clients (CI jobs, agents, both IDEs) can share one pool. Leases expire:
// any pool command returns an expired lease's device and restarts a member
// whose run ended, on the host, in the background.

import Foundation
import YcodeIDECore

public enum FleetMemberState: String, Sendable, Codable, CaseIterable {
    /// Being made (pool up).
    case preparing
    /// Booting (pool up, or after a reset).
    case booting
    /// Booted at the home screen, not leased.
    case ready
    case leased
    /// Being put back to the template's state.
    case resetting
    /// Its boot or reset failed (see its reset.log); the next pool command tries again.
    case failed
}

public struct FleetMember: Equatable, Sendable {
    public var index: Int
    public var directory: String
    public var state: FleetMemberState
    public var leaseID: String?
    public var expires: Date?
    public var client: String?
    public var isRunning: Bool
    public var isPaused: Bool
    /// Proportional set size of the device's processes (shared pages counted in part), bytes.
    public var pss: UInt64
    public var rss: UInt64
    /// The last reset: from release to booted again, milliseconds.
    public var lastResetMilliseconds: Int?

    public init(index: Int, directory: String, state: FleetMemberState, leaseID: String? = nil, expires: Date? = nil, client: String? = nil,
                isRunning: Bool = false, isPaused: Bool = false, pss: UInt64 = 0, rss: UInt64 = 0, lastResetMilliseconds: Int? = nil) {
        self.index = index
        self.directory = directory
        self.state = state
        self.leaseID = leaseID
        self.expires = expires
        self.client = client
        self.isRunning = isRunning
        self.isPaused = isPaused
        self.pss = pss
        self.rss = rss
        self.lastResetMilliseconds = lastResetMilliseconds
    }

    /// "<pool> <n>": the device's name.
    public static func name(pool: String, index: Int) -> String { "\(pool) \(index)" }
    /// "<pool>-<n>": its directory under `<data>/devices`.
    public static func directory(pool: String, index: Int) -> String { "\(pool)-\(index)" }
}

public struct FleetPoolStatus: Equatable, Sendable {
    public var name: String
    public var typeID: String
    public var runtimeRoot: String
    public var runtimeVersion: String?
    public var count: Int
    /// The default lease time, seconds.
    public var ttl: Int
    public var created: Date
    public var members: [FleetMember]
    /// Host numbers when the status was read.
    public var memAvailable: UInt64 = 0
    public var load1 = 0.0
    public var cpus = 1
    /// Members the status command started resetting (expired leases, ended runs).
    public var resetStarted: [Int] = []

    public init(name: String, typeID: String, runtimeRoot: String, runtimeVersion: String?, count: Int, ttl: Int, created: Date, members: [FleetMember]) {
        self.name = name
        self.typeID = typeID
        self.runtimeRoot = runtimeRoot
        self.runtimeVersion = runtimeVersion
        self.count = count
        self.ttl = ttl
        self.created = created
        self.members = members
    }

    public func count(_ s: FleetMemberState) -> Int { members.filter { $0.state == s }.count }

    /// "3 ready · 1 leased".
    public var summary: String {
        let parts = FleetMemberState.allCases.compactMap { s -> String? in
            let n = count(s)
            return n == 0 ? nil : "\(n) \(s.rawValue)"
        }
        return parts.isEmpty ? "no devices" : parts.joined(separator: " · ")
    }

    public var typeName: String { SimDeviceTypes.named(typeID)?.name ?? typeID }
}

public enum FleetPool {
    /// The pool's config file.
    public static func confText(name: String, type: YcodeSimulatorDeviceType, runtime: SimRuntime, count: Int, ttl: Int) -> String {
        "name=\(name)\ntype=\(type.id)\nruntime=\(runtime.root)\nruntime-version=\(runtime.version ?? "")\ncount=\(count)\nttl=\(ttl)\n"
            + "created=\(Int(Date().timeIntervalSince1970))\ntemplate=\(name)-template\n"
    }

    // MARK: Shell pieces shared by the commands

    /// Shell functions every pool command defines (P, R: the pool's and ycrun's folders):
    /// `pidof_member`, `alive`, `set_state`, `spawn_reset`, and `reconcile`, which
    /// returns expired leases' devices and restarts members whose run ended.
    static func prelude(pool: String, host: FleetHost) -> String {
        "P=\(shq(host.poolDirectory(pool))); R=\(shq(host.root)); [ -f \"$P/pool.conf\" ] || exit 7; now=$(date +%s); "
            + "pidof_member() { cat \"$R/$(cat \"$1/device\").pid\" 2>/dev/null; }; "
            + "alive() { p=$(pidof_member \"$1\"); [ -n \"$p\" ] && kill -0 \"$p\" 2>/dev/null; }; "
            + "spawn_reset() { echo resetting > \"$1/state\"; rm -f \"$1/lease\"; "
            + "setsid nohup sh \"$1/reset.sh\" >> \"$1/reset.log\" 2>&1 < /dev/null 9>&- & echo $! > \"$1/reset.pid\"; echo \"YCRUN-RESET $(basename \"$1\")\"; }; "
            + "reconcile() { for m in \"$P\"/members/*; do [ -d \"$m\" ] || continue; st=$(cat \"$m/state\" 2>/dev/null); "
            + "if [ \"$st\" = leased ]; then exp=$(cut -d' ' -f2 \"$m/lease\" 2>/dev/null); "
            + "if [ -n \"$exp\" ] && [ \"$exp\" -le \"$now\" ]; then spawn_reset \"$m\"; fi; "
            + "elif [ \"$st\" = ready ] && ! alive \"$m\"; then spawn_reset \"$m\"; "
            + "elif [ \"$st\" = failed ] || { [ \"$st\" = resetting ] || [ \"$st\" = booting ]; } && ! kill -0 \"$(cat \"$m/reset.pid\" 2>/dev/null)\" 2>/dev/null; then "
            + "[ \"$st\" = failed ] && [ \"$(cat \"$m/failures\" 2>/dev/null || echo 0)\" -ge 3 ] || spawn_reset \"$m\"; fi; done; }; "
    }

    /// The pool's lock (fd 9), then the reconciliation.
    static func locked(pool: String, host: FleetHost) -> String {
        prelude(pool: pool, host: host) + "exec 9>>\"$P/.lock\"; flock 9; reconcile; "
    }

    /// Prints the pool, its members and the host's numbers (after reconciling).
    public static func statusCommand(pool: String, host: FleetHost) -> String {
        locked(pool: pool, host: host)
            + "sed 's/^/YCRUN-POOLCONF /' \"$P/pool.conf\"; "
            + "for m in \"$P\"/members/*; do [ -d \"$m\" ] || continue; n=$(basename \"$m\"); d=$(cat \"$m/device\"); st=$(cat \"$m/state\"); "
            + "set -- $(cat \"$m/lease\" 2>/dev/null) - 0 -; id=$1; exp=$2; cl=$3; run=0; pause=0; pss=0; rss=0; "
            + "p=$(pidof_member \"$m\"); if [ -n \"$p\" ] && kill -0 \"$p\" 2>/dev/null; then run=1; [ -f \"$R/$d.paused\" ] && pause=1; "
            + "for q in $(ps -s \"$p\" -o pid=); do v=$(awk '/^Pss:/{print $2}' /proc/$q/smaps_rollup 2>/dev/null); pss=$((pss + ${v:-0})); "
            + "v=$(awk '/^VmRSS:/{print $2}' /proc/$q/status 2>/dev/null); rss=$((rss + ${v:-0})); done; fi; "
            + "last=$(tail -n 1 \"$m/times\" 2>/dev/null | cut -d' ' -f2); "
            + "echo \"YCRUN-MEMBER $n $d $st $id $exp $cl $run $pause $pss $rss ${last:--}\"; done; "
            + "awk '/^MemAvailable:/{print \"YCRUN-HOST mem\", $2}' /proc/meminfo; read l1 rest < /proc/loadavg; echo \"YCRUN-HOST load $l1\"; "
            + "echo \"YCRUN-HOST cpus $(nproc)\""
    }

    /// Leases a ready member. Prints `YCRUN-LEASE <n> <dir> <id> <expires>`; exit 4: none is ready.
    public static func takeCommand(pool: String, host: FleetHost, id: String, ttl: Int?, client: String) -> String {
        let t = ttl.map(String.init) ?? "$(sed -n 's/^ttl=//p' \"$P/pool.conf\")"
        // (Inside the double-quoted echo a quoted id would print its quotes: lease ids are letters, digits and dashes.)
        let id = id.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        return locked(pool: pool, host: host)
            + "for m in $(ls -d \"$P\"/members/* | sort -V); do [ \"$(cat \"$m/state\")\" = ready ] && alive \"$m\" || continue; "
            + "exp=$((now + \(t))); echo \(id) \"$exp\" \(shq(client)) > \"$m/lease\"; echo leased > \"$m/state\"; "
            + "echo \"YCRUN-LEASE $(basename \"$m\") $(cat \"$m/device\") \(id) $exp\"; exit 0; done; exit 4"
    }

    /// Extends a lease. Prints `YCRUN-RENEWED <n> <expires>`; exit 6: no such lease.
    public static func renewCommand(pool: String, host: FleetHost, id: String, ttl: Int?) -> String {
        let t = ttl.map(String.init) ?? "$(sed -n 's/^ttl=//p' \"$P/pool.conf\")"
        return locked(pool: pool, host: host)
            + "for m in \"$P\"/members/*; do set -- $(cat \"$m/lease\" 2>/dev/null) x; [ \"$1\" = \(shq(id)) ] && [ \"$(cat \"$m/state\")\" = leased ] || continue; "
            + "exp=$((now + \(t))); echo \"$1 $exp $3\" > \"$m/lease\"; echo \"YCRUN-RENEWED $(basename \"$m\") $exp\"; exit 0; done; exit 6"
    }

    /// Returns a lease (by its id, or the leased device's directory) and starts the member's reset.
    /// Prints `YCRUN-RELEASED <n> <dir>`; exit 6: no such lease.
    public static func releaseCommand(pool: String, host: FleetHost, lease: String) -> String {
        locked(pool: pool, host: host)
            + "for m in \"$P\"/members/*; do id=$(cut -d' ' -f1 \"$m/lease\" 2>/dev/null); [ \"$(cat \"$m/state\")\" = leased ] || continue; "
            + "[ \"$id\" = \(shq(lease)) ] || [ \"$(cat \"$m/device\")\" = \(shq(lease)) ] || continue; "
            + "date +%s%N > \"$m/released\"; spawn_reset \"$m\" > /dev/null; echo \"YCRUN-RELEASED $(basename \"$m\") $(cat \"$m/device\")\"; exit 0; done; exit 6"
    }

    /// Ends every device of the pool (no saves), its resets and the template, and removes the pool's
    /// records; the devices' directories and saved runs are erased by the launcher afterwards.
    public static func downCommand(pool: String, host: FleetHost, devices: [SimDevice], warm: FleetHost.WarmInfo? = nil) -> String {
        var s = prelude(pool: pool, host: host) + "exec 9>>\"$P/.lock\"; flock 9; "
            + "for m in \"$P\"/members/*; do [ -d \"$m\" ] || continue; echo down > \"$m/state\"; "
            + "r=$(cat \"$m/reset.pid\" 2>/dev/null); [ -n \"$r\" ] && kill -KILL \"$r\" 2>/dev/null; done; "
        for d in devices {
            s += FleetHost.killCommand(pidFile: host.ctx.pidFile(d), pausedFile: host.pausedFile(d.directory)) + "; "
            s += "rm -rf -- \(shq(spare(d.path))) \(shq(spare(d.path) + ".tmp")); rm -f \(shq(spare(d.path) + ".ok")) \(shq(host.ctx.logFile(d))); "
            s += "rm -f \(shq(FleetLimits.limitsFile(directory: d.directory, ctx: host.ctx))); "
            s += "\(shq(host.ctx.settings.simdPath)) --erase --device \(shq(d.path)) >/dev/null 2>&1 9>&-; "
            // The launcher's folders for the device (its saved run, frames and logs).
            if let w = warm {
                for dir in [w.snapshots, w.runs] {
                    s += "rm -rf -- \(shq((dir as NSString).deletingLastPathComponent + "/" + d.directory)); "
                }
            }
        }
        return s + "t=\"$P.trash.$$\"; mv \"$P\" \"$t\" && rm -rf -- \"$t\"; echo YCRUN-DOWN"
    }

    /// The spare copy of the template made for a member while it is leased.
    public static func spare(_ devicePath: String) -> String {
        (devicePath as NSString).deletingLastPathComponent + "/." + (devicePath as NSString).lastPathComponent + ".spare"
    }

    /// A member's reset script (`members/<n>/reset.sh`), run detached on the host:
    /// end the run (no save), put the template's copy and the member's own
    /// saved run in place, start the device, wait for its home screen, mark it
    /// ready, then make the next spare copy.
    public static func resetScript(pool: String, member: Int, device d: SimDevice, template: SimDevice, info: FleetHost.WarmInfo,
                                   id: String, host: FleetHost, homeTimeout: Int = 300) -> String {
        let m = host.poolDirectory(pool) + "/members/\(member)"
        let spare = spare(d.path)
        return """
        #!/bin/sh
        # ycrun pool \(pool), device \(member) (docs/beta7/b7-pool.md §1): back to the template's state.
        P=\(shq(host.poolDirectory(pool))); m=\(shq(m)); dev=\(shq(d.path)); tdev=\(shq(template.path)); spare=\(shq(spare))
        log=\(shq(host.ctx.logFile(d))); SR=\(shq(info.snapshots))
        state() { ( flock 9; [ "$(cat "$m/state" 2>/dev/null)" = down ] && exit 1; echo "$1" > "$m/state" ) 9>>"$P/.lock"; }
        fail() { echo "$(date -Is) reset failed: $1"; n=$(cat "$m/failures" 2>/dev/null || echo 0); echo $((n + 1)) > "$m/failures"; state failed; exit 1; }
        t0=$(date +%s%N); [ -f "$m/released" ] && t0=$(cat "$m/released"); rm -f "$m/released"
        echo "$(date -Is) reset"
        \(FleetHost.killCommand(pidFile: host.ctx.pidFile(d), pausedFile: host.pausedFile(d.directory)))
        mkdir -p "$SR"; exec 8>>"$SR/.lock"; flock 8
        if [ -e "$dev" ]; then tr="$(dirname "$dev")/.trash-$(basename "$dev").$(date +%s%N)"; mv "$dev" "$tr"; setsid nohup rm -rf -- "$tr" </dev/null >/dev/null 2>&1 8>&- 9>&- & fi
        if [ -f "$spare.ok" ] && [ -d "$spare" ]; then rm -f "$spare.ok"; mv "$spare" "$dev"; copy=spare; else rm -rf -- "$spare"; cp -a --reflink=auto "$tdev" "$dev" || fail "copy"; copy=copied; fi
        \(FleetStates.installSnapshotScript(source: m + "/snapshot", device: d.path, info: info, id: id))
        exec 8>&-
        t1=$(date +%s%N)
        state booting || exit 0
        sh -c \(shq(host.startCommand(d))) || fail "start"
        i=0; while [ $i -lt \(homeTimeout * 2) ]; do grep -q 'ycode-sim: home screen at' "$log" 2>/dev/null && break
          p=$(cat \(shq(host.ctx.pidFile(d))) 2>/dev/null); kill -0 "$p" 2>/dev/null || fail "the device stopped while starting"; sleep 0.5; i=$((i + 1)); done
        grep -q 'ycode-sim: home screen at' "$log" || fail "no home screen in \(homeTimeout) s"
        t2=$(date +%s%N); state ready || exit 0; rm -f "$m/failures"
        echo "reset $(( (t2 - t0) / 1000000 )) $copy $(( (t1 - t0) / 1000000 ))" >> "$m/times"
        echo "$(date -Is) ready: $(( (t2 - t0) / 1000000 )) ms ($copy; directory and saved run in place after $(( (t1 - t0) / 1000000 )) ms)"
        if [ ! -d "$spare" ]; then ionice -c3 nice -n 19 cp -a --reflink=auto "$tdev" "$spare.tmp" && mv "$spare.tmp" "$spare" && touch "$spare.ok"; fi
        """
    }

    // MARK: Reading the answers

    public static func parseStatus(_ text: String) -> FleetPoolStatus? {
        var conf: [String: String] = [:]
        var members: [FleetMember] = []
        var mem: UInt64 = 0, load = 0.0, cpus = 1
        var resets: [Int] = []
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            let p = line.split(separator: " ").map(String.init)
            switch p.first {
            case "YCRUN-POOLCONF":
                let kv = line.dropFirst("YCRUN-POOLCONF ".count).split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 { conf[kv[0]] = kv[1] }
            case "YCRUN-MEMBER" where p.count == 12:
                guard let n = Int(p[1]), let st = FleetMemberState(rawValue: p[3]) else { continue }
                let exp = Double(p[5]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
                members.append(FleetMember(index: n, directory: p[2], state: st, leaseID: p[4] == "-" ? nil : p[4], expires: exp,
                                           client: p[6] == "-" ? nil : p[6], isRunning: p[7] == "1", isPaused: p[8] == "1",
                                           pss: (UInt64(p[9]) ?? 0) * 1024, rss: (UInt64(p[10]) ?? 0) * 1024, lastResetMilliseconds: Int(p[11])))
            case "YCRUN-HOST" where p.count == 3:
                switch p[1] {
                case "mem": mem = (UInt64(p[2]) ?? 0) * 1024
                case "load": load = Double(p[2]) ?? 0
                case "cpus": cpus = Int(p[2]) ?? 1
                default: break
                }
            case "YCRUN-RESET" where p.count == 2:
                if let n = Int(p[1]) { resets.append(n) }
            default: break
            }
        }
        guard let name = conf["name"], let type = conf["type"], let rt = conf["runtime"] else { return nil }
        var s = FleetPoolStatus(name: name, typeID: type, runtimeRoot: rt, runtimeVersion: conf["runtime-version"].flatMap { $0.isEmpty ? nil : $0 },
                                count: Int(conf["count"] ?? "") ?? members.count, ttl: Int(conf["ttl"] ?? "") ?? 1800,
                                created: Date(timeIntervalSince1970: Double(conf["created"] ?? "0") ?? 0), members: members.sorted { $0.index < $1.index })
        s.memAvailable = mem
        s.load1 = load
        s.cpus = cpus
        s.resetStarted = resets
        return s
    }

    /// One lease, as `take` prints it.
    public struct Lease: Equatable, Sendable {
        public var id: String
        public var member: Int
        public var directory: String
        public var expires: Date
    }

    public static func parseLease(_ text: String) -> Lease? {
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("YCRUN-LEASE ") {
            let p = line.split(separator: " ").map(String.init)
            guard p.count == 5, let n = Int(p[1]), let e = Double(p[4]) else { continue }
            return Lease(id: p[3], member: n, directory: p[2], expires: Date(timeIntervalSince1970: e))
        }
        return nil
    }

    /// A new lease id: "lease-" and 12 hex digits.
    public static func newLeaseID() -> String {
        "lease-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)
    }

    /// The pools on a host (their names).
    public static func listCommand(host: FleetHost) -> String {
        "for f in \(shq(host.root))/pools/*/pool.conf; do [ -f \"$f\" ] && echo \"YCRUN-POOLNAME $(basename \"$(dirname \"$f\")\")\"; done; true"
    }

    public static func parseNames(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { $0.hasPrefix("YCRUN-POOLNAME ") ? String($0.dropFirst("YCRUN-POOLNAME ".count)) : nil }.sorted()
    }
}
