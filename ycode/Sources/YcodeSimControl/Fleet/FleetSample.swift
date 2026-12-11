// A sample host for the hubs' tests and pictures (docs/beta7/b7-pool.md §6):
// a pool "ci" of three iPhone Duo devices (one ready, one leased, one
// resetting), two saved states and a host report, answered without a host.
// Both IDEs draw the same sample, so their pictures compare one to one.

import Foundation
import YcodeIDECore

public enum FleetSample {
    public static let pool = "ci"
    public static let runtimeRoot = "/data/ycode/runtimes/iOS-27.2-24B8117/RuntimeRoot"

    /// The status command's answer (`FleetPool.statusCommand`).
    public static func status(now: Date = Date()) -> String {
        let exp = Int(now.timeIntervalSince1970) + 1500
        return """
            YCRUN-POOLCONF name=ci
            YCRUN-POOLCONF type=iphone-duo
            YCRUN-POOLCONF runtime=\(runtimeRoot)
            YCRUN-POOLCONF runtime-version=27.2
            YCRUN-POOLCONF count=3
            YCRUN-POOLCONF ttl=1800
            YCRUN-POOLCONF created=1765400000
            YCRUN-MEMBER 1 ci-1 ready - 0 - 1 0 2936012 4194304 4200
            YCRUN-MEMBER 2 ci-2 leased lease-5c1a2b3d4e5f \(exp) ci-runner-7 1 0 3040870 4404019 -
            YCRUN-MEMBER 3 ci-3 resetting - 0 - 0 0 0 0 3900
            YCRUN-HOST mem 96468992
            YCRUN-HOST load 3.20
            YCRUN-HOST cpus 14
            """
    }

    public static let states = """
        YCRUN-STATE signed-in
        name=signed-in
        device=ci-2
        device-name=ci 2
        path=/data/ycode/devices/ci-2
        type=iphone-duo
        runtime=\(runtimeRoot)
        runtime-version=27.2
        created=1765400500
        snapshot=yes
        device-bytes=2147483648
        snapshot-bytes=1073741824
        YCRUN-STATE onboarding-done
        name=onboarding-done
        device=ci-1
        device-name=ci 1
        path=/data/ycode/devices/ci-1
        type=iphone-duo
        runtime=\(runtimeRoot)
        runtime-version=27.2
        created=1765400900
        snapshot=no
        device-bytes=1879048192
        snapshot-bytes=0
        """

    public static let report = """
        MEM 96468992
        TOTAL 127926272
        LOAD 3.20
        CPUS 14
        CGROUPS yes
        LIMIT ci-2 memory=6G
        LIMIT ci-2 cpus=4
        """

    /// Answers the fleet commands with the sample; everything else succeeds
    /// with no output. Records the commands.
    public final class Runner: SimCommandRunner, @unchecked Sendable {
        private let lock = NSLock()
        private var log: [String] = []
        /// Answers for commands containing a text, tried before the sample's.
        public var answers: [(String, SimCommandResult)] = []

        public init() {}

        public var commands: [String] { lock.withLock { log } }

        public func run(_ argv: [String], input: Data?, timeout: TimeInterval?) -> SimCommandResult {
            let c = argv.last ?? ""
            return lock.withLock {
                log.append(c)
                if let a = answers.first(where: { c.contains($0.0) }) { return a.1 }
                if c.contains("YCRUN-POOLNAME") { return SimCommandResult(status: 0, text: "YCRUN-POOLNAME ci\n") }
                if c.contains("YCRUN-POOLCONF") { return SimCommandResult(status: 0, text: FleetSample.status()) }
                if c.contains("YCRUN-STATE") { return SimCommandResult(status: 0, text: FleetSample.states) }
                if c.contains("YCRUN-PAUSED-DEVICE") { return SimCommandResult(status: 0, text: "") }
                if c.contains("/proc/meminfo") { return SimCommandResult(status: 0, text: FleetSample.report) }
                return SimCommandResult(status: 0, text: "")
            }
        }
    }

    /// The IDE settings of the sample host: its three pool devices are created devices.
    public static func settings() -> RemoteSimulatorSettings {
        var s = RemoteSimulatorSettings(destination: "me@sim-host", dataDirectory: "/data/ycode", runtimeRoot: runtimeRoot,
                                        simdPath: "/data/ycode/bin/ycode-sim")
        s.runtimeVersion = "27.2"
        return s
    }

    /// A hub on the sample host: the settings go into `defaults` (an IDE
    /// defaults domain of the caller's), the pool's devices are created
    /// devices of it.
    public static func hub(defaults: UserDefaults, file: URL, runner: Runner = Runner()) -> FleetHub? {
        let s = settings()
        s.save(defaults)
        RemoteSimulatorSettings.saveRuntimeVersion("27.2", root: s.runtimeRoot, defaults)
        RemoteSimulatorSettings.saveRuntimePlatform("iOS", root: s.runtimeRoot, defaults)
        let store = SimHostStore(ide: defaults, file: file, environment: ["HOME": "/home/me"])
        let env = YcrunEnvironment(machine: SimMachine(os: .macOS, architecture: "arm64", kvm: .notApplicable), store: store, runner: runner,
                                   environment: ["HOME": "/home/me"], out: { _ in }, err: { _ in }, macOSRunsLocally: false)
        guard let entry = store.remoteHost(named: nil) else { return nil }
        if store.createdDevices(of: entry).isEmpty {
            try? store.saveCreatedDevices((1...3).map {
                RemoteCreatedDevice(name: "ci \($0)", typeID: "iphone-duo", runtimeRoot: runtimeRoot, directoryName: "ci-\($0)")
            }, of: entry)
        }
        return (try? FleetHost(env: env, placement: .remote(host: nil))).map(FleetHub.init)
    }
}
