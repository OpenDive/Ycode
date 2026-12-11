import Foundation
import YcodeEditorKit
import YcodeIDECore
import YcodeSyntax

/// The disassembly in the source editor (P-130 / L-171), as the macOS IDE
/// shows it (`WorkspaceWindowController.showDisassembly`): the selected
/// frame's instructions as read-only text in the focused pane's editor,
/// with its gutter, line numbers, font and theme; the program counter's
/// line drawn as the debugger's current line; the jump bar and the tab
/// titled "<frame> (disassembly)". The source comes back when Always Show
/// Disassembly goes off or a frame with source is selected.
///
/// The text lives in a synthetic document the debugger owns, never the
/// window's: it is never saved, watched on disk, sent to the language
/// server, or kept in the history, the recents or the tabs' files.
public enum ShellDisassembly {
    /// The synthetic document's path: no file has it (not absolute).
    public static let pathPrefix = "ycode-disassembly:"

    /// Whether an editor's document is the disassembly.
    public static func isDocument(_ path: String) -> Bool { path.hasPrefix(pathPrefix) }

    /// Why the disassembly cannot be edited.
    public static let readOnlyReason = "The disassembly cannot be edited."
}

extension ShellDebugModel {
    // MARK: Disassembly

    /// Debug ▸ Debug Workflow ▸ Always Show Disassembly.
    public var alwaysShowsDisassembly: Bool { session.alwaysShowDisassembly }

    /// The editor shows the disassembly instead of the source: Always Show
    /// Disassembly, or a selected frame without source on this computer
    /// (a Swift error breakpoint stops in the runtime's `swift_willThrow`).
    public var showsDisassembly: Bool {
        guard isPaused, !disassembly.isEmpty else { return false }
        let frame = frames.first { $0.id == selectedFrameID } ?? frames.first
        return session.alwaysShowDisassembly || frame.map { !WorkspaceSession.hasLocalSource($0) } == true
    }

    /// "<address>  <instruction>    ; <symbol>" per instruction.
    public var disassemblyLines: [String] { disassembly.map(DisassemblyPresentation.line) }

    /// "<function> (disassembly)".
    public var disassemblyTitle: String {
        let frame = frames.first { $0.id == selectedFrameID } ?? frames.first
        return DisassemblyPresentation.title(frameName: frame?.name)
    }

    /// The jump bar's path while the disassembly shows: its one item (the
    /// shared symbol, as OpenViews' artwork names it).
    public var disassemblyJumpPath: [(title: String, symbol: String)]? {
        showsDisassembly ? [(title: disassemblyTitle, symbol: TestShellModel.reportSymbol(DisassemblyPresentation.jumpBarSymbol))] : nil
    }

    /// The document the focused pane's editor shows while `showsDisassembly`:
    /// read-only, plain text, the caret at the program counter's line. The
    /// same document while the text and title stay the same (the editor
    /// keeps its scroll position); a new one for a new stop or frame.
    public var disassemblyDocument: EditorDocument? {
        guard showsDisassembly else { return nil }
        let title = disassemblyTitle
        let text = DisassemblyPresentation.text(disassembly)
        let path = ShellDisassembly.pathPrefix + title
        if let d = disassemblyCache, d.path == path, d.buffer.text == text { return d }
        let buffer = EditorBuffer(text: text, language: .plain)
        let d = EditorDocument(path: path, buffer: buffer, format: EditorFileFormat(), stamp: nil,
                               readOnlyReason: ShellDisassembly.readOnlyReason)
        if let pc = disassemblyPCIndex, pc < buffer.lineCount { buffer.setCaret(buffer.document.lineRange(pc).lowerBound) }
        disassemblyCache = d
        return d
    }

    /// The debugger's marks in the disassembly: the program counter's line
    /// (1-based), nothing else (no breakpoints, no annotation, as macOS).
    func disassemblyMarks() -> EditorDebugMarks {
        var m = EditorDebugMarks()
        m.breakpointsActive = breakpoints.isActive
        if showsDisassembly, let pc = disassemblyPCIndex { m.pcLine = pc + 1 }
        return m
    }

    func toggleAlwaysShowDisassembly() {
        session.alwaysShowDisassembly.toggle()
        if !session.alwaysShowDisassembly, let loc = session.currentLocation { show(file: loc.file, line: loc.line) }
    }
}
