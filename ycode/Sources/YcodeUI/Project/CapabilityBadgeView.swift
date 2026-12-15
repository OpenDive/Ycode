import AppKit
import YcodeIDECore

/// A capability's multicolour badge (`CapabilityBadge`, B7-F14-SETTINGS
/// item 6): its symbol in white on a rounded square of its colour. The
/// library's rows and detail and the Signing & Capabilities cards draw the
/// same badge.
final class CapabilityBadgeView: NSView {
    let badge: CapabilityBadge
    let side: CGFloat

    init(_ d: CapabilityDefinition, side: Double) {
        badge = CapabilityCatalog.badge(d)
        self.side = CGFloat(side)
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: self.side).isActive = true
        heightAnchor.constraint(equalToConstant: self.side).isActive = true
        identifier = .init("capabilityBadge:" + d.name)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var fillColor: NSColor {
        let c = badge.color
        return NSColor(srgbRed: CGFloat((c >> 16) & 0xFF) / 255, green: CGFloat((c >> 8) & 0xFF) / 255, blue: CGFloat(c & 0xFF) / 255, alpha: 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        let radius = r.width * CGFloat(CapabilityBadge.cornerFraction)
        fillColor.setFill()
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
        let config = NSImage.SymbolConfiguration(pointSize: r.width * CGFloat(CapabilityBadge.glyphFraction) * 0.8, weight: .semibold)
            .applying(.init(paletteColors: [.white]))
        guard let image = (NSImage(systemSymbolName: badge.symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil))?.withSymbolConfiguration(config) else { return }
        let s = image.size
        image.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
    }
}
