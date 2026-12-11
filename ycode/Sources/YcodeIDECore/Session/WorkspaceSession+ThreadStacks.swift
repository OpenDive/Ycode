import Foundation
import YcodeDebug

// P-129 (`specs/ide/workflows-observed.md` §8): the debug bar's thread
// pop-up lists every thread, each 22-pt row with a submenu chevron. The
// submenus hold the threads' stacks, so every thread's stack is read once
// per stop, after the stop's own work (the stack, the variables, the
// watches and the disassembly), and kept until the program resumes.

extension WorkspaceSession {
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

    /// The stacks the bar's thread submenus show: the selected thread's
    /// current frames, the others as read at this stop.
    var pathThreadStacks: [Int: [(id: Int, name: String)]] {
        var out = threadStacks.mapValues { $0.map { ($0.id, $0.name) } }
        if let t = stoppedThread { out[t] = frames.map { ($0.id, $0.name) } }
        return out
    }
}
