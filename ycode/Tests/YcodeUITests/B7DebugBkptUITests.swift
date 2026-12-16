import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeUI

private let worktree = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()

/// The breakpoint context menu (P-125), the edit popover (P-126) and the
/// Debug navigator (P-128) on macOS. Every window stays off the displays
/// (the offscreen guard); pictures go to `.build-ide/b7-shots/`.
@MainActor
@Suite(.serialized) struct B7DebugBkptUITests {
    func package() throws -> (URL, String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7bkpt-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sources/Demo"), withIntermediateDirectories: true)
        try "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"Demo\", targets: [.executableTarget(name: \"Demo\")])\n"
            .write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        let main = dir.appendingPathComponent("Sources/Demo/main.swift").path
        try "func area(_ w: Int) -> Int {\n    let a = w * w\n    return a\n}\nvar total = 0\nfor i in 0..<5 {\n    total += area(i)\n}\nprint(total)\n"
            .write(toFile: main, atomically: true, encoding: .utf8)
        return (dir, main)
    }

    func window(_ url: URL) throws -> WorkspaceWindowController {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        _ = NSApplication.shared
        let wc = WorkspaceWindowController(session: WorkspaceSession(model: try WorkspaceModel(url: url)), loadDestinations: false,
                                           startLanguageService: false, openFirstFile: false, userStateURL: nil)
        wc.window?.setContentSize(NSSize(width: 1400, height: 880))
        wc.window?.appearance = NSAppearance(named: .aqua)
        wc.showWindow(nil)
        wc.window?.contentView?.layoutSubtreeIfNeeded()
        pump()
        return wc
    }

    func pump(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    func shot(_ v: NSView, _ name: String) {
        let dir = worktree.appendingPathComponent(".build-ide/b7-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("macos-b7bkpt-\(name).png"))
    }

    // MARK: P-125

    @Test func gutterAndRowMenusAreTheReferenceList() throws {
        let (dir, main) = try package()
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try window(dir)
        defer { wc.close() }
        wc.openFromNavigator(path: main, line: 2)
        pump()
        wc.session.breakpoints.click(file: main, line: 2)
        wc.session.breakpoints.click(file: main, line: 7)
        // §8: singular titles for one breakpoint.
        let expected = ["Edit Breakpoint…", "Disable Breakpoint", "Disable Other Breakpoints", "Disable Breakpoint Location",
                        "Delete Breakpoint", "Delete Disabled Breakpoints", "Share Breakpoint", "Move Breakpoint To",
                        "Breakpoints Navigator Help"]
        // The gutter's own menu (§8): Edit, Disable, Disable Others, Delete ┃ Reveal; no AutoFill.
        let gutterMenu = try #require(wc.editor.gutter.onBreakpointMenu?(2))
        #expect(gutterMenu.items.filter { !$0.isSeparatorItem }.map(\.title) == ["Edit Breakpoint…", "Disable Breakpoint",
            "Disable Other Breakpoints", "Delete Breakpoint", "Reveal in Breakpoints Navigator"])
        #expect(gutterMenu.items.firstIndex { $0.isSeparatorItem } == 4)
        #expect(gutterMenu.items.first { $0.title == "Edit Breakpoint…" }?.isEnabled == true)
        // Reveal selects the breakpoint's row in the Breakpoint navigator.
        let reveal = try #require(gutterMenu.items.first { $0.title == "Reveal in Breakpoints Navigator" })
        wc.breakpointMenuChosen(reveal)
        pump()
        #expect(wc.navigator.selectedBreakpointRefs == [.line(file: main, line: 2)])
        // The navigator's row.
        wc.navigator.select(7)
        pump()
        let refs = wc.navigator.breakpointRefs
        #expect(refs.contains(.line(file: main, line: 7)))
        let rowItems = try #require(wc.navigator.breakpointRowMenu?([.line(file: main, line: 7)]))
        #expect(rowItems.filter { !$0.isSeparatorItem }.map(\.title) == expected)
        // Move Breakpoint To ›: "User" (user glyph), then the project (project glyph).
        let move = try #require(rowItems.first { $0.title == "Move Breakpoint To" }?.submenu)
        #expect(move.items.map(\.title) == ["User", wc.session.model.displayName])
        #expect(move.items.allSatisfy { $0.image != nil })
        #expect(rowItems.first { $0.title == "Breakpoints Navigator Help" }?.isEnabled == true)
        // Disable Other Breakpoints through the item's action.
        let other = try #require(rowItems.first { $0.title == "Disable Other Breakpoints" })
        wc.breakpointMenuChosen(other)
        #expect(wc.session.breakpoints.breakpoint(file: main, line: 2)?.isEnabled == false)
        #expect(wc.session.breakpoints.breakpoint(file: main, line: 7)?.isEnabled == true)
        // The "+" menu: six kinds.
        #expect(DebugNavigatorRows.addKinds.map(\.0) == BreakpointAddKind.allCases.map(\.title))
        shot(wc.navigator.view, "breakpoint-navigator")
    }

    // MARK: P-126

    @Test func popoverBelowAtTheArrowTabLoopAndOneFrameClose() throws {
        let (dir, main) = try package()
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try window(dir)
        defer { wc.close() }
        wc.openFromNavigator(path: main, line: 2)
        pump()
        wc.session.breakpoints.click(file: main, line: 2)
        wc.editor.view.layoutSubtreeIfNeeded()
        let ed = try #require(wc.editBreakpoint(file: main, line: 2))
        pump(0.3)
        let anchor = try #require(wc.editor.gutter.breakpointArrowRect(line: 2))
        let pop = try #require(wc.lastBreakpointPopover)
        #expect(pop.isShown && pop.positioningRect == anchor)
        // Below the line: the gutter is flipped, so its bottom edge is maxY.
        let g = wc.editor.gutter
        let screenAnchor = try #require(g.window).convertToScreen(g.convert(anchor, to: nil))
        if let pw = ed.view.window {
            #expect(pw.frame.maxY <= screenAnchor.minY + 2, "popover \(pw.frame) anchor \(screenAnchor)")
            // Centred on the marker; offscreen (no screen under the anchor) the system moves the popover.
            if NSScreen.screens.contains(where: { $0.frame.contains(screenAnchor.origin) }) {
                #expect(abs(pw.frame.midX - screenAnchor.midX) < 2, "popover \(pw.frame) anchor \(screenAnchor)")
            }
        }
        // The header, the rows, the name rule.
        #expect(ed.headerCheckbox.title == "Enable Breakpoint in main.swift:2" && ed.headerCheckbox.state == .on)
        ed.setName("loop_end")
        ed.setName("loop end")
        #expect(ed.nameField.stringValue == "loop_end" && wc.session.breakpoints.breakpoint(file: main, line: 2)?.name == "loop_end")
        ed.ignoreStepper.integerValue = 3
        ed.stepperChanged()
        #expect(ed.ignoreField.stringValue == "3" && wc.session.breakpoints.breakpoint(file: main, line: 2)?.ignoreCount == 3)
        ed.headerCheckbox.state = .off
        ed.changed()
        #expect(wc.session.breakpoints.breakpoint(file: main, line: 2)?.isEnabled == false)
        // §8: 476 × 220; focus opens in Condition; Tab: Condition → Ignore → Action → Name → Condition.
        #expect(ed.preferredContentSize == NSSize(width: 476, height: 220))
        #expect(ed.nameHint.stringValue == BreakpointEditorLayout.nameHint)
        for f in BreakpointEditorLayout.Field.allCases {
            #expect(ed.field(f).nextKeyView === ed.field(BreakpointEditorLayout.next(after: f)),
                    "\(f) -> \(ed.field(f).nextKeyView.map { "\(type(of: $0)) \($0.accessibilityLabel() ?? "")" } ?? "nil")")
        }
        #expect(ed.field(.action) === ed.addActionButton && ed.addActionButton.canBecomeKeyView)
        if let w = ed.view.window {
            // Focus opens in Condition (§8).
            let first = (w.firstResponder as? NSText)?.delegate as? NSView ?? w.firstResponder as? NSView
            #expect(first === ed.conditionField)
            var seen: [String] = []
            w.makeFirstResponder(ed.ignoreField)
            for _ in 0..<4 {
                // Tab as the keyboard sends it: the field editor's insertTab ends
                // editing and moves on; elsewhere the window's next key view.
                if let editor = w.firstResponder as? NSTextView, editor.isFieldEditor { editor.insertTab(nil) } else { w.selectNextKeyView(nil) }
                let r = w.firstResponder
                let view = (r as? NSText)?.delegate as? NSView ?? r as? NSView
                seen.append(view === ed.nameField ? "name" : view === ed.conditionField ? "condition" : view === ed.ignoreField ? "ignore"
                            : view === ed.addActionButton ? "action" : "other")
            }
            #expect(seen == ["action", "name", "condition", "ignore"])
        }
        // An action replaces Add Action in the loop.
        ed.addAction()
        #expect(ed.field(.action) === ed.actionPopUps.first && ed.field(.ignore).nextKeyView === ed.actionPopUps.first)
        shot(ed.view, "popover")
        // Escape closes it.
        var escaped = false
        let previous = ed.onEscape
        ed.onEscape = { escaped = true }
        ed.cancelOperation(nil)
        #expect(escaped)
        ed.onEscape = previous
        // Closing takes one frame.
        #expect(BreakpointPopoverDelegate.shared.popoverShouldClose(pop) && !pop.animates)
        pop.animates = true
        wc.closeBreakpointEditor()
        #expect(!pop.isShown && !pop.animates && wc.lastBreakpointPopover == nil)
    }

    // MARK: P-128

    @Test func debugNavigatorControlsGaugesAndFrames() throws {
        let (dir, _) = try package()
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try window(dir)
        defer { wc.close() }
        let nav = wc.navigator
        var history = GaugeHistory()
        for i in 0..<10 {
            var g = ProcessGauges()
            g.cpuPercent = Double(i * 8)
            g.memoryBytes = UInt64(1_000_000 + i * 50_000)
            history.append(g)
        }
        nav.setDebugProcess(DebugProcessInfo(product: "Demo", pid: 42, gauges: history.samples.last!, history: history))
        func frame(_ id: Int, _ file: String?) -> StackFrame {
            var j: [String: JSON] = ["id": .number(Double(id)), "name": .string("f\(id)"), "line": 1]
            if let file { j["source"] = ["path": .string(file)] }
            return StackFrame(.object(j))
        }
        let frames = (0...247).map { frame(100 + $0, [0, 1, 5].contains($0) ? "/u/f\($0).swift" : nil) }
        let threads = (1...4).map { DebugThread(id: $0, name: "Thread \($0)") }
        nav.setDebugState(threads: threads, stoppedThread: 1, frames: frames)
        nav.select(6)
        pump()
        let root = try #require(nav.rows(6).first)
        #expect(root.rowButtons.map(\.action) == ["toggleDebugGauges:", "showDebugProcessViewMenu:"])
        let gauges = root.children.filter { $0.rowHeight != nil }
        #expect(gauges.map(\.title) == ["CPU", "Memory", "Energy Impact", "Disk", "Network"])
        #expect(gauges.allSatisfy { $0.rowHeight == 33 && $0.sparkline?.count == 10 && $0.level == nil })
        // The outline draws the gauge rows 33 points tall (§8).
        let o = nav.outlineView
        let cpuRow = (0..<o.numberOfRows).first { (o.item(atRow: $0) as? OutlineItem)?.title == "CPU" }
        #expect(cpuRow.map { o.rect(ofRow: $0).height } == 33)
        // §8: the process row's controls are named.
        #expect(root.rowButtons.map(\.toolTip) == ["Hide Debug Gauges", "View process in different ways"])
        // Four threads; the stopped one's compressed frames 0, 1, 5, 247; frame 0 selected.
        let frameTitles = (0..<o.numberOfRows).compactMap { o.item(atRow: $0) as? OutlineItem }.filter { $0.frameID != nil }.map(\.frameID)
        #expect(frameTitles == [100, 101, 105, 347])
        // 22-pt frames; B7-F14: each left-out run is one "…" row as tall as
        // a frame; the last frame dimmed.
        let items = (0..<o.numberOfRows).compactMap { o.item(atRow: $0) as? OutlineItem }
        #expect(items.filter { $0.frameID != nil }.allSatisfy { $0.rowHeight == 22 })
        let elided = items.filter { $0.title == DebugNavigatorLayout.elidedFramesTitle }
        #expect(elided.count >= 2 && elided.allSatisfy { $0.rowHeight == 22 && !$0.isSeparator })
        #expect(items.last { $0.frameID != nil }?.dimmed == true)
        nav.selectTopFrame()
        #expect(nav.selectedFrameID == 100)
        // The View Process pop-up and the gauge toggle.
        let menu = nav.debugProcessViewMenu()
        #expect(menu.items.map(\.title) == ["View Process by Thread", "View Process by Queue"] && menu.items[0].state == .on)
        shot(nav.view, "debug-navigator")
        nav.toggleDebugGauges(nil)
        #expect(nav.rows(6).first?.children.contains { $0.rowHeight != nil } == false)
        nav.debugProcessViewChosen(menu.items[1])
        #expect(nav.showThreadsByQueue)
    }
}
