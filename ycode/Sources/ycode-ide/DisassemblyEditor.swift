import Foundation
import SwiftUI
import YcodeEditorKit
import YcodeIDECore
import YcodeIDEShell

/// The disassembly in the focused pane's source editor (P-130 / L-171), as
/// the macOS IDE shows it: the editor itself (gutter, line numbers, the
/// editor's font and theme, the minimap when it is on) over the debugger's
/// read-only document (`ShellDebugModel.disassemblyDocument`), the program
/// counter's line drawn as the debugger's current line (`marks(for:)`) and
/// scrolled to the middle when the disassembly appears or moves.
struct DisassemblyEditor: View {
    var model: WorkspaceShellModel
    let pane: ShellEditorPane
    let document: EditorDocument
    let palette: SourcePalette
    let prefs: Int

    var body: some View {
        let controller = PaneControllers.controller(pane: pane.id, document: document, focused: true)
        SourcePaneText(model: model, pane: pane, controller: controller, palette: palette, prefs: prefs, focused: true)
            .task(id: ObjectIdentifier(document)) { await Self.revealProgramCounter(controller) }
            .shellTarget("disassembly")
    }

    /// The caret sits on the program counter's line: once the editor has
    /// measured its font, that line is scrolled to the middle (macOS's
    /// `reveal(line:)`).
    static func revealProgramCounter(_ c: SourceEditorController) async {
        for _ in 0..<DisassemblyEditorTiming.revealTries where !c.measured {
            try? await Task.sleep(nanoseconds: DisassemblyEditorTiming.revealPoll)
            if Task.isCancelled { return }
        }
        c.centerCaret()
    }
}

/// How long the disassembly waits for its editor's first measured frame.
enum DisassemblyEditorTiming {
    static let revealTries = 50
    static let revealPoll: UInt64 = 20_000_000
}
