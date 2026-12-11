import Foundation
import YcodeDebug

/// The paused debug bar's path, "<process> › Thread <n> › <index>
/// <function>", as three pop-up menus on both IDEs (parity inventory P-129,
/// reference-ui-4.md §1.2): the process segment lists the process, the
/// thread segment every thread (choosing one shows its stack), the frame
/// segment the selected thread's frames (choosing one selects the frame, as
/// a click in the Debug navigator).
public struct DebugBarPathMenus: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var title: String
        /// The thread's or frame's adapter id.
        public var id: Int
        public var checked: Bool
        /// A thread row's submenu (§8: each thread row has a submenu
        /// chevron): that thread's frames; empty until its stack is read.
        public var children: [Item]
        public var hasSubmenu: Bool
        public init(title: String, id: Int, checked: Bool, children: [Item] = [], hasSubmenu: Bool = false) {
            self.title = title
            self.id = id
            self.checked = checked
            self.children = children
            self.hasSubmenu = hasSubmenu || !children.isEmpty
        }
    }

    /// The segments' separator, as the path's text.
    public static let separator = " › "

    public var process: String
    public var thread: String
    public var threads: [Item]
    /// Empty when the thread has no frames.
    public var frame: String
    public var frames: [Item]

    /// The path as one line (the bar's text before beta 7, and the
    /// accessibility value of the three menus together).
    public var text: String {
        [process, thread, frame].filter { !$0.isEmpty }.joined(separator: Self.separator)
    }

    /// The path for a stop; nil while not paused. `threadStacks`: the
    /// threads' frames for their submenus (the selected thread's are
    /// `frames`).
    public static func make(process: String?, threads: [DebugThread], stoppedThread: Int?,
                            frames: [(id: Int, name: String)], selectedFrameID: Int?,
                            threadStacks: [Int: [(id: Int, name: String)]] = [:]) -> DebugBarPathMenus? {
        guard let process, let t = stoppedThread else { return nil }
        let index = threads.first { $0.id == t }.map(DebugPresentation.threadIndex) ?? t
        let selected = frames.firstIndex { $0.id == selectedFrameID } ?? 0
        func frameItems(_ list: [(id: Int, name: String)], current: Bool) -> [Item] {
            list.enumerated().map { i, f in Item(title: "\(i) \(f.name)", id: f.id, checked: current && i == selected) }
        }
        func stack(_ id: Int) -> [Item] { frameItems(id == t ? frames : threadStacks[id] ?? [], current: id == t) }
        let threadItems = threads.map {
            Item(title: DebugPresentation.threadRow($0), id: $0.id, checked: $0.id == t, children: stack($0.id), hasSubmenu: true)
        }
        let own = frameItems(frames, current: true)
        return DebugBarPathMenus(process: process, thread: "Thread \(index)",
                                 threads: threadItems.isEmpty ? [Item(title: "Thread \(index)", id: t, checked: true, children: own, hasSubmenu: true)] : threadItems,
                                 frame: own.indices.contains(selected) ? own[selected].title : "",
                                 frames: own)
    }

    /// The thread whose submenu holds the frame `frameID` (nil: none).
    public func thread(ofFrame frameID: Int) -> Int? {
        threads.first { $0.children.contains { $0.id == frameID } }?.id
    }
}

extension WorkspaceSession {
    /// The bar's path menus for the current stop (nil while running).
    public var debugBarPathMenus: DebugBarPathMenus? {
        DebugBarPathMenus.make(process: runningProduct, threads: threads, stoppedThread: stoppedThread,
                               frames: frames.map { ($0.id, $0.name) }, selectedFrameID: selectedFrameID, threadStacks: pathThreadStacks)
    }
}
