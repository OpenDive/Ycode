import Foundation

/// Code completion in the breakpoint editor's Condition field (B7-F14,
/// observed: the field offers completion like the source editor). The
/// condition is an expression in the breakpoint's frame, so the names
/// offered are the paused frame's variables, then the identifiers of the
/// breakpoint's file, then `self`, `true`, `false` and `nil`. As in the
/// source editor's list (`CompletionModel`): prefix matches first
/// (case-insensitive), then substring matches; Return or Tab accepts the
/// selected name, the arrows move, Escape closes the list. Both IDEs draw
/// the list under the field from this.
public struct BreakpointConditionCompletion: Equatable, Sendable {
    /// The names offered, in order.
    public private(set) var candidates: [String]
    /// The names matching the word being typed.
    public private(set) var visible: [String] = []
    public var selected = 0
    /// Where the word being completed starts (UTF-16 offset in the field).
    public private(set) var wordStart = 0
    /// The list shows (something typed, something matching).
    public var isShown: Bool { !visible.isEmpty }

    /// The list's look: as the source editor's rows (`CompletionListLayout`
    /// row height), at most `maxRows` rows (the field sits near the top of
    /// a 220-point popover), the field's width.
    public static let rowHeight = 20.0
    public static let maxRows = 6
    public static let fontSize = 12.0
    public static func listHeight(count: Int) -> Double { Double(min(count, maxRows)) * rowHeight + 4 }

    /// Words always offered.
    public static let literals = ["self", "true", "false", "nil"]
    /// Words of the file that are not offered (keywords and the like).
    static let keywords: Set<String> = [
        "let", "var", "func", "if", "else", "guard", "return", "for", "in", "while", "repeat", "switch", "case", "default",
        "struct", "class", "enum", "protocol", "extension", "import", "public", "private", "internal", "fileprivate", "open",
        "static", "final", "override", "init", "deinit", "throws", "throw", "try", "catch", "do", "where", "as", "is",
        "some", "any", "inout", "mutating", "nonmutating", "async", "await", "break", "continue", "fallthrough", "defer",
        "typealias", "associatedtype", "subscript", "operator", "lazy", "weak", "unowned", "get", "set", "willSet", "didSet",
        "Self", "super", "true", "false", "nil", "self", "return", "include", "define", "void", "int", "char", "const",
    ]

    public init(variables: [String] = [], fileText: String? = nil) {
        var seen = Set<String>()
        var out: [String] = []
        func add(_ w: String) { if !w.isEmpty, seen.insert(w).inserted { out.append(w) } }
        variables.forEach(add)
        Self.identifiers(in: fileText ?? "").sorted { $0.lowercased() < $1.lowercased() }.forEach(add)
        Self.literals.forEach(add)
        candidates = out
    }

    /// The identifiers of a source text (two characters or more, not a
    /// keyword).
    public static func identifiers(in text: String) -> Set<String> {
        var out = Set<String>()
        var word = ""
        func flush() {
            if word.count >= 2, let f = word.first, !f.isNumber, !keywords.contains(word) { out.insert(word) }
            word = ""
        }
        for ch in text {
            if ch.isLetter || ch.isNumber || ch == "_" { word.append(ch) } else { flush() }
        }
        flush()
        return out
    }

    /// The field's text changed with the caret at `caret` (UTF-16): the
    /// list follows the word before the caret.
    public mutating func update(text: String, caret: Int) {
        let ns = text as NSString
        let end = min(max(0, caret), ns.length)
        var i = end
        while i > 0 {
            let c = ns.character(at: i - 1)
            let isWord = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c > 127
            if !isWord { break }
            i -= 1
        }
        wordStart = i
        let prefix = ns.substring(with: NSRange(location: i, length: end - i))
        guard !prefix.isEmpty else { visible = []; selected = 0; return }
        let p = prefix.lowercased()
        let starts = candidates.filter { $0.lowercased().hasPrefix(p) && $0 != prefix }
        let contains = candidates.filter { !$0.lowercased().hasPrefix(p) && $0.lowercased().contains(p) }
        visible = starts + contains
        selected = 0
    }

    public mutating func move(_ delta: Int) {
        guard !visible.isEmpty else { return }
        selected = min(max(0, selected + delta), visible.count - 1)
    }

    public mutating func close() {
        visible = []
        selected = 0
    }

    public var current: String? { visible.indices.contains(selected) ? visible[selected] : nil }

    /// Accepting the selected name (or `index`): the field's new text and
    /// caret; the list closes.
    public mutating func accept(_ index: Int? = nil, text: String, caret: Int) -> (text: String, caret: Int)? {
        let i = index ?? selected
        guard visible.indices.contains(i) else { return nil }
        let name = visible[i]
        let ns = text as NSString
        let end = min(max(wordStart, caret), ns.length)
        let out = ns.replacingCharacters(in: NSRange(location: wordStart, length: end - wordStart), with: name)
        close()
        return (out, wordStart + (name as NSString).length)
    }
}
