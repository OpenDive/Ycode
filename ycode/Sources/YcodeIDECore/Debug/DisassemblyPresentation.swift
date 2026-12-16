import Foundation
import YcodeDebug

/// How both IDEs show the disassembly in the source editor (`specs/ide/debug.md`
/// §Disassembly, P-130 / L-171): read-only text, one instruction a line,
/// the jump bar's one item "<frame> (disassembly)" with a plain-text
/// document's icon, the program counter's line as the debugger's current
/// line. One table so both editors say the same.
public enum DisassemblyPresentation {
    /// The title's suffix after the frame's function name.
    public static let titleSuffix = " (disassembly)"
    /// The title's name when no frame is selected.
    public static let fallbackName = "Disassembly"
    /// The jump bar item's icon (a plain-text document).
    public static let jumpBarSymbol = "doc.plaintext"
    /// Between the address and the instruction.
    public static let addressGap = "  "
    /// Before the symbol, when the instruction does not already name it.
    public static let symbolLead = "    ; "

    /// "<function> (disassembly)".
    public static func title(frameName: String?) -> String { (frameName ?? fallbackName) + titleSuffix }

    /// "<address>  <instruction>    ; <symbol>" (lldb-dap's instruction
    /// text may already end with "; <symbol>": then it is not repeated).
    public static func line(_ i: Instruction) -> String {
        let text = i.instruction.trimmingCharacters(in: .whitespaces)
        let symbol = i.symbol.flatMap { text.contains($0) ? nil : symbolLead + $0 } ?? ""
        return i.address + addressGap + text + symbol
    }

    /// The editor's text: one line per instruction and a final newline.
    public static func text(_ instructions: [Instruction]) -> String {
        instructions.map(line).joined(separator: "\n") + "\n"
    }
}
