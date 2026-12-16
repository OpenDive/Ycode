import CYcodeTestOffscreen
import AppKit
import Foundation
import Testing
import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeUI

private let worktree = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// B7-FIX-DEBUG on the macOS IDE, offscreen: the thread pop-up's submenus
/// and 22-pt rows (P-129), data tips past 14 rows, the gauge sparkline in a
/// narrow Debug navigator, the Breakpoint "+" opening upward (P-125).
@MainActor
@Suite struct B7FixDebugUITests {
    func shot(_ v: NSView, _ name: String) {
        let dir = worktree.appendingPathComponent(".build-ide/b7-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("mac-fixdebug-\(name).png"))
    }

    @Test func threadRowsOpenTheirStacks() throws {
        let d = DebugAreaController()
        _ = d.view
        let threads = [DebugThread(id: 11, name: "Thread 1"), DebugThread(id: 12, name: "Thread 2"), DebugThread(id: 13, name: "Thread 3")]
        let m = try #require(DebugBarPathMenus.make(process: "Demo", threads: threads, stoppedThread: 11,
                                                     frames: [(100, "compute(_:)"), (101, "main")], selectedFrameID: 100,
                                                     threadStacks: [12: [(200, "worker()"), (201, "start_thread")]]))
        d.setPathMenus(m)
        #expect(d.pathMenuTitles(segment: 1) == ["Thread 1", "Thread 2", "Thread 3"])
        // §8: each thread row has a submenu (chevron): its stack.
        let menu = try #require(d.pathThreadMenu)
        #expect(menu.items.dropFirst().allSatisfy { $0.hasSubmenu && $0.image != nil })
        #expect(d.pathThreadSubmenuTitles("Thread 1") == ["0 compute(_:)", "1 main"])
        #expect(d.pathThreadSubmenuTitles("Thread 2") == ["0 worker()", "1 start_thread"])
        #expect(d.pathThreadSubmenuTitles("Thread 3") == [DebugBarTable.threadStackLoading])
        var chosen: (Int, Int)?
        d.onSelectPathThreadFrame = { chosen = ($0, $1) }
        d.choosePathFrame("1 start_thread", inThread: "Thread 2")
        #expect(chosen?.0 == 12 && chosen?.1 == 201)
        // The checked frame of the current thread is not chosen again.
        chosen = nil
        d.choosePathFrame("0 compute(_:)", inThread: "Thread 1")
        #expect(chosen == nil)
        // The rows' height: what AppKit gives this menu's rows (one row
        // fewer), against §8's 22. AppKit has no setting for it: 24 on
        // macOS 27 at any font or control size (best evidence, the notes).
        let fewer = try #require(menu.copy() as? NSMenu)
        fewer.removeItem(at: fewer.numberOfItems - 1)
        let row = menu.size.height - fewer.size.height
        print("B7FIXDEBUG mac thread menu row height \(row) (§8: \(DebugBarTable.threadMenuRowHeight))")
        #expect(abs(row - CGFloat(DebugBarTable.threadMenuRowHeight)) <= 2)
    }

    @Test func aLongDataTipScrolls() throws {
        let rows = [DataTipRow(id: "big", level: 0, name: "big", type: "Big", value: "", reference: 9, isExpanded: true)]
            + (0..<29).map { DataTipRow(id: "big/f\($0)", level: 1, name: "f\($0)", type: "Int", value: "\($0)", reference: 0, isExpanded: false) }
        let c = DataTipContentController(rows: rows)
        _ = c.view
        #expect(c.view === c.scrollView)
        #expect(c.scrolls)
        let m = DataTipLayout.self
        // The body is 14 rows tall; the rows (all 30) scroll inside it.
        #expect(abs(c.preferredContentSize.height - CGFloat(2 * m.verticalPadding + 14 * m.rowHeight)) < 0.5)
        #expect(abs(c.rowsView.frame.height - CGFloat(m.contentHeight(rowCount: 30))) < 0.5)
        #expect(c.scrollView.hasVerticalScroller && c.scrollView.scrollerStyle == .overlay)
        // It starts at the top row and reaches the last.
        c.scrollView.layoutSubtreeIfNeeded()
        #expect(c.scrollView.contentView.bounds.minY == 0)
        c.rowsView.scrollToVisible(c.rowsView.rowRect(29))
        #expect(c.scrollView.contentView.bounds.maxY >= c.rowsView.rowRect(29).maxY - 0.5)
        shot(c.view, "datatip-scrolled")
        // 14 rows or fewer: no scrolling, the body fits them.
        let short = DataTipContentController(rows: Array(rows.prefix(14)))
        _ = short.view
        #expect(!short.scrolls)
        #expect(abs(short.rowsView.frame.height - short.preferredContentSize.height) < 0.5)
    }

    @Test func aNarrowDebugNavigatorHidesTheSparklineNotTheTitle() throws {
        let nav = NavigatorAreaController()
        _ = nav.view
        func cell(width: CGFloat) -> (NSView, NSTextField, GaugeSparklineView) {
            let cell = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 33))
            // A row on its own has no superview to size it: pin its size.
            cell.translatesAutoresizingMaskIntoConstraints = false
            cell.widthAnchor.constraint(equalToConstant: width).isActive = true
            cell.heightAnchor.constraint(equalToConstant: 33).isActive = true
            let label = NSTextField(labelWithString: "Energy Impact")
            label.font = .systemFont(ofSize: 13)
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 40),
                label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            nav.addSparkline([0.1, 0.5, 0.3], to: cell, after: label)
            cell.layoutSubtreeIfNeeded()
            let spark = try! #require(cell.subviews.compactMap { $0 as? GaugeSparklineView }.first)
            return (cell, label, spark)
        }
        let (wideCell, wideLabel, wide) = cell(width: 320)
        shot(wideCell, "sparkline-320")
        #expect(!wide.isHidden)
        #expect(wide.frame.width == CGFloat(DebugNavigatorLayout.sparklineWidth))
        #expect(wide.frame.minX >= wideLabel.frame.maxX + CGFloat(DebugNavigatorLayout.sparklineTitleGap) - 0.5)
        // Narrow: the title keeps its width; the sparkline gives way.
        let (narrowCell, narrowLabel, narrow) = cell(width: 200)
        shot(narrowCell, "sparkline-200")
        print("B7FIXDEBUG narrow label \(narrowLabel.frame) spark \(narrow.frame) hidden \(narrow.isHidden)")
        #expect(narrow.isHidden || narrow.frame.minX >= narrowLabel.frame.maxX + CGFloat(DebugNavigatorLayout.sparklineTitleGap) - 0.5)
        #expect(abs(narrowLabel.frame.width - wideLabel.frame.width) < 0.5)
        let (_, _, tiny) = cell(width: 160)
        print("B7FIXDEBUG tiny spark \(tiny.frame) hidden \(tiny.isHidden)")
        #expect(tiny.isHidden)
    }

    @Test func theBreakpointPlusOpensUpward() {
        let nav = NavigatorAreaController()
        _ = nav.view
        nav.select(DebugMenuLook.breakpointsNavigator)
        #expect(nav.addBreakpointButton.opensUpward == DebugMenuLook.addMenuOpensUpward(navigator: 7))
        nav.select(0)
        #expect(!nav.addBreakpointButton.opensUpward)
    }
}
