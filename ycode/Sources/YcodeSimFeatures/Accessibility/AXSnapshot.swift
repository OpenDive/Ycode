// The screen as text: an accessibility snapshot of a running Ycode
// simulator device (docs/beta7/b7-simagent.md, "Contract"). Pure Swift and
// Foundation, for every platform: the guest agent's wire format, the
// references agents use (`@e12`), the JSON that `ycrun ui`, the MCP tools,
// the Accessibility Inspector and the test runner share, and the compact
// text an agent reads.
//
// The values come from the public UIAccessibility interface of the app's
// own objects (UIAccessibility informal protocol, UIAccessibilityContainer,
// UIAccessibilityIdentification; developer.apple.com), read inside the app by
// Ycode's UI agent (SimGuestAgents/uiagent). Text an app draws as pixels with
// no accessibility element is not in a snapshot.

import Foundation

// MARK: - References

/// A short, stable name for one element of a device's screen: `@e12`. A
/// reference stays the same from snapshot to snapshot while the element is
/// the same object with the same role, label, identifier and class
/// (`AXReferenceTable`); its frame and value may change (scrolling, typing).
public struct AXRef: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public let number: Int
    public init(_ number: Int) { self.number = number }

    /// `@e12`, `e12` or `12`. Nil for anything else.
    public init?(_ text: String) {
        var s = Substring(text.trimmingCharacters(in: .whitespaces))
        if s.hasPrefix("@") { s = s.dropFirst() }
        if s.hasPrefix("e") { s = s.dropFirst() }
        guard let n = Int(s), n > 0 else { return nil }
        number = n
    }

    public var description: String { "@e\(number)" }
    public static func < (a: AXRef, b: AXRef) -> Bool { a.number < b.number }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let r = AXRef(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a reference: \(text)"))
        }
        self = r
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

// MARK: - Geometry

/// A rectangle in the device's screen points (the portrait-up screen of
/// the device type, origin top left), as `accessibilityFrame` gives it.
public struct AXFrame: Equatable, Hashable, Sendable, Codable, CustomStringConvertible {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let zero = AXFrame(x: 0, y: 0, width: 0, height: 0)
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= x && px < maxX && py >= y && py < maxY
    }

    public func intersects(_ o: AXFrame) -> Bool {
        !isEmpty && !o.isEmpty && x < o.maxX && o.x < maxX && y < o.maxY && o.y < maxY
    }

    /// The part inside `bounds` (zero when none).
    public func clipped(to bounds: AXFrame) -> AXFrame {
        let x0 = max(x, bounds.x), y0 = max(y, bounds.y), x1 = min(maxX, bounds.maxX), y1 = min(maxY, bounds.maxY)
        return x1 > x0 && y1 > y0 ? AXFrame(x: x0, y: y0, width: x1 - x0, height: y1 - y0) : .zero
    }

    /// `16,300 370x44` (whole points when whole).
    public var description: String {
        "\(Self.number(x)),\(Self.number(y)) \(Self.number(width))x\(Self.number(height))"
    }

    static func number(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return r == r.rounded() && abs(r) < 1e9 ? String(Int(r)) : String(format: "%.1f", r)
    }
}

// MARK: - Traits and roles

/// One accessibility trait, by the name of its public `UIAccessibilityTrait…`
/// constant without the prefix, in lower camel case (`button`,
/// `staticText`, `notEnabled`). The guest agent reads the constants' values
/// at run time and sends names, so the bit values never matter here.
public struct AXTrait: RawRepresentable, Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ name: String) { rawValue = name }
    public var description: String { rawValue }
    public static func < (a: AXTrait, b: AXTrait) -> Bool { a.rawValue < b.rawValue }

    public static let button = AXTrait("button")
    public static let link = AXTrait("link")
    public static let image = AXTrait("image")
    public static let selected = AXTrait("selected")
    public static let playsSound = AXTrait("playsSound")
    public static let keyboardKey = AXTrait("keyboardKey")
    public static let staticText = AXTrait("staticText")
    public static let summaryElement = AXTrait("summaryElement")
    public static let notEnabled = AXTrait("notEnabled")
    public static let updatesFrequently = AXTrait("updatesFrequently")
    public static let searchField = AXTrait("searchField")
    public static let startsMediaSession = AXTrait("startsMediaSession")
    public static let adjustable = AXTrait("adjustable")
    public static let allowsDirectInteraction = AXTrait("allowsDirectInteraction")
    public static let causesPageTurn = AXTrait("causesPageTurn")
    public static let tabBar = AXTrait("tabBar")
    public static let header = AXTrait("header")
    public static let toggleButton = AXTrait("toggleButton")
    public static let supportsZoom = AXTrait("supportsZoom")

    /// The public trait constants the agent reports, in this order.
    public static let all: [AXTrait] = [.button, .link, .image, .selected, .playsSound, .keyboardKey, .staticText,
                                        .summaryElement, .notEnabled, .updatesFrequently, .searchField,
                                        .startsMediaSession, .adjustable, .allowsDirectInteraction, .causesPageTurn,
                                        .tabBar, .header, .toggleButton, .supportsZoom]
}

/// What an element is, for people and agents: one word. UIAccessibility has
/// no role attribute; the guest agent derives it from the traits and the
/// object's public class (Ycode decision, docs/beta7/b7-simagent.md §2.3).
public struct AXRole: RawRepresentable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ name: String) { rawValue = name }
    public var description: String { rawValue }

    public static let application = AXRole("application")
    public static let window = AXRole("window")
    public static let alert = AXRole("alert")
    public static let navigationBar = AXRole("navigationBar")
    public static let tabBar = AXRole("tabBar")
    public static let toolbar = AXRole("toolbar")
    public static let tab = AXRole("tab")
    public static let header = AXRole("header")
    public static let button = AXRole("button")
    public static let link = AXRole("link")
    public static let text = AXRole("text")
    public static let image = AXRole("image")
    public static let textField = AXRole("textField")
    public static let secureTextField = AXRole("secureTextField")
    public static let searchField = AXRole("searchField")
    public static let textView = AXRole("textView")
    public static let `switch` = AXRole("switch")
    public static let slider = AXRole("slider")
    public static let adjustable = AXRole("adjustable")
    public static let segmentedControl = AXRole("segmentedControl")
    public static let picker = AXRole("picker")
    public static let progress = AXRole("progress")
    public static let activityIndicator = AXRole("activityIndicator")
    public static let cell = AXRole("cell")
    public static let table = AXRole("table")
    public static let collection = AXRole("collection")
    public static let scrollView = AXRole("scrollView")
    public static let webView = AXRole("webView")
    public static let keyboard = AXRole("keyboard")
    public static let key = AXRole("key")
    public static let map = AXRole("map")
    public static let group = AXRole("group")
    public static let element = AXRole("element")

    /// Roles that take typed text.
    public var isTextInput: Bool { [.textField, .secureTextField, .searchField, .textView].contains(self) }
}

// MARK: - Elements

/// One element of the screen. Containers that VoiceOver would not stop on
/// are kept only when they group something (a window, a bar, a table, a
/// cell, a keyboard) or carry a label or identifier; others are flattened
/// into their parent (docs/beta7/b7-simagent.md §2.2).
public struct AXElement: Equatable, Sendable {
    /// The reference (`@e12`); nil in the guest's wire form.
    public var ref: AXRef?
    /// The guest's name for the object (its identity in this process); the
    /// host keeps it to resolve a reference back to the object for an
    /// accessibility action. Opaque.
    public var guestID: String?
    public var role: AXRole
    public var label: String?
    public var value: String?
    public var hint: String?
    public var identifier: String?
    /// A text field's placeholder (UITextField.placeholder).
    public var placeholder: String?
    public var frame: AXFrame
    public var traits: [AXTrait]
    public var enabled: Bool
    public var selected: Bool
    /// Has keyboard focus (the first responder, or the element focused for
    /// accessibility).
    public var focused: Bool
    /// `isAccessibilityElement`: false for containers.
    public var isAccessibilityElement: Bool
    /// Some part of it is inside the screen (and not hidden).
    public var onScreen: Bool
    /// The object's class (public, for the Accessibility Inspector).
    public var className: String?
    /// The accessibility actions it answers: `activate`, `increment`,
    /// `decrement`, `scroll`, `escape`, `magicTap`, and custom actions'
    /// names as `custom:<name>`.
    public var actions: [String]
    public var children: [AXElement]

    public init(ref: AXRef? = nil, guestID: String? = nil, role: AXRole, label: String? = nil, value: String? = nil,
                hint: String? = nil, identifier: String? = nil, placeholder: String? = nil, frame: AXFrame = .zero,
                traits: [AXTrait] = [], enabled: Bool = true, selected: Bool = false, focused: Bool = false,
                isAccessibilityElement: Bool = true, onScreen: Bool = true, className: String? = nil,
                actions: [String] = [], children: [AXElement] = []) {
        self.ref = ref
        self.guestID = guestID
        self.role = role
        self.label = label
        self.value = value
        self.hint = hint
        self.identifier = identifier
        self.placeholder = placeholder
        self.frame = frame
        self.traits = traits
        self.enabled = enabled
        self.selected = selected
        self.focused = focused
        self.isAccessibilityElement = isAccessibilityElement
        self.onScreen = onScreen
        self.className = className
        self.actions = actions
        self.children = children
    }

    /// Text that names it: the label, else the value, else the placeholder.
    public var name: String? {
        [label, value, placeholder].compactMap { $0 }.first { !$0.isEmpty }
    }

    /// The same element without its children (a match's own fields).
    public var leaf: AXElement {
        var e = self
        e.children = []
        return e
    }

    /// Depth-first, the element first.
    public func walk(_ body: (AXElement, _ depth: Int) -> Void) {
        func go(_ e: AXElement, _ d: Int) {
            body(e, d)
            for c in e.children { go(c, d + 1) }
        }
        go(self, 0)
    }

    public var count: Int { 1 + children.reduce(0) { $0 + $1.count } }
}

extension AXElement: Codable {
    enum Key: String, CodingKey {
        case ref, guestID = "id", role, label, value, hint, identifier, placeholder, frame, traits, enabled, selected,
             focused, isAccessibilityElement = "element", onScreen, className = "class", actions, children
    }

    // Defaults are left out of the JSON: enabled, onScreen and element are
    // true unless the key says false; selected and focused false unless true;
    // empty arrays and nil strings are absent.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        ref = try c.decodeIfPresent(AXRef.self, forKey: .ref)
        guestID = try c.decodeIfPresent(String.self, forKey: .guestID)
        role = try c.decodeIfPresent(AXRole.self, forKey: .role) ?? .element
        label = try c.decodeIfPresent(String.self, forKey: .label)
        value = try c.decodeIfPresent(String.self, forKey: .value)
        hint = try c.decodeIfPresent(String.self, forKey: .hint)
        identifier = try c.decodeIfPresent(String.self, forKey: .identifier)
        placeholder = try c.decodeIfPresent(String.self, forKey: .placeholder)
        frame = try c.decodeIfPresent(AXFrame.self, forKey: .frame) ?? .zero
        traits = try c.decodeIfPresent([AXTrait].self, forKey: .traits) ?? []
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        selected = try c.decodeIfPresent(Bool.self, forKey: .selected) ?? false
        focused = try c.decodeIfPresent(Bool.self, forKey: .focused) ?? false
        isAccessibilityElement = try c.decodeIfPresent(Bool.self, forKey: .isAccessibilityElement) ?? true
        onScreen = try c.decodeIfPresent(Bool.self, forKey: .onScreen) ?? true
        className = try c.decodeIfPresent(String.self, forKey: .className)
        actions = try c.decodeIfPresent([String].self, forKey: .actions) ?? []
        children = try c.decodeIfPresent([AXElement].self, forKey: .children) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encodeIfPresent(ref, forKey: .ref)
        try c.encodeIfPresent(guestID, forKey: .guestID)
        try c.encode(role, forKey: .role)
        try c.encodeIfPresent(label, forKey: .label)
        try c.encodeIfPresent(value, forKey: .value)
        try c.encodeIfPresent(hint, forKey: .hint)
        try c.encodeIfPresent(identifier, forKey: .identifier)
        try c.encodeIfPresent(placeholder, forKey: .placeholder)
        try c.encode(frame, forKey: .frame)
        if !traits.isEmpty { try c.encode(traits, forKey: .traits) }
        if !enabled { try c.encode(false, forKey: .enabled) }
        if selected { try c.encode(true, forKey: .selected) }
        if focused { try c.encode(true, forKey: .focused) }
        if !isAccessibilityElement { try c.encode(false, forKey: .isAccessibilityElement) }
        if !onScreen { try c.encode(false, forKey: .onScreen) }
        try c.encodeIfPresent(className, forKey: .className)
        if !actions.isEmpty { try c.encode(actions, forKey: .actions) }
        if !children.isEmpty { try c.encode(children, forKey: .children) }
    }
}

// MARK: - The snapshot

/// The app a snapshot shows.
public struct AXApp: Equatable, Sendable, Codable {
    public var bundleID: String
    public var name: String?
    public var pid: Int
    /// `active`, `inactive` or `background` (UIApplication.applicationState).
    public var state: String?
    public init(bundleID: String, name: String? = nil, pid: Int, state: String? = nil) {
        self.bundleID = bundleID
        self.name = name
        self.pid = pid
        self.state = state
    }
}

/// The screen the frames are in.
public struct AXScreen: Equatable, Sendable, Codable {
    /// Points.
    public var width: Double
    public var height: Double
    public var scale: Double
    /// `portrait`, `portraitUpsideDown`, `landscapeLeft`, `landscapeRight`.
    public var orientation: String?
    /// Where a letterboxed app's own, smaller screen sits on this one (the
    /// device's panel), when it does (`AXSnapshot.placed`); nil when the app
    /// fills the screen.
    public var appFrame: AXFrame?
    public init(width: Double, height: Double, scale: Double = 3, orientation: String? = nil, appFrame: AXFrame? = nil) {
        self.width = width
        self.height = height
        self.scale = scale
        self.orientation = orientation
        self.appFrame = appFrame
    }
    public var bounds: AXFrame { AXFrame(x: 0, y: 0, width: width, height: height) }
}

/// One snapshot of a device's screen.
public struct AXSnapshot: Equatable, Sendable, Codable {
    public static let formatVersion = 1
    /// What every snapshot leaves out (docs/beta7/b7-simagent.md §2.5).
    public static let scopeNote = "Only accessibility elements are listed: text an app draws as pixels without an accessibility element is not."

    public var version: Int
    /// Counts the device's snapshots (the host's count; 0 in the guest's form).
    public var sequence: Int
    /// The device (its UDID or name), when the host knows it.
    public var device: String?
    public var app: AXApp
    public var screen: AXScreen
    /// The windows, front to back, with their elements.
    public var elements: [AXElement]
    /// The element with keyboard focus.
    public var focused: AXRef?
    /// The software keyboard is on screen.
    public var keyboardShown: Bool
    /// How long the guest took to read the tree, in milliseconds.
    public var guestMilliseconds: Double?
    public var notes: [String]

    public init(version: Int = AXSnapshot.formatVersion, sequence: Int = 0, device: String? = nil, app: AXApp, screen: AXScreen,
                elements: [AXElement], focused: AXRef? = nil, keyboardShown: Bool = false, guestMilliseconds: Double? = nil,
                notes: [String] = []) {
        self.version = version
        self.sequence = sequence
        self.device = device
        self.app = app
        self.screen = screen
        self.elements = elements
        self.focused = focused
        self.keyboardShown = keyboardShown
        self.guestMilliseconds = guestMilliseconds
        self.notes = notes
    }

    /// Every element, depth first.
    public var all: [AXElement] {
        var out: [AXElement] = []
        for root in elements { root.walk { e, _ in out.append(e.leaf) } }
        return out
    }

    public var elementCount: Int { elements.reduce(0) { $0 + $1.count } }

    public func element(_ ref: AXRef) -> AXElement? {
        var found: AXElement?
        for root in elements where found == nil {
            root.walk { e, _ in if found == nil, e.ref == ref { found = e } }
        }
        return found
    }

    /// The frontmost leaf-most element whose frame holds the point (the
    /// Accessibility Inspector's pointer, a tap's target).
    public func hitTest(x: Double, y: Double) -> AXElement? {
        var best: (AXElement, Int)?
        for root in elements {
            root.walk { e, depth in
                guard e.onScreen, e.frame.contains(x: x, y: y) else { return }
                // Deeper wins; among equals the later (drawn above) wins.
                if best == nil || depth >= best!.1 { best = (e.leaf, depth) }
            }
            if best != nil { break }   // windows are front to back
        }
        return best?.0
    }

    // MARK: JSON

    public func jsonData(pretty: Bool = false) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }

    public func jsonString(pretty: Bool = false) -> String {
        (try? jsonData(pretty: pretty)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    public static func decode(_ data: Data) throws -> AXSnapshot {
        try JSONDecoder().decode(AXSnapshot.self, from: data)
    }

    /// The same snapshot without the guest's object names (what an agent sees).
    public var withoutGuestIDs: AXSnapshot {
        func strip(_ e: AXElement) -> AXElement {
            var e = e
            e.guestID = nil
            e.children = e.children.map(strip)
            return e
        }
        var s = self
        s.elements = s.elements.map(strip)
        return s
    }
}
