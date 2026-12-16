import Foundation
import Testing

/// B7-RT272 live boot, for the simulator host only. With
/// `YCODE_RT272_LIVE=1`, `YCODE_RT272_LAUNCHER` (the `ycode-sim` launcher,
/// with its own `YCODE_SIM_*` environment), `YCODE_RT272_RUNTIME` (a
/// RuntimeRoot, e.g. iOS 27.2's) and `YCODE_RT272_DEVICE` (a device
/// directory), and optionally `YCODE_RT272_TYPE` (a device type id), boots
/// the device to its home screen (15 minutes at most), stops it, and checks
/// that the calls B7-RT272 implemented no longer fail as unimplemented.
/// Run it inside a device slot on a shared host.
@Suite struct Runtime272LiveTests {
    static let env = ProcessInfo.processInfo.environment
    static var enabled: Bool { env["YCODE_RT272_LIVE"] == "1" }

    /// Collects a process's output from a background thread.
    final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func append(_ d: Data) { lock.withLock { data.append(d) } }
        var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    }

    @Test(.enabled(if: enabled), .timeLimit(.minutes(20))) func bootsToTheHomeScreen() throws {
        let launcher = try #require(Self.env["YCODE_RT272_LAUNCHER"])
        let runtime = try #require(Self.env["YCODE_RT272_RUNTIME"])
        let device = try #require(Self.env["YCODE_RT272_DEVICE"])
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launcher)
        p.arguments = ["--device", device, "--runtime-root", runtime]
            + (Self.env["YCODE_RT272_TYPE"].map { ["--device-type", $0] } ?? [])
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let out = Output()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if !d.isEmpty { out.append(d) }
        }
        try p.run()
        let deadline = Date().addingTimeInterval(900)
        while p.isRunning, Date() < deadline, !out.text.contains("home screen at") {
            Thread.sleep(forTimeInterval: 2)
        }
        let reached = out.text.contains("home screen at")
        if p.isRunning { p.terminate() }
        p.waitUntilExit()
        Thread.sleep(forTimeInterval: 1)
        pipe.fileHandleForReading.readabilityHandler = nil
        let text = out.text
        if let line = text.split(separator: "\n").first(where: { $0.contains("home screen at") }) { print(line) }
        #expect(reached)
        for call in ["unimplemented bsd 9 ", "unimplemented bsd 57 ", "unimplemented bsd 142 "] {
            #expect(!text.contains(call), "\(call)still reported")
        }
    }
}
