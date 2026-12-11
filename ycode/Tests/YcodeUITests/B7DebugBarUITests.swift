import AppKit
import Testing
import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeUI

/// P-127 and P-129 on the macOS IDE: the debug area's fill and prompt
/// field, the bar's path as three pop-up menus, the buttons after Step Out.
@MainActor
@Suite struct B7DebugBarUITests {
    @Test func pathPopUps() throws {
        let d = DebugAreaController()
        _ = d.view
        d.setPath("old text")
        let threads = [DebugThread(id: 11, name: "Thread 1"), DebugThread(id: 12, name: "Thread 2")]
        let m = try #require(DebugBarPathMenus.make(process: "Demo", threads: threads, stoppedThread: 11,
                                                     frames: [(100, "compute(_:)"), (101, "main")], selectedFrameID: 100))
        d.setPathMenus(m)
        #expect(d.pathSegmentTitles == ["Demo", "Thread 1", "0 compute(_:)"])
        #expect(d.shownPath == "Demo › Thread 1 › 0 compute(_:)")
        #expect(d.frameLabel.isHidden)
        #expect(d.pathMenuTitles(segment: 1) == ["Thread 1", "Thread 2"])
        #expect(d.pathMenuTitles(segment: 2) == ["0 compute(_:)", "1 main"])
        var thread: Int?
        var frame: Int?
        d.onSelectPathThread = { thread = $0 }
        d.onSelectPathFrame = { frame = $0 }
        d.choosePathItem("Thread 2", segment: 1)
        d.choosePathItem("1 main", segment: 2)
        #expect(thread == 12)
        #expect(frame == 101)
        // Running: the plain label again.
        d.setPathMenus(nil)
        #expect(!d.frameLabel.isHidden)
        #expect(d.pathView.isHidden)
    }

    @Test func extrasAndLook() throws {
        let d = DebugAreaController()
        _ = d.view
        let bar = try #require(d.debugBarStack)
        let buttons = bar.arrangedSubviews.compactMap { $0 as? NSButton }
        d.setDebugging(true)
        d.setPaused(true)
        for b in DebugBarExtrasTable.buttons {
            let button = try #require(buttons.first { $0.toolTip == b.title }, "\(b.title)")
            // §8: View Hierarchy and Memory Graph are enabled too.
            #expect(button.isEnabled, "\(b.title)")
            #expect(button.accessibilityLabel() == b.name)
        }
        #expect(d.consoleField.placeholderString ?? "" == DebugAreaLook.promptPlaceholder)
        // A capture button shows its note (no run on the Ycode simulator).
        let hierarchy = try #require(buttons.first { $0.action == Selector(("debugViewHierarchy:")) })
        hierarchy.performClick(nil)
        #expect(d.lastCaptureNote == DebugBarExtrasTable.viewHierarchyNeedsSimulator)
        let graph = try #require(buttons.first { $0.action == Selector(("debugMemoryGraph:")) })
        graph.performClick(nil)
        #expect(d.lastCaptureNote == DebugBarExtrasTable.memoryGraphNeedsSimulator)
    }

    @Test func barOrderHelpAndStoppedState() throws {
        let d = DebugAreaController()
        _ = d.view
        d.setDebugging(true)
        d.setPaused(true)
        // §8's order, names and help texts.
        #expect(d.barButtonViews.map { $0.accessibilityLabel() ?? "" } == DebugBarTable.items.map(\.name))
        #expect(d.barButtonViews.map { $0.toolTip ?? "" } == DebugBarTable.items.map(\.help))
        #expect(d.pathView.toolTip == DebugBarTable.pathHelp)
        // The prompt's band while paused.
        #expect(d.promptPaused)
        // After stopping only Breakpoints stays of the buttons.
        d.setDebugging(false)
        #expect(d.barButtonViews.filter { !$0.isHidden }.map { $0.accessibilityLabel() ?? "" } == ["Breakpoints"])
    }
}
