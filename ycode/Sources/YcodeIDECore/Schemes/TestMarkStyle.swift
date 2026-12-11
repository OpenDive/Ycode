import Foundation

/// The editor's test result marks (parity inventory P-118;
/// `specs/ide/workflows-observed.md` §6): in place of the line number, a
/// 17 × 18 diamond, filled green with a white check mark when the test
/// passed and red with a white cross when it failed (the class line is red
/// when any of its tests failed); before a run a hollow outline diamond of
/// the same shape. Both IDEs draw these shapes.
public enum TestMarkStyle {
    /// The diamond's bounding box (observed 17 × 18).
    public static let size = (width: 17.0, height: 18.0)
    /// The glyph's scale: the unit square below maps to ± this many points
    /// around the centre, inside the diamond's inscribed square.
    public static let radius = 4.0
    /// The check mark and cross stroke width.
    public static let strokeWidth = 1.6
    /// The outline diamond's stroke width (before a run).
    public static let outlineWidth = 1.2
    /// The check mark: a polyline in the glyph's unit square (x right,
    /// y down, -1…1).
    public static let check: [(x: Double, y: Double)] = [(-0.62, 0.02), (-0.18, 0.46), (0.62, -0.44)]
    /// The cross: two segments in the same unit square.
    public static let cross: [((x: Double, y: Double), (x: Double, y: Double))] = [
        ((-0.5, -0.5), (0.5, 0.5)), ((-0.5, 0.5), (0.5, -0.5)),
    ]
    /// The colours as RGB: passed #34C759, failed #FF383C (observed).
    public static let passedRGB = (0x34 / 255.0, 0xC7 / 255.0, 0x59 / 255.0)
    public static let failedRGB = (0xFF / 255.0, 0x38 / 255.0, 0x3C / 255.0)

    /// The accessibility text of a mark (observed).
    public static func accessibilityText(passed: Bool, isClass: Bool = false) -> String {
        passed ? "Passed" : (isClass ? "Subset ran with one or more failures" : "Failed")
    }

    /// Maps the unit-square point to view coordinates around `center`
    /// (`flipped`: y grows downward, as in both editors' gutters).
    public static func point(_ p: (x: Double, y: Double), center: (x: Double, y: Double), flipped: Bool = true) -> (x: Double, y: Double) {
        (center.x + p.x * radius, center.y + (flipped ? p.y : -p.y) * radius)
    }

    /// The diamond's corners around `center`: top, right, bottom, left (in
    /// a flipped view; the order is the same either way).
    public static func diamond(center: (x: Double, y: Double)) -> [(x: Double, y: Double)] {
        let (w, h) = (size.width / 2, size.height / 2)
        return [(center.x, center.y - h), (center.x + w, center.y), (center.x, center.y + h), (center.x - w, center.y)]
    }
}
