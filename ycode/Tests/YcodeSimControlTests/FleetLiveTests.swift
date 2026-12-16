import Foundation
import Testing
@testable import YcodeSimControl

/// The fleet operations against a real simulator host (docs/beta7/b7-pool.md
/// "Live test"): only with `YCODE_POOL_LIVE=1` on an arm64 Linux host with
/// KVM, a built `ycrun` on PATH (or `YCODE_POOL_YCRUN`), and ycrun's local
/// host set up (YCODE_DATA, YCODE_SIM_RUNTIME, YCODE_SIM_LAUNCHER). It makes
/// a pool `ycode-pool-live` of two devices, leases, pauses, resumes, returns
/// a device and waits for its reset, saves and restores a state, sets limits,
/// and removes everything it made. Its timings go to standard error.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["YCODE_POOL_LIVE"] == "1"), .serialized)
struct FleetLiveTests {
    let ycrun = ProcessInfo.processInfo.environment["YCODE_POOL_YCRUN"] ?? "ycrun"
    let type = ProcessInfo.processInfo.environment["YCODE_POOL_TYPE"] ?? "iphone-duo"
    let pool = "ycode-pool-live"

    @discardableResult
    func run(_ args: [String], timeout: TimeInterval = 3600) -> (status: Int32, out: String, err: String, seconds: Double) {
        // posix_spawn and waitpid, output to files: in the Linux test runner
        // Foundation's Process never reaped the finished ycrun, and the
        // parent's copies of a Pipe's write ends kept reads from ending.
        let dir = FileManager.default.temporaryDirectory
        let oURL = dir.appendingPathComponent("fleet-live-\(UUID().uuidString).out"), eURL = dir.appendingPathComponent("fleet-live-\(UUID().uuidString).err")
        defer { try? FileManager.default.removeItem(at: oURL); try? FileManager.default.removeItem(at: eURL) }
        let command = "exec " + ([ycrun] + args).map(shq).joined(separator: " ") + " > \(shq(oURL.path)) 2> \(shq(eURL.path))"
        let t0 = Date()
        var pid: pid_t = 0, waitStatus: Int32 = 0
        let argv = ["/bin/sh", "-c", command].map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        // The current environment as "KEY=value" strings: the same on Linux and macOS.
        let envp = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { envp.forEach { free($0) } }
        let spawned = posix_spawn(&pid, "/bin/sh", nil, nil, argv, envp)
        if spawned == 0 { while waitpid(pid, &waitStatus, 0) < 0 && errno == EINTR {} }
        let status: Int32 = spawned != 0 ? 127 : (waitStatus & 0x7f) == 0 ? (waitStatus >> 8) & 0xff : 128 + (waitStatus & 0x7f)
        let out = (try? Data(contentsOf: oURL)) ?? Data(), err = (try? Data(contentsOf: eURL)) ?? Data()
        let r = (status, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self), Date().timeIntervalSince(t0))
        FileHandle.standardError.write(Data("ycrun \(args.joined(separator: " ")) → \(r.0) in \(String(format: "%.2f", r.3)) s\n\(r.1)\(r.2)".utf8))
        return r
    }

    @Test func poolLifecycle() throws {
        defer {
            run(["pool", "down", pool])
            run(["state", "delete", "ycode-pool-live-state"])
        }
        let up = run(["pool", "up", pool, "--device-type", type, "--count", "2", "--ttl", "10m"])
        try #require(up.status == 0)
        let status = run(["pool", "status", pool, "-j"])
        #expect(status.out.contains("\"ready\""))

        let take = run(["pool", "take", pool, "--client", "live-test"])
        try #require(take.status == 0)
        let lease = String(take.out.split(separator: " ")[0])
        #expect(take.seconds < 3)
        #expect(run(["pool", "renew", pool, lease, "--ttl", "20m"]).status == 0)

        let udid = take.out.split(separator: " ")[1].trimmingCharacters(in: .whitespacesAndNewlines)
        // A run that has not settled (or, after a restore, not drawn) yet is
        // refused with a hint; a client tries again (a busy host: a minute or more).
        var paused = run(["pause", udid])
        for _ in 0..<40 where paused.status != 0 && paused.err.contains("still settling") {
            Thread.sleep(forTimeInterval: 15)
            paused = run(["pause", udid])
        }
        #expect(paused.status == 0)
        let resumed = run(["resume", udid])
        #expect(resumed.status == 0)
        #expect((resumed.out + resumed.err).contains("running again"))
        #expect(run(["simctl", "io", udid, "screenshot", "/dev/null"]).status == 0)

        let release = run(["pool", "release", pool, lease, "--wait"])
        #expect(release.status == 0)
        #expect(release.out.contains("ready again"))

        // Saved states: a member's state is saved from a shut-down device only.
        let take2 = run(["pool", "take", pool])
        try #require(take2.status == 0)
        let u2 = take2.out.split(separator: " ")[1].trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(run(["state", "save", u2, "ycode-pool-live-state"]).status != 0)
        #expect(run(["simctl", "shutdown", u2]).status == 0)
        #expect(run(["state", "save", u2, "ycode-pool-live-state"]).status == 0)
        #expect(run(["state", "list"]).out.contains("ycode-pool-live-state"))
        #expect(run(["state", "restore", "ycode-pool-live-state", u2]).status == 0)
        #expect(run(["limits", "set", u2, "--memory", "6G", "--cpus", "4"]).status == 0)
        #expect(run(["limits", "-j"]).out.contains("memory"))
    }
}
