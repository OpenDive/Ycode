import Foundation
import Testing
import YcodeBuild
@testable import YcodeDebug
@testable import YcodeEditorKit
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// P-130 / L-171: the disassembly in the source editor itself, as macOS
/// shows it: a read-only synthetic document with the program counter's
/// line as the debugger's current line, titled "<frame> (disassembly)" in
/// the jump bar and the tab, never the window's document (not saved, not
/// in the history, no breakpoints), gone when Always Show Disassembly goes
/// off.
@MainActor
@Suite(.serialized) struct ShellDisassemblyEditorTests {
    func wait(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
        #expect(condition(), "timed out waiting for \(what)")
    }

    @Test func theDisassemblyIsAReadOnlyEditorDocument() async throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let m = try WorkspaceShellModel(url: pkg.url, engine: ScriptedEngine(lines: [], issues: []))
        let d = m.debug
        let main = pkg.path("Sources/Demo/main.swift")
        d.gutterClick(file: main, line: 2)
        await m.session.debug(program: pkg.path(".build/debug/Demo"), adapter: EditingScriptedAdapter(file: main))
        await wait("the stop") { d.isPaused && !d.variables.isEmpty && m.editor?.path == main }
        #expect(d.disassemblyDocument == nil && d.disassemblyJumpPath == nil)
        let historyBefore = m.history.items

        m.perform(.toggleAlwaysShowDisassembly)
        await wait("the disassembly") { d.disassemblyDocument != nil }
        let doc = try #require(d.disassemblyDocument)
        #expect(ShellDisassembly.isDocument(doc.path) && !FileManager.default.fileExists(atPath: doc.path))
        #expect(doc.readOnlyReason != nil && doc.buffer.isReadOnly)
        #expect(doc.buffer.text == "0x1000  pushq %rbp\n0x1004  movq %rsp, %rbp    ; main\n0x1008  retq\n")
        #expect(doc.buffer.language == .plain)
        // The caret and the debugger's current line on the PC's line (2).
        #expect(doc.buffer.caretLine == 1)
        let marks = d.marks(for: doc.path)
        #expect(marks.pcLine == 2 && marks.breakpoints.isEmpty && marks.annotation == nil)
        // The same document while nothing changes (the editor keeps its place).
        #expect(d.disassemblyDocument === doc)

        // The title in the jump bar and on the tab.
        #expect(d.disassemblyJumpPath?.map(\.title) == ["main (disassembly)"])
        #expect(d.disassemblyJumpPath?.map(\.symbol) == ["doc.text"])
        let selected = m.editorTabs.tabs[m.editorTabs.selected]
        #expect(m.editorTabDescriptor(selected).title == "main (disassembly)")

        // Never the window's document: not saved, not in the history, no breakpoints.
        #expect(m.editor?.path == main && m.history.items == historyBefore)
        if case .saved = doc.save() { Issue.record("the disassembly was saved") }
        let count = d.breakpoints.all.count
        d.gutterClick(file: doc.path, line: 1)
        #expect(d.breakpoints.all.count == count)
        doc.buffer.insertText("x")
        #expect(doc.buffer.text.hasPrefix("0x1000"))

        // Off: the source again, with its own title.
        m.perform(.toggleAlwaysShowDisassembly)
        await wait("the source") { d.disassemblyDocument == nil }
        #expect(d.disassemblyJumpPath == nil && m.editor?.path == main)
        #expect(m.editorTabDescriptor(m.editorTabs.tabs[m.editorTabs.selected]).title == "main.swift")
        m.perform(.stop)
        await wait("the end") { !d.isDebugging }
    }

    @Test func theSharedPresentationNamesTheSymbolOnce() throws {
        let raw: [String: JSON] = ["address": "0x10", "instruction": "bl 0x20 ; foo", "symbol": "foo"]
        let i = Instruction(JSON.object(raw))
        #expect(DisassemblyPresentation.line(i) == "0x10  bl 0x20 ; foo")
        let j = Instruction(JSON.object(["address": "0x14", "instruction": " ret ", "symbol": "foo"]))
        #expect(DisassemblyPresentation.line(j) == "0x14  ret    ; foo")
        #expect(DisassemblyPresentation.title(frameName: nil) == "Disassembly (disassembly)")
        #expect(DisassemblyPresentation.text([i, j]) == "0x10  bl 0x20 ; foo\n0x14  ret    ; foo\n")
    }
}
