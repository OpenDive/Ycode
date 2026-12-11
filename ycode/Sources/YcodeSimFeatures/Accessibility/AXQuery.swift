// Finding elements in a snapshot, and the actions and conditions an agent
// asks for (docs/beta7/b7-simagent.md, "Contract" §3): what `ycrun ui`, the
// MCP tools and the test runner send, and what comes back.

import Foundation

// MARK: - Queries

/// Which elements: every field given must hold. Text matches ignore case
/// and diacritics; `label` is exact (after trimming), `labelContains` a
/// substring, `pattern` a regular expression over the element's label,
/// value and placeholder.
public struct AXQuery: Equatable, Sendable, Codable, CustomStringConvertible {
    public var ref: AXRef?
    public var label: String?
    public var labelContains: String?
    public var identifier: String?
    public var role: AXRole?
    public var value: String?
    public var pattern: String?
    public var traits: [AXTrait]?
    /// Only elements on screen (default true; a ref query ignores it).
    public var onScreenOnly: Bool?
    /// The n-th match (0-based) when several match; default 0.
    public var index: Int?

    public init(ref: AXRef? = nil, label: String? = nil, labelContains: String? = nil, identifier: String? = nil,
                role: AXRole? = nil, value: String? = nil, pattern: String? = nil, traits: [AXTrait]? = nil,
                onScreenOnly: Bool? = nil, index: Int? = nil) {
        self.ref = ref
        self.label = label
        self.labelContains = labelContains
        self.identifier = identifier
        self.role = role
        self.value = value
        self.pattern = pattern
        self.traits = traits
        self.onScreenOnly = onScreenOnly
        self.index = index
    }

    public static func ref(_ r: AXRef) -> AXQuery { AXQuery(ref: r) }

    public var isEmpty: Bool {
        ref == nil && label == nil && labelContains == nil && identifier == nil && role == nil && value == nil
            && pattern == nil && (traits ?? []).isEmpty
    }

    /// `@e12`, or `label="General" role=button`.
    public var description: String {
        if let ref, label == nil, identifier == nil { return ref.description }
        var parts: [String] = []
        if let ref { parts.append(ref.description) }
        if let label { parts.append("label=\(Self.quoted(label))") }
        if let labelContains { parts.append("label~\(Self.quoted(labelContains))") }
        if let identifier { parts.append("id=\(Self.quoted(identifier))") }
        if let role { parts.append("role=\(role)") }
        if let value { parts.append("value=\(Self.quoted(value))") }
        if let pattern { parts.append("matches /\(pattern)/") }
        if let traits, !traits.isEmpty { parts.append("traits=" + traits.map(\.rawValue).joined(separator: ",")) }
        if let index, index > 0 { parts.append("#\(index)") }
        return parts.isEmpty ? "any element" : parts.joined(separator: " ")
    }

    static func quoted(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\\\"") + "\"" }

    static func fold(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Whether `e` (its own fields; not its children) matches.
    public func matches(_ e: AXElement) -> Bool {
        if let ref, e.ref != ref { return false }
        if ref == nil, onScreenOnly ?? true, !e.onScreen { return false }
        if let label, Self.fold(e.label ?? "") != Self.fold(label) { return false }
        if let labelContains, !Self.fold(e.label ?? "").contains(Self.fold(labelContains)) { return false }
        if let identifier, e.identifier != identifier { return false }
        if let role, e.role != role { return false }
        if let value, Self.fold(e.value ?? "") != Self.fold(value) { return false }
        if let traits, !Set(traits).isSubset(of: Set(e.traits)) { return false }
        if let pattern {
            guard let rx = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
            let texts = [e.label, e.value, e.placeholder].compactMap { $0 }
            guard texts.contains(where: { rx.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }) else { return false }
        }
        return true
    }

    /// Every match, depth first (front window first).
    public func all(in snapshot: AXSnapshot) -> [AXElement] {
        snapshot.all.filter(matches)
    }

    /// The match `index` selects (default the first).
    public func first(in snapshot: AXSnapshot) -> AXElement? {
        let m = all(in: snapshot)
        let i = index ?? 0
        return m.indices.contains(i) ? m[i] : nil
    }
}

// MARK: - Targets

/// What an action points at: an element (by reference or query) or a point
/// in screen points.
public enum AXTarget: Equatable, Sendable, Codable, CustomStringConvertible {
    case element(AXQuery)
    case point(x: Double, y: Double)

    public static func ref(_ r: AXRef) -> AXTarget { .element(.ref(r)) }

    public var description: String {
        switch self {
        case .element(let q): q.description
        case .point(let x, let y): "(\(AXFrame.number(x)), \(AXFrame.number(y)))"
        }
    }

    enum Key: String, CodingKey { case query, x, y }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        if let x = try c.decodeIfPresent(Double.self, forKey: .x), let y = try c.decodeIfPresent(Double.self, forKey: .y) {
            self = .point(x: x, y: y)
        } else {
            self = .element(try c.decode(AXQuery.self, forKey: .query))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .element(let q): try c.encode(q, forKey: .query)
        case .point(let x, let y):
            try c.encode(x, forKey: .x)
            try c.encode(y, forKey: .y)
        }
    }
}

// MARK: - Conditions

/// What `wait` waits for and `expect` checks.
public struct AXCondition: Equatable, Sendable, Codable, CustomStringConvertible {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        /// An element matching the query exists (on screen).
        case exists
        /// No element matches.
        case gone
        /// The first match's label, value or placeholder matches `text`
        /// (a regular expression; exact when `exact`).
        case text
        /// The first match is enabled / not enabled.
        case enabled, disabled
        /// The first match is selected / focused.
        case selected, focused
        /// Exactly `count` elements match.
        case count
    }

    public var kind: Kind
    public var query: AXQuery
    public var text: String?
    public var exact: Bool?
    public var count: Int?

    public init(_ kind: Kind, _ query: AXQuery, text: String? = nil, exact: Bool? = nil, count: Int? = nil) {
        self.kind = kind
        self.query = query
        self.text = text
        self.exact = exact
        self.count = count
    }

    public var description: String {
        switch kind {
        case .exists: "\(query) exists"
        case .gone: "\(query) is gone"
        case .text: "\(query) text \((exact ?? false) ? "is" : "matches") \(AXQuery.quoted(text ?? ""))"
        case .enabled, .disabled, .selected, .focused: "\(query) is \(kind.rawValue)"
        case .count: "\(count ?? 0) elements match \(query)"
        }
    }

    /// Whether the snapshot satisfies it, and why not when it does not.
    public func evaluate(_ s: AXSnapshot) -> (ok: Bool, detail: String) {
        let matches = query.all(in: s)
        let picked = matches.indices.contains(query.index ?? 0) ? matches[query.index ?? 0] : nil
        let found = picked.map { "found \(AXText.line($0))" } ?? "no element matches \(query)"
        switch kind {
        case .exists: return (picked != nil, found)
        case .gone: return (picked == nil, picked.map { "still there: \(AXText.line($0))" } ?? "gone")
        case .count:
            let want = count ?? 0
            return (matches.count == want, "\(matches.count) elements match \(query)")
        case .text:
            guard let e = picked else { return (false, found) }
            let texts = [e.label, e.value, e.placeholder].compactMap { $0 }
            let want = text ?? ""
            let ok: Bool
            if exact ?? false {
                ok = texts.contains { AXQuery.fold($0) == AXQuery.fold(want) }
            } else if let rx = try? NSRegularExpression(pattern: want, options: [.caseInsensitive]) {
                ok = texts.contains { rx.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
            } else {
                ok = texts.contains { AXQuery.fold($0).contains(AXQuery.fold(want)) }
            }
            return (ok, found)
        case .enabled: return (picked?.enabled == true, found)
        case .disabled: return (picked.map { !$0.enabled } ?? false, found)
        case .selected: return (picked.map { $0.selected || $0.traits.contains(.selected) } ?? false, found)
        case .focused: return (picked?.focused == true, found)
        }
    }
}

// MARK: - Actions

/// A hardware button of the device.
public enum AXButton: String, Sendable, Codable, CaseIterable {
    case home, lock, volumeUp, volumeDown, side, siri, action
}

/// A swipe's direction: the way the finger moves. `scroll` takes the way
/// the content should move into view (scroll down = the finger moves up).
public enum AXDirection: String, Sendable, Codable, CaseIterable {
    case up, down, left, right
    public var opposite: AXDirection {
        switch self {
        case .up: .down
        case .down: .up
        case .left: .right
        case .right: .left
        }
    }
}

/// One request to a device's UI (`ycrun ui …`, the MCP tools).
public enum AXAction: Equatable, Sendable {
    /// The screen as it is now.
    case snapshot
    /// A tap at the element's centre (or the point).
    case tap(AXTarget, count: Int)
    case longPress(AXTarget, seconds: Double)
    /// Taps the target first when given (to focus a field), then types.
    /// `replace` selects the field's text first (Command-A).
    case type(String, into: AXTarget?, replace: Bool, submit: Bool)
    /// A finger moving from one point to another over `seconds`.
    case swipe(from: AXTarget, to: AXTarget, seconds: Double)
    /// Scrolls the content under the target (or the screen's centre) in
    /// `direction` by about `pages` screens (a swipe the other way).
    case scroll(AXDirection, in: AXTarget?, pages: Double)
    /// Scrolls until `query` is on screen, up to `maxSwipes` swipes.
    case scrollTo(AXQuery, direction: AXDirection, maxSwipes: Int)
    case press(AXButton, seconds: Double)
    /// An accessibility action of the element (`activate`, `increment`,
    /// `decrement`, `custom:<name>`), done by the guest agent.
    case perform(String, on: AXQuery)
    /// Waits until the condition holds (snapshots every `interval`).
    case wait(AXCondition, timeout: Double)
    /// Checks the condition now (no wait); fails when it does not hold.
    case expect(AXCondition)
}

/// The answer to one action.
public struct AXActionResult: Equatable, Sendable, Codable {
    public var ok: Bool
    /// What happened, one line (`tapped @e12 "General" at (201, 322)`).
    public var message: String
    /// The element the action used.
    public var element: AXElement?
    /// The screen after the action (after it settled).
    public var snapshot: AXSnapshot?
    /// Milliseconds: the whole call, and the parts.
    public var milliseconds: Double
    public var timings: [String: Double]

    public init(ok: Bool, message: String, element: AXElement? = nil, snapshot: AXSnapshot? = nil,
                milliseconds: Double = 0, timings: [String: Double] = [:]) {
        self.ok = ok
        self.message = message
        self.element = element
        self.snapshot = snapshot
        self.milliseconds = milliseconds
        self.timings = timings
    }

    public func jsonString(pretty: Bool = false) -> String {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}
