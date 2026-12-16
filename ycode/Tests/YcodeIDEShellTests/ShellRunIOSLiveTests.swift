import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
import Testing
import YcodeBuild
import YcodeIDECore
import YcodeSigning
import YcodeSimControl
@testable import YcodeIDEShell

/// B7-E2E, live (docs/E2E-LINUX.md): on an arm64 Linux machine set up for
/// it, `YCODE_E2E_LIVE=1` builds a new iOS App with the user's SDK through
/// the IDE's engine and checks the app and its signature. With
/// `YCODE_E2E_LIVE_RUN=1` as well it installs and launches the app on this
/// computer's Ycode simulator (`YCODE_E2E_DEVICE`, a device's name; default
/// the first local iPhone), waits for the launch, and stops the device.
/// Needs `YCODE` (the ycode command, for `ycode new`), the SDK (Settings or
/// `YCODE_USER_SDK`), a linker and `ycrun remote setup --local`. Run a
/// device only inside the machine's device slot.
struct ShellRunIOSLiveTests {
    static let env = ProcessInfo.processInfo.environment
    static var live: Bool { env["YCODE_E2E_LIVE"] == "1" }

    static func shell(_ argv: [String], environment: [String: String]? = nil) throws -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = argv
        if let environment { p.environment = environment }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    @Test(.enabled(if: live, "YCODE_E2E_LIVE=1 on a machine set up for iOS builds"), .timeLimit(.minutes(60)))
    func newIOSAppBuildsSignsAndRuns() async throws {
        let toolchain = try ShellIOSSDK.locate().get()
        let ycode = try #require(Self.env["YCODE"] ?? toolchain.ycode, "set YCODE to the ycode command")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("b7e2e-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let made = try Self.shell([ycode, "new", "--template", "App", "--platform", "iOS", "--name", "LiveApp", "--org", "com.example", root.path])
        #expect(made.status == 0, "\(made.output)")
        let project = root.appendingPathComponent("LiveApp/LiveApp.xcodeproj").path

        // Build through the IDE's engine (its own cache folder).
        var environment = Self.env
        environment["XDG_CACHE_HOME"] = root.appendingPathComponent("cache").path
        let engine = ShellIOSSimulatorEngine(fallback: PackageBuildEngine(), environment: environment)
        let started = Date()
        let result = await engine.start(BuildRequest(container: .project(project), scheme: "LiveApp",
                                                     destination: "generic/platform=iOS Simulator")).run()
        #expect(result.status == .succeeded, "\(result.issues.map(\.message))")
        let dd = ShellRemoteRun.derivedDataRoot(environment: environment).appendingPathComponent("LiveApp").path
        let app = try #require(ShellRemoteRun.builtApp(derivedData: dd, scheme: "LiveApp"))
        print("b7e2e live: built \(app.lastPathComponent) in \(Int(Date().timeIntervalSince(started))) s")

        // Signed by the build (or by the run's step), and valid.
        let signed = try ShellIOSSigning.signer.sign(app: app, settings: ShellIOSSigning.settings(app: app, project: project, bundleID: "com.example.LiveApp"))
        #expect(SignatureVerifier.check(app).isValid)
        print("b7e2e live: " + ShellIOSSigning.line(signed, app: app.lastPathComponent), terminator: "")

        guard Self.env["YCODE_E2E_LIVE_RUN"] == "1" else { return }
        let ctx = try #require(ShellLocalSimulator.context(), "no local Ycode simulator (ycrun remote setup --local)")
        let want = Self.env["YCODE_E2E_DEVICE"]
        let device = try #require(ctx.devices.first { want == nil ? ($0.type.id.hasPrefix("iphone")) : $0.name == want })
        let remote = ctx.remote(device)
        let plan = ShellIOSRunPlan.make(app: app, bundleID: "com.example.LiveApp", remote: remote, shell: ctx.shell, debug: false)
        _ = try Self.shell(["/bin/sh", "-c", plan.mkdir])
        let copy = try Self.shell(plan.copy)
        #expect(copy.status == 0, "\(copy.output)")
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = ["-c", plan.launch]
        let pipe = Pipe()
        launcher.standardOutput = pipe
        launcher.standardError = pipe
        final class Lines: @unchecked Sendable { let lock = NSLock(); var text = "" }
        let lines = Lines()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            lines.lock.withLock { lines.text += String(decoding: d, as: UTF8.self) }
        }
        // A process inherits the blocked signals of the thread that starts
        // it. The test's worker threads block SIGTERM (the IDE starts the
        // launcher on its main thread, which blocks none), so the launcher
        // would never get its stop: start it with nothing blocked.
        var none = sigset_t(), old = sigset_t()
        sigemptyset(&none)
        pthread_sigmask(SIG_SETMASK, &none, &old)
        defer { pthread_sigmask(SIG_SETMASK, &old, nil) }
        try launcher.run()
        let launchStart = Date()
        var launched = false
        // The IDE's test for the launch (`RemoteSimulator.phase`): a
        // "launched <id> pid N" line.
        func launchedLine() -> Bool {
            lines.lock.withLock { lines.text }.split(separator: "\n")
                .contains { RemoteSimulator.phase(after: String($0), current: .booting) == .running }
        }
        while launcher.isRunning, Date().timeIntervalSince(launchStart) < 3000 {
            if launchedLine() { launched = true; break }
            if lines.lock.withLock({ lines.text.contains("app launch: failed") }) { break }
            try await Task.sleep(for: .seconds(2))
        }
        print("b7e2e live: launch \(launched ? "ok" : "not seen") after \(Int(Date().timeIntervalSince(launchStart))) s")
        launcher.terminate()   // SIGTERM: the launcher saves the device and ends
        let stopStart = Date()
        while launcher.isRunning, Date().timeIntervalSince(stopStart) < 200 { try await Task.sleep(for: .seconds(1)) }
        if launcher.isRunning { kill(launcher.processIdentifier, SIGKILL) }
        #expect(launched, "\(lines.lock.withLock { String(lines.text.suffix(3000)) })")
    }
}
