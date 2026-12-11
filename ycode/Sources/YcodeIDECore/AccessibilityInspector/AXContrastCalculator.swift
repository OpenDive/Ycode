import Foundation

/// The Color Contrast Calculator (spec §6): a text and a background colour,
/// the WCAG 2 ratio with one decimal, a font size and weight, and whether
/// that size passes, with the sizes that pass.
public struct AXContrastCalculator: Equatable, Sendable {
    public var foreground: AXColor
    public var background: AXColor
    public var fontSize: Double
    public var isBold: Bool

    public init(foreground: AXColor = AXColor(r: 0x8E, g: 0x8E, b: 0x93), background: AXColor = .white, fontSize: Double = 17, isBold: Bool = false) {
        (self.foreground, self.background, self.fontSize, self.isBold) = (foreground, background, fontSize, isBold)
    }

    public var ratio: Double { WCAGContrast.ratio(foreground, background) }
    /// "4.5:1".
    public var ratioText: String { String(format: "%.1f:1", (ratio * 10).rounded(.down) / 10) }
    public var isLargeText: Bool {
        fontSize >= AXInspectorConstants.largeTextSize || (isBold && fontSize >= AXInspectorConstants.largeBoldTextSize)
    }
    public var required: Double { isLargeText ? AXInspectorConstants.minimumLargeTextContrast : AXInspectorConstants.minimumTextContrast }
    public var passes: Bool { ratio >= required }
    /// "Passes at 17pt Regular" / "Fails at 17pt Regular (needs 4.5:1)".
    public var resultLine: String {
        let size = "\(AXRect.num(fontSize))pt \(isBold ? "Bold" : "Regular")"
        return passes ? "Passes at \(size)" : "Fails at \(size) (needs \(String(format: "%.1f", required)):1)"
    }
    /// The sizes that pass (§4.3's line).
    public var passLine: String { WCAGContrast.passLine(ratio) }

    /// Swaps the two colours.
    public mutating func swap() { (foreground, background) = (background, foreground) }
}
