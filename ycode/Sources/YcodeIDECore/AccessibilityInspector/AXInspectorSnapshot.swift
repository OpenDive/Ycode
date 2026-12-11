import Foundation

/// A rectangle in screen points (origin at the top left, as UIKit's screen
/// coordinates).
public struct AXRect: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }

    public static let zero = AXRect(x: 0, y: 0, width: 0, height: 0)
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
    public var area: Double { max(0, width) * max(0, height) }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    public func contains(x px: Double, y py: Double) -> Bool { px >= x && px < maxX && py >= y && py < maxY }

    public func intersects(_ o: AXRect) -> Bool { max(x, o.x) < min(maxX, o.maxX) && max(y, o.y) < min(maxY, o.maxY) }

    public func intersection(_ o: AXRect) -> AXRect {
        let l = max(x, o.x), t = max(y, o.y), r = min(maxX, o.maxX), b = min(maxY, o.maxY)
        return r > l && b > t ? AXRect(x: l, y: t, width: r - l, height: b - t) : .zero
    }

    /// "x=… y=… w=… h=…" (spec §3.1).
    public var text: String { "x=\(Self.num(x)) y=\(Self.num(y)) w=\(Self.num(width)) h=\(Self.num(height))" }
    /// "w × h pt".
    public var sizeText: String { "\(Self.num(width)) \u{00D7} \(Self.num(height)) pt" }

    public static func num(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }
}

/// The public accessibility traits (UIAccessibilityTraits), by name.
public enum AXInspectorTrait: String, Codable, CaseIterable, Sendable {
    case button, link, image, searchField = "search-field", keyboardKey = "keyboard-key", staticText = "static-text"
    case header, tabBar = "tab-bar", summaryElement = "summary-element", selected, notEnabled = "not-enabled"
    case adjustable, allowsDirectInteraction = "allows-direct-interaction", updatesFrequently = "updates-frequently"
    case causesPageTurn = "causes-page-turn", playsSound = "plays-sound", startsMediaSession = "starts-media-session"
    case toggleButton = "toggle-button", supportsZoom = "supports-zoom"

    /// The name the Basic section shows ("Button", "Static Text").
    public var title: String {
        switch self {
        case .button: "Button"
        case .link: "Link"
        case .image: "Image"
        case .searchField: "Search Field"
        case .keyboardKey: "Keyboard Key"
        case .staticText: "Static Text"
        case .header: "Header"
        case .tabBar: "Tab Bar"
        case .summaryElement: "Summary Element"
        case .selected: "Selected"
        case .notEnabled: "Not Enabled"
        case .adjustable: "Adjustable"
        case .allowsDirectInteraction: "Allows Direct Interaction"
        case .updatesFrequently: "Updates Frequently"
        case .causesPageTurn: "Causes Page Turn"
        case .playsSound: "Plays Sound"
        case .startsMediaSession: "Starts Media Session"
        case .toggleButton: "Toggle Button"
        case .supportsZoom: "Supports Zoom"
        }
    }

    /// Traits of elements a person acts on (tap, adjust, type).
    public static let interactive: Set<AXInspectorTrait> = [.button, .link, .searchField, .keyboardKey, .adjustable, .toggleButton, .tabBar]

    /// Accepts the names above and UIKit's spelled ones ("staticText", "StaticText").
    public init?(name: String) {
        if let t = AXInspectorTrait(rawValue: name) { self = t; return }
        let folded = name.lowercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "")
        guard let t = AXInspectorTrait.allCases.first(where: { $0.rawValue.replacingOccurrences(of: "-", with: "") == folded }) else { return nil }
        self = t
    }
}

/// An action the element answers (the Actions section; docs: "Activate,
/// Scroll left or right, or accessibility custom actions").
public enum AXInspectorAction: Hashable, Sendable, Codable {
    case activate, increment, decrement, scrollLeft, scrollRight, scrollUp, scrollDown, escape, magicTap
    case custom(String)

    public static let standard: [AXInspectorAction] = [.activate, .increment, .decrement, .scrollLeft, .scrollRight, .scrollUp, .scrollDown, .escape, .magicTap]

    /// The wire name ("activate", "scroll-left", "custom:Delete").
    public var name: String {
        switch self {
        case .activate: "activate"
        case .increment: "increment"
        case .decrement: "decrement"
        case .scrollLeft: "scroll-left"
        case .scrollRight: "scroll-right"
        case .scrollUp: "scroll-up"
        case .scrollDown: "scroll-down"
        case .escape: "escape"
        case .magicTap: "magic-tap"
        case .custom(let n): "custom:" + n
        }
    }

    /// The button's title.
    public var title: String {
        switch self {
        case .activate: "Activate"
        case .increment: "Increment"
        case .decrement: "Decrement"
        case .scrollLeft: "Scroll Left"
        case .scrollRight: "Scroll Right"
        case .scrollUp: "Scroll Up"
        case .scrollDown: "Scroll Down"
        case .escape: "Escape"
        case .magicTap: "Magic Tap"
        case .custom(let n): n
        }
    }

    public init?(name: String) {
        if name.hasPrefix("custom:") { self = .custom(String(name.dropFirst(7))); return }
        let folded = name.lowercased().replacingOccurrences(of: "_", with: "-")
        guard let a = Self.standard.first(where: { $0.name == folded || $0.name.replacingOccurrences(of: "-", with: "") == folded }) else { return nil }
        self = a
    }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let a = AXInspectorAction(name: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown action \(s)"))
        }
        self = a
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(name)
    }
}

/// What the snapshot knows about an element's text (for the contrast,
/// clipped-text and Dynamic Type checks); every field optional.
public struct AXTextInfo: Codable, Equatable, Sendable {
    /// The font's point size at the current content size.
    public var fontSize: Double?
    public var isBold: Bool?
    /// The line limit: 0 is no limit.
    public var lines: Int?
    /// The text is truncated or clipped now.
    public var isTruncated: Bool?
    /// The font follows Dynamic Type.
    public var scalesWithDynamicType: Bool?

    public init(fontSize: Double? = nil, isBold: Bool? = nil, lines: Int? = nil, isTruncated: Bool? = nil, scalesWithDynamicType: Bool? = nil) {
        (self.fontSize, self.isBold, self.lines, self.isTruncated, self.scalesWithDynamicType) = (fontSize, isBold, lines, isTruncated, scalesWithDynamicType)
    }
}

/// One element of a screen's accessibility hierarchy.
public struct AXInspectorElement: Codable, Equatable, Sendable, Identifiable {
    /// A reference stable while the screen does not change.
    public var id: String
    /// The element's type ("Button", "StaticText", "Image", "Other",
    /// "Window", "Application").
    public var role: String
    public var label: String?
    public var value: String?
    public var hint: String?
    public var identifier: String?
    public var traits: [AXInspectorTrait]
    /// In screen points.
    public var frame: AXRect
    /// Reaches assistive technologies itself (false: a container).
    public var isAccessibilityElement: Bool
    public var actions: [AXInspectorAction]
    public var text: AXTextInfo?
    /// Alternative names for Voice Control and Full Keyboard Access.
    public var userInputLabels: [String]
    /// The language VoiceOver reads it in (BCP 47); nil: the app's.
    public var language: String?
    public var isFocused: Bool
    public var children: [AXInspectorElement]

    public init(id: String, role: String, label: String? = nil, value: String? = nil, hint: String? = nil, identifier: String? = nil,
                traits: [AXInspectorTrait] = [], frame: AXRect, isAccessibilityElement: Bool = true, actions: [AXInspectorAction] = [],
                text: AXTextInfo? = nil, userInputLabels: [String] = [], language: String? = nil, isFocused: Bool = false,
                children: [AXInspectorElement] = []) {
        (self.id, self.role, self.label, self.value, self.hint, self.identifier) = (id, role, label, value, hint, identifier)
        (self.traits, self.frame, self.isAccessibilityElement, self.actions, self.text, self.children) = (traits, frame, isAccessibilityElement, actions, text, children)
        (self.userInputLabels, self.language, self.isFocused) = (userInputLabels, language, isFocused)
    }

    enum CodingKeys: String, CodingKey {
        case id, role, label, value, hint, identifier, traits, frame, isAccessibilityElement = "accessible", actions, text, children
        case userInputLabels, language, isFocused = "focused"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? "Other"
        label = try c.decodeIfPresent(String.self, forKey: .label)
        value = try c.decodeIfPresent(String.self, forKey: .value)
        hint = try c.decodeIfPresent(String.self, forKey: .hint)
        identifier = try c.decodeIfPresent(String.self, forKey: .identifier)
        traits = (try c.decodeIfPresent([String].self, forKey: .traits) ?? []).compactMap(AXInspectorTrait.init(name:))
        frame = try c.decodeIfPresent(AXRect.self, forKey: .frame) ?? .zero
        isAccessibilityElement = try c.decodeIfPresent(Bool.self, forKey: .isAccessibilityElement) ?? true
        actions = try c.decodeIfPresent([AXInspectorAction].self, forKey: .actions) ?? []
        text = try c.decodeIfPresent(AXTextInfo.self, forKey: .text)
        userInputLabels = try c.decodeIfPresent([String].self, forKey: .userInputLabels) ?? []
        language = try c.decodeIfPresent(String.self, forKey: .language)
        isFocused = try c.decodeIfPresent(Bool.self, forKey: .isFocused) ?? false
        children = try c.decodeIfPresent([AXInspectorElement].self, forKey: .children) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(role, forKey: .role)
        try c.encodeIfPresent(label, forKey: .label)
        try c.encodeIfPresent(value, forKey: .value)
        try c.encodeIfPresent(hint, forKey: .hint)
        try c.encodeIfPresent(identifier, forKey: .identifier)
        if !traits.isEmpty { try c.encode(traits.map(\.rawValue), forKey: .traits) }
        try c.encode(frame, forKey: .frame)
        if !isAccessibilityElement { try c.encode(false, forKey: .isAccessibilityElement) }
        if !actions.isEmpty { try c.encode(actions, forKey: .actions) }
        try c.encodeIfPresent(text, forKey: .text)
        if !userInputLabels.isEmpty { try c.encode(userInputLabels, forKey: .userInputLabels) }
        try c.encodeIfPresent(language, forKey: .language)
        if isFocused { try c.encode(true, forKey: .isFocused) }
        if !children.isEmpty { try c.encode(children, forKey: .children) }
    }

    public func has(_ t: AXInspectorTrait) -> Bool { traits.contains(t) }
    public var isEnabled: Bool { !has(.notEnabled) }
    /// A person acts on it: an interactive trait, or an Activate action.
    public var isInteractive: Bool { !Set(traits).isDisjoint(with: AXInspectorTrait.interactive) || actions.contains(.activate) }
    /// Shows text: the Static Text trait or text information.
    public var isText: Bool { has(.staticText) || text != nil }
    /// The label with blanks trimmed; nil when empty.
    public var trimmedLabel: String? {
        guard let l = label?.trimmingCharacters(in: .whitespacesAndNewlines), !l.isEmpty else { return nil }
        return l
    }
    /// What VoiceOver would read first: the label, else the value.
    public var spokenText: String? { trimmedLabel ?? value.flatMap { $0.isEmpty ? nil : $0 } }
    /// What VoiceOver would say (§3.3 Speak, the preview's line): the
    /// label (or value), the value after a label, the traits a person hears,
    /// then the hint.
    public var spokenDescription: String {
        var parts: [String] = []
        if let l = trimmedLabel { parts.append(l) }
        if let v = value, !v.isEmpty, v != parts.first { parts.append(v) }
        let heard: [AXInspectorTrait] = [.selected, .button, .link, .header, .image, .searchField, .adjustable, .toggleButton, .tabBar, .notEnabled]
        for t in heard where has(t) { parts.append(t == .notEnabled ? "Dimmed" : t.title) }
        if let h = hint, !h.isEmpty { parts.append(h) }
        return parts.isEmpty ? AXInspectorConstants.emptyDescription : parts.joined(separator: ", ")
    }

    /// The traits joined ("Button, Selected"), "None" without any.
    public var traitsText: String { traits.isEmpty ? "None" : traits.map(\.title).joined(separator: ", ") }
    /// A short name for rows and the breadcrumb: the role and the label.
    public var displayName: String {
        if let l = spokenText { return "\(role) \u{201C}\(l)\u{201D}" }
        if let i = identifier, !i.isEmpty { return "\(role) (\(i))" }
        return role
    }
}

/// The app and device a snapshot was taken of.
public struct AXInspectorScreenInfo: Codable, Equatable, Sendable {
    /// The front app's name and bundle identifier.
    public var appName: String
    public var bundleID: String?
    /// "iOS", "watchOS", "tvOS", "visionOS".
    public var platform: String
    /// The screen in points and its scale (pixels per point).
    public var screenWidth: Double
    public var screenHeight: Double
    public var scale: Double
    /// The content size category when taken (`ContentSize` raw value).
    public var contentSize: String?

    public init(appName: String, bundleID: String? = nil, platform: String = "iOS", screenWidth: Double, screenHeight: Double,
                scale: Double = 3, contentSize: String? = nil) {
        (self.appName, self.bundleID, self.platform) = (appName, bundleID, platform)
        (self.screenWidth, self.screenHeight, self.scale, self.contentSize) = (screenWidth, screenHeight, scale, contentSize)
    }
}

/// One screen's accessibility hierarchy.
public struct AXInspectorSnapshot: Codable, Equatable, Sendable {
    public var info: AXInspectorScreenInfo
    public var root: AXInspectorElement

    public init(info: AXInspectorScreenInfo, root: AXInspectorElement) {
        (self.info, self.root) = (info, root)
    }

    /// Every element, depth first (parents before children).
    public var allElements: [AXInspectorElement] {
        var out: [AXInspectorElement] = []
        func walk(_ e: AXInspectorElement) {
            out.append(e)
            e.children.forEach(walk)
        }
        walk(root)
        return out
    }

    public func element(_ id: String) -> AXInspectorElement? { allElements.first { $0.id == id } }

    /// The elements from the root to `id` (both included); empty when
    /// `id` is not in the tree.
    public func path(to id: String) -> [AXInspectorElement] {
        func find(_ e: AXInspectorElement, _ trail: [AXInspectorElement]) -> [AXInspectorElement]? {
            let t = trail + [e]
            if e.id == id { return t }
            for c in e.children { if let r = find(c, t) { return r } }
            return nil
        }
        return find(root, []) ?? []
    }

    /// The linear order assistive technologies move through (docs, "Navigate
    /// elements in accessibility order"): the accessibility elements, depth
    /// first in the hierarchy's order.
    public var navigationOrder: [AXInspectorElement] { allElements.filter(\.isAccessibilityElement) }

    /// The element under a point: the deepest accessibility element whose
    /// frame contains it (the smallest one when siblings overlap), else
    /// the deepest element at all.
    public func hitTest(x: Double, y: Double) -> AXInspectorElement? {
        var best: (e: AXInspectorElement, depth: Int)?
        var bestContainer: (e: AXInspectorElement, depth: Int)?
        func walk(_ e: AXInspectorElement, _ depth: Int) {
            guard e.frame.contains(x: x, y: y) || e.frame.isEmpty else { return }
            if !e.frame.isEmpty {
                if e.isAccessibilityElement {
                    let better = best.map { depth > $0.depth || (depth == $0.depth && e.frame.area < $0.e.frame.area) } ?? true
                    if better { best = (e, depth) }
                } else if bestContainer.map({ depth >= $0.depth }) ?? true {
                    bestContainer = (e, depth)
                }
            }
            for c in e.children { walk(c, depth + 1) }
        }
        walk(root, 0)
        return best?.e ?? bestContainer?.e
    }

    // MARK: JSON

    public static func decode(_ data: Data) throws -> AXInspectorSnapshot { try JSONDecoder().decode(AXInspectorSnapshot.self, from: data) }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }
}

/// A picture of the screen, RGBA 8-bit, row-major from the top left.
public struct AXPixels: Equatable, Sendable {
    public var width: Int
    public var height: Int
    /// Pixels per point.
    public var scale: Double
    public var rgba: [UInt8]

    public init(width: Int, height: Int, scale: Double, rgba: [UInt8]) {
        (self.width, self.height, self.scale, self.rgba) = (width, height, scale, rgba)
    }

    /// A picture of one colour.
    public init(width: Int, height: Int, scale: Double, fill: AXColor) {
        self.init(width: width, height: height, scale: scale, rgba: [UInt8](repeating: 0, count: width * height * 4))
        fillRect(AXRect(x: 0, y: 0, width: Double(width) / scale, height: Double(height) / scale), fill)
    }

    public func color(x: Int, y: Int) -> AXColor {
        let i = (y * width + x) * 4
        return AXColor(r: rgba[i], g: rgba[i + 1], b: rgba[i + 2])
    }

    /// The pixel rectangle of a point rectangle, clipped to the picture.
    public func pixelBounds(_ r: AXRect) -> (x0: Int, y0: Int, x1: Int, y1: Int) {
        let x0 = max(0, Int((r.x * scale).rounded(.down))), y0 = max(0, Int((r.y * scale).rounded(.down)))
        let x1 = min(width, Int((r.maxX * scale).rounded(.up))), y1 = min(height, Int((r.maxY * scale).rounded(.up)))
        return (x0, y0, max(x0, x1), max(y0, y1))
    }

    /// The picture shrunk (nearest pixel) to at most `maxWidth` pixels
    /// wide; itself when it is narrower.
    public func fitted(maxWidth: Int) -> AXPixels {
        guard width > maxWidth, maxWidth > 0 else { return self }
        let f = Double(width) / Double(maxWidth)
        let h = max(1, Int(Double(height) / f))
        var out = [UInt8](repeating: 0, count: maxWidth * h * 4)
        for y in 0..<h {
            let sy = min(height - 1, Int(Double(y) * f))
            for x in 0..<maxWidth {
                let sx = min(width - 1, Int(Double(x) * f))
                let o = (y * maxWidth + x) * 4, i = (sy * width + sx) * 4
                out[o] = rgba[i]
                out[o + 1] = rgba[i + 1]
                out[o + 2] = rgba[i + 2]
                out[o + 3] = rgba[i + 3]
            }
        }
        return AXPixels(width: maxWidth, height: h, scale: scale / f, rgba: out)
    }

    /// The part of the picture under a point rectangle (the element
    /// preview); nil when it is outside.
    public func cropped(to r: AXRect) -> AXPixels? {
        let b = pixelBounds(r)
        let w = b.x1 - b.x0, h = b.y1 - b.y0
        guard w > 0, h > 0 else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(w * h * 4)
        for y in b.y0..<b.y1 { out += rgba[((y * width + b.x0) * 4)..<((y * width + b.x1) * 4)] }
        return AXPixels(width: w, height: h, scale: scale, rgba: out)
    }

    /// Paints a point rectangle (fixtures and tests).
    public mutating func fillRect(_ r: AXRect, _ c: AXColor) {
        let b = pixelBounds(r)
        for y in b.y0..<b.y1 {
            for x in b.x0..<b.x1 {
                let i = (y * width + x) * 4
                rgba[i] = c.r
                rgba[i + 1] = c.g
                rgba[i + 2] = c.b
                rgba[i + 3] = 255
            }
        }
    }
}

/// An sRGB colour, 8 bits a channel.
public struct AXColor: Hashable, Sendable, Codable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8
    public init(r: UInt8, g: UInt8, b: UInt8) { (self.r, self.g, self.b) = (r, g, b) }

    /// "#RRGGBB".
    public var hex: String { String(format: "#%02X%02X%02X", r, g, b) }
    public init?(hex: String) {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(r: UInt8(v >> 16 & 0xFF), g: UInt8(v >> 8 & 0xFF), b: UInt8(v & 0xFF))
    }

    public static let white = AXColor(r: 255, g: 255, b: 255)
    public static let black = AXColor(r: 0, g: 0, b: 0)
}
