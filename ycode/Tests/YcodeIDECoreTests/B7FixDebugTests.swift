import Foundation
import Testing
import YcodeBuild
import YcodeDebug
@testable import YcodeIDECore

/// B7-FIX-DEBUG's shared rules: the bottom-bar menus that open upward
/// (P-125), the thread pop-up's submenus (P-129), data tips past 14 rows
/// and the gauge sparkline in a narrow Debug navigator.
@Suite struct B7FixDebugTests {
    @Test func menusOpenUpwardWithTheMeasuredRows() {
        // §8: the Breakpoint navigator's "+" opens upward, 24-pt items.
        #expect(DebugMenuLook.addMenuOpensUpward(navigator: DebugMenuLook.breakpointsNavigator))
        #expect(DebugMenuLook.addMenuRowHeight(navigator: 7) == 24)
        #expect(!DebugMenuLook.addMenuOpensUpward(navigator: 0))
        #expect(DebugMenuLook.addMenuRowHeight(navigator: 0) == nil)
        // §9: the Issue navigator's filter menu opens upward, 22-pt items;
        // every filter menu opens upward, as on macOS (P-037).
        #expect(DebugMenuLook.filterMenuOpensUpward(navigator: DebugMenuLook.issuesNavigator))
        #expect(DebugMenuLook.filterMenuOpensUpward(navigator: 0))
        #expect(DebugMenuLook.filterMenuRowHeight(navigator: 4) == 22)
        #expect(DebugMenuLook.filterMenuRowHeight(navigator: 7) == nil)
    }

    @Test func threadRowsHaveTheirStacksAsSubmenus() throws {
        let threads = [DebugThread(id: 11, name: "Thread 1"), DebugThread(id: 12, name: "Thread 2"), DebugThread(id: 13, name: "Thread 3")]
        let m = try #require(DebugBarPathMenus.make(process: "Demo", threads: threads, stoppedThread: 11,
                                                     frames: [(100, "compute(_:)"), (101, "main")], selectedFrameID: 101,
                                                     threadStacks: [12: [(200, "worker()"), (201, "start_thread")]]))
        // §8: 22-pt rows, each with a submenu chevron.
        #expect(DebugBarTable.threadMenuRowHeight == 22)
        #expect(m.threads.allSatisfy { $0.hasSubmenu })
        #expect(m.threads[0].children.map(\.title) == ["0 compute(_:)", "1 main"])
        #expect(m.threads[0].children.map(\.checked) == [false, true])
        #expect(m.threads[1].children.map(\.title) == ["0 worker()", "1 start_thread"])
        #expect(!m.threads[1].children.contains { $0.checked })
        // A stack not read yet: still a submenu, empty ("Loading…").
        #expect(m.threads[2].children.isEmpty && m.threads[2].hasSubmenu)
        #expect(m.thread(ofFrame: 201) == 12)
        #expect(m.thread(ofFrame: 999) == nil)
        // The frame segment is unchanged.
        #expect(m.frames.map(\.title) == ["0 compute(_:)", "1 main"])
    }

    @Test func dataTipsScrollPastFourteenRows() {
        func rows(_ n: Int) -> [DataTipRow] {
            (0..<n).map { DataTipRow(id: "s/\($0)", level: $0 == 0 ? 0 : 1, name: "f\($0)", type: "Int", value: "\($0)", reference: 0, isExpanded: false) }
        }
        #expect(!DataTipLayout.scrolls(rowCount: 14))
        #expect(DataTipLayout.scrolls(rowCount: 15))
        let body = DataTipLayout.bodySize(rows: rows(30), textWidth: 60)
        // The body stops at 14 rows; the content holds all 30.
        #expect(Double(body.height) == 2 * DataTipLayout.verticalPadding + 14 * DataTipLayout.rowHeight)
        #expect(DataTipLayout.contentHeight(rowCount: 30) == 2 * DataTipLayout.verticalPadding + 30 * DataTipLayout.rowHeight)
        #expect(DataTipLayout.contentHeight(rowCount: 1) == Double(DataTipLayout.bodySize(rows: rows(1), textWidth: 10).height))
    }

    @Test func aNarrowNavigatorDropsTheSparklineNotTheTitle() {
        let L = DebugNavigatorLayout.self
        // Room: the sparkline starts at least the gap after the title.
        #expect(L.showsSparkline(rowWidth: 300, titleEnd: 120))
        let edge = L.sparklineTrailing + L.sparklineWidth + L.sparklineTitleGap
        #expect(L.showsSparkline(rowWidth: 120 + edge, titleEnd: 120))
        #expect(!L.showsSparkline(rowWidth: 120 + edge - 1, titleEnd: 120))
    }

    @Test func swiftBuildsStartedTasksAddNoLogRows() {
        // swift-build's taskStarted gives the toolbar's activity and the
        // task count, not a log line, so it adds no step rows (the log's
        // rows come from task output). Recording its rule info as rows is
        // a candidate (YcodeBuild).
        var r = SwiftBuildMessageReader()
        let events = [
            #"{"kind":"taskStarted","id":1,"targetID":1,"ruleInfo":"CompileSwift normal arm64 /p/main.swift","executionDescription":"Compile main.swift"}"#,
            #"{"kind":"taskStarted","id":2,"targetID":1,"ruleInfo":"Ld /p/App normal","executionDescription":"Link App"}"#,
            #"{"kind":"taskComplete","id":1,"result":"success"}"#,
            #"{"kind":"taskComplete","id":2,"result":"success"}"#,
        ].flatMap { r.feed($0) }
        let lines = events.compactMap { e -> String? in if case .output(let l) = e { l } else { nil } }
        #expect(lines.isEmpty)
        #expect(events.contains(.activity("Compile main.swift")) && events.contains(.activity("Link App")))
    }
}
