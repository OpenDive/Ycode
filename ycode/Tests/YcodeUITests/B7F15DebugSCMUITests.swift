import AppKit
import CYcodeTestOffscreen
import Foundation
import QuartzCore
import Testing
@testable import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeUI

/// An adapter that behaves as lldb-dap does at a breakpoint in a SwiftUI
/// app's `body` (B7-F15, item 1): `configurationDone` keeps the launch-time
/// thread list (one thread) and the next `threads` request gets it, the
/// ones after it the six threads the app has at the stop (the main thread,
/// four workers, AppKit's event thread).
final class LaunchBaselineAdapter: DAPTransport, @unchecked Sendable {
    let file: String
    private var receiving: (@Sendable (Data?) -> Void)?
    private var decoder = DAPFraming.Decoder()
    private let lock = NSRecursiveLock()
    private var seq = 9000
    private var baseline: [JSON]?
    /// The thread counts the `threads` requests were answered with.
    private(set) var answered: [Int] = []

    /// The stopped frame's locals (name, type).
    var locals: [(String, String)] = [("self", "Parity.ParityApp")]
    init(file: String) { self.file = file }

    func start(receiving: @escaping @Sendable (Data?) -> Void) throws { self.receiving = receiving }
    func close() { receiving?(nil) }

    static let threadNames = ["Thread 1 queue = com.apple.main-thread", "Thread 2", "Thread 3", "Thread 4", "Thread 5",
                              "Thread 6 name = com.apple.NSEventThread"]
    static let eventThreadFrames = ["mach_msg2_trap", "mach_msg2_internal", "mach_msg_overwrite", "mach_msg", "__CFRunLoopServiceMachPort",
                                    "__CFRunLoopRun", "_CFRunLoopRunSpecificWithOptions", "_NSEventThread", "_pthread_start", "thread_start"]

    private func emit(_ m: [String: JSON]) {
        seq += 1
        var m = m
        m["seq"] = .number(Double(seq))
        receiving?(DAPFraming.frame(JSON.object(m).encoded()))
    }

    func send(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        for raw in decoder.append(data) {
            guard let req = try? JSON.decode(raw), req["type"]?.string == "request", let cmd = req["command"]?.string else { continue }
            let args = req["arguments"] ?? .null
            var body: JSON = [:]
            var after: [(String, JSON)] = []
            switch cmd {
            case "initialize": after = [("initialized", [:])]
            case "launch": after = [("process", ["systemProcessId": .number(Double(getpid()))])]
            case "setBreakpoints":
                body = ["breakpoints": .array((args["breakpoints"]?.array ?? []).map { ["id": 1, "verified": true, "line": $0["line"] ?? 0] })]
            case "configurationDone":
                baseline = [["id": 1, "name": "Thread 1"]]
                after = [("stopped", ["reason": "breakpoint", "threadId": 1, "hitBreakpointIds": [1], "description": "breakpoint 1.1"])]
            case "threads":
                let list: [JSON] = baseline ?? Self.threadNames.enumerated().map { ["id": .number(Double($0.offset + 1)), "name": .string($0.element)] }
                baseline = nil
                answered.append(list.count)
                body = ["threads": .array(list)]
            case "stackTrace":
                let t = args["threadId"]?.int ?? 1
                let names: [String] = switch t {
                case 1: ["ParityApp.body.getter"] + (0..<14).map { "SwiftUI frame \($0)" } + ["main", "start"]
                case 6: Self.eventThreadFrames
                default: ["__psynch_cvwait", "_pthread_cond_wait", "_dispatch_worker_wait", "_dispatch_root_queue_drain",
                          "_dispatch_worker_thread2", "_pthread_wqthread", "start_wqthread"]
                }
                body = ["stackFrames": .array(names.enumerated().map { k, n in
                    var f: [String: JSON] = ["id": .number(Double(t * 100 + k)), "name": .string(n), "line": 0, "column": 0]
                    if t == 1, k == 0 { f["source"] = ["path": .string(file)]; f["line"] = 2 }
                    return .object(f)
                })]
            case "scopes": body = ["scopes": [["name": "Locals", "variablesReference": 5, "expensive": false]]]
            case "variables":
                body = ["variables": .array(locals.map { ["name": .string($0.0), "value": .string($0.1), "type": .string($0.1), "variablesReference": 0] })]
            case "next": after = [("stopped", ["reason": "step", "threadId": 1])]   // a step stops again
            case "disconnect": after = [("terminated", [:])]
            default: break
            }
            emit(["type": "response", "request_seq": req["seq"]!, "command": .string(cmd), "success": true, "body": body])
            for (event, b) in after { emit(["type": "event", "event": .string(event), "body": b]) }
        }
    }
}

/// B7-F15 on macOS (`docs/beta7/b7-f15-debugscm.md`): the second pass over
/// the debugger UI and source control, in offscreen windows.
@MainActor
@Suite(.serialized, .heavyIntegration, .timeLimit(.minutes(4))) struct B7F15DebugSCMUITests {
    typealias Base = B7SCMUITests

    func pump(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func shot(_ wc: WorkspaceWindowController, _ name: String) { Base().shot(wc, "f15-" + name) }
    func shot(_ v: NSView, _ name: String) {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build-ide/b7-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        v.layoutSubtreeIfNeeded()
        guard v.bounds.width > 0, v.bounds.height > 0, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        // Over the window's background in the view's appearance (the
        // cached image leaves it out, so light text would not show).
        let out = NSImage(size: v.bounds.size)
        out.lockFocus()
        v.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: v.bounds.size).fill()
        }
        rep.draw(in: NSRect(origin: .zero, size: v.bounds.size))
        out.unlockFocus()
        guard let tiff = out.tiffRepresentation, let flat = NSBitmapImageRep(data: tiff) else { return }
        try? flat.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("mac-f15-\(name).png"))
    }

    // MARK: Items 1 and 2: the Debug navigator

    /// The first stop lists all six threads at once (the launch-time list
    /// is not shown), every thread with its frames, and the filter field
    /// stays empty with its placeholder.
    @Test func everyThreadAtTheFirstStopAndAnEmptyFilter() async throws {
        let dir = try Base.repository("f15threads", files: ["Sources/App/main.swift": "let a = 1\nprint(a)\n"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try await Base().window(dir, open: "Sources/App/main.swift")
        let session = wc.session
        let main = dir.appendingPathComponent("Sources/App/main.swift").path
        var firstStopThreads: Int?
        session.observe { change in
            if change == .debugState, firstStopThreads == nil, session.stoppedThread != nil, !session.threads.isEmpty {
                firstStopThreads = session.threads.count
            }
        }
        let adapter = LaunchBaselineAdapter(file: main)
        session.breakpoints.toggleExistence(file: main, line: 2)
        await session.debug(program: "/tmp/prod/App", adapter: adapter)
        #expect(await waitUntil(30) { session.stoppedThread == 1 && session.threadStacks.count == 6 })
        #expect(firstStopThreads == 6, "the first stop showed the launch-time list: \(String(describing: firstStopThreads))")
        wc.navigator.select(6)
        pump(0.3)
        let rows = wc.navigator.debugThreadRows
        #expect(rows.count == 6 && rows.allSatisfy { !$0.children.isEmpty }, "\(rows.map(\.title))")
        #expect(rows.last?.title == "Thread 6  com.apple.NSEventThread")
        // Item 2: nothing in the filter field; its placeholder shows.
        #expect(wc.navigator.filter.stringValue.isEmpty && wc.navigator.filter.placeholderString == NavigatorBars.placeholder(6))
        shot(wc, "debug-navigator-threads")
        shot(wc.navigator.view, "debug-navigator-area")
        // The rows fade out under the filter capsule: none shows behind the
        // field's text, the last one above it is whole.
        let nav = wc.navigator
        nav.view.layoutSubtreeIfNeeded()
        if GlassBars.enabled {
            let mask = try #require(nav.scrollView.layer?.mask as? CAGradientLayer)
            #expect(mask.frame == nav.scrollView.layer?.bounds)
            let capsule = CGFloat(WorkspaceChrome.filterBarHeight)
            #expect(nav.bottomEdgeFadeAlpha(atHeight: capsule / 2) == 0 && nav.bottomEdgeFadeAlpha(atHeight: capsule * 0.75) == 0)
            #expect(nav.bottomEdgeFadeAlpha(atHeight: capsule + 2) == 1 && nav.bottomEdgeFadeAlpha(atHeight: 300) == 1)
            #expect(nav.scrollView.contentInsets.bottom <= capsule + 2.5, "the last row, scrolled to the end, is whole")
            // Rendered through the layers (the mask applies): the band
            // behind the field's text has no row ink.
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(nav.scrollView.bounds.width) * 2,
                                                    pixelsHigh: Int(nav.scrollView.bounds.height) * 2,
                                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
            // Upright: the image's first row is the view's top.
            ctx.cgContext.translateBy(x: 0, y: CGFloat(rep.pixelsHigh))
            ctx.cgContext.scaleBy(x: 2, y: -2)
            try #require(nav.scrollView.layer).render(in: ctx.cgContext)
            let field = nav.filter.convert(nav.filter.bounds, to: nav.scrollView)
            let textBand = NSRect(x: field.minX + 30, y: field.midY - 4, width: field.width - 80, height: 8)
            var ink = 0
            for x in stride(from: textBand.minX, to: textBand.maxX, by: 1) {
                for y in stride(from: textBand.minY, to: textBand.maxY, by: 1) {
                    // The rendered layer's rows count from its bottom.
                    let py = nav.scrollView.isFlipped ? y : nav.scrollView.bounds.height - y
                    if let c = rep.colorAt(x: Int(x * 2), y: Int(py * 2)), c.alphaComponent > 0.05 { ink += 1 }
                }
            }
            #expect(ink == 0, "row ink behind the filter field: \(ink) pixels")
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(".build-ide/b7-shots/mac-f15-debug-navigator-rows-layer.png"))
        }
        if let c = session.debugClient { try? await c.disconnect(terminate: true, timeout: .seconds(5)); c.close() }
        _ = await waitUntil(15) { session.debugClient == nil }
    }

    // MARK: Item 6: other threads expanded (owner decision)

    /// Every thread row starts expanded with its frames; a thread the user
    /// collapses stays collapsed across a step; a new session starts with
    /// all of them expanded again.
    @Test func threadsStartExpandedAndACollapseSurvivesAStep() async throws {
        let dir = try Base.repository("f15expand", files: ["Sources/App/main.swift": "let a = 1\nprint(a)\n"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try await Base().window(dir, open: "Sources/App/main.swift")
        let session = wc.session
        let main = dir.appendingPathComponent("Sources/App/main.swift").path
        session.breakpoints.toggleExistence(file: main, line: 2)
        wc.navigator.select(6)
        await session.debug(program: "/tmp/prod/App", adapter: LaunchBaselineAdapter(file: main))
        #expect(await waitUntil(30) { session.stoppedThread == 1 && session.threadStacks.count == 6 })
        pump(0.3)
        let nav = wc.navigator
        func expanded() -> [String: Bool] {
            Dictionary(uniqueKeysWithValues: nav.debugThreadRows.map { ($0.title.components(separatedBy: "  ")[0], nav.outlineView.isItemExpanded($0)) })
        }
        #expect(expanded().count == 6 && expanded().values.allSatisfy { $0 }, "every thread expanded at the stop: \(expanded())")
        // The user collapses thread 3 (its triangle).
        let third = try #require(nav.debugThreadRows.first { $0.title.hasPrefix("Thread 3") })
        nav.setDebugThread(third, expanded: false)
        #expect(nav.collapsedDebugThreads == ["Thread 3"])
        // A step: the rows are rebuilt at the new stop.
        let stops = session.stopCount
        await session.step("over")
        #expect(await waitUntil(15) { session.stopCount > stops && session.stoppedThread == 1 && session.threadStacks.count == 6 })
        pump(0.3)
        var e = expanded()
        #expect(e["Thread 3"] == false && e.filter { $0.key != "Thread 3" }.values.allSatisfy { $0 }, "after the step: \(e)")
        shot(wc.navigator.view, "debug-navigator-collapsed-after-step")
        if let c = session.debugClient { try? await c.disconnect(terminate: true, timeout: .seconds(5)); c.close() }
        _ = await waitUntil(15) { session.debugClient == nil }
        // A new session: every thread expanded.
        await session.debug(program: "/tmp/prod/App", adapter: LaunchBaselineAdapter(file: main))
        #expect(await waitUntil(30) { session.stoppedThread == 1 && session.threadStacks.count == 6 })
        pump(0.3)
        e = expanded()
        #expect(e.count == 6 && e.values.allSatisfy { $0 }, "a new session: \(e)")
        if let c = session.debugClient { try? await c.disconnect(terminate: true, timeout: .seconds(5)); c.close() }
        _ = await waitUntil(15) { session.debugClient == nil }
    }

    // MARK: Item 4: the Condition field's completion, typed

    /// Keys typed into the Condition field of an editor shown in a window
    /// (not set in code): the list appears under the field with the
    /// frame's variables and the file's names.
    @Test func typedConditionShowsTheCompletionList() throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-f15-cond-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Counter.swift").path
        try "struct Point { var x: Int; var y: Int }\nfunc tally() -> Int {\n    let origin = Point(x: 3, y: 4)\n    var total = origin.x * origin.y\n    return total\n}\n"
            .write(toFile: file, atomically: true, encoding: .utf8)
        var store = BreakpointStore()
        store.toggleExistence(file: file, line: 4)
        let c = BreakpointEditorController(breakpoint: try #require(store.breakpoint(file: file, line: 4)))
        c.frameVariables = ["self", "origin", "total"]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 260), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = c
        window.orderFront(nil)
        defer { window.close() }
        pump()
        #expect(window.makeFirstResponder(c.conditionField))
        func type(_ s: String) throws {
            for ch in s {
                let key = String(ch)
                for t in [NSEvent.EventType.keyDown, .keyUp] {
                    let e = try #require(NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                          windowNumber: window.windowNumber, context: nil, characters: key,
                                                          charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0))
                    window.sendEvent(e)
                }
            }
            pump()
        }
        try type("or")
        #expect(c.conditionField.stringValue == "or")
        #expect(!c.completionList.isHidden && c.completionList.names.first == "origin", "\(c.completionList.names)")
        // Visible: inside the editor's view, under the field, in front of the rows below.
        let field = c.conditionField.convert(c.conditionField.bounds, to: c.view)
        #expect(c.view.bounds.contains(c.completionList.frame) && c.completionList.frame.maxY <= field.minY + 0.5)
        #expect(c.view.subviews.last === c.completionList)
        shot(c.view, "condition-completion-typed")
    }

    /// In the real popover, opened before the program stops: the stop's
    /// variables are offered once they are read (a local the file does not
    /// name, so only the frame can offer it).
    @Test func conditionCompletesTheVariablesOfALaterStop() async throws {
        let dir = try Base.repository("f15popover", files: ["Sources/App/main.swift": "let origin = 3\nvar total = origin * 4\nprint(total)\n"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let wc = try await Base().window(dir, open: "Sources/App/main.swift")
        let file = dir.appendingPathComponent("Sources/App/main.swift").path
        wc.session.breakpoints.toggleExistence(file: file, line: 2)
        pump()
        let c = try #require(wc.editBreakpoint(file: file, line: 2))
        pump(0.3)
        #expect(wc.lastBreakpointPopover?.isShown == true)
        let window = try #require(c.view.window, "the popover's window")
        #expect(window.makeFirstResponder(c.conditionField))
        func type(_ text: String) throws {
            for ch in text {
                let key = String(ch)
                for t in [NSEvent.EventType.keyDown, .keyUp] {
                    let e = try #require(NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                          windowNumber: window.windowNumber, context: nil, characters: key,
                                                          charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0))
                    window.sendEvent(e)
                }
            }
            pump(0.1)
        }
        try type("or")
        #expect(!c.completionList.isHidden && c.completionList.names.first == "origin", "the file's names before a stop")
        // The program stops with the editor open.
        let adapter = LaunchBaselineAdapter(file: file)
        adapter.locals = [("measuredWidth", "Double"), ("origin", "Int")]
        await wc.session.debug(program: "/tmp/prod/App", adapter: adapter)
        #expect(await waitUntil(30) { wc.session.variables.contains { $0.name == "measuredWidth" } })
        pump(0.1)
        #expect(c.frameVariables == ["measuredWidth", "origin"])
        c.conditionField.stringValue = ""
        try type("mea")
        #expect(c.conditionField.stringValue == "mea")
        #expect(!c.completionList.isHidden && c.completionList.names == ["measuredWidth"], "\(c.completionList.names)")
        shot(c.view, "condition-completion-popover")
        wc.closeBreakpointEditor()
        if let d = wc.session.debugClient { try? await d.disconnect(terminate: true, timeout: .seconds(5)); d.close() }
    }

    // MARK: Item 5: the History inspector

    /// Every commit message shows whole, wrapping onto up to three lines in
    /// the inspector of a window: the sample's short messages (one line at
    /// the label's first width, two at the column's) and a long one.
    @Test func historyMessageWrapsInTheInspector() async throws {
        let dir = try Base.repository("f15history")
        defer { try? FileManager.default.removeItem(at: dir) }
        let main = dir.appendingPathComponent("Sources/App/main.swift")
        let messages = ["Add a tally for the debugger", "Add a unit square constant", "Add the ParityKit framework and the ParityPhone app"]
        for (i, m) in messages.enumerated() {
            try "let greeting = \"Hello \(i)\"\nprint(greeting)\n".write(to: main, atomically: true, encoding: .utf8)
            _ = try Base.git(dir, "commit", "-q", "-am", m)
        }
        let wc = try await Base().window(dir, open: "Sources/App/main.swift")
        let i = wc.inspector
        i.select(1)
        await i.historyIdle()
        pump(0.3)
        wc.window?.contentView?.layoutSubtreeIfNeeded()
        pump(0.1)
        let rows = i.historyRowViews.compactMap { $0.left.superview as? HistoryInspectorRow }
        #expect(rows.count == 4)
        for row in rows {
            let label = row.messageLabel
            let font = try #require(label.font)
            let needed = (label.stringValue as NSString).boundingRect(with: NSSize(width: label.frame.width, height: 1000),
                                                                      options: [.usesLineFragmentOrigin], attributes: [.font: font]).height
            let lines = Int((needed / (font.ascender - font.descender + font.leading)).rounded())
            #expect(label.frame.height + 0.5 >= needed || lines > HistoryInspectorLook.messageLineLimit,
                    "\"\(label.stringValue)\" cut: \(label.frame.height) of \(needed) at width \(label.frame.width)")
        }
        shot(wc, "history-wraps")
        shot(i.view, "history-inspector")
    }
}
