import Foundation
import Testing

/// B7-XR272 live boot of visionOS 27.2, for the simulator host only. With
/// `YCODE_XR272_LIVE=1`, `YCODE_XR272_LAUNCHER` (the `ycode-sim` launcher,
/// with its own `YCODE_SIM_*` environment), `YCODE_XR272_RUNTIME` (visionOS
/// 27.2's RuntimeRoot) and `YCODE_XR272_DEVICE` (a device directory), boots
/// the Apple Vision Pro to its home view (15 minutes at most; the launcher
/// runs in its warm-boot mode, which reports the home view), keeps it running
/// `YCODE_XR272_SETTLE_S` seconds more (default 60: the hangs came after the
/// first frames), stops it without saving it, and checks that no render
/// pipeline failed on vertex amplification and that the GPU watchdog ended no
/// command buffer. Run it inside a device slot on a shared host.
@Suite struct VisionOS272LiveTests {
    static let env = ProcessInfo.processInfo.environment
    static var enabled: Bool { env["YCODE_XR272_LIVE"] == "1" }

    static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    @Test(.enabled(if: enabled), .timeLimit(.minutes(25))) func bootsToTheHomeViewWithoutGPUHangs() throws {
        let launcher = try #require(Self.env["YCODE_XR272_LAUNCHER"])
        let runtime = try #require(Self.env["YCODE_XR272_RUNTIME"])
        let device = try #require(Self.env["YCODE_XR272_DEVICE"])
        let settle = TimeInterval(Self.env["YCODE_XR272_SETTLE_S"].flatMap(Int.init) ?? 60)
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("xr272-live-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: log) }
        // posix_spawn with an empty signal mask and default actions, output to
        // a file: the Linux test runner's Foundation Process passed on a mask
        // that blocks SIGTERM (the launcher never saw its stop) and did not
        // reap the launcher.
        let command = "exec " + [launcher, "--device", device, "--runtime-root", runtime].map(Self.quoted).joined(separator: " ")
            + " > " + Self.quoted(log.path) + " 2>&1 < /dev/null"
        // The launcher reports "home screen at" in its warm-boot mode only; a
        // stop there saves a device that has settled at its home view (over
        // 7 minutes for this one), so the save waits a day and the stop skips it.
        var environment = Self.env
        environment["YCODE_WARM_BOOT"] = "1"
        environment["YCODE_WARM_SAVE_SETTLE_S"] = "86400"
        let argv = ["/bin/sh", "-c", command].map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { envp.forEach { free($0) } }
        #if os(Linux)
        var attributes = posix_spawnattr_t()
        #else
        var attributes: posix_spawnattr_t?
        #endif
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var mask = sigset_t()
        sigemptyset(&mask)
        posix_spawnattr_setsigmask(&attributes, &mask)
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for signal in [SIGTERM, SIGINT, SIGHUP] { sigaddset(&defaults, signal) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        var pid: pid_t = 0
        try #require(posix_spawn(&pid, "/bin/sh", nil, &attributes, argv, envp) == 0)

        var waitStatus: Int32 = 0
        var exited = false
        func running() -> Bool {
            if !exited, waitpid(pid, &waitStatus, WNOHANG) == pid { exited = true }
            return !exited
        }
        func output() -> String { String(decoding: (try? Data(contentsOf: log)) ?? Data(), as: UTF8.self) }
        func homeReached() -> Bool { output().contains("home screen at") }
        let deadline = Date().addingTimeInterval(900)
        while running(), Date() < deadline, !homeReached() { Thread.sleep(forTimeInterval: 5) }
        let reached = homeReached()
        if reached {
            let end = Date().addingTimeInterval(settle)
            while running(), Date() < end { Thread.sleep(forTimeInterval: 5) }
        }
        if running() { kill(pid, SIGTERM) }
        let stopBy = Date().addingTimeInterval(300)
        while running(), Date() < stopBy { Thread.sleep(forTimeInterval: 2) }
        let stopped = !running()
        let text = output()
        if let line = text.split(separator: "\n").first(where: { $0.contains("home screen at") }) { print(line) }
        #expect(reached)
        #expect(stopped, "the launcher did not stop within 5 minutes of SIGTERM (pid \(pid))")
        #expect(!text.contains("argument kind air.amplification_count"), "a render pipeline still fails on vertex amplification")
        let hangs = text.split(separator: "\n").filter { $0.contains("GPU hang:") }
        #expect(hangs.isEmpty, "\(hangs.count) GPU hangs, first: \(hangs.first.map(String.init) ?? "")")
    }
}
