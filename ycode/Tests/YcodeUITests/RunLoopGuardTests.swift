import CYcodeTestOffscreen
import Foundation
import Testing

/// The main run loop of the test process (Tests/CYcodeTestOffscreen/
/// RunLoopGuard.m, docs/beta7/b7-fix-runner.md): a stray stop no longer ends
/// the run, and a run whose main loop ends anyway fails instead of ending
/// with status 0 and no summary.
@Suite(.serialized) struct RunLoopGuardTests {
    static let plainMainLoop = ProcessInfo.processInfo.environment["YCODE_TESTS_PLAIN_MAIN_LOOP"] == "1"

    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    /// Queues what AppKit's event thread or `waitUntilExit()` can leave
    /// behind: a block that stops the main run loop, here aimed at the run
    /// at `depth` (2 is the keeper's, 1 Swift Testing's own). When the block
    /// comes up inside another test's nested wait instead, it queues itself
    /// again shortly, so it never cuts that wait short. `ran` is set once it
    /// has stopped the run.
    nonisolated static func queueAStrayStop(atDepth depth: Int, _ ran: Flag? = nil) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            if YcodeMainRunLoopDepth() == depth {
                ran?.set()
                CFRunLoopStop(CFRunLoopGetMain())
            } else {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { queueAStrayStop(atDepth: depth, ran) }
            }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    /// The guard found Swift Testing's main loop and watches it, and the
    /// keeper runs. If this fails, an early end of the run would again pass
    /// silently.
    @Test @MainActor func theGuardWatchesTheMainLoopAndTheKeeperRuns() {
        #expect(YcodeRunLoopGuardIsArmed())
        #expect(YcodeRunLoopKeeperIsRunning() != Self.plainMainLoop)
    }

    /// A stray stop of the keeper's run is absorbed: the keeper counts it,
    /// runs the main loop again, and the run goes on.
    @Test(.enabled(if: !plainMainLoop, "the keeper is off (YCODE_TESTS_PLAIN_MAIN_LOOP=1)"))
    @MainActor func aStrayStopIsAbsorbedAndTheRunGoesOn() async throws {
        for _ in 0..<2 {
            let before = YcodeRunLoopStrayStops()
            let ran = Flag()
            Self.queueAStrayStop(atDepth: 2, ran)
            let deadline = Date().addingTimeInterval(120)
            while !ran.isSet || YcodeRunLoopStrayStops() == before, Date() < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(ran.isSet, "the stop block did not run")
            #expect(YcodeRunLoopStrayStops() > before, "the keeper did not count the stop")
        }
        // Still here: the run went on after both stops.
        #expect(YcodeRunLoopKeeperIsRunning())
    }

    /// Without the keeper, the early end itself: the run must end with the
    /// guard's lines and status 1. Opt-in (it ends the run):
    /// `YCODE_TESTS_PLAIN_MAIN_LOOP=1 YCODE_RUNLOOP_GUARD_DEMO=1`.
    @Test(.enabled(if: plainMainLoop && ProcessInfo.processInfo.environment["YCODE_RUNLOOP_GUARD_DEMO"] == "1",
                   "ends the test run on purpose; opt-in with YCODE_TESTS_PLAIN_MAIN_LOOP=1 YCODE_RUNLOOP_GUARD_DEMO=1"))
    @MainActor func withoutTheKeeperAStrayStopEndsTheRunLoudly() async throws {
        Self.queueAStrayStop(atDepth: 1)
        try await Task.sleep(for: .seconds(5))
        Issue.record("the main run loop was not stopped")
    }
}
