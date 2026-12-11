import Foundation

/// Waits for a child to exit without running the calling thread's run loop.
///
/// `Process.waitUntilExit()` runs the calling thread's run loop until the
/// child is gone. On macOS the child's end also queues a block on that run
/// loop which stops it. When the wait sees the exit before that block has
/// run, the block stays queued and stops the next run loop that thread
/// runs. On the main thread that can be an outer loop: the application's
/// event loop, or a test runner's main loop, whose `async` main then
/// returns and the process exits with status 0 in the middle of a run. A
/// wait that spins the run loop also runs timers, blocks and events of the
/// caller's thread while the caller is still inside its own work.
///
/// This waits on a semaphore that the child's termination handler signals,
/// so no run loop runs. Create it before `run()`: it takes over
/// `terminationHandler` and calls the one set before it first.
public final class ProcessExit: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)

    public init(of process: Process) {
        let earlier = process.terminationHandler
        process.terminationHandler = { [done] p in
            earlier?(p)
            done.signal()
        }
    }

    /// Blocks until the child has exited; `terminationStatus` and
    /// `terminationReason` are then valid. Never runs a run loop. May be
    /// called more than once.
    public func wait() {
        done.wait()
        done.signal()
    }

    /// `wait()` for at most `seconds`; false when the child still runs.
    public func wait(timeout seconds: TimeInterval) -> Bool {
        guard done.wait(timeout: .now() + seconds) == .success else { return false }
        done.signal()
        return true
    }
}
