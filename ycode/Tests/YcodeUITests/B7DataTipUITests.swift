import CYcodeTestOffscreen
import AppKit
import Foundation
import Testing
@testable import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeUI

private let worktree = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// A paused program for data tips: `report(_:)` stopped on line 4 with
/// `count` (Int) and `stats` (an aggregate with `total` and `round`); the
/// adapter evaluates for hovers (`answer` is the only name it knows);
/// `continue` resumes without another stop.
private final class DataTipAdapter: DAPTransport, @unchecked Sendable {
    var receiving: (@Sendable (Data?) -> Void)?
    var decoder = DAPFraming.Decoder()
    private let lock = NSRecursiveLock()
    private var seq = 700
    let source: String
    private(set) var evaluated: [(String, String)] = []
    init(source: String) { self.source = source }

    func start(receiving: @escaping @Sendable (Data?) -> Void) throws { self.receiving = receiving }
    func close() { receiving?(nil) }

    private func emit(_ o: [String: JSON]) {
        seq += 1
        var o = o
        o["seq"] = .number(Double(seq))
        receiving?(DAPFraming.frame(JSON.object(o).encoded()))
    }

    func send(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        for raw in decoder.append(data) {
            let req = try! JSON.decode(raw)
            guard req["type"]?.string == "request", let cmd = req["command"]?.string else { continue }
            let args = req["arguments"] ?? .null
            var body: JSON = [:]
            var after: [(String, JSON)] = []
            var success = true
            var end = false
            switch cmd {
            case "initialize":
                body = ["supportsEvaluateForHovers": true]
                after = [("initialized", [:])]
            case "setBreakpoints":
                body = ["breakpoints": .array((args["breakpoints"]?.array ?? []).map { ["id": 1, "verified": true, "line": $0["line"] ?? 0] })]
            case "configurationDone":
                after = [("process", ["systemProcessId": .number(Double(getpid()))]),
                         ("stopped", ["reason": "breakpoint", "threadId": 1, "hitBreakpointIds": [1], "description": "breakpoint 1.1"])]
            case "threads": body = ["threads": [["id": 1, "name": "Thread 1"]]]
            case "stackTrace": body = ["stackFrames": [["id": 1, "name": "report(_:)", "line": 4, "source": ["path": .string(source)]]]]
            case "scopes": body = ["scopes": [["name": "Locals", "variablesReference": 20, "expensive": false]]]
            case "variables":
                switch args["variablesReference"]?.int {
                case 20: body = ["variables": [["name": "stats", "value": "Sample.Stats", "type": "Sample.Stats", "variablesReference": 7],
                                               ["name": "count", "value": "2", "type": "Int", "variablesReference": 0]]]
                case 7: body = ["variables": [["name": "total", "value": "3", "type": "Int", "variablesReference": 0],
                                              ["name": "round", "value": "1", "type": "Int", "variablesReference": 0]]]
                default: body = ["variables": []]
                }
            case "evaluate":
                let e = args["expression"]?.string ?? "", context = args["context"]?.string ?? ""
                evaluated.append((e, context))
                if e == "answer" {
                    body = ["result": "42", "type": "Int", "variablesReference": 0]
                } else {
                    success = false
                }
            case "continue": after = [("continued", ["threadId": 1])]
            case "disconnect": after = [("terminated", [:])]; end = true
            default: break
            }
            var response: [String: JSON] = ["type": "response", "request_seq": req["seq"]!, "command": .string(cmd), "success": .bool(success),
                                            "body": body]
            if !success { response["message"] = "error: unknown name" }
            emit(response)
            for (n, b) in after { emit(["type": "event", "event": .string(n), "body": b]) }
            if end { receiving?(nil) }
        }
    }
}

/// P-124 on macOS, offscreen: the pointer resting on a variable while
/// paused shows nothing before ≈ 630 ms, then a data tip fading in from
/// +708 to +833 ms with the value; aggregates expand; Escape, typing and
/// resuming close it; nothing on a keyword.
@MainActor
@Suite(.serialized, .heavyIntegration) struct B7DataTipUITests {
    final class Clock { var t = 1000.0 }

    func pump(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    static let text = """
    struct Stats { var total = 3; var round = 1 }
    func report(_ stats: Stats) {
        let count = 2
        print(count, stats.total, answer)
    }
    report(Stats())

    """

    func shot(_ v: NSView, _ name: String) {
        let dir = worktree.appendingPathComponent(".build-ide/b7-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("mac-\(name).png"))
    }

    /// The point in the middle of the `k`-th character of `needle` in the
    /// text view.
    func point(_ wc: WorkspaceWindowController, _ needle: String, plus k: Int) throws -> NSPoint {
        let ed = wc.editor
        let r = (ed.text as NSString).range(of: needle)
        try #require(r.location != NSNotFound)
        let rect = try #require(ed.textView.segmentRects(NSRange(location: r.location + k, length: 1)).first)
        return NSPoint(x: rect.midX, y: rect.midY)
    }

    @Test func aDataTipFadesInWithTheValueAndCloses() async throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        _ = NSApplication.shared
        let dir = try WindowSnapshotTests().samplePackage(directory: "DataTips")
        let main = dir.appendingPathComponent("Sources/Sample/main.swift")
        try Self.text.write(to: main, atomically: true, encoding: .utf8)
        let session = WorkspaceSession(model: try WorkspaceModel(url: dir))
        let wc = WorkspaceWindowController(session: session, loadDestinations: false, startLanguageService: false)
        let window = try #require(wc.window)
        window.appearance = NSAppearance(named: .darkAqua)
        wc.applyDefaultLayout()
        wc.showWindow(nil)
        wc.open(path: main.path, line: nil)
        window.contentView?.layoutSubtreeIfNeeded()
        pump(0.3)
        let presenter = try #require(wc.editor.dataTips)
        let clock = Clock()
        presenter.controller.now = { clock.t }
        func at(_ ms: Double) {
            clock.t = 1000 + ms / 1000
            presenter.step()
        }

        // Not paused: the pointer on a variable starts nothing.
        presenter.hover(at: try point(wc, "count, stats", plus: 2))
        #expect(presenter.controller.phase == .idle)

        let adapter = DataTipAdapter(source: main.path)
        await session.debug(program: "/tmp/prod/Sample", adapter: adapter)
        #expect(await waitUntil(30) { session.stoppedThread == 1 && !session.variables.isEmpty })
        pump(0.3)
        _ = presenter.controller.close(.scroll)   // the stop opened and scrolled the file

        // A scalar: nothing before the dwell, then the fade.
        clock.t = 1000
        presenter.hover(at: try point(wc, "count, stats", plus: 2))
        #expect(presenter.controller.phase == .dwelling && presenter.controller.expression?.text == "count")
        at(390)
        #expect(presenter.content == nil && presenter.shownOpacity == 0)
        at(401)   // the value is asked for
        await presenter.controller.settle()
        #expect(presenter.controller.phase == .shown && presenter.controller.value?.source == .variables)
        at(535)
        #expect(presenter.content == nil && presenter.outline == nil, "nothing on screen before +540 ms")
        at(540)   // the first change (workflows-observed §8): the outline and the popover
        #expect(presenter.content != nil && presenter.shownOpacity == 0)
        // The word's grey dashed outline, just outside the word.
        let outline = try #require(presenter.outline)
        #expect(outline.frame == DataTipLayout.wordOutline(presenter.controller.wordRect) && outline.superview === wc.editor.textView)
        at(646)   // "ease": 80 % at the fade's middle
        #expect(abs(presenter.shownOpacity - 0.8024) < 0.02, "\(presenter.shownOpacity)")
        at(752)   // fully shown
        #expect(presenter.shownOpacity == 1)
        // B7-F14: the name, the type and the value.
        #expect(presenter.rowTexts == ["count: Int = 2"])
        // One row, no disclosure column, no buttons.
        #expect(presenter.content?.preferredContentSize.height == CGFloat(2 * DataTipLayout.verticalPadding + DataTipLayout.rowHeight))
        // B7-F14: an opaque tip in the text view just below the word (not
        // lines lower, not over its line), its text under the word.
        let tip = try #require(presenter.tip)
        let word = presenter.controller.wordRect
        #expect(tip.superview === wc.editor.textView && presenter.edge == .below)
        #expect(abs(tip.frame.minY - (word.maxY + CGFloat(DataTipLayout.wordGap))) < 0.5, "\(tip.frame) word \(word)")
        #expect(abs(tip.frame.minX + CGFloat(DataTipLayout.textX(level: 0, in: presenter.content?.rows ?? [])) - word.minX) < 0.5)
        tip.display()
        #expect(DataTipLayout.isOpaque && tip.layer?.backgroundColor?.alpha == 1, "opaque")
        shot(tip, "datatip-scalar-dark")
        if let c = presenter.content { shot(c.view, "datatip-scalar-dark-content") }
        shot(window.contentView!.superview!, "datatip-window-dark")

        // Escape closes it (and is used up).
        wc.editor.textView.cancelOperation(nil)
        #expect(presenter.content == nil && presenter.outline == nil && presenter.controller.lastCloseReason == .escape)

        // A member: its path through the aggregate's children.
        clock.t = 2000
        presenter.controller.now = { clock.t }
        presenter.hover(at: try point(wc, "stats.total, answer", plus: 8))
        #expect(presenter.controller.expression?.text == "stats.total")
        clock.t = 2000.7
        presenter.step()
        await presenter.controller.settle()
        clock.t = 2001
        presenter.step()
        #expect(presenter.rowTexts == ["stats.total: Int = 3"])

        // An aggregate expands like the variables view; light appearance.
        window.appearance = NSAppearance(named: .aqua)
        clock.t = 3000
        presenter.hover(at: try point(wc, "stats.total, answer", plus: 1))
        clock.t = 3000.7
        presenter.step()
        await presenter.controller.settle()
        clock.t = 3001
        presenter.step()
        // A struct: the disclosure, the name and its members' summary
        // (B7-F15), Quick Look and Print Description.
        #expect(presenter.rowTexts == ["stats: Sample.Stats = (total = 3, round = 1)"])
        let rowsView = try #require(presenter.content?.rowsView)
        #expect(DataTipLayout.showsValueButtons(rowsView.rows[0]) && rowsView.buttonRect(0, 1).maxX < rowsView.bounds.maxX)
        await presenter.controller.setExpanded("stats", true)
        #expect(presenter.rowTexts == ["stats: Sample.Stats = (total = 3, round = 1)", "total: Int = 3", "round: Int = 1"])
        // Its "i": `po stats` in the console (context repl); the tip stays.
        rowsView.onPrintDescription?()
        #expect(await waitUntil(10) { adapter.evaluated.contains { $0 == ("po stats", "repl") } })
        #expect(presenter.content != nil)
        #expect(presenter.content?.preferredContentSize.height == CGFloat(2 * DataTipLayout.verticalPadding + 3 * DataTipLayout.rowHeight))
        pump(0.3)   // the popover's window follows its new content size
        if let t = presenter.tip { shot(t, "datatip-aggregate-light") }
        if let c = presenter.content { shot(c.view, "datatip-aggregate-light-content") }

        // Typing closes it.
        wc.editor.textView.insertText(" ", replacementRange: NSRange(location: 0, length: 0))
        #expect(presenter.content == nil && presenter.controller.lastCloseReason == .typing)
        wc.editor.textView.undoManager?.undo()

        // A name not among the variables: the adapter's `evaluate` (hover).
        clock.t = 4000
        presenter.hover(at: try point(wc, "answer)", plus: 2))
        clock.t = 4000.7
        presenter.step()
        await presenter.controller.settle()
        clock.t = 4001
        presenter.step()
        #expect(presenter.rowTexts == ["answer: Int = 42"] && presenter.controller.value?.source == .evaluate)
        #expect(adapter.evaluated.contains { $0 == ("answer", "hover") })

        // Resuming closes it.
        await session.continueOrPause()
        #expect(await waitUntil(10) { session.stoppedThread == nil })
        #expect(presenter.content == nil && presenter.controller.lastCloseReason == .resume)

        await endDebugSession(session)
        window.close()
    }

    @Test func nothingOnAKeywordOrWhileRunning() async throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        _ = NSApplication.shared
        let dir = try WindowSnapshotTests().samplePackage(directory: "DataTipsKeyword")
        let main = dir.appendingPathComponent("Sources/Sample/main.swift")
        try Self.text.write(to: main, atomically: true, encoding: .utf8)
        let session = WorkspaceSession(model: try WorkspaceModel(url: dir))
        let wc = WorkspaceWindowController(session: session, loadDestinations: false, startLanguageService: false)
        wc.applyDefaultLayout()
        wc.showWindow(nil)
        let adapter = DataTipAdapter(source: main.path)
        await session.debug(program: "/tmp/prod/Sample", adapter: adapter)
        #expect(await waitUntil(30) { session.stoppedThread == 1 && !session.variables.isEmpty })
        wc.open(path: main.path, line: nil)
        wc.window?.contentView?.layoutSubtreeIfNeeded()
        pump(0.3)
        let presenter = try #require(wc.editor.dataTips)
        let clock = Clock()
        presenter.controller.now = { clock.t }
        presenter.hover(at: try point(wc, "let count", plus: 1))
        #expect(presenter.controller.phase == .dwelling)
        clock.t += 0.7
        presenter.step()
        await presenter.controller.settle()
        #expect(presenter.controller.phase == .idle && presenter.content == nil && adapter.evaluated.isEmpty)
        // Whitespace and punctuation: no expression.
        presenter.hover(at: try point(wc, "(count", plus: 0))
        #expect(presenter.controller.phase == .idle)
        await endDebugSession(session)
        wc.window?.close()
    }
}
