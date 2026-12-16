import Foundation
import Testing
import YcodeBuild
@testable import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// B7-FIX-DEBUG on the Linux IDE's model: the thread pop-up's submenus
/// (each thread's stack, P-129), a data tip over the pane under the pointer
/// (P-124), and the bottom-bar menus the macOS IDE opens upward (P-125).
@MainActor
@Suite(.serialized) struct ShellB7FixDebugTests {
    func wait(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
        #expect(condition(), "timed out waiting for \(what)")
    }

    @Test func eachThreadRowOpensItsStack() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        let main = pkg.path("Sources/Demo/main.swift")
        m.debug.gutterClick(file: main, line: 2)
        let adapter = LateThreadsAdapter(file: main)
        await m.session.debug(program: pkg.path(".build/debug/Demo"), adapter: adapter)
        await wait("the stop") { m.debug.isPaused && m.debug.threads.count == 4 }
        // Every thread's stack is read once per stop, for the submenus.
        await wait("the stacks") { m.debug.barPathMenus?.threads.allSatisfy { !$0.children.isEmpty } == true }
        let menus = try #require(m.debug.barPathMenus)
        #expect(menus.threads.allSatisfy { $0.hasSubmenu })
        #expect(menus.threads.first?.children.map(\.title) == ["0 main", "1 start_thread", "2 __clone3"])
        // Only the current thread's selected frame is checked.
        #expect(menus.threads.first?.children.first?.checked == true)
        #expect(menus.threads.dropFirst().allSatisfy { $0.children.allSatisfy { !$0.checked } })
        // A frame in thread 3's submenu: thread 3, then that frame.
        let third = try #require(menus.threads.first { $0.id == 3 })
        m.debug.selectPathThreadFrame(thread: 3, frame: third.children[1].id)
        await wait("thread 3, frame 1") { m.debug.barPathMenus?.thread == "Thread 3" && m.debug.barPathMenus?.frame == "1 start_thread" }
        m.perform(.stop)
        await wait("the end") { !m.debug.isDebugging }
        #expect(m.session.threadStacks.isEmpty)
    }

    @Test func aTipBelongsToThePaneUnderThePointer() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        let main = pkg.path("Sources/Demo/main.swift")
        let text = "let count = 2\nprint(count)\n"
        try text.write(toFile: main, atomically: true, encoding: .utf8)
        m.debug.gutterClick(file: main, line: 2)
        await m.session.debug(program: pkg.path(".build/debug/Demo"), adapter: EditingScriptedAdapter(file: main))
        await wait("the stop") { m.debug.isPaused }
        let tips = m.debug.dataTips
        let left = AnyHashable("left"), right = AnyHashable("right")
        #expect(tips.belongs(to: left) && tips.belongs(to: right))
        let r = (text as NSString).range(of: "count)")
        let e = DataTipExpression.candidate(at: r.location + 1, in: text)
        func report(_ e: DataTipExpression?, from s: AnyHashable) {
            tips.pointer(over: e, wordRect: CGRect(x: 40, y: 16, width: 30, height: 16), file: main, point: nil,
                         text: { text }, language: .swift, origin: .zero, revision: 1, source: s)
        }
        // The pointer leaves the left pane for a word in the right one; the
        // left pane's late "nothing" does not end the right pane's hover.
        report(e, from: right)
        #expect(tips.controller.phase == .dwelling)
        report(nil, from: left)
        #expect(tips.controller.phase == .dwelling)
        #expect(tips.belongs(to: right) && !tips.belongs(to: left))
        // The right pane's own "nothing" ends it; any pane may start the next.
        report(nil, from: right)
        #expect(tips.controller.phase == .idle)
        #expect(tips.belongs(to: left) && tips.belongs(to: right))
        m.perform(.stop)
        await wait("the end") { !m.debug.isDebugging }
    }

    @Test func bottomBarMenusMatchTheMacIDE() {
        // The macOS IDE: the Breakpoint navigator's "+" opens upward
        // (`UpwardPullDownButton`), every navigator's filter options too.
        #expect(DebugMenuLook.addMenuOpensUpward(navigator: DebugMenuLook.breakpointsNavigator))
        #expect(!DebugMenuLook.addMenuOpensUpward(navigator: DebugMenuLook.issuesNavigator))
        #expect((0..<10).allSatisfy { DebugMenuLook.filterMenuOpensUpward(navigator: $0) })
        #expect(DebugMenuLook.addMenuRowHeight(navigator: 7) == 24)
        #expect(DebugMenuLook.filterMenuRowHeight(navigator: 4) == 22)
        #expect(DebugBarTable.threadMenuRowHeight == 22)
    }
}
