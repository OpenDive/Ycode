import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// P-209 on the Linux IDE (`workflows-observed.md` §7): Build and Run show
/// in the toolbar before the engine's synchronous start (1 s here) and
/// the executable lookup (1 s), and Test before discovery; a
/// FallbackEngine's support check runs off the main actor.
@MainActor
@Suite(.serialized) struct ShellB7BuildStartTests {
    struct SlowEngine: BuildEngine {
        var name: String { "slow" }
        func start(_ request: BuildRequest) -> BuildOperation {
            Thread.sleep(forTimeInterval: 1)
            let (stream, c) = AsyncStream<BuildEvent>.makeStream()
            c.yield(.finished(BuildResult(status: .succeeded, exitCode: 0, issues: [])))
            c.finish()
            return BuildOperation(events: stream, cancel: {})
        }
        func executablePath(for request: BuildRequest) -> String? {
            Thread.sleep(forTimeInterval: 1)
            return nil
        }
    }

    /// Milliseconds from the command (as a key or menu item performs it)
    /// until the toolbar's activity is busy; then waits for the end.
    func firstChange(_ m: WorkspaceShellModel, _ command: ShellCommand) async -> Double {
        let t0 = Date()
        m.perform(command)
        while !m.session.isBusy, Date().timeIntervalSince(t0) < 5 { try? await Task.sleep(nanoseconds: 2_000_000) }
        let ms = Date().timeIntervalSince(t0) * 1000
        try? await Task.sleep(nanoseconds: 100_000_000)
        for _ in 0..<500 where m.session.isBusy { try? await Task.sleep(nanoseconds: 10_000_000) }
        return ms
    }

    @Test func buildAndRunShowAtOnce() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        // The slow start behind FallbackEngine, as the swift-build engine is.
        let engine = FallbackEngine(primary: SlowEngine(), fallback: SlowEngine(), supports: { _ in Thread.sleep(forTimeInterval: 0.5); return true })
        let m = try WorkspaceShellModel(url: pkg.url, engine: engine)
        let build = await firstChange(m, .build)
        let run = await firstChange(m, .run)
        // Test: the runner fails at once; "Test" shows before discovery.
        m.session.testRunner.swift = ["/bin/false"]
        m.session.testRunner.xcodebuild = ["/bin/false"]
        let test = await firstChange(m, .test)
        print("ShellB7BuildStart first change ms: build=\(Int(build)) run=\(Int(run)) test=\(Int(test))")
        #expect(build < BuildStartTiming.buildBudgetMs)
        #expect(run < BuildStartTiming.runBudgetMs)
        #expect(test < BuildStartTiming.testBudgetMs)
    }

    @Test func aCancelBeforeTheEngineStartsIsKept() async {
        var cancelled = false
        let (inner, c) = AsyncStream<BuildEvent>.makeStream()
        let probe = ProbeCancel()
        struct Fake: BuildEngine {
            let inner: AsyncStream<BuildEvent>
            let probe: ProbeCancel
            var name: String { "fake" }
            func start(_ request: BuildRequest) -> BuildOperation { BuildOperation(events: inner, cancel: { probe.hit() }) }
        }
        let engine = FallbackEngine(primary: Fake(inner: inner, probe: probe), fallback: Fake(inner: inner, probe: probe),
                                    supports: { _ in Thread.sleep(forTimeInterval: 0.2); return true })
        let op = engine.start(BuildRequest(container: .package("/p"), scheme: "p", destination: "", action: .build))
        op.cancel()
        for _ in 0..<100 where !probe.wasHit { try? await Task.sleep(nanoseconds: 10_000_000) }
        cancelled = probe.wasHit
        #expect(cancelled)
        c.finish()
    }
}

final class ProbeCancel: @unchecked Sendable {
    private let lock = NSLock()
    private var hits = 0
    func hit() { lock.lock(); hits += 1; lock.unlock() }
    var wasHit: Bool { lock.lock(); defer { lock.unlock() }; return hits > 0 }
}
