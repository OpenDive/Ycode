import Foundation
import YcodeIDECore

/// The debug bar's path as three pop-up menus on the Linux IDE, as the
/// macOS IDE's (`DebugBarPathMenus`, parity inventory P-129).
extension ShellDebugModel {
    /// The path's menus for this stop; nil while running.
    public var barPathMenus: DebugBarPathMenus? {
        var stacks = threadStacks.mapValues { $0.map { ($0.id, $0.name) } }
        if let t = stoppedThread { stacks[t] = frames.map { ($0.id, $0.name) } }
        return DebugBarPathMenus.make(process: session.runningProduct, threads: threads, stoppedThread: stoppedThread,
                                      frames: frames.map { ($0.id, $0.name) }, selectedFrameID: selectedFrameID, threadStacks: stacks)
    }

    /// The thread pop-up: shows that thread's stack.
    public func selectPathThread(_ id: Int) {
        Task { @MainActor in await session.selectThread(id) }
    }

    /// A frame in a thread's submenu (P-129): that thread's stack, then the frame.
    public func selectPathThreadFrame(thread: Int, frame: Int) {
        if thread == stoppedThread { return selectPathFrame(frame) }
        Task { @MainActor in await session.selectThreadFrame(thread: thread, frame: frame) }
    }

    /// The frame pop-up: as a click on the frame's Debug navigator row.
    public func selectPathFrame(_ id: Int) {
        if let row = debugRows.first(where: { $0.frameID == id }) {
            selectDebugRow(row.id)
        } else {
            Task { @MainActor in await session.selectFrame(id) }
        }
    }
}
