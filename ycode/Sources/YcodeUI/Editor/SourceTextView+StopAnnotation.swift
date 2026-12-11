import AppKit
import YcodeIDECore

extension SourceTextView {
    /// The program-counter line (P-127, `workflows-observed.md` §8): an
    /// 18-point band (dark #263D28, light #E5F8E5; a theme's own "Current
    /// Line" colour when it sets one) from the gutter's right edge to the
    /// annotation, then the annotation ("Thread 1: breakpoint 1.1 (1)") in
    /// full, with its green "≡" handle at the left. The annotation ends 8
    /// points before `rightEdge` (the text container's end, left of the
    /// minimap) and moves left over a long line rather than being cut.
    func drawProgramCounterLine(_ r: NSRect, annotation: String?, rightEdge: CGFloat? = nil) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let bandHeight = CGFloat(DebugAreaLook.pcBandHeight)
        var band = NSRect(x: r.minX, y: r.midY - bandHeight / 2, width: r.width, height: bandHeight)
        var box: NSRect?
        var label: NSAttributedString?
        if let annotation {
            let s = NSAttributedString(string: annotation, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                                                                         .foregroundColor: Self.color(DebugAreaLook.stopText(dark: dark))])
            let w = CGFloat(DebugAreaLook.stopLabelWidth(textWidth: Double(ceil(s.size().width))))
            let x = DebugAreaLook.stopLabelX(lineMinX: Double(r.minX), lineMaxX: Double(r.maxX), rightEdge: rightEdge.map(Double.init), width: Double(w))
            box = NSRect(x: CGFloat(x), y: band.minY, width: w, height: bandHeight)
            label = s
            band.size.width = max(0, CGFloat(x) - band.minX)
        }
        (EditorTheme.color(Theme.current.currentLine) ?? Self.color(DebugAreaLook.pcBand(dark: dark))).setFill()
        band.fill()
        guard let box, let label else { return }
        Self.color(DebugAreaLook.stopFill(dark: dark)).setFill()
        NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
        Self.drawStopHandle(in: NSRect(x: box.minX + 2, y: box.midY - CGFloat(DebugAreaLook.stopHandleSize) / 2,
                                       width: CGFloat(DebugAreaLook.stopHandleSize), height: CGFloat(DebugAreaLook.stopHandleSize)))
        let size = label.size()
        label.draw(at: NSPoint(x: box.minX + CGFloat(DebugAreaLook.stopHandleSize + DebugAreaLook.stopTextInset), y: box.minY + (box.height - size.height) / 2))
    }

    /// The handle: three short green lines ("≡") in a 15 × 15 box.
    static func drawStopHandle(in r: NSRect) {
        color(DebugAreaLook.stopHandleGreen).setFill()
        let w = r.width * 0.6
        for i in -1...1 {
            NSBezierPath(roundedRect: NSRect(x: r.midX - w / 2, y: r.midY + CGFloat(i) * 3.5 - 0.75, width: w, height: 1.5), xRadius: 0.75, yRadius: 0.75).fill()
        }
    }

    static func color(_ c: ThemeColor) -> NSColor {
        NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
    }

    /// The annotation's box for a line rect (tests).
    func stopAnnotationBox(in r: NSRect, annotation: String, rightEdge: CGFloat?) -> NSRect {
        let s = NSAttributedString(string: annotation, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)])
        let w = CGFloat(DebugAreaLook.stopLabelWidth(textWidth: Double(ceil(s.size().width))))
        let x = DebugAreaLook.stopLabelX(lineMinX: Double(r.minX), lineMaxX: Double(r.maxX), rightEdge: rightEdge.map(Double.init), width: Double(w))
        return NSRect(x: CGFloat(x), y: r.midY - CGFloat(DebugAreaLook.pcBandHeight) / 2, width: w, height: CGFloat(DebugAreaLook.pcBandHeight))
    }
}
