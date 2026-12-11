import Foundation
import Testing
@testable import YcodeSimControl
import YcodeIDECore

/// Fleet operations (docs/beta7/b7-pool.md): pools, pause, saved states, limits.
@Suite struct FleetParsingTests {
    @Test func sizesAndDurations() {
        #expect(FleetLimits.bytes("8G") == 8 << 30)
        #expect(FleetLimits.bytes("512m") == 512 << 20)
        #expect(FleetLimits.bytes("1.5GiB") == 3 << 29)
        #expect(FleetLimits.bytes("0") == nil)
        #expect(FleetLimits.bytes("lots") == nil)
        #expect(FleetLimits.systemdSize(8 << 30) == "8G")
        #expect(FleetLimits.systemdSize(1536 << 20) == "1536M")
        #expect(FleetDuration.seconds("90") == 90)
        #expect(FleetDuration.seconds("30m") == 1800)
        #expect(FleetDuration.seconds("2h") == 7200)
        #expect(FleetDuration.seconds("-5m") == nil)
        #expect(FleetDuration.text(3900) == "1 h 5 min")
        #expect(FleetDuration.text(-1) == "expired")
    }

    @Test func names() {
        #expect(throws: Never.self) { try FleetName.validate("ci-pool_1.a", what: "Pool") }
        for bad in ["", ".hidden", "-x", "has space", "a/b", String(repeating: "a", count: 49)] {
            #expect(throws: YcrunError.self) { try FleetName.validate(bad, what: "Pool") }
        }
    }

    @Test func deviceLimitsRoundTrip() {
        let l = FleetLimits.DeviceLimits(memory: 6 << 30, cpus: 2.5)
        #expect(l.fileText == "memory=6G\ncpus=2.5\ncpu-quota=250%\n")
        #expect(FleetLimits.DeviceLimits.parse(l.fileText) == l)
        #expect(l.summary == "memory 6.0 GB, 2.5 CPUs")
        #expect(FleetLimits.DeviceLimits().summary == "no limits")
    }

    @Test func admissionRefusesWithTheNumbers() {
        var r = FleetLimits.HostReport()
        r.memAvailable = 10 << 30
        r.memTotal = 64 << 30
        r.cpus = 8
        r.load1 = 3
        #expect(r.admit([.init()], names: ["a"]).0)
        let (ok, why) = r.admit([.init(), .init()], names: ["a", "b"])
        #expect(!ok)
        #expect(why.contains("2 devices") && why.contains("10.0 GB"))
        // A memory limit is the device's share.
        #expect(r.admit([.init(memory: 2 << 30), .init(memory: 2 << 30)], names: ["a", "b"]).0)
        r.load1 = 20
        #expect(r.admit([.init(memory: 1 << 30)], names: ["a"]).1.contains("load is 20.0"))
        r.admission.enabled = false
        #expect(r.admit([.init(memory: 1 << 40)], names: ["a"]).0)
    }

    @Test func hostReport() {
        let r = FleetLimits.parseReport("""
            MEM 8388608
            TOTAL 33554432
            LOAD 1.50
            CPUS 14
            CGROUPS yes
            ADMISSION enabled=1
            ADMISSION min-free-memory=2G
            ADMISSION max-load=1.5
            LIMIT pool-1 memory=4G
            LIMIT pool-1 cpus=2
            """)
        #expect(r.memAvailable == 8 << 30 && r.memTotal == 32 << 30 && r.cpus == 14 && r.cgroups)
        #expect(r.admission.reserve == 2 << 30 && r.admission.maxLoadPerCPU == 1.5 && r.admission.deviceMemory == 4 << 30)
        #expect(r.limits["pool-1"] == .init(memory: 4 << 30, cpus: 2))
    }

    @Test func pauseAnswers() {
        #expect(FleetPause.parse("YCRUN-PAUSED 840 3 61") == .init(stoppedMicroseconds: 840, processes: 3, threads: 61))
        #expect(FleetPause.parse("noise\nYCRUN-RESUMED 300 41000 12") == .init(stoppedMicroseconds: 300, answeredMicroseconds: 41000, pausedSeconds: 12))
        #expect(FleetPause.text(microseconds: 840) == "0.8 ms")
        #expect(FleetPause.text(microseconds: 41000) == "41 ms")
        #expect(FleetPause.text(microseconds: 1_200_000) == "1.20 s")
        let list = FleetPause.parseList("YCRUN-PAUSED-DEVICE pool-1 1700000000000000000\n")
        #expect(list["pool-1"] == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func warmInfo() {
        let fp = String(repeating: "ab", count: 32)
        let w = FleetHost.parseWarmInfo("""
            YCODE-WARM fingerprint \(fp)
            YCODE-WARM snapshots /d/sim/snapshots/dev 1
            YCODE-WARM runs /d/sim/runs/dev
            YCODE-WARM simd /d/bin/ycode-simd
            YCODE-WARM timeout-ms 0
            """)
        #expect(w == .init(fingerprint: fp, snapshots: "/d/sim/snapshots/dev 1", runs: "/d/sim/runs/dev", simd: "/d/bin/ycode-simd", timeoutMS: 0))
        #expect(FleetHost.parseWarmInfo("YCODE-WARM unavailable (no warm boot here)") == nil)
    }

    @Test func poolStatus() throws {
        let s = try #require(FleetPool.parseStatus("""
            YCRUN-RESET 3
            YCRUN-POOLCONF name=ci
            YCRUN-POOLCONF type=iphone-duo
            YCRUN-POOLCONF runtime=/r/iOS-27.2/RuntimeRoot
            YCRUN-POOLCONF runtime-version=27.2
            YCRUN-POOLCONF count=3
            YCRUN-POOLCONF ttl=600
            YCRUN-POOLCONF created=1700000000
            YCRUN-MEMBER 2 ci-2 leased lease-0123456789ab 1700000600 runner-7 1 1 2048 4096 3400
            YCRUN-MEMBER 1 ci-1 ready - 0 - 1 0 1024 2048 -
            YCRUN-MEMBER 3 ci-3 resetting - 0 - 0 0 0 0 -
            YCRUN-HOST mem 1048576
            YCRUN-HOST load 2.25
            YCRUN-HOST cpus 14
            """))
        #expect(s.name == "ci" && s.typeID == "iphone-duo" && s.runtimeVersion == "27.2" && s.count == 3 && s.ttl == 600)
        #expect(s.members.map(\.index) == [1, 2, 3])
        let m = s.members[1]
        #expect(m.state == .leased && m.leaseID == "lease-0123456789ab" && m.client == "runner-7" && m.isPaused)
        #expect(m.expires == Date(timeIntervalSince1970: 1_700_000_600) && m.pss == 2 << 20 && m.lastResetMilliseconds == 3400)
        #expect(s.members[0].leaseID == nil && s.members[0].expires == nil && s.members[0].lastResetMilliseconds == nil)
        #expect(s.summary == "1 ready · 1 leased · 1 resetting")
        #expect(s.memAvailable == 1 << 30 && s.load1 == 2.25 && s.cpus == 14 && s.resetStarted == [3])
        #expect(FleetPool.parseStatus("YCRUN-MEMBER 1 x ready") == nil)
    }

    @Test func leases() {
        let l = FleetPool.parseLease("x\nYCRUN-LEASE 2 ci-2 lease-abc 1700000600\n")
        #expect(l == .init(id: "lease-abc", member: 2, directory: "ci-2", expires: Date(timeIntervalSince1970: 1_700_000_600)))
        let id = FleetPool.newLeaseID()
        #expect(id.hasPrefix("lease-") && id.count == 18 && id != FleetPool.newLeaseID())
        #expect(FleetPool.spare("/d/devices/ci-1") == "/d/devices/.ci-1.spare")
        #expect(FleetPool.parseNames("YCRUN-POOLNAME b\nYCRUN-POOLNAME a\n") == ["a", "b"])
    }

    @Test func savedStates() {
        let s = FleetState(name: "signed-in", deviceDirectory: "dev-a", deviceName: "Dev A", devicePath: "/d/devices/dev-a", typeID: "iphone-duo",
                           runtimeRoot: "/r/iOS/RuntimeRoot", runtimeVersion: "27.2", created: Date(timeIntervalSince1970: 1_700_000_000), hasSnapshot: false)
        let listed = FleetStates.parseList("YCRUN-STATE signed-in\n" + s.confText + "snapshot=yes\ndevice-bytes=100\nsnapshot-bytes=7\nYCRUN-STATE broken\nname=\n")
        var want = s
        want.hasSnapshot = true
        want.deviceBytes = 100
        want.snapshotBytes = 7
        #expect(listed == [want])
    }

    @Test func stateFitsOnlyTheSameTypeAndRuntime() {
        let rt = SimRuntime(platform: "iOS", version: "27.2", root: "/r/iOS/RuntimeRoot")
        func device(_ type: String, _ root: String) -> SimDevice {
            SimDevice(name: "D", udid: "U", directory: "d", path: "/d/devices/d", type: SimDeviceTypes.named(type)!,
                      runtime: SimRuntime(platform: "iOS", version: rt.version, root: root), state: .shutdown, isCreated: true, host: "h", isLocal: false)
        }
        let s = FleetState(name: "s", deviceDirectory: "a", deviceName: "A", devicePath: "/d/devices/a", typeID: "iphone-duo",
                           runtimeRoot: rt.root, runtimeVersion: "27.2", created: Date(), hasSnapshot: true)
        #expect(FleetStates.fitProblem(s, device("iphone-duo", rt.root)) == nil)
        #expect(FleetStates.fitProblem(s, device("ipad-pro-13-m5", rt.root)) != nil)
        #expect(FleetStates.fitProblem(s, device("iphone-duo", "/r/other")) != nil)
    }
}

/// The shell the fleet commands run on the host.
@Suite struct FleetCommandTests {
    @Test func limitsWrapStartsTheRunInADelegatedScope() {
        let h = Harness()
        h.configureRemote()
        guard let ctx = try? h.env(Harness.linuxX86).context(.remote(host: nil)) else { Issue.record("no context"); return }
        let w = FleetLimits.wrap("LAUNCH", directory: "pool 1", ctx: ctx)
        #expect(w.contains("/data/ycode/ycrun/limits/pool 1.conf"))
        #expect(w.contains("systemd-run --user --scope --quiet --collect --unit=ycrun-pool_1-$$"))
        #expect(w.contains("-p Delegate=yes") && w.contains("MemoryMax=$m") && w.contains("CPUQuota=$c"))
        #expect(w.hasSuffix("exec sh -c 'LAUNCH'"))
    }

    @Test func stopContinuesAPausedDeviceFirst() {
        let c = YcrunDeviceFiles.stopCommand(pidFile: "/d/ycrun/dev.pid", grace: 5)
        let cont = c.range(of: "kill -CONT")!, term = c.range(of: "kill -TERM")!
        #expect(cont.lowerBound < term.lowerBound)
        #expect(c.contains("rm -f '/d/ycrun/dev.paused'"))
    }

    @Test func takePrintsTheLeaseIDWithoutQuotes() throws {
        let h = Harness()
        h.configureRemote()
        let host = try FleetHost(env: h.env(Harness.linuxX86), placement: .remote(host: nil))
        let c = FleetPool.takeCommand(pool: "ci", host: host, id: "lease-0123456789ab", ttl: 60, client: "job 7")
        #expect(c.contains("$(cat \"$m/device\") lease-0123456789ab $exp"))
        #expect(!c.contains("'lease-0123456789ab'"))
        #expect(c.contains("'job 7'"))
    }

    @Test func pauseRefusesAnUnsettledRun() {
        let c = FleetPause.pauseCommand(pidFile: "/d/p.pid", pausedFile: "/d/p.paused", settledFile: "/d/runs/p/settled", log: "/d/p.log")
        #expect(c.contains("exit 6") && c.contains("kill -STOP -\"$p\"") && !c.contains("kill -STOP --"))
    }

    @Test func resetScriptPutsTheTemplateBackAndBoots() throws {
        let h = Harness()
        h.configureRemote()
        let host = try FleetHost(env: h.env(Harness.linuxX86), placement: .remote(host: nil))
        let rt = SimRuntime(platform: "iOS", version: "27.1", root: "/data/ycode/runtimes/iOS-27.1-24A1/RuntimeRoot")
        let type = SimDeviceTypes.named("iphone-duo")!
        let d = host.device(directory: "ci-1", name: "ci 1", type: type, runtime: rt)
        let t = host.device(directory: "ci-template", name: "ci template", type: type, runtime: rt)
        let info = FleetHost.WarmInfo(fingerprint: String(repeating: "0", count: 64), snapshots: "/data/sim/snapshots/ci-1", runs: "/data/sim/runs/ci-1",
                                      simd: "/opt/ycode-simd", timeoutMS: 0)
        let s = FleetPool.resetScript(pool: "ci", member: 1, device: d, template: t, info: info, id: "ycrun-pool-ci-1", host: host)
        let order = ["kill -KILL", "mv \"$spare\" \"$dev\"", "--relocate-snapshot", "(ycrun)", "state booting", "home screen at", "state ready"]
        let at = order.map { s.range(of: $0)?.lowerBound }
        #expect(!at.contains(nil))
        #expect(at.compactMap { $0 } == at.compactMap { $0 }.sorted())
        #expect(s.contains("'/data/ycode/devices/ci-template'"))
    }

    @Test func deleteRefusesAStateNameOutsideTheStatesFolder() throws {
        let h = Harness()
        h.configureRemote()
        let host = try FleetHost(env: h.env(Harness.linuxX86), placement: .remote(host: nil))
        #expect(throws: YcrunError.self) { try FleetStates.delete("../x", host: host) }
        #expect(!h.runner.commands.contains { $0.contains("rm -rf") })
    }

    @Test func downRemovesTheLauncherFoldersAndTheTemplateStartsWithALongSaveDeadline() throws {
        let h = Harness()
        h.configureRemote()
        let host = try FleetHost(env: h.env(Harness.linuxX86), placement: .remote(host: nil))
        let rt = SimRuntime(platform: "iOS", version: "27.1", root: "/data/ycode/runtimes/iOS-27.1-24A1/RuntimeRoot")
        let type = SimDeviceTypes.named("iphone-duo")!
        let d = host.device(directory: "ci-1", name: "ci 1", type: type, runtime: rt)
        let t = host.device(directory: "ci-template", name: "ci template", type: type, runtime: rt)
        let info = FleetHost.WarmInfo(fingerprint: String(repeating: "0", count: 64), snapshots: "/data/sim/snapshots/ci-template",
                                      runs: "/data/sim/runs/ci-template", simd: "/opt/ycode-simd", timeoutMS: 0)
        let s = FleetPool.downCommand(pool: "ci", host: host, devices: [d, t], warm: info)
        for dir in ["snapshots/ci-1", "runs/ci-1", "snapshots/ci-template", "runs/ci-template"] {
            #expect(s.contains("rm -rf -- '/data/sim/\(dir)'"))
        }
        #expect(!FleetPool.downCommand(pool: "ci", host: host, devices: [d], warm: nil).contains("/data/sim/"))
        let start = host.startCommand(t, environment: ["YCODE_WARM_STOP_DEADLINE_MS": "180000"])
        #expect(start.contains("export YCODE_WARM_STOP_DEADLINE_MS="))
        #expect(start.contains("180000") && !start.contains("90000'"))
        #expect(host.startCommand(d).contains("export YCODE_WARM_FRAME_TIMEOUT_S="))
    }
}

/// `ycrun pool|state|limits` against a fake host.
@Suite struct FleetCLITests {
    func harness() -> Harness {
        let h = Harness()
        h.configureRemote()
        return h
    }

    @Test func takePrintsTheLeaseAndTheUDID() {
        let h = harness()
        h.runner.on("YCRUN-LEASE", 0, "YCRUN-LEASE 2 ci-2 lease-0123456789ab 4000000000\n")
        let status = Fleet(env: h.env(Harness.linuxX86)).run("pool", ["take", "ci", "--ttl", "10m", "--client", "job 7"])
        #expect(status == YcrunExit.ok)
        #expect(h.out == ["lease-0123456789ab " + SimDevice.udid(path: "/data/ycode/devices/ci-2")])
        let cmd = h.runner.commands.last { $0.contains("YCRUN-LEASE") } ?? ""
        #expect(cmd.contains("exp=$((now + 600))") && cmd.contains("'job_7'"))
    }

    @Test func takeWhenNoneIsReady() {
        let h = harness()
        h.runner.on("YCRUN-LEASE", 4)
        let status = Fleet(env: h.env(Harness.linuxX86)).run("pool", ["take", "ci"])
        #expect(status != YcrunExit.ok)
        #expect(h.err.joined().contains("No device of ci is ready"))
    }

    @Test func releaseByLease() {
        let h = harness()
        h.runner.on("YCRUN-RELEASED", 0, "YCRUN-RELEASED 2 ci-2\n")
        #expect(Fleet(env: h.env(Harness.linuxX86)).run("pool", ["release", "ci", "lease-0123456789ab"]) == YcrunExit.ok)
        #expect(h.out == ["ci 2 is being reset to the template"])
    }

    @Test func unknownPool() {
        let h = harness()
        h.runner.on("YCRUN-POOLCONF", 7)
        #expect(Fleet(env: h.env(Harness.linuxX86)).run("pool", ["status", "nope"]) != YcrunExit.ok)
        #expect(h.err.joined().contains("No pool named nope"))
    }

    @Test func badOptionsAreUsageErrors() {
        let h = harness()
        let f = Fleet(env: h.env(Harness.linuxX86))
        #expect(f.run("pool", ["take", "ci", "--ttl", "soon"]) == YcrunExit.usage)
        #expect(f.run("pool", ["up", "ci", "--count", "2"]) == YcrunExit.usage)
        #expect(f.run("limits", ["set", "x"]) == YcrunExit.usage)
        #expect(f.run("state", ["frobnicate"]) == YcrunExit.usage)
    }

    @Test func helpAndTheVerbTable() {
        let h = harness()
        #expect(Fleet(env: h.env(Harness.linuxX86)).run("pool", ["help"]) == YcrunExit.ok)
        #expect(h.out.joined().contains("ycrun pool up <pool>"))
        #expect(Fleet.tools == ["pool", "pause", "resume", "state", "limits"])
    }
}
