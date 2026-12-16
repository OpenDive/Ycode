import Foundation
import Testing
import YcodeBuild
@testable import YcodeDebug
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// The Linux IDE's debug bar (P-129): the path as three pop-up menus (the
/// thread menu shows another thread's stack), the buttons after Step Out,
/// and the variables menu's Watch Variable submenu.
@MainActor
@Suite(.serialized) struct ShellB7DebugBarTests {
    func wait(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
        #expect(condition(), "timed out waiting for \(what)")
    }

    @Test func pathMenusFollowTheStop() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        #expect(m.debug.barPathMenus == nil)
        let main = pkg.path("Sources/Demo/main.swift")
        m.debug.gutterClick(file: main, line: 2)
        let adapter = LateThreadsAdapter(file: main)
        await m.session.debug(program: pkg.path(".build/debug/Demo"), adapter: adapter)
        await wait("the stop") { m.debug.isPaused && m.debug.threads.count == 4 }
        let menus = try #require(m.debug.barPathMenus)
        #expect(menus.thread == "Thread 1" && menus.frame == "0 main")
        #expect(menus.threads.count == 4 && menus.threads.first?.checked == true)
        #expect(menus.frames.map(\.title) == ["0 main", "1 start_thread", "2 __clone3"])
        #expect(m.debug.barPath == menus.text)
        // The frame pop-up selects the frame, as the navigator row does.
        m.debug.selectPathFrame(11)
        await wait("frame 2") { m.debug.barPathMenus?.frame == "2 __clone3" }
        // The thread pop-up shows thread 3's stack.
        let asked = adapter.commands.filter { $0 == "stackTrace" }.count
        m.debug.selectPathThread(3)
        // The thread changes first, then its stack arrives.
        await wait("thread 3's stack") { m.debug.barPathMenus?.thread == "Thread 3" && m.debug.barPathMenus?.frame == "0 main" }
        #expect(adapter.commands.filter { $0 == "stackTrace" }.count > asked)
        m.perform(.stop)
        await wait("the end") { !m.debug.isDebugging }
        #expect(m.debug.barPathMenus == nil)
    }

    @Test func watchVariableSubmenuAndBacktraceToggle() throws {
        #expect(ShellDebugModel.watchAccessItems.map(\.title) == ["Write", "Read", "Read & Write"])
        #expect(ShellDebugModel.watchAccessItems.map(\.access) == ["write", "read", "readWrite"])
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        #expect(!m.debug.backtraceInEditor)
        m.debug.backtraceInEditor.toggle()
        #expect(m.debug.backtraceInEditor)
    }
}
