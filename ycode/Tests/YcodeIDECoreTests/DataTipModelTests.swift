import Foundation
import Testing
import YcodeDebug
@testable import YcodeIDECore

/// P-124: data tips' shared model (`DataTipModel.swift`): the expression
/// under the pointer, the timing with an injected clock, what cancels a
/// tip, and the rows.
@MainActor
@Suite struct DataTipModelTests {
    // MARK: The expression

    let source = """
    import Foundation
    struct Stats { var total = 0; var round = 1 }
    func report(_ stats: Stats, item: Item?) {
        // stats is the running total
        let label = "count: \\(stats.total)"
        print(stats.total, self.x, item?.name, compute().value, 42, $0)
    }
    """

    func offset(of needle: String, plus k: Int = 0, occurrence: Int = 1) -> Int {
        let ns = source as NSString
        var r = NSRange(location: 0, length: 0)
        var from = 0
        for _ in 0..<occurrence {
            r = ns.range(of: needle, range: NSRange(location: from, length: ns.length - from))
            from = r.location + r.length
        }
        return r.location + k
    }

    func at(_ needle: String, plus k: Int = 0, occurrence: Int = 1) -> DataTipExpression? {
        DataTipExpression.at(offset(of: needle, plus: k, occurrence: occurrence), in: source, language: .swift)
    }

    @Test func expressionsUnderThePointer() throws {
        // A member chain: the hovered word with its base.
        let total = try #require(at("stats.total, self", plus: 8))
        #expect(total.text == "stats.total" && total.path == ["stats", "total"])
        #expect((source as NSString).substring(with: total.word) == "total")
        #expect((source as NSString).substring(with: total.range) == "stats.total")
        // The base alone.
        #expect(at("stats.total, self", plus: 1)?.text == "stats")
        // self and its member.
        #expect(at("self.x")?.text == "self")
        #expect(at("self.x", plus: 5)?.text == "self.x")
        // Optional chaining kept in the text, not in the path.
        let name = try #require(at("item?.name", plus: 7))
        #expect(name.text == "item?.name" && name.path == ["item", "name"])
        // A parameter in its declaration.
        #expect(at("stats: Stats", plus: 2)?.text == "stats")
        // "$0".
        #expect(at("$0", plus: 1)?.text == "$0")
    }

    @Test func nothingOnKeywordsLiteralsCommentsAndSpace() {
        #expect(at("func report") == nil)                       // a keyword
        #expect(at("let label") == nil)
        #expect(at("import Foundation") == nil)
        #expect(at("42") == nil)                                // a number
        #expect(at("stats is the running") == nil)              // a comment
        #expect(at("count: \\(", plus: 1) == nil)               // a string
        #expect(at("print(stats", plus: 5) == nil)              // "("
        #expect(at(", self", plus: 1) == nil)                   // whitespace
        #expect(at("compute().value", plus: 11) == nil)         // after a call: never evaluated
        // Inside interpolation the expression is code.
        #expect(at("stats.total)\"", plus: 7)?.text == "stats.total")
        // Not a programming language.
        #expect(DataTipExpression.at(offset(of: "stats"), in: source, language: .plain) == nil)
        // The candidate alone does not read the tokens.
        #expect(DataTipExpression.candidate(at: offset(of: "stats is"), in: source)?.text == "stats")
    }

    // MARK: Timing

    @Test func theMeasuredTimingIsOneConstantSet() {
        // workflows-observed §8: the first change ≈ +540 ms, full at +752 ms,
        // "ease"; the value is asked for well before (+400 ms).
        #expect(DataTipTiming.dwell == 0.400 && DataTipTiming.fadeStart == 0.540 && DataTipTiming.fadeEnd == 0.752)
        #expect(DataTipTiming.dwell < DataTipTiming.fadeStart)
        #expect(DataTipTiming.opacity(elapsed: 0.53, contentAt: 0.45) == 0)
        #expect(DataTipTiming.opacity(elapsed: 0.540, contentAt: 0.45) == 0)
        // "ease" (0.25, 0.1, 0.25, 1): 80 % at the fade's middle, 41 % at a quarter.
        #expect(abs(DataTipTiming.opacity(elapsed: 0.646, contentAt: 0.45) - 0.8024) < 0.001)
        #expect(abs(DataTipTiming.curve(0.25) - 0.4085) < 0.001)
        #expect(DataTipTiming.curve(0) == 0 && DataTipTiming.curve(1) == 1)
        #expect(DataTipTiming.opacity(elapsed: 0.752, contentAt: 0.45) == 1)
        #expect(DataTipTiming.opacity(elapsed: 2, contentAt: nil) == 0)
        // A late value fades in over the same 212 ms from its arrival.
        #expect(DataTipTiming.opacity(elapsed: 1.0, contentAt: 1.0) == 0)
        #expect(abs(DataTipTiming.opacity(elapsed: 1.106, contentAt: 1.0) - 0.8024) < 0.001)
    }

    final class Clock { var t = 100.0 }

    func controller(_ clock: Clock, paused: @escaping () -> Bool = { true }, values: [String: Variable] = [:],
                    kids: [Int: [Variable]] = [:]) -> (DataTipController, () -> [String]) {
        var asked: [String] = []
        let c = DataTipController(isPaused: paused, lookup: { e in
            asked.append(e.text)
            return values[e.text].map { DataTipValue(variable: $0, source: .variables) }
        }, fetchChildren: { kids[$0] ?? [] })
        c.now = { clock.t }
        return (c, { asked })
    }

    var total: DataTipExpression { DataTipExpression(text: "stats.total", path: ["stats", "total"], word: NSRange(location: 10, length: 5),
                                                     range: NSRange(location: 4, length: 11)) }
    var count: DataTipExpression { DataTipExpression(text: "count", path: ["count"], word: NSRange(location: 40, length: 5),
                                                     range: NSRange(location: 40, length: 5)) }

    @Test func theHoverWaitsThenFadesIn() async {
        let clock = Clock()
        let (c, asked) = controller(clock, values: ["stats.total": Variable(name: "stats.total", value: "3", type: "Int")])
        c.pointer(over: total, wordRect: CGRect(x: 50, y: 40, width: 30, height: 16), file: "/a.swift")
        #expect(c.phase == .dwelling && c.needsFrames)
        // Moving inside the same word keeps the hover's start.
        clock.t += 0.2
        c.pointer(over: total, file: "/a.swift")
        clock.t += 0.19
        c.frame()   // +390 ms
        #expect(c.phase == .dwelling && asked().isEmpty && c.opacity == 0 && !c.isPresented)
        clock.t += 0.011   // +401 ms: the value is asked for
        c.frame()
        await c.settle()
        #expect(asked() == ["stats.total"] && c.phase == .shown)
        clock.t = 100.535
        #expect(c.opacity == 0 && !c.isPresented)
        clock.t = 100.540   // the first change
        #expect(c.isPresented && c.opacity == 0)
        clock.t = 100.646
        #expect(abs(c.opacity - 0.8024) < 0.01 && c.needsFrames)
        clock.t = 100.752   // fully shown
        #expect(c.opacity == 1 && !c.needsFrames)
        // A scalar: "name = value" (no type, OPEN).
        #expect(c.rows.map(\.text) == ["stats.total: Int = 3"])   // B7-F14: with the type
    }

    @Test func movingOffTypingScrollingResumingAndEscapeCancel() async {
        let clock = Clock()
        var paused = true
        let (c, _) = controller(clock, paused: { paused }, values: ["stats.total": Variable(name: "stats.total", value: "3"),
                                                                     "count": Variable(name: "count", value: "2")])
        // Off the word before the dwell: nothing.
        c.pointer(over: total, file: "/a.swift")
        clock.t += 0.5
        c.pointer(over: nil, file: "/a.swift")
        #expect(c.phase == .idle)
        // Another word restarts the dwell.
        c.pointer(over: total, file: "/a.swift")
        clock.t += 0.5
        c.pointer(over: count, file: "/a.swift")
        clock.t += 0.2
        c.frame()
        #expect(c.phase == .dwelling && c.expression?.text == "count")
        // Not paused: no hover at all.
        c.close(.typing)
        paused = false
        c.pointer(over: count, file: "/a.swift")
        #expect(c.phase == .idle)
        paused = true

        func show(_ e: DataTipExpression) async {
            c.pointer(over: e, file: "/a.swift")
            clock.t += 0.9
            c.frame()
            await c.settle()
            clock.t += 0.3   // past the late value's 212 ms fade
        }
        for reason in [DataTipController.CloseReason.typing, .scroll, .resume, .click] {
            await show(count)
            #expect(c.phase == .shown && c.opacity == 1)
            #expect(c.close(reason) && c.phase == .idle && c.lastCloseReason == reason && c.rows.isEmpty)
        }
        // Escape is used up only by a shown tip.
        #expect(!c.close(.escape))
        await show(count)
        #expect(c.close(.escape))

        // Off the word and the tip: closes after the grace; into the tip
        // (or back on the word) keeps it.
        await show(count)
        c.pointer(over: nil, file: "/a.swift")
        clock.t += 0.02
        c.frame()
        #expect(c.phase == .shown)
        c.pointerOverTip(true)
        clock.t += 0.2
        c.frame()
        #expect(c.phase == .shown)
        c.pointerOverTip(false)
        clock.t += 0.02
        c.pointer(over: count, file: "/a.swift")   // back on the word
        clock.t += 0.2
        c.frame()
        #expect(c.phase == .shown)
        c.pointer(over: nil, file: "/a.swift", overTip: true)   // the gap under the arrow
        clock.t += 0.2
        c.frame()
        #expect(c.phase == .shown)
        c.pointer(over: nil, file: "/a.swift")
        clock.t += 0.06
        c.frame()
        #expect(c.phase == .idle && c.lastCloseReason == .pointerLeft)
    }

    @Test func aValueThatIsNotThereShowsNothingAndAKeywordIsCheckedOnce() async {
        let clock = Clock()
        let (c, asked) = controller(clock)
        c.pointer(over: count, file: "/a.swift")
        clock.t += 0.7
        c.frame()
        await c.settle()
        #expect(asked() == ["count"] && c.phase == .idle && c.lastCloseReason == .noValue)
        var checks = 0
        c.pointer(over: total, file: "/a.swift", validate: { _ in checks += 1; return false })
        clock.t += 0.7
        c.frame()
        #expect(c.phase == .idle && checks == 1 && asked() == ["count"])
        c.pointer(over: total, file: "/a.swift", validate: { _ in checks += 1; return false })
        clock.t += 0.7
        c.frame()
        #expect(checks == 1)
    }

    @Test func aggregatesExpandLikeTheVariablesView() async {
        let clock = Clock()
        let stats = Variable(name: "stats", value: "Demo.Stats", type: "Demo.Stats", variablesReference: 7)
        let e = DataTipExpression(text: "stats", path: ["stats"], word: NSRange(location: 0, length: 5), range: NSRange(location: 0, length: 5))
        let (c, _) = controller(clock, values: ["stats": stats],
                                kids: [7: [Variable(name: "total", value: "3", type: "Int"), Variable(name: "round", value: "1", type: "<no-type>")]])
        c.pointer(over: e, file: "/a.swift")
        clock.t += 0.9
        c.frame()
        await c.settle()
        // A struct: its first members as the summary (B7-F15), with Quick
        // Look and Print Description.
        #expect(c.rows.map(\.text) == ["stats: Demo.Stats = (total = 3, round = 1)"] && c.rows[0].isExpandable && !c.rows[0].isExpanded)
        #expect(DataTipLayout.showsValueButtons(c.rows[0]) && c.quickLookText == "stats = Demo.Stats")
        // "i": `po stats` through the session; the tip stays.
        var printed: [String] = []
        c.printDescriptionOf = { printed.append($0) }
        await c.printDescription()
        #expect(printed == ["stats"] && c.phase == .shown)
        await c.setExpanded("stats", true)
        #expect(c.rows.map(\.text) == ["stats: Demo.Stats = (total = 3, round = 1)", "total: Int = 3", "round = 1"])
        #expect(!DataTipLayout.showsValueButtons(c.rows[1]))
        #expect(c.rows.map(\.level) == [0, 1, 1] && c.rows[0].isExpanded && c.rows[1].id == "stats/total")
        await c.setExpanded("stats", false)
        #expect(c.rows.count == 1)
        // The body grows with the rows, within the width limits.
        let one = DataTipLayout.bodySize(rows: c.rows, textWidth: 100)
        #expect(Double(one.height) == 2 * DataTipLayout.verticalPadding + DataTipLayout.rowHeight)
        #expect(Double(one.width) == 2 * 10 + 12 + 4 + 100 + DataTipLayout.buttonsWidth)
        #expect(Double(DataTipLayout.bodySize(rows: c.rows, textWidth: 2000).width) == DataTipLayout.maxWidth)
        // A scalar with a short value: one row, 68 × 48 with the arrow
        // (workflows-observed §8), no disclosure column.
        let scalar = [DataTipRow(id: "n", level: 0, name: "n", type: "Int", value: "2", reference: 0, isExpanded: false)]
        let s = DataTipLayout.bodySize(rows: scalar, textWidth: 20)
        #expect(Double(s.width) == 68 && Double(s.height) + PopoverMetrics.arrowHeight == 48)
        #expect(DataTipLayout.textX(level: 0, in: scalar) == DataTipLayout.horizontalPadding)
        // Below the word, the arrow pointing up; above when there is no room below.
        let editor = CGRect(x: 0, y: 0, width: 800, height: 600)
        #expect(DataTipLayout.placement(symbol: CGRect(x: 100, y: 200, width: 10, height: 16), visible: editor, height: 37) == .below)
        #expect(DataTipLayout.placement(symbol: CGRect(x: 100, y: 570, width: 10, height: 16), visible: editor, height: 37) == .above)
        // The keep region reaches from the word down to the tip (B7-F14: no
        // arrow; the tip is `wordGap` below the word).
        let keep = DataTipLayout.keepRect(word: CGRect(x: 100, y: 200, width: 10, height: 16))
        #expect(keep.minY == 200 && keep.maxY > 216 + DataTipLayout.wordGap && keep.width >= PopoverMetrics.arrowWidth)
        // The hovered word's outline: #808080, dashed, just outside the word.
        #expect(DataTipLayout.wordOutlineColor == 0x808080 && !DataTipLayout.wordOutlineDash.isEmpty)
        #expect(DataTipLayout.wordOutline(CGRect(x: 100, y: 200, width: 10, height: 16)) == CGRect(x: 99, y: 199, width: 12, height: 18))
    }
}
