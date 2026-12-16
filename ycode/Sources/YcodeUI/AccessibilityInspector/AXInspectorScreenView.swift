import AppKit
import YcodeIDECore

/// The target's screen in the Accessibility Inspector (macOS): the picture
/// of the current screen, fitted to the view, with the highlights over it.
/// While inspecting, moving the pointer highlights the element under it
/// and a click selects it (the Linux `AXInspectorScreen` draws the same).
@MainActor
public final class AXInspectorScreenView: NSView {
    public let model: AXInspectorModel
    private var image: CGImage?
    private var imageSource: AXPixels?

    public init(model: AXInspectorModel) {
        self.model = model
        super.init(frame: .zero)
        setAccessibilityLabel("Screen")
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override public var isFlipped: Bool { true }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    /// Where the screen is drawn in the view.
    public var screenRect: NSRect {
        guard let info = model.snapshot?.info else { return .zero }
        let pad = AXInspectorLayout.screenPadding
        let box = (width: max(0, bounds.width - 2 * pad), height: max(0, bounds.height - 2 * pad))
        let fit = AXInspectorLayout.screenFit(width: info.screenWidth, height: info.screenHeight, in: box)
        return NSRect(x: (bounds.width - fit.width) / 2, y: (bounds.height - fit.height) / 2, width: fit.width, height: fit.height)
    }

    /// A view point in screen points; nil outside the screen.
    public func screenPoint(_ p: NSPoint) -> (x: Double, y: Double)? {
        let r = screenRect
        guard let info = model.snapshot?.info, r.width > 0, r.contains(p) else { return nil }
        return (Double(p.x - r.minX) * info.screenWidth / Double(r.width), Double(p.y - r.minY) * info.screenHeight / Double(r.height))
    }

    /// A screen-point rectangle in the view.
    public func viewRect(_ f: AXRect) -> NSRect {
        let r = screenRect
        guard let info = model.snapshot?.info, info.screenWidth > 0 else { return .zero }
        let s = Double(r.width) / info.screenWidth
        return NSRect(x: r.minX + f.x * s, y: r.minY + f.y * s, width: f.width * s, height: f.height * s)
    }

    override public func mouseMoved(with event: NSEvent) {
        guard let p = screenPoint(convert(event.locationInWindow, from: nil)) else { model.endHover(); return }
        model.hover(x: p.x, y: p.y)
    }

    override public func mouseExited(with event: NSEvent) { model.endHover() }

    override public func mouseDown(with event: NSEvent) {
        guard let p = screenPoint(convert(event.locationInWindow, from: nil)) else { return }
        model.click(x: p.x, y: p.y)
    }

    override public func resetCursorRects() {
        if model.isInspecting { addCursorRect(screenRect, cursor: .crosshair) }
    }

    static func cgImage(_ p: AXPixels) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(p.rgba) as CFData) else { return nil }
        return CGImage(width: p.width, height: p.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: p.width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func color(_ k: AXInspectorModel.HighlightKind) -> NSColor {
        let c = k == .issue ? AXInspectorConstants.issueHighlight : AXInspectorConstants.selectionHighlight
        let base = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
        return k == .hover ? base.withAlphaComponent(0.7) : base
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = screenRect
        guard r.width > 0 else {
            let text = model.target == nil ? AXInspectorConstants.noTargets : ""
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: AXInspectorLayout.bodyFontSize), .foregroundColor: NSColor.secondaryLabelColor]
            let size = (text as NSString).size(withAttributes: attrs)
            (text as NSString).draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attrs)
            return
        }
        if imageSource != model.pixels {
            imageSource = model.pixels
            image = model.pixels.flatMap(Self.cgImage)
        }
        let corner = AXInspectorLayout.screenCornerRadius * Double(r.width) / 300
        ctx.saveGState()
        let clip = NSBezierPath(roundedRect: r, xRadius: corner, yRadius: corner)
        clip.addClip()
        NSColor.white.setFill()
        r.fill()
        if let image {
            // Flipped view: draw the image upright.
            ctx.saveGState()
            ctx.translateBy(x: 0, y: r.maxY + r.minY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: r)
            ctx.restoreGState()
        }
        for h in model.highlights {
            let v = viewRect(h.frame).insetBy(dx: -1, dy: -1)
            let c = Self.color(h.kind)
            c.withAlphaComponent(AXInspectorLayout.highlightFillOpacity).setFill()
            v.fill(using: .sourceOver)
            c.setStroke()
            let p = NSBezierPath(roundedRect: v, xRadius: 3, yRadius: 3)
            p.lineWidth = AXInspectorLayout.highlightStroke
            p.stroke()
        }
        ctx.restoreGState()
        NSColor.separatorColor.setStroke()
        let border = NSBezierPath(roundedRect: r.insetBy(dx: -0.5, dy: -0.5), xRadius: corner, yRadius: corner)
        border.lineWidth = 1
        border.stroke()
    }
}
