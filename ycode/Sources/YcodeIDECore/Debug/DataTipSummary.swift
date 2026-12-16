import Foundation
import YcodeDebug

/// The value a data tip row shows for an aggregate (B7-F15, item 3): the
/// debugger's own summary when it says something ("3 values", a quoted
/// text), otherwise a summary made from the first members, as lldb prints a
/// value ("(x = 3, y = 4)"), or an indexed collection's count ("2
/// elements"). A summary that only names the type or an address
/// ("Parity.Point @ 0x16fdfe160") says nothing and is replaced.
/// Ycode's choice where the reference's exact wording is not known: the
/// member form follows lldb's own `frame variable` output; at most
/// `maxFields` members, then ", …".
public enum DataTipSummary {
    /// Members shown in a summary before ", …".
    public static let maxFields = 3
    /// A member's value longer than this is cut with "…".
    public static let maxFieldValue = 24
    /// A member that is itself an aggregate without a summary.
    public static let nestedPlaceholder = "{…}"

    /// Whether the debugger's `value` for a variable of `type` says more
    /// than its type: not empty, not the type (or its unqualified name),
    /// not "<type> @ 0x…" or a bare address.
    public static func isInformative(_ value: String, type: String?) -> Bool {
        let v = value.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty else { return false }
        if let t = DataTipRow.typeText(type), v == t || v == unqualified(t) { return false }
        if let r = v.range(of: " @ 0x"), isHex(v[r.upperBound...]) { return false }
        if v.hasPrefix("0x"), isHex(v.dropFirst(2)) { return false }
        return true
    }

    /// The summary of an aggregate whose members are `children`: indexed
    /// members ("[0]", "[1]") give the count, named ones the first
    /// `maxFields` as "(name = value, …)"; nil without members.
    public static func summary(children: [Variable]) -> String? {
        guard !children.isEmpty else { return nil }
        if children.allSatisfy({ $0.name.hasPrefix("[") }) {
            return "\(children.count) element" + (children.count == 1 ? "" : "s")
        }
        let shown = children.prefix(maxFields).map { "\($0.name) = \(fieldValue($0))" }
        return "(" + shown.joined(separator: ", ") + (children.count > maxFields ? ", …" : "") + ")"
    }

    /// The text a row shows after " = " for an aggregate: the debugger's
    /// summary when informative, else the members' summary, else nil.
    public static func aggregateText(value: String, type: String?, children: [Variable]?) -> String? {
        if isInformative(value, type: type) { return value.trimmingCharacters(in: .whitespaces) }
        return children.flatMap(summary(children:))
    }

    /// Whether the members of an aggregate must be read for its summary.
    public static func needsChildren(_ v: Variable) -> Bool {
        v.variablesReference != 0 && !isInformative(v.value, type: v.type)
    }

    static func fieldValue(_ v: Variable) -> String {
        let text = v.variablesReference != 0 && !isInformative(v.value, type: v.type) ? nestedPlaceholder : v.value
        return text.count > maxFieldValue ? String(text.prefix(maxFieldValue - 1)) + "…" : text
    }

    static func unqualified(_ type: String) -> String {
        String(type.split(separator: ".").last ?? Substring(type))
    }

    static func isHex(_ s: Substring) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isHexDigit }
    }
}
