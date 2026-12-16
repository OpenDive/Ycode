import Foundation
import YcodeDebug

// P-129 (`specs/ide/workflows-observed.md` §8): the debug bar's thread
// pop-up lists every thread, each 22-pt row with a submenu chevron. The
// submenus hold the threads' stacks, so every thread's stack is read once
// per stop, after the stop's own work (the stack, the variables, the
// watches and the disassembly), and kept until the program resumes.

extension WorkspaceSession {
    /// B7-F15: lldb-dap keeps the thread list it read at
    /// `configurationDone` (the process at launch: one thread) and answers
    /// the next `threads` request with it, wherever that request comes —
    /// a client is meant to ask for this baseline right after
    /// `configurationDone`. Without it the first stop's list was the
    /// launch-time one ("Thread 1" alone, while the app had six threads at
    /// a breakpoint in its `body`). The baseline is read here, so every
    /// stop reads the threads the debugger has then; only a thread ID of it
    /// is kept. lldb-dap then resumes the process without a stop event (an
    /// attach too) and answers `threads` with an error until the process
    /// stops, so Pause names that thread (`pauseThreadID`). Dropping the
    /// whole baseline left Pause without a thread: it did nothing until the
    /// process stopped on its own (B7-CI-FLAKES, seen as
    /// `DebuggerDepthTests.attachToOwnProcess` timing out on CI).
    func takeLaunchThreadBaseline() async {
        guard let client = debugClient else { return }
        pauseThreadID = (try? await client.threads())?.first?.id
    }

    /// Reads the other threads' stacks for this stop (at most
    /// `DebugBarTable.threadStackLimit` threads). Dropped when the program
    /// resumed or stopped again meanwhile.
    func loadThreadStacks() async {
        guard let client = debugClient, let current = stoppedThread else { return }
        let stop = stopCount
        var stacks: [Int: [StackFrame]] = [current: frames]
        for t in threads.prefix(DebugBarTable.threadStackLimit) where t.id != current {
            guard stop == stopCount, stoppedThread != nil else { return }
            stacks[t.id] = (try? await client.stackTrace(threadID: t.id, levels: DebugNavigatorLayout.stackTraceLevels)) ?? []
        }
        guard stop == stopCount, stoppedThread != nil else { return }
        threadStacks = stacks
        notify(.debugState)
    }

    /// A frame chosen in a thread's submenu: that thread's stack, then the
    /// frame (as a click on its Debug navigator row).
    public func selectThreadFrame(thread: Int, frame: Int) async {
        if thread != stoppedThread { await selectThread(thread) }
        await selectFrame(frame)
    }

    /// A frame of another thread clicked in the Debug navigator (B7-F14:
    /// every thread lists its frames): that thread is selected, then the
    /// frame at the same depth of its stack as read again.
    func selectOtherThreadFrame(_ id: Int) async {
        guard let (thread, stack) = threadStacks.first(where: { $0.key != stoppedThread && $0.value.contains { $0.id == id } }),
              let depth = stack.firstIndex(where: { $0.id == id }) else { return }
        await selectThread(thread)
        guard stoppedThread == thread else { return }
        let target = frames.first { $0.id == id } ?? (depth < frames.count ? frames[depth] : nil)
        if let f = target, f.id != selectedFrameID { await selectFrame(f.id) }
    }

    /// The stacks the bar's thread submenus show: the selected thread's
    /// current frames, the others as read at this stop.
    var pathThreadStacks: [Int: [(id: Int, name: String)]] {
        var out = threadStacks.mapValues { $0.map { ($0.id, $0.name) } }
        if let t = stoppedThread { out[t] = frames.map { ($0.id, $0.name) } }
        return out
    }
}
