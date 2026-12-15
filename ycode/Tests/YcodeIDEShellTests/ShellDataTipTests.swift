import Foundation
import Testing
import YcodeBuild
@testable import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// `EditingScriptedAdapter` that also says it evaluates for hovers
/// (`supportsEvaluateForHovers` in its `initialize` answer).
final class HoverCapableAdapter: DAPTransport, @unchecked Sendable {
    let inner: EditingScriptedAdapter
    private final class Box: @unchecked Sendable { var decoder = DAPFraming.Decoder() }
    private let box = Box()
    init(_ inner: EditingScriptedAdapter) { self.inner = inner }

    func start(receiving: @escaping @Sendable (Data?) -> Void) throws {
        let box = box
        try inner.start { data in
            guard let data else { receiving(nil); return }
            for raw in box.decoder.append(data) {
                guard var msg = try? JSON.decode(raw) else { continue }
                if msg["type"]?.string == "response", msg["command"]?.string == "initialize", var o = msg.object {
                    var b = o["body"]?.object ?? [:]
                    b["supportsEvaluateForHovers"] = true
                    o["body"] = .object(b)
                    msg = .object(o)
                }
                receiving(DAPFraming.frame(msg.encoded()))
            }
        }
    }

    func send(_ data: Data) { inner.send(data) }
    func close() { inner.close() }
}

/// P-124 on the Linux IDE's model (`ShellDataTips`) with a scripted
/// adapter: the hover's timing with an injected clock, values from the
/// frame's variables and their children, `evaluate` (context `hover`) for
/// other names when the adapter offers it, expansion, and what closes a tip.
@MainActor
@Suite(.serialized) struct ShellDataTipTests {
    final class Clock { var t = 50.0 }

    func wait(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
        #expect(condition(), "timed out waiting for \(what)")
    }

    static let text = "let count = 2\nprint(count, stats.round, answer)\n"

    func expression(_ needle: String, plus k: Int) -> DataTipExpression? {
        let r = (Self.text as NSString).range(of: needle)
        return DataTipExpression.candidate(at: r.location + k, in: Self.text)
    }

    /// A paused session on `main.swift`'s line 2.
    func paused(_ pkg: TempPackage, hover: Bool) async throws -> (WorkspaceShellModel, EditingScriptedAdapter, String) {
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        let main = pkg.path("Sources/Demo/main.swift")
        try Self.text.write(toFile: main, atomically: true, encoding: .utf8)
        m.debug.gutterClick(file: main, line: 2)
        let inner = EditingScriptedAdapter(file: main)
        await m.session.debug(program: pkg.path(".build/debug/Demo"), adapter: hover ? HoverCapableAdapter(inner) : inner)
        await wait("the stop") { m.debug.isPaused && !m.debug.variables.isEmpty }
        return (m, inner, main)
    }

    /// Rests the pointer on `e` and runs the frames to the end of the fade.
    func show(_ tips: ShellDataTips, _ e: DataTipExpression?, _ clock: Clock, main: String, revision: Int = 1) async {
        clock.t += 10
        tips.pointer(over: e, wordRect: CGRect(x: 100, y: 40, width: 30, height: 16), file: main, point: CGPoint(x: 110, y: 48),
                     text: { Self.text }, language: .swift, origin: .zero, revision: revision)
        clock.t += 0.64
        tips.frame(origin: .zero, revision: revision)
        await tips.controller.settle()
        clock.t += 0.3
        tips.frame(origin: .zero, revision: revision)
    }

    @Test func theTipFadesInWithTheFramesValue() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let (m, adapter, main) = try await paused(pkg, hover: true)
        let tips = m.debug.dataTips
        let clock = Clock()
        tips.controller.now = { clock.t }
        let count = try #require(expression("count, stats", plus: 2))
        #expect(m.session.supportsEvaluateForHovers)

        tips.pointer(over: count, wordRect: CGRect(x: 100, y: 40, width: 30, height: 16), file: main, point: CGPoint(x: 110, y: 48),
                     text: { Self.text }, language: .swift, origin: .zero, revision: 1)
        #expect(tips.needsFrames && tips.frameInterval == DataTipTiming.frame)
        clock.t = 50.39
        tips.frame(origin: .zero, revision: 1)
        #expect(!tips.isPresented && tips.controller.phase == .dwelling)
        clock.t = 50.401   // the value is asked for
        tips.frame(origin: .zero, revision: 1)
        await tips.controller.settle()
        clock.t = 50.535
        tips.frame(origin: .zero, revision: 1)
        #expect(!tips.isPresented && tips.opacity == 0 && tips.rows.isEmpty)
        clock.t = 50.540   // the first change (workflows-observed §8)
        tips.frame(origin: .zero, revision: 1)
        #expect(tips.isPresented && tips.opacity == 0 && tips.rows.map(\.text) == ["count: Int = 2"],
                "phase \(tips.controller.phase), closed by \(String(describing: tips.controller.lastCloseReason))")
        clock.t = 50.646   // "ease": 80 % at the fade's middle
        tips.frame(origin: .zero, revision: 1)
        #expect(abs(tips.opacity - 0.8024) < 0.02)
        clock.t = 50.752   // fully shown
        tips.frame(origin: .zero, revision: 1)
        #expect(tips.opacity == 1 && tips.file == main && tips.wordRect.width == 30)
        // Shown and still: checked every 0.1 s.
        #expect(tips.needsFrames && tips.frameInterval == DataTipTiming.poll)
        // From the variables: no evaluate.
        #expect(tips.controller.value?.source == .variables && adapter.arguments(of: "evaluate").isEmpty)

        // A scroll under it closes it.
        tips.frame(origin: CGPoint(x: 0, y: 20), revision: 1)
        #expect(!tips.isPresented && tips.controller.lastCloseReason == .scroll)

        // A member through the aggregate's children.
        await show(tips, expression("stats.round", plus: 7), clock, main: main)
        #expect(tips.rows.map(\.text) == ["stats.round: Int = 1"])
        // An edit under it closes it.
        tips.frame(origin: .zero, revision: 2)
        #expect(!tips.isPresented && tips.controller.lastCloseReason == .typing)

        // The aggregate expands as in the variables view.
        await show(tips, expression("stats.round", plus: 1), clock, main: main)
        #expect(tips.rows.map(\.text) == ["stats: Demo.Stats = (round = 1)"] && tips.rows[0].isExpandable && DataTipLayout.showsValueButtons(tips.rows[0]))
        tips.setExpanded("stats", true)
        await wait("the children") { tips.rows.count == 2 }
        #expect(tips.rows.map(\.text) == ["stats: Demo.Stats = (round = 1)", "round: Int = 1"] && tips.rows[1].level == 1)
        tips.setExpanded("stats", false)
        await wait("collapsed") { tips.rows.count == 1 }
        // Its "i": `po stats` in the console (context repl); the tip stays.
        tips.printDescription()
        await wait("po") { adapter.arguments(of: "evaluate").contains { $0["expression"]?.string == "po stats" } }
        #expect(adapter.arguments(of: "evaluate").last?["context"]?.string == "repl" && tips.isPresented)

        // Escape closes a shown tip (and is used up); typing closes it too.
        #expect(m.debug.closeDataTipOnEscape() && !tips.isPresented)
        #expect(!m.debug.closeDataTipOnEscape())
        await show(tips, count, clock, main: main)
        tips.editorActivity()
        #expect(!tips.isPresented && tips.controller.lastCloseReason == .typing)

        // Another name: the adapter's evaluate, context "hover", in the frame.
        // (An expression no frame variable names, over `count` in line 1.)
        let product = DataTipExpression(text: "count * 2", path: ["product"], word: NSRange(location: 4, length: 5), range: NSRange(location: 4, length: 5))
        await show(tips, product, clock, main: main)
        #expect(tips.rows.map(\.text) == ["count * 2: Int = 4"] && tips.controller.value?.source == .evaluate)
        let args = try #require(adapter.arguments(of: "evaluate").last)
        #expect(args["context"]?.string == "hover" && args["frameId"]?.int == 9)
        // A name the adapter does not know: no tip.
        #expect(tips.escape())
        await show(tips, expression("answer", plus: 1), clock, main: main)
        #expect(!tips.isPresented && tips.controller.lastCloseReason == .noValue)

        // Resuming closes a shown tip.
        await show(tips, count, clock, main: main)
        #expect(tips.isPresented)
        m.debug.perform(.pauseOrContinue)
        await wait("the end") { !m.debug.isPaused }
        #expect(!tips.isPresented && tips.controller.lastCloseReason == .resume)
        await wait("the session's end") { !m.debug.isDebugging }
    }

    @Test func withoutHoverEvaluationOnlyTheVariablesAnswer() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let (m, adapter, main) = try await paused(pkg, hover: false)
        let tips = m.debug.dataTips
        let clock = Clock()
        tips.controller.now = { clock.t }
        #expect(!m.session.supportsEvaluateForHovers)
        await show(tips, expression("answer", plus: 1), clock, main: main)
        #expect(!tips.isPresented && adapter.arguments(of: "evaluate").isEmpty)
        await show(tips, expression("count, stats", plus: 1), clock, main: main)
        #expect(tips.rows.map(\.text) == ["count: Int = 2"])
        // A keyword: checked once, nothing asked (the shown tip closed first:
        // the pointer is still in the region that keeps it).
        #expect(tips.escape())
        await show(tips, expression("let count", plus: 1), clock, main: main)
        #expect(!tips.isPresented && tips.controller.phase == .idle && adapter.arguments(of: "evaluate").isEmpty)
        m.perform(.stop)
        await wait("the end") { !m.debug.isDebugging }
    }
}
