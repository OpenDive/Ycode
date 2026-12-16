import AppKit
import ObjectiveC
import YcodeIDECore

/// B7-F15 (owner decision, specs/ide/workflows-observed.md "Debug
/// navigator"): when a stop lists the threads, every thread row starts
/// expanded with its frames. A thread the user collapses stays collapsed
/// across steps until the debug session ends. The rows are rebuilt at every
/// stop, so the collapsed threads are kept by key ("Thread N", or the queue
/// group's title) and collapsed again after the tree is expanded.
extension NavigatorAreaController {
    private final class ThreadExpansionBox {
        var collapsed: Set<String> = []
        var applying = false
        var pid: Int?
    }
    private static var threadExpansionKey: UInt8 = 0
    private var threadExpansion: ThreadExpansionBox {
        if let b = objc_getAssociatedObject(self, &Self.threadExpansionKey) as? ThreadExpansionBox { return b }
        let b = ThreadExpansionBox()
        objc_setAssociatedObject(self, &Self.threadExpansionKey, b, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return b
    }

    /// The threads (and queue groups) the user collapsed in this session.
    public var collapsedDebugThreads: Set<String> { threadExpansion.collapsed }

    /// A thread row's key: "Thread N" (the name or queue after it may
    /// change between stops); a queue group's title.
    static func debugThreadKey(_ item: OutlineItem) -> String? {
        guard !item.children.isEmpty, item.frameID == nil, item.badge == nil, item.rowButtons.isEmpty else { return nil }
        if item.title.hasPrefix("Thread ") {
            return item.title.components(separatedBy: "  ").first
        }
        return "queue:" + item.title
    }

    /// Expands the Debug navigator's rows, then collapses again the
    /// threads the user collapsed. A session that ended forgets them.
    func expandDebugTree() {
        let box = threadExpansion
        let pid = debugProcess?.pid
        // Ended (no process, no threads) or another process: a new session.
        if (pid == nil && lastDebugState.0.isEmpty) || (pid != nil && pid != box.pid) { box.collapsed = [] }
        if pid != nil { box.pid = pid }
        box.applying = true
        defer { box.applying = false }
        outline.expandItem(nil, expandChildren: true)
        guard !box.collapsed.isEmpty else { return }
        func walk(_ items: [OutlineItem]) {
            for i in items {
                if let k = Self.debugThreadKey(i), box.collapsed.contains(k) { outline.collapseItem(i); continue }
                walk(i.children)
            }
        }
        walk(rows(6))
    }

    /// The user expanded or collapsed a row of the Debug navigator (a
    /// click on its triangle, or the arrow keys). Rebuilds and filtering
    /// expand rows in code; those are not the user's choice.
    /// Only the row clicked (or, from the keyboard, the selected row)
    /// counts: a tab click or a filter keystroke expands every row.
    func debugExpansionChanged(_ n: Notification, expanded: Bool) {
        guard selectedIndex == 6, let item = n.userInfo?["NSObject"] as? OutlineItem, let t = NSApp.currentEvent?.type else { return }
        let row: Int
        switch t {
        case .leftMouseDown, .leftMouseUp: row = outline.clickedRow
        case .keyDown: row = outline.selectedRow
        default: return
        }
        guard row >= 0, outline.item(atRow: row) as? OutlineItem === item else { return }
        noteDebugExpansion(item, expanded: expanded)
    }

    private func noteDebugExpansion(_ item: OutlineItem?, expanded: Bool) {
        let box = threadExpansion
        guard selectedIndex == 6, !box.applying, let item, let key = Self.debugThreadKey(item) else { return }
        if expanded { box.collapsed.remove(key) } else { box.collapsed.insert(key) }
    }

    /// Collapses or expands a thread row as a click on its triangle does
    /// (tests and automation).
    public func setDebugThread(_ item: OutlineItem, expanded: Bool) {
        if expanded { outline.expandItem(item) } else { outline.collapseItem(item) }
        noteDebugExpansion(item, expanded: expanded)
    }
}
