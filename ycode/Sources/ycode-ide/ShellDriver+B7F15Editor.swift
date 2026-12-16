import Foundation
import SwiftUI
import YcodeBuild
import YcodeIDECore
import YcodeIDEShell

// YCODE_IDE_B7F15EDITOR=<prefix>: B7-F15-EDITOR (docs/beta7/b7-f15-editor.md)
// with a project or package open (YCODE_IDE_B7F15EDITOR_FILE: the source
// file to use, else the open one):
//
//   1. the live issues once the language service has settled (no error
//      from a check made before the target's settings came)
//   2. the file at its longest line, with the bands of its issues (the
//      box drawn above the code)
//   3. Ctrl+3 and Ctrl+6 in the editor: no digit typed (on Linux ⌃ and ⌘
//      are one key, so the menu bar takes them as ⌘3 and ⌘6, the Symbol
//      and Test navigators; the editor never inserts the digit)
//   4. Find: the first match at or after the caret selected
//
// Each state writes <prefix>-<state>.png; each step prints
// "b7f15editor <state>: …".
extension ShellDriver {
    #if os(Linux)
    static func b7F15EditorWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else {
            say("b7f15editor: no workspace")
            return
        }
        func shot(_ state: String) async {
            await pause(0.6)
            say("b7f15editor \(state): " + OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png"))
        }
        if let f = ProcessInfo.processInfo.environment["YCODE_IDE_B7F15EDITOR_FILE"] { w.open(f) }
        await pause(1)
        guard let b = w.editor?.buffer, let file = w.editor?.path else {
            say("b7f15editor: no editor")
            return
        }

        // 1. Live issues while the server starts and once it settles.
        let started = Date()
        var everShown = Set<String>()
        while Date().timeIntervalSince(started) < 40 {
            everShown.formUnion(w.session.displayedIssues.filter { $0.severity == .error }.map(\.message))
            await pause(0.25)
        }
        say("b7f15editor live: errors ever shown \(everShown.sorted()); now \(w.session.displayedIssues.filter { $0.severity == .error }.map(\.message))")
        await shot("live")

        // 2. The longest line, and the file's bands.
        let lines = b.text.components(separatedBy: "\n")
        let longest = (lines.indices.max { lines[$0].count < lines[$1].count } ?? 0) + 1
        w.open(file, line: longest)
        say("b7f15editor band: line \(longest) (\(lines[longest - 1].count) characters); editor issues "
            + w.editorIssues.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.message)" }.joined(separator: " | "))
        await shot("band")

        // 3. Ctrl+3 and Ctrl+6 type nothing.
        let before = b.text
        OpenViewsAutomation.press(.character("3"), modifiers: [.control])
        await pause(0.4)
        say("b7f15editor ctrl3: text unchanged \(b.text == before)")
        OpenViewsAutomation.press(.character("6"), modifiers: [.control])
        await pause(0.6)
        say("b7f15editor ctrl6: text unchanged \(b.text == before); request \(String(describing: w.jumpBarMenuRequests.last?.kind))")
        await shot("ctrl6")
        OpenViewsAutomation.press(.escape)
        await pause(0.3)

        // 4. Find from the caret.
        let word = lines[min(lines.count - 1, longest)].split { !$0.isLetter }.first.map(String.init) ?? "let"
        b.setCaret(min(b.text.utf16.count, (lines.prefix(longest).map { $0.utf16.count + 1 }.reduce(0, +))))
        let caret = b.caret
        w.findBar.isShown = true
        w.findBar.query = word
        w.findBar.refresh()
        await pause(0.4)
        say("b7f15editor find '\(word)': \(w.findBar.matches.count) matches; caret was \(caret), selection \(b.selection.anchor)–\(b.selection.head), line \(b.caretLine + 1)")
        await shot("find")
    }
    #endif
}
