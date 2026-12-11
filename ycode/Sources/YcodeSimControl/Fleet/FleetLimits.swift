// Per-device resource limits and host-wide admission (docs/beta7/b7-pool.md §5).
//
// Limits: a device's run starts inside a systemd user scope with MemoryMax
// and CPUQuota (cgroups v2), when the host's user manager is reachable;
// otherwise the run starts without limits and its log says so. The scope
// has Delegate=yes, so ycode-simd's own scheduling cgroups (scheduling-policy.md
// §4.7) are made inside it rather than in a scope of their own, and the
// limits hold for every thread. The limits live on the host
// (`<data>/ycrun/limits/<device>.conf`) and are read when the run starts,
// so every start (ycrun, a pool, Device Hub) applies them.
//
// Admission: before ycrun starts a device it checks the host's free memory
// and load (`/proc/meminfo`, `/proc/loadavg`) against the host's rules
// (`<data>/ycrun/limits/admission.conf`), and refuses with the numbers.

import Foundation

public enum FleetLimits {
    // MARK: Sizes

    /// "8G", "512m", "8GB", "1.5G" → bytes (powers of 1024, as systemd reads them).
    public static func bytes(_ s: String) -> UInt64? {
        var t = s.trimmingCharacters(in: .whitespaces).uppercased()
        if t.hasSuffix("IB") { t.removeLast(2) } else if t.hasSuffix("B") && t.count > 1 { t.removeLast() }
        let units: [Character: UInt64] = ["K": 1 << 10, "M": 1 << 20, "G": 1 << 30, "T": 1 << 40]
        var unit: UInt64 = 1
        if let last = t.last, let u = units[last] { unit = u; t.removeLast() }
        guard let n = Double(t), n > 0, n.isFinite else { return nil }
        return UInt64(n * Double(unit))
    }

    /// Bytes as systemd's size ("8G", "1536M").
    public static func systemdSize(_ bytes: UInt64) -> String {
        for (unit, letter) in [(UInt64(1) << 40, "T"), (1 << 30, "G"), (1 << 20, "M"), (1 << 10, "K")] where bytes >= unit && bytes % unit == 0 {
            return "\(bytes / unit)\(letter)"
        }
        return "\(bytes)"
    }

    /// "8.0 GB" for people (powers of 1024, one decimal).
    public static func text(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / Double(1 << 30)
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        return String(format: "%.0f MB", Double(bytes) / Double(1 << 20))
    }

    // MARK: A device's limits

    public struct DeviceLimits: Equatable, Sendable {
        public var memory: UInt64?
        /// CPUs (1.5 = 150 % of one CPU).
        public var cpus: Double?

        public init(memory: UInt64? = nil, cpus: Double? = nil) {
            self.memory = memory
            self.cpus = cpus
        }

        public var isEmpty: Bool { memory == nil && cpus == nil }

        /// `<data>/ycrun/limits/<device>.conf`.
        public var fileText: String {
            var s = ""
            if let memory { s += "memory=\(FleetLimits.systemdSize(memory))\n" }
            if let cpus {
                s += "cpus=\(Self.cpuText(cpus))\n"
                s += "cpu-quota=\(Int((cpus * 100).rounded()))%\n"
            }
            return s
        }

        public static func parse(_ text: String) -> DeviceLimits {
            var l = DeviceLimits()
            for line in text.split(whereSeparator: \.isNewline) {
                let kv = line.split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { continue }
                switch kv[0] {
                case "memory": l.memory = FleetLimits.bytes(kv[1])
                case "cpus": l.cpus = Double(kv[1])
                default: break
                }
            }
            return l
        }

        static func cpuText(_ c: Double) -> String { c == c.rounded() ? String(Int(c)) : String(format: "%.2g", c) }

        /// "memory 8.0 GB, 4 CPUs".
        public var summary: String {
            var parts: [String] = []
            if let memory { parts.append("memory \(FleetLimits.text(memory))") }
            if let cpus { parts.append("\(Self.cpuText(cpus)) CPU" + (cpus == 1 ? "" : "s")) }
            return parts.isEmpty ? "no limits" : parts.joined(separator: ", ")
        }
    }

    public static func limitsFile(directory: String, ctx: SimHostContext) -> String {
        ctx.stateDirectory + "/limits/" + directory + ".conf"
    }

    /// The launch command in the device's scope when it has limits and the
    /// host can apply them (read on the host when the run starts).
    public static func wrap(_ launch: String, directory: String, ctx: SimHostContext) -> String {
        let file = shq(limitsFile(directory: directory, ctx: ctx))
        let unit = "ycrun-" + String(directory.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." ? $0 : "_" })
        return "L=\(file); m=; c=; if [ -f \"$L\" ]; then m=$(sed -n 's/^memory=//p' \"$L\"); c=$(sed -n 's/^cpu-quota=//p' \"$L\"); fi; "
            + "if [ -n \"$m$c\" ]; then if command -v systemd-run >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then "
            + "set -- -p Delegate=yes; [ -n \"$m\" ] && set -- \"$@\" -p \"MemoryMax=$m\" -p MemorySwapMax=0; [ -n \"$c\" ] && set -- \"$@\" -p \"CPUQuota=$c\"; "
            + "echo \"ycrun: limits for this run: ${m:+memory $m }${c:+CPU $c}\"; "
            + "exec systemd-run --user --scope --quiet --collect --unit=\(unit)-$$ \"$@\" sh -c \(shq(launch)); "
            + "else echo 'ycrun: the device has limits, but this host has no systemd user manager with cgroups v2: started without them'; fi; fi; "
            + "exec sh -c \(shq(launch))"
    }

    // MARK: Admission

    public struct Admission: Equatable, Sendable {
        public var enabled = true
        /// Memory left free after the device's share (default 4 GB).
        public var reserve: UInt64 = 4 << 30
        /// A device's share when it has no memory limit (default 4 GB).
        public var deviceMemory: UInt64 = 4 << 30
        /// The highest 1-minute load per CPU at which a device still starts (default 2).
        public var maxLoadPerCPU = 2.0

        public init() {}

        public var fileText: String {
            "enabled=\(enabled ? 1 : 0)\nmin-free-memory=\(FleetLimits.systemdSize(reserve))\ndevice-memory=\(FleetLimits.systemdSize(deviceMemory))\n"
                + "max-load=\(maxLoadPerCPU)\n"
        }

        public static func parse(_ text: String) -> Admission {
            var a = Admission()
            for line in text.split(whereSeparator: \.isNewline) {
                let kv = line.split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { continue }
                switch kv[0] {
                case "enabled": a.enabled = kv[1] != "0"
                case "min-free-memory": a.reserve = FleetLimits.bytes(kv[1]) ?? a.reserve
                case "device-memory": a.deviceMemory = FleetLimits.bytes(kv[1]) ?? a.deviceMemory
                case "max-load": a.maxLoadPerCPU = Double(kv[1]) ?? a.maxLoadPerCPU
                default: break
                }
            }
            return a
        }
    }

    /// The host's numbers and rules, and some devices' limits.
    public struct HostReport: Equatable, Sendable {
        public var memAvailable: UInt64 = 0
        public var memTotal: UInt64 = 0
        public var load1 = 0.0
        public var cpus = 1
        public var cgroups = false
        public var admission = Admission()
        public var limits: [String: DeviceLimits] = [:]

        public init() {}

        /// Whether `count` more devices with these limits may start now, and why not.
        public func admit(_ list: [DeviceLimits], names: [String]) -> (Bool, String) {
            guard admission.enabled else { return (true, "admission checks are off") }
            let need = list.reduce(UInt64(0)) { $0 + ($1.memory ?? admission.deviceMemory) }
            let who = names.count == 1 ? names[0] : "\(names.count) devices"
            if memAvailable < need + admission.reserve {
                return (false, "not starting \(who): the host has \(FleetLimits.text(memAvailable)) of memory available; "
                        + "\(names.count == 1 ? "the device needs" : "they need") \(FleetLimits.text(need)) and \(FleetLimits.text(admission.reserve)) stays free "
                        + "(`ycrun limits admission` sets the rules; YCRUN_ADMISSION=off skips the check)")
            }
            let perCPU = load1 / Double(max(cpus, 1))
            if perCPU > admission.maxLoadPerCPU {
                return (false, String(format: "not starting %@: the host's load is %.1f on %d CPUs (%.2f per CPU, the limit is %.2f; "
                                      + "`ycrun limits admission --max-load` sets it; YCRUN_ADMISSION=off skips the check)",
                                      who, load1, cpus, perCPU, admission.maxLoadPerCPU))
            }
            return (true, "\(FleetLimits.text(memAvailable)) available, load \(String(format: "%.1f", load1)) on \(cpus) CPUs")
        }
    }

    /// One command: the host's memory, load, CPUs, cgroup support, admission
    /// rules and the limits of the named devices (all of them when empty).
    public static func reportCommand(ctx: SimHostContext, directories: [String] = []) -> String {
        let dir = shq(ctx.stateDirectory + "/limits")
        let names = directories.isEmpty ? "$(cd \(dir) 2>/dev/null && ls *.conf 2>/dev/null | sed 's/\\.conf$//' | grep -vx admission)"
            : directories.map(shq).joined(separator: " ")
        return "awk '/^MemAvailable:/{print \"MEM\", $2} /^MemTotal:/{print \"TOTAL\", $2}' /proc/meminfo; "
            + "read l1 l5 l15 rest < /proc/loadavg; echo \"LOAD $l1\"; echo \"CPUS $(nproc)\"; "
            + "if command -v systemd-run >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1 "
            + "&& [ -f /sys/fs/cgroup/cgroup.controllers ]; then echo CGROUPS yes; else echo CGROUPS no; fi; "
            + "[ -f \(dir)/admission.conf ] && sed 's/^/ADMISSION /' \(dir)/admission.conf; "
            + "for n in \(names); do [ -f \(dir)/\"$n\".conf ] && sed \"s|^|LIMIT $n |\" \(dir)/\"$n\".conf; done; true"
    }

    public static func parseReport(_ text: String) -> HostReport {
        var r = HostReport()
        var admission = ""
        var limits: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            let p = line.split(separator: " ", maxSplits: 2).map(String.init)
            guard p.count >= 2 else { continue }
            switch p[0] {
            case "MEM": r.memAvailable = (UInt64(p[1]) ?? 0) * 1024
            case "TOTAL": r.memTotal = (UInt64(p[1]) ?? 0) * 1024
            case "LOAD": r.load1 = Double(p[1]) ?? 0
            case "CPUS": r.cpus = Int(p[1]) ?? 1
            case "CGROUPS": r.cgroups = p[1] == "yes"
            case "ADMISSION": admission += p[1] + "\n"
            case "LIMIT" where p.count == 3: limits[p[1], default: ""] += p[2] + "\n"
            default: break
            }
        }
        r.admission = Admission.parse(admission)
        r.limits = limits.mapValues(DeviceLimits.parse)
        return r
    }

    /// Checks that `devices` may start now (Simctl's boots, pools); throws the
    /// reason. `limits`: the limits of devices that have none on the host yet.
    public static func admit(_ devices: [SimDevice], ctx: SimHostContext, env: YcrunEnvironment, limits: DeviceLimits = .init()) throws {
        guard env.environment["YCRUN_ADMISSION"] != "off", !devices.isEmpty else { return }
        let r = ctx.shell.run(reportCommand(ctx: ctx, directories: devices.map(\.directory)), timeout: 60)
        guard r.ok else { return }
        let report = parseReport(r.text)
        guard report.memTotal > 0 else { return }
        let (ok, why) = report.admit(devices.map { report.limits[$0.directory] ?? limits }, names: devices.map(\.name))
        if !ok { throw YcrunError(why) }
    }
}
