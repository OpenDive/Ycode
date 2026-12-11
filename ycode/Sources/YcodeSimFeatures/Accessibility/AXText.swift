// The screen as text for an agent or a person (docs/beta7/b7-simagent.md,
// "Contract" §2.6): one line per element, indented by depth.
//
//   Settings (com.apple.Preferences, pid 412) · 402x874 pt · 41 elements
//   @e1 window
//     @e2 navigationBar "Settings"
//       @e3 header "Settings" @16,96 200x41
//     @e4 searchField "Search" placeholder="Search" [focused] @16,140 370x36
//     @e5 cell "General" [button] @0,300 402x52
//   (3 elements off screen not shown)
//   Note: Only accessibility elements are listed: …

import Foundation

public enum AXText {
    public struct Options: Sendable {
        /// Elements outside the screen too.
        public var offScreen = false
        /// Frames.
        public var frames = true
        /// Traits that are not already said by the role.
        public var traits = true
        /// The scope note at the end.
        public var note = true
        public init() {}
    }

    /// One element's line, without indentation.
    public static func line(_ e: AXElement, frames: Bool = true, traits: Bool = true) -> String {
        var s = e.ref.map { $0.description + " " } ?? ""
        s += e.role.rawValue
        if let l = e.label, !l.isEmpty { s += " " + quoted(l) }
        if let v = e.value, !v.isEmpty, v != e.label { s += " value=" + quoted(v) }
        if let p = e.placeholder, !p.isEmpty, (e.value ?? "").isEmpty { s += " placeholder=" + quoted(p) }
        if let i = e.identifier, !i.isEmpty { s += " id=" + quoted(i) }
        var flags: [String] = []
        if traits {
            let said = Set<AXTrait>([.notEnabled, .selected, .staticText]).union(roleTraits[e.role] ?? [])
            flags += e.traits.filter { !said.contains($0) }.map(\.rawValue)
        }
        if e.selected || e.traits.contains(.selected) { flags.append("selected") }
        if !e.enabled { flags.append("disabled") }
        if e.focused { flags.append("focused") }
        if !e.onScreen { flags.append("offscreen") }
        if !flags.isEmpty { s += " [" + flags.joined(separator: ", ") + "]" }
        if let h = e.hint, !h.isEmpty { s += " hint=" + quoted(h) }
        if frames { s += " @" + e.frame.description }
        return s
    }

    /// Traits a role already says.
    static let roleTraits: [AXRole: Set<AXTrait>] = [
        .button: [.button], .link: [.link], .image: [.image], .header: [.header], .searchField: [.searchField],
        .key: [.keyboardKey], .tabBar: [.tabBar], .adjustable: [.adjustable], .slider: [.adjustable], .text: [.staticText],
        .switch: [.button, .toggleButton],
    ]

    static func quoted(_ s: String) -> String {
        let flat = s.replacingOccurrences(of: "\n", with: "\\n")
        let short = flat.count > 160 ? String(flat.prefix(157)) + "…" : flat
        return "\"" + short.replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// The header line.
    public static func header(_ s: AXSnapshot) -> String {
        let name = s.app.name.map { "\($0) (\(s.app.bundleID), pid \(s.app.pid))" } ?? "\(s.app.bundleID) (pid \(s.app.pid))"
        var h = "\(name) · \(AXFrame.number(s.screen.width))x\(AXFrame.number(s.screen.height)) pt · \(s.elementCount) elements"
        if let a = s.screen.appFrame {
            h += " · app letterboxed \(AXFrame.number(a.width))x\(AXFrame.number(a.height)) at \(AXFrame.number(a.x)),\(AXFrame.number(a.y))"
        }
        if s.keyboardShown { h += " · keyboard shown" }
        if let f = s.focused { h += " · focus \(f)" }
        return h
    }

    /// The whole snapshot.
    public static func render(_ s: AXSnapshot, options: Options = Options()) -> String {
        var lines = [header(s)]
        var hidden = 0
        func go(_ e: AXElement, _ depth: Int) {
            if !e.onScreen && !options.offScreen {
                hidden += e.count
                return
            }
            lines.append(String(repeating: "  ", count: depth) + line(e, frames: options.frames, traits: options.traits))
            for c in e.children { go(c, depth + 1) }
        }
        for root in s.elements { go(root, 0) }
        if hidden > 0 { lines.append("(\(hidden) element\(hidden == 1 ? "" : "s") off screen not shown)") }
        if options.note {
            for n in s.notes { lines.append("Note: " + n) }
        }
        return lines.joined(separator: "\n")
    }
}
