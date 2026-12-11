// Saved device states (docs/beta7/b7-pool.md §3): a shut-down device's
// directory and, when the launcher saved its last run, that saved run,
// kept under a name and put back into the same device or into a new one.
//
// The device directory is copied with `cp --reflink=auto` (copy-on-write
// on file systems that have it, a full copy otherwise); the saved run's
// files are never written after they are made, so they are linked (no copy)
// when they are on the same file system. A saved run put into another
// device directory is moved there with `ycode-simd --relocate-snapshot`
// (the host paths it names), and gets the target's fingerprint, inode
// record and sync id, so the launcher restores it as its own.

import Foundation
import YcodeIDECore

/// One saved state, as `state.conf` records it.
public struct FleetState: Equatable, Sendable {
    public var name: String
    /// The device it was saved from: its directory, name and path.
    public var deviceDirectory: String
    public var deviceName: String
    public var devicePath: String
    public var typeID: String
    public var runtimeRoot: String
    public var runtimeVersion: String?
    public var created: Date
    /// The device's saved run is kept too (a restore resumes it; without it the device boots cold).
    public var hasSnapshot: Bool
    /// Bytes on disk (the device copy; the saved run's files are shared with the device's own when linked).
    public var deviceBytes: UInt64
    public var snapshotBytes: UInt64

    public init(name: String, deviceDirectory: String, deviceName: String, devicePath: String, typeID: String, runtimeRoot: String,
                runtimeVersion: String?, created: Date, hasSnapshot: Bool, deviceBytes: UInt64 = 0, snapshotBytes: UInt64 = 0) {
        self.name = name
        self.deviceDirectory = deviceDirectory
        self.deviceName = deviceName
        self.devicePath = devicePath
        self.typeID = typeID
        self.runtimeRoot = runtimeRoot
        self.runtimeVersion = runtimeVersion
        self.created = created
        self.hasSnapshot = hasSnapshot
        self.deviceBytes = deviceBytes
        self.snapshotBytes = snapshotBytes
    }

    public var confText: String {
        "name=\(name)\ndevice=\(deviceDirectory)\ndevice-name=\(deviceName)\npath=\(devicePath)\ntype=\(typeID)\nruntime=\(runtimeRoot)\n"
            + "runtime-version=\(runtimeVersion ?? "")\ncreated=\(Int(created.timeIntervalSince1970))\n"
    }

    /// `state.conf` plus the lines the save adds (`snapshot=`, `device-bytes=`, `snapshot-bytes=`).
    public static func parse(_ text: String) -> FleetState? {
        var v: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let kv = line.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { v[kv[0]] = kv[1] } else if kv.count == 1, line.hasSuffix("=") { v[kv[0]] = "" }
        }
        guard let name = v["name"], let dir = v["device"], let type = v["type"], let rt = v["runtime"] else { return nil }
        return FleetState(name: name, deviceDirectory: dir, deviceName: v["device-name"] ?? dir, devicePath: v["path"] ?? "",
                          typeID: type, runtimeRoot: rt, runtimeVersion: v["runtime-version"].flatMap { $0.isEmpty ? nil : $0 },
                          created: Date(timeIntervalSince1970: Double(v["created"] ?? "0") ?? 0), hasSnapshot: v["snapshot"] == "yes",
                          deviceBytes: UInt64(v["device-bytes"] ?? "0") ?? 0, snapshotBytes: UInt64(v["snapshot-bytes"] ?? "0") ?? 0)
    }
}

public enum FleetStates {
    // MARK: Commands on the host

    /// Saves a shut-down device: `<state>/device` (a reflink or full copy),
    /// `<state>/snapshot` (the saved run, linked, when the device directory
    /// is in its state), `state.conf`. Holds the device lock, so no run of
    /// the device starts meanwhile. Prints `YCRUN-SAVED <snapshot yes|no>
    /// <ms> <copy reflink|full> <device bytes> <snapshot bytes>`. Exit 5: the
    /// name is taken; 7: the device has no data yet.
    public static func saveCommand(state: FleetState, stateDirectory st: String, snapshots sr: String, overwrite: Bool) -> String {
        let dev = shq(state.devicePath), stq = shq(st), srq = shq(sr)
        return "set -u; dev=\(dev); st=\(stq); SR=\(srq); "
            + (overwrite ? "" : "[ -e \"$st\" ] && exit 5; ")
            + "[ -d \"$dev/data\" ] || exit 7; mkdir -p \"$(dirname \"$st\")\" \"$SR\"; exec 8>>\"$SR/.lock\"; flock 8; "
            + "inc=\"$st.incoming.$$\"; rm -rf -- \"$inc\"; mkdir -p \"$inc\"; t0=$(date +%s%N); "
            + "copy=full; if cp --reflink=always \"$dev/ycode-device-path\" \"$inc/.reflink-probe\" 2>/dev/null; then copy=reflink; fi; rm -f \"$inc/.reflink-probe\"; "
            + "cp -a --reflink=auto \"$dev\" \"$inc/device\" || exit 1; "
            + "snap=no; c=\"$SR/current\"; id=$(sed -n 3p \"$c/ycode-warm.stamp\" 2>/dev/null); "
            + "if [ -n \"$id\" ] && [ \"$(cat \"$SR/device-sync\" 2>/dev/null)\" = \"$id\" ] && [ -f \"$c/manifest.ysnap\" ]; then "
            + "{ cp -al \"$c\" \"$inc/snapshot\" 2>/dev/null || cp -a --reflink=auto \"$c\" \"$inc/snapshot\"; } && snap=yes; fi; "
            + "t1=$(date +%s%N); db=$(du -sb \"$inc/device\" | cut -f1); sb=0; [ $snap = yes ] && sb=$(du -sb \"$inc/snapshot\" | cut -f1); "
            + "printf '%s' \(shq(state.confText)) > \"$inc/state.conf\"; printf 'snapshot=%s\\ndevice-bytes=%s\\nsnapshot-bytes=%s\\n' $snap $db $sb >> \"$inc/state.conf\"; "
            + "if [ -e \"$st\" ]; then mv \"$st\" \"$st.trash.$$\"; fi; mv \"$inc\" \"$st\"; rm -rf -- \"$st.trash.$$\"; "
            + "echo \"YCRUN-SAVED $snap $(( (t1 - t0) / 1000000 )) $copy $db $sb\""
    }

    /// Puts a saved run (`source`, a snapshot directory with `device-path`)
    /// into a device's snapshot folder as its current saved run, with the
    /// device's fingerprint and a new sync id (snapshot.md §12.2 rule 1):
    /// linked when possible, relocated when it was saved for another device
    /// path. The caller holds the device lock (fd 8) and has put the device
    /// directory in place.
    public static func installSnapshotScript(source: String, device: String, info: FleetHost.WarmInfo, id: String) -> String {
        let src = shq(source), dev = shq(device), sr = shq(info.snapshots)
        return "src=\(src); idev=\(dev); SR=\(sr); "
            + "if [ -e \"$SR/current\" ]; then mv \"$SR/current\" \"$SR/trash.$(date +%s%N)\"; fi; rm -f \"$SR/device-sync\" \"$SR/device-ino\"; "
            + "inc=\"$SR/incoming.$(date +%s%N)\"; { cp -al \"$src\" \"$inc\" 2>/dev/null || cp -a --reflink=auto \"$src\" \"$inc\"; } || exit 1; "
            + "rm -f \"$inc/ycode-warm.stamp\"; old=$(head -n 1 \"$src/device-path\"); "
            + "if [ \"$old\" != \"$idev\" ]; then \(shq(info.simd)) --relocate-snapshot \"$src\" \"$inc\" \"$old\" \"$idev\" || exit 1; fi; "
            + "printf '%s\\n%s\\n%s\\n' \(shq(info.fingerprint)) \"captured $(date -Is) (ycrun)\" \(shq(id)) > \"$inc/ycode-warm.stamp\"; "
            + "mv \"$inc\" \"$SR/current\" && stat -c %i \"$idev\" > \"$SR/device-ino\" && echo \(shq(id)) > \"$SR/device-sync\" || exit 1; "
            + "for t in \"$SR\"/trash.*; do [ -e \"$t\" ] && { setsid nohup rm -rf -- \"$t\" </dev/null >/dev/null 2>&1 8>&- & }; done; "
    }

    /// Puts a saved state into a device (shut down): its directory replaced by a
    /// copy of the state's, its saved run by the state's (or none). Prints
    /// `YCRUN-RESTORED <snapshot yes|no> <ms>`.
    public static func restoreCommand(stateDirectory st: String, device: SimDevice, info: FleetHost.WarmInfo, id: String) -> String {
        let dev = shq(device.path), stq = shq(st), sr = shq(info.snapshots)
        return "set -u; st=\(stq); dev=\(dev); SR=\(sr); [ -d \"$st/device\" ] || exit 7; mkdir -p \"$SR\" \"$(dirname \"$dev\")\"; "
            + "exec 8>>\"$SR/.lock\"; flock 8; t0=$(date +%s%N); "
            + "if [ -e \"$dev\" ]; then t=\"$(dirname \"$dev\")/.trash-$(basename \"$dev\").$(date +%s%N)\"; mv \"$dev\" \"$t\"; "
            + "setsid nohup rm -rf -- \"$t\" </dev/null >/dev/null 2>&1 8>&- & fi; "
            + "cp -a --reflink=auto \"$st/device\" \"$dev\" || exit 1; snap=no; "
            + "if [ -f \"$st/snapshot/manifest.ysnap\" ]; then "
            + installSnapshotScript(source: st + "/snapshot", device: device.path, info: info, id: id)
            + "snap=yes; else if [ -e \"$SR/current\" ]; then mv \"$SR/current\" \"$SR/trash.$(date +%s%N)\"; fi; rm -f \"$SR/device-sync\"; fi; "
            + "t1=$(date +%s%N); echo \"YCRUN-RESTORED $snap $(( (t1 - t0) / 1000000 ))\""
    }

    /// Prints every state's `state.conf`, each after a `YCRUN-STATE <name>` line.
    public static func listCommand(root: String) -> String {
        "for f in \(shq(root))/states/*/state.conf; do [ -f \"$f\" ] || continue; echo \"YCRUN-STATE $(basename \"$(dirname \"$f\")\")\"; cat \"$f\"; done; true"
    }

    public static func parseList(_ text: String) -> [FleetState] {
        var out: [FleetState] = []
        var current = ""
        func flush() { if let s = FleetState.parse(current) { out.append(s) }; current = "" }
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("YCRUN-STATE ") { flush(); continue }
            current += line + "\n"
        }
        flush()
        return out.sorted { $0.name < $1.name }
    }

    // MARK: Doing it

    public static func list(host: FleetHost) throws -> [FleetState] {
        parseList(try host.run(listCommand(root: host.root), timeout: 60, what: "list the saved states"))
    }

    public static func find(_ name: String, host: FleetHost) throws -> FleetState {
        guard let s = try list(host: host).first(where: { $0.name == name }) else {
            throw YcrunError("No saved state named \(name) on \(host.ctx.label) (`ycrun state list` lists them)")
        }
        return s
    }

    public struct SaveResult: Equatable, Sendable {
        public var hasSnapshot: Bool
        public var milliseconds: Int
        public var reflink: Bool
        public var deviceBytes: UInt64
        public var snapshotBytes: UInt64
    }

    public static func save(_ d: SimDevice, as name: String, overwrite: Bool, host: FleetHost) throws -> SaveResult {
        try FleetName.validate(name, what: "State")
        guard d.state == .shutdown else {
            throw YcrunError("Unable to save the state of \(d.name) in current state: \(d.state.rawValue); shut it down first (its run is then saved too)")
        }
        let info = try host.warmInfo(d)
        let state = FleetState(name: name, deviceDirectory: d.directory, deviceName: d.name, devicePath: d.path, typeID: d.type.id,
                               runtimeRoot: d.runtime.root, runtimeVersion: d.runtime.version, created: Date(), hasSnapshot: false)
        let r = host.ctx.shell.run(saveCommand(state: state, stateDirectory: host.stateDirectory(name), snapshots: info.snapshots, overwrite: overwrite),
                                   timeout: 1800)
        switch r.status {
        case 0: break
        case 5: throw YcrunError("A saved state named \(name) exists; pass --overwrite to replace it")
        case 7: throw YcrunError("\(d.name) has no data yet: boot it once first")
        default: throw YcrunError("could not save \(d.name): \(SimctlFormat.lastLines(r))")
        }
        guard let line = r.text.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix("YCRUN-SAVED ") }) else {
            throw YcrunError("could not save \(d.name): \(SimctlFormat.lastLines(r))")
        }
        let p = line.split(separator: " ").map(String.init)
        guard p.count == 6 else { throw YcrunError("could not read the save's answer: \(line)") }
        return SaveResult(hasSnapshot: p[1] == "yes", milliseconds: Int(p[2]) ?? 0, reflink: p[3] == "reflink",
                          deviceBytes: UInt64(p[4]) ?? 0, snapshotBytes: UInt64(p[5]) ?? 0)
    }

    /// Whether a state fits a device: the same device type and runtime.
    public static func fitProblem(_ s: FleetState, _ d: SimDevice) -> String? {
        if s.typeID != d.type.id { return "\(s.name) was saved from a \(SimDeviceTypes.named(s.typeID)?.name ?? s.typeID); \(d.name) is a \(d.type.name)" }
        if s.runtimeRoot != d.runtime.root {
            return "\(s.name) was saved on another runtime (\(s.runtimeVersion ?? s.runtimeRoot)); \(d.name) runs \(d.runtime.name)"
        }
        return nil
    }

    /// Puts a state into a shut-down device. Returns (resumes from the saved run, ms).
    @discardableResult
    public static func restore(_ s: FleetState, into d: SimDevice, host: FleetHost) throws -> (Bool, Int) {
        if let why = fitProblem(s, d) { throw YcrunError(why) }
        guard d.state == .shutdown else { throw YcrunError("Unable to restore into \(d.name) in current state: \(d.state.rawValue); shut it down first") }
        let info = try host.warmInfo(d)
        let id = "ycrun-state-\(s.name)-\(Int(Date().timeIntervalSince1970))"
        let r = host.ctx.shell.run(restoreCommand(stateDirectory: host.stateDirectory(s.name), device: d, info: info, id: id), timeout: 1800)
        guard r.ok, let line = r.text.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix("YCRUN-RESTORED ") }) else {
            if r.status == 7 { throw YcrunError("the saved state \(s.name) has no device copy") }
            throw YcrunError("could not restore \(s.name) into \(d.name): \(SimctlFormat.lastLines(r))")
        }
        let p = line.split(separator: " ")
        return (p.count > 1 && p[1] == "yes", p.count > 2 ? Int(p[2]) ?? 0 : 0)
    }

    public static func delete(_ name: String, host: FleetHost) throws {
        try FleetName.validate(name, what: "State")
        let st = shq(host.stateDirectory(name))
        let r = host.ctx.shell.run("[ -d \(st) ] || exit 7; t=\(st).trash.$$; mv \(st) \"$t\" && rm -rf -- \"$t\"", timeout: 600)
        if r.status == 7 { throw YcrunError("No saved state named \(name)") }
        guard r.ok else { throw YcrunError("could not delete \(name): \(SimctlFormat.lastLines(r))") }
    }
}
