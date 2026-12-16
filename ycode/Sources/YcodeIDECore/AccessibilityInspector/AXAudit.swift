import Foundation

/// The audit types (spec §4.2) Ycode's simulator targets (the iOS family)
/// offer, in the Options menu's order, each with its public
/// `XCUIAccessibilityAuditType` bit. The macOS-only Parent/child and
/// Action types apply to Mac targets, which Ycode's inspector does not
/// offer yet.
public enum AXAuditKind: String, CaseIterable, Codable, Sendable {
    case elementDescription = "element-description"
    case hitRegion = "hit-region"
    case contrast
    case elementDetection = "element-detection"
    case clippedText = "clipped-text"
    case traits
    case dynamicType = "dynamic-type"

    /// The Options menu's title.
    public var title: String {
        switch self {
        case .elementDescription: "Element description"
        case .hitRegion: "Hit region"
        case .contrast: "Contrast"
        case .elementDetection: "Element detection"
        case .clippedText: "Clipped text"
        case .traits: "Traits"
        case .dynamicType: "Dynamic Type"
        }
    }

    /// The `XCUIAccessibilityAuditType` bit (spec §4.2).
    public var xcuiBit: UInt64 {
        switch self {
        case .contrast: 1 << 0
        case .elementDetection: 1 << 1
        case .hitRegion: 1 << 2
        case .elementDescription: 1 << 3
        case .dynamicType: 1 << 16
        case .clippedText: 1 << 17
        case .traits: 1 << 18
        }
    }

    /// The kinds a mask of audit-type bits names (all bits: every kind).
    public static func kinds(xcuiMask: UInt64) -> Set<AXAuditKind> { Set(allCases.filter { xcuiMask & $0.xcuiBit != 0 }) }
}

/// One problem an audit found on one element.
public struct AXAuditIssue: Equatable, Sendable, Identifiable {
    public var id: String { kind.rawValue + "/" + elementID + "/" + title }
    public var kind: AXAuditKind
    public var elementID: String
    /// The element's frame when audited (the highlight).
    public var frame: AXRect
    /// The element's name ("Button “Play”").
    public var elementName: String
    /// One line ("Contrast failed: 2.1:1").
    public var title: String
    /// The explanation (the issue's disclosure).
    public var detail: String
    /// What to change (Fix Suggestion).
    public var fix: String
    /// The contrast measured, with the two colours.
    public var contrast: AXContrastMeasure?
    /// The element is not an accessibility element (Show/Hide Ignored Elements).
    public var isIgnoredElement: Bool

    public init(kind: AXAuditKind, element: AXInspectorElement, title: String, detail: String, fix: String, contrast: AXContrastMeasure? = nil) {
        (self.kind, self.elementID, self.frame, self.elementName) = (kind, element.id, element.frame, element.displayName)
        (self.title, self.detail, self.fix, self.contrast) = (title, detail, fix, contrast)
        isIgnoredElement = !element.isAccessibilityElement
    }
}

/// A contrast measurement between the two main colours of a frame.
public struct AXContrastMeasure: Equatable, Sendable {
    public var foreground: AXColor
    public var background: AXColor
    public var ratio: Double
    public var required: Double

    /// "2.1:1".
    public var ratioText: String { String(format: "%.2f:1", ratio) }
}

/// One run of the audit ("Audit 1", …) and what it found.
public struct AXAuditRun: Equatable, Sendable, Identifiable {
    public var number: Int
    public var date: Date
    public var appName: String
    public var issues: [AXAuditIssue]
    public var kinds: [AXAuditKind]
    /// Which screen it ran on (equal for runs of the same screen; Group by Screen).
    public var screen: String
    /// The picture of the screen when audited (Capture, the report).
    public var pixels: AXPixels?
    public var id: Int { number }

    public init(number: Int, date: Date, appName: String, issues: [AXAuditIssue], kinds: [AXAuditKind], screen: String = "", pixels: AXPixels? = nil) {
        (self.number, self.date, self.appName, self.issues, self.kinds) = (number, date, appName, issues, kinds)
        (self.screen, self.pixels) = (screen, pixels)
    }

    /// The issues shown: those on ignored elements only with Show Ignored Elements.
    public func visibleIssues(showIgnored: Bool) -> [AXAuditIssue] { showIgnored ? issues : issues.filter { !$0.isIgnoredElement } }

    public var name: String { "\(AXInspectorConstants.auditRunPrefix) \(number)" }

    /// Issues per kind, in the kinds' order, kinds without issues left out.
    public var counts: [(kind: AXAuditKind, count: Int)] {
        AXAuditKind.allCases.compactMap { k in
            let n = issues.filter { $0.kind == k }.count
            return n > 0 ? (k, n) : nil
        }
    }

    /// The summary next to the run's name ("3 issues: 1 Contrast, 2 Hit Region").
    public var summary: String {
        guard !issues.isEmpty else { return AXInspectorConstants.noIssues }
        let parts = counts.map { "\($0.count) \($0.kind.title)" }.joined(separator: ", ")
        return "\(issues.count) \(issues.count == 1 ? "issue" : "issues"): \(parts)"
    }
}

/// WCAG 2.x relative luminance and contrast ratio.
public enum WCAGContrast {
    /// One sRGB channel (0…255) made linear.
    public static func linear(_ c: UInt8) -> Double {
        let s = Double(c) / 255
        return s <= AXInspectorConstants.srgbLinearThreshold ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }

    public static func luminance(_ c: AXColor) -> Double {
        0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
    }

    /// (lighter + 0.05) / (darker + 0.05), 1…21.
    public static func ratio(_ a: AXColor, _ b: AXColor) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// The colour nearest `c` (moving it toward black or white, whichever
    /// gets there) whose ratio with `other` reaches `ratio`; nil when
    /// neither direction does.
    public static func passingColor(moving c: AXColor, against other: AXColor, ratio: Double) -> AXColor? {
        func mix(_ a: UInt8, _ b: UInt8, _ t: Double) -> UInt8 { UInt8((Double(a) + (Double(b) - Double(a)) * t).rounded()) }
        var best: (AXColor, Double)?
        for target in [AXColor.black, AXColor.white] {
            for step in 0...100 {
                let t = Double(step) / 100
                let x = AXColor(r: mix(c.r, target.r, t), g: mix(c.g, target.g, t), b: mix(c.b, target.b, t))
                if self.ratio(x, other) >= ratio {
                    if best.map({ t < $0.1 }) ?? true { best = (x, t) }
                    break
                }
            }
        }
        return best?.0
    }

    /// The sizes a ratio passes at (spec §4.3, §6): any size, 18 pt
    /// regular and 14 pt bold (large text), or none.
    public static func passLine(_ r: Double) -> String {
        if r >= AXInspectorConstants.minimumTextContrast { return "Passes for any size." }
        if r >= AXInspectorConstants.minimumLargeTextContrast {
            return "Passes \(AXRect.num(AXInspectorConstants.largeTextSize))pt Regular and \(AXRect.num(AXInspectorConstants.largeBoldTextSize))pt Bold."
        }
        return "Fails for all sizes."
    }

    /// The two main colours of a rectangle of the picture: the most common
    /// one (background) and, of the colours covering a fair share of it,
    /// the one that contrasts most with it (foreground: text glyphs or a
    /// control's fill; anti-aliased edges contrast less and lose). nil when
    /// the rectangle is one colour or outside the picture.
    public static func dominantColors(in pixels: AXPixels, rect: AXRect) -> (foreground: AXColor, background: AXColor)? {
        let b = pixels.pixelBounds(rect)
        let total = (b.x1 - b.x0) * (b.y1 - b.y0)
        guard total > 0 else { return nil }
        // 4 bits a channel; each bin keeps its count and channel sums.
        var bins: [Int: (n: Int, r: Int, g: Int, b: Int)] = [:]
        for y in b.y0..<b.y1 {
            var i = (y * pixels.width + b.x0) * 4
            for _ in b.x0..<b.x1 {
                let r = Int(pixels.rgba[i]), g = Int(pixels.rgba[i + 1]), bl = Int(pixels.rgba[i + 2])
                let key = (r >> 4) << 8 | (g >> 4) << 4 | (bl >> 4)
                let v = bins[key] ?? (0, 0, 0, 0)
                bins[key] = (v.n + 1, v.r + r, v.g + g, v.b + bl)
                i += 4
            }
        }
        func color(_ v: (n: Int, r: Int, g: Int, b: Int)) -> AXColor {
            AXColor(r: UInt8(v.r / v.n), g: UInt8(v.g / v.n), b: UInt8(v.b / v.n))
        }
        let sorted = bins.values.sorted { $0.n > $1.n }
        guard let top = sorted.first, sorted.count > 1 else { return nil }
        let background = color(top)
        let minimum = max(3, total / 50)
        let candidates = sorted.dropFirst().filter { $0.n >= minimum }.map(color)
        guard let fg = candidates.max(by: { ratio($0, background) < ratio($1, background) }) else { return nil }
        return (fg, background)
    }
}

/// The audit engine: pure, over one snapshot and, for contrast, a picture
/// of the same screen.
public enum AXAuditEngine {
    public static func run(_ snapshot: AXInspectorSnapshot, pixels: AXPixels? = nil, kinds: Set<AXAuditKind> = Set(AXAuditKind.allCases)) -> [AXAuditIssue] {
        var out: [AXAuditIssue] = []
        let screen = AXRect(x: 0, y: 0, width: snapshot.info.screenWidth, height: snapshot.info.screenHeight)
        for e in snapshot.allElements where !e.isAccessibilityElement && e.frame.intersects(screen) && kinds.contains(.elementDetection) {
            out += elementDetection(e)
        }
        for e in snapshot.allElements where e.isAccessibilityElement && e.frame.intersects(screen) {
            if kinds.contains(.elementDescription) { out += elementDescription(e) }
            if kinds.contains(.hitRegion) { out += hitRegion(e, platform: snapshot.info.platform) }
            if kinds.contains(.contrast), let pixels { out += contrast(e, pixels: pixels) }
            if kinds.contains(.clippedText) { out += clippedText(e, contentSize: snapshot.info.contentSize) }
            if kinds.contains(.traits) {
                let inCell = snapshot.path(to: e.id).dropLast().last?.role == "Cell"
                out += traits(e, inCell: inCell)
            }
            if kinds.contains(.dynamicType) { out += dynamicType(e) }
        }
        return out
    }

    // MARK: Element detection

    /// Content on screen that assistive technologies can't reach: a leaf
    /// that shows text or has a label but is not an accessibility element,
    /// with no accessibility element inside it.
    public static func elementDetection(_ e: AXInspectorElement) -> [AXAuditIssue] {
        guard e.children.isEmpty, !e.has(.image), e.isText || e.trimmedLabel != nil else { return [] }
        return [AXAuditIssue(kind: .elementDetection, element: e, title: "Content isn't reachable by assistive technologies",
                             detail: "This element shows content but isn't an accessibility element, so VoiceOver, Voice Control and Switch Control skip it.",
                             fix: "Make it an accessibility element (isAccessibilityElement = true, or remove accessibilityHidden), or combine it with its neighbours into one element (accessibilityElement(children: .combine)).")]
    }

    // MARK: Element description

    static let typeWords = ["button", "image", "link", "tab", "icon"]

    public static func elementDescription(_ e: AXInspectorElement) -> [AXAuditIssue] {
        guard let label = e.trimmedLabel else {
            // A text element reads its value; a container of nothing is not checked.
            if e.isText && !(e.value ?? "").isEmpty { return [] }
            guard e.isInteractive || e.has(.image) || e.isText else { return [] }
            let image = e.has(.image)
            return [AXAuditIssue(kind: .elementDescription, element: e,
                                 title: image ? "Image has no description" : "Element has no description",
                                 detail: image
                                    ? "VoiceOver reads nothing useful for this image. An image that conveys information needs a label that says what it shows; a decorative image should be hidden from accessibility."
                                    : "This element has no accessibility label, so VoiceOver can only read its type. People who can't see the screen won't know what it does.",
                                 fix: image
                                    ? "Give the image an accessibility label (accessibilityLabel, or Image(_:label:) in SwiftUI), or mark it decorative (accessibilityHidden(true), Image(decorative:))."
                                    : "Set an accessibility label that describes the element's purpose in a few words, for example accessibilityLabel(\"Play\").")]
        }
        var out: [AXAuditIssue] = []
        let lower = label.lowercased()
        if lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".pdf")
            || (!label.contains(" ") && label.contains("_")) {
            out.append(AXAuditIssue(kind: .elementDescription, element: e, title: "Description looks like a file name",
                                    detail: "The label \u{201C}\(label)\u{201D} looks like an image's file name, which VoiceOver reads letter by letter or as a meaningless word.",
                                    fix: "Replace it with words that describe what the element shows or does."))
        }
        if e.isInteractive, let word = typeWords.first(where: { lower.split(separator: " ").last.map(String.init) == $0 }) {
            out.append(AXAuditIssue(kind: .elementDescription, element: e, title: "Description includes the element's type",
                                    detail: "The label ends with \u{201C}\(word)\u{201D}. VoiceOver already speaks the element's traits, so people hear the type twice.",
                                    fix: "Remove \u{201C}\(word)\u{201D} from the label; the traits say what kind of element it is."))
        }
        return out
    }

    // MARK: Hit region

    public static func hitRegion(_ e: AXInspectorElement, platform: String) -> [AXAuditIssue] {
        guard e.isInteractive, !e.has(.keyboardKey) else { return [] }
        let min = AXInspectorConstants.minimumHitSize(platform: platform)
        guard e.frame.width < min || e.frame.height < min else { return [] }
        let m = AXRect.num(min)
        return [AXAuditIssue(kind: .hitRegion, element: e, title: "Hit area is too small (\(e.frame.sizeText))",
                             detail: "This control's tappable area is \(e.frame.sizeText); controls need at least \(m) \u{00D7} \(m) pt so people with limited dexterity can tap them reliably.",
                             fix: "Make the tappable area at least \(m) \u{00D7} \(m) pt: enlarge the control's frame, or extend its hit area (contentShape and frame(minWidth:minHeight:) in SwiftUI, a larger bounds or point(inside:with:) in UIKit) without changing the artwork.")]
    }

    // MARK: Contrast

    /// The ratio an element's text or shape needs.
    public static func requiredContrast(_ e: AXInspectorElement) -> Double {
        guard e.isText || e.trimmedLabel != nil && !e.has(.image) else { return AXInspectorConstants.minimumNonTextContrast }
        let size = e.text?.fontSize ?? (e.frame.height / 1.25)
        let bold = e.text?.isBold ?? false
        let large = size >= AXInspectorConstants.largeTextSize || (bold && size >= AXInspectorConstants.largeBoldTextSize)
        return large ? AXInspectorConstants.minimumLargeTextContrast : AXInspectorConstants.minimumTextContrast
    }

    public static func contrast(_ e: AXInspectorElement, pixels: AXPixels) -> [AXAuditIssue] {
        guard e.isText || e.isInteractive, !e.has(.image) || e.isText, e.children.isEmpty || e.isText,
              let pair = WCAGContrast.dominantColors(in: pixels, rect: e.frame) else { return [] }
        let ratio = WCAGContrast.ratio(pair.foreground, pair.background)
        let required = requiredContrast(e)
        guard ratio < required else { return [] }
        let m = AXContrastMeasure(foreground: pair.foreground, background: pair.background, ratio: ratio, required: required)
        let r = String(format: "%.1f", required)
        return [AXAuditIssue(kind: .contrast, element: e, title: "Contrast failed (\(m.ratioText))",
                             detail: "The foreground \(pair.foreground.hex) on \(pair.background.hex) has a contrast ratio of \(m.ratioText); "
                                + "\(e.isText ? "text of this size" : "this control") needs at least \(r):1 to be legible for people with low vision.",
                             fix: contrastSuggestion(m),
                             contrast: m)]
    }

    /// The fix suggestion of a contrast issue (spec §4.3): a text colour
    /// and a background colour that pass, then the sizes that pass now.
    public static func contrastSuggestion(_ m: AXContrastMeasure) -> String {
        let text = WCAGContrast.passingColor(moving: m.foreground, against: m.background, ratio: m.required)
        let back = WCAGContrast.passingColor(moving: m.background, against: m.foreground, ratio: m.required)
        var first: [String] = []
        if let text { first.append("Try text color \(text.hex)") }
        if let back { first.append((first.isEmpty ? "Try" : "or") + " background color \(back.hex)") }
        let lines = [first.isEmpty ? "Use colors with more contrast" : first.joined(separator: ", ") + ".", WCAGContrast.passLine(m.ratio)]
        return lines.joined(separator: "\n")
    }

    // MARK: Clipped text

    /// The Body size at a content size category (`ContentSize` raw value), Large without one.
    static func bodySize(_ contentSize: String?) -> Double {
        let names = ["extra-small", "small", "medium", "large", "extra-large", "extra-extra-large", "extra-extra-extra-large",
                     "accessibility-medium", "accessibility-large", "accessibility-extra-large", "accessibility-extra-extra-large",
                     "accessibility-extra-extra-extra-large"]
        let i = contentSize.flatMap { names.firstIndex(of: $0) } ?? 3
        return AXInspectorConstants.bodySizes[i]
    }

    public static func clippedText(_ e: AXInspectorElement, contentSize: String?) -> [AXAuditIssue] {
        guard e.isText else { return [] }
        if e.text?.isTruncated == true {
            return [AXAuditIssue(kind: .clippedText, element: e, title: "Text is clipped",
                                 detail: "This text doesn't fit its frame at the current text size and is cut off or truncated.",
                                 fix: "Let the text wrap (numberOfLines = 0, lineLimit(nil)) and let its container grow with it instead of fixing its height.")]
        }
        guard let size = e.text?.fontSize, let lines = e.text?.lines, lines > 0, let text = e.spokenText, e.frame.width > 0,
              e.text?.scalesWithDynamicType != false else { return [] }
        let largest = size * (AXInspectorConstants.bodySizes.last ?? 53) / bodySize(contentSize)
        let needed = Double(text.count) * largest * AXInspectorConstants.averageAdvance
        guard needed > Double(lines) * e.frame.width else { return [] }
        return [AXAuditIssue(kind: .clippedText, element: e, title: "Text may be clipped at larger text sizes",
                             detail: "At the largest accessibility text size this \(AXRect.num(size)) pt text grows to about \(AXRect.num(largest.rounded())) pt "
                                + "and needs about \(Int(needed)) pt of line length, but it is limited to \(lines) \(lines == 1 ? "line" : "lines") of \(AXRect.num(e.frame.width)) pt.",
                             fix: "Remove the line limit or allow more lines at accessibility sizes, and let the layout stack vertically when text is large (dynamicTypeSize.isAccessibilitySize, ViewThatFits).")]
    }

    // MARK: Traits

    /// `inCell`: the element is a table or collection cell's content.
    public static func traits(_ e: AXInspectorElement, inCell: Bool = false) -> [AXAuditIssue] {
        var out: [AXAuditIssue] = []
        if e.has(.adjustable) && !e.actions.isEmpty && !(e.actions.contains(.increment) && e.actions.contains(.decrement)) {
            out.append(AXAuditIssue(kind: .traits, element: e, title: "Adjustable element can't be adjusted",
                                    detail: "The element has the Adjustable trait but doesn't answer Increment and Decrement, so VoiceOver's swipe up and down does nothing.",
                                    fix: "Implement accessibilityIncrement() and accessibilityDecrement() (accessibilityAdjustableAction in SwiftUI), or remove the trait."))
        }
        // Table and collection cells (and the element a cell holds) carry
        // both by design: the row's text and its action. Elsewhere the pair
        // is a conflict.
        if e.has(.button) && e.has(.staticText) && !e.has(.link) && e.role != "Cell" && !inCell {
            out.append(AXAuditIssue(kind: .traits, element: e, title: "Element is both a button and static text",
                                    detail: "Static Text tells VoiceOver the element can't be acted on, which contradicts the Button trait.",
                                    fix: "Remove the Static Text trait from the button."))
        }
        if e.role == "Button" && !e.has(.button) && !e.has(.link) && !e.has(.toggleButton) {
            out.append(AXAuditIssue(kind: .traits, element: e, title: "Control without the Button trait",
                                    detail: "This element behaves like a button but VoiceOver doesn't say so, so people don't know they can activate it.",
                                    fix: "Add the button trait (accessibilityTraits.insert(.button), or accessibilityAddTraits(.isButton) in SwiftUI)."))
        }
        if e.has(.header) && e.trimmedLabel == nil {
            out.append(AXAuditIssue(kind: .traits, element: e, title: "Header has no text",
                                    detail: "People navigate by headers with the rotor; a header without a label gives them nothing to go by.",
                                    fix: "Give the header a label, or remove the Header trait."))
        }
        return out
    }

    // MARK: Dynamic Type

    public static func dynamicType(_ e: AXInspectorElement) -> [AXAuditIssue] {
        guard e.isText, e.text?.scalesWithDynamicType == false else { return [] }
        return [AXAuditIssue(kind: .dynamicType, element: e, title: "Text doesn't support Dynamic Type",
                             detail: "This text keeps its size when people choose a larger text size in Settings.",
                             fix: "Use a text style (.font(.body), UIFont.preferredFont(forTextStyle:)) or scale a custom font with UIFontMetrics / relativeTo:, and set adjustsFontForContentSizeCategory.")]
    }
}
