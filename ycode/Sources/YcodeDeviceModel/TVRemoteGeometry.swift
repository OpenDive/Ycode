// The on-screen Apple TV remote (b7-tvos; docs/beta7/b7-tvos.md §2.2), a
// Ycode-only element drawn by Ycode beside the TV picture in every device
// view: the macOS device window and hub canvas (YcodeDeviceUI), the Linux
// IDE's Device Hub (ycode-ide) and the Linux device window
// (YcodeRemoteViewerSDL). The shapes, the hit testing and the placement
// live here, so every platform draws the same thing from the same numbers;
// each back end only fills polygons and strokes polylines (`paints`).
//
// Ycode decision (the HIG, OS 26+ Liquid Glass; device-hub.md §4.3 leaves
// the TV's frame open, §4.4 gives the TV "play/pause and navigation
// controls"): a slim rounded remote, its top a circular click pad whose
// centre is Select and whose ring's top, bottom, left and right are the
// arrows (a drag on the pad is a swipe, `TVRemote.SwipeTracker`); under it
// Back and TV, then Play/Pause and a Volume pill (+ over −). The remote is
// part of the device drawing (`DeviceFrameGeometry.remote`): it scales with
// the TV, so Zoom to Fit, the compact window and Physical Size keep it
// beside the picture. No Apple artwork: Ycode's own shapes (chevrons, a
// screen on a stand, a play triangle and bars, plus and minus).
//
// Remote units: the remote is 70 × 200 units; a drawing scales them
// uniformly into the remote's rectangle. Coordinates y downwards.

import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The remote's controls, by their display-stream names (`TVRemote.name`
/// in YcodeDisplayStream: `menu` is Back).
public enum TVRemoteControl: String, Sendable, CaseIterable {
    case select, up, down, left, right, menu, tv, playPause, volumeUp, volumeDown

    /// The tooltip and accessibility name (the same words as `TVRemote.label`).
    public var title: String {
        switch self {
        case .select: "Select"
        case .up: "Up"
        case .down: "Down"
        case .left: "Left"
        case .right: "Right"
        case .menu: "Back"
        case .tv: "TV"
        case .playPause: "Play/Pause"
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        }
    }

    /// Part of the click pad (Select and the four arrows).
    public var isOnPad: Bool { [.select, .up, .down, .left, .right].contains(self) }
}

extension DeviceCommand {
    /// The remote control a capsule command presses (nil: not a remote command).
    public var remoteControl: TVRemoteControl? {
        switch self {
        case .remoteTV: .tv
        case .remoteBack: .menu
        case .remotePlayPause: .playPause
        case .remoteLeft: .left
        case .remoteUp: .up
        case .remoteDown: .down
        case .remoteRight: .right
        case .remoteSelect: .select
        default: nil
        }
    }
}

public struct TVRemoteGeometry: Equatable, Sendable {
    public typealias Point = DeviceControlGlyphs.Point

    // MARK: The remote in remote units

    public static let unitWidth: Double = 70, unitHeight: Double = 200
    public static let bodyCorner: Double = 16
    /// The click pad: its centre and radius; Select's disc in its middle.
    public static let padCentre = Point(35, 38)
    public static let padRadius: Double = 29
    public static let selectRadius: Double = 11
    /// Where the arrows' chevrons sit on the ring (between Select and the rim).
    public static let ringChevronRadius: Double = 20
    /// The round buttons: radius, columns and rows.
    public static let buttonRadius: Double = 11.5
    public static let leftColumn: Double = 20, rightColumn: Double = 50
    public static let firstRow: Double = 90, secondRow: Double = 122
    /// The Volume pill in the right column from the second row's top down two rows.
    public static let volumePill = (x: rightColumn - buttonRadius, y: secondRow - buttonRadius, width: 2 * buttonRadius, height: 55.0)
    /// Clicks this close outside a button still hit it.
    public static let slack: Double = 2

    // MARK: Placement beside the TV (device points)

    /// The remote's height as a share of the TV's body height, and the gap
    /// between the TV and the remote (a share of the same height).
    public static let heightShare: Double = 0.5
    public static let gapShare: Double = 0.06

    /// The remote's rectangle beside a TV body (device points): to its
    /// right, centred on it vertically.
    public static func rect(besideBody body: CGRect) -> CGRect {
        let h = Double(body.height) * heightShare, w = h * unitWidth / unitHeight
        let gap = Double(body.height) * gapShare
        return CGRect(x: Double(body.maxX) + gap, y: Double(body.midY) - h / 2, width: w, height: h)
    }

    /// The width the remote adds to the drawing (the gap and the remote).
    public static func addedWidth(bodyHeight h: Double) -> Double { h * (gapShare + heightShare * unitWidth / unitHeight) }

    // MARK: An instance: the remote drawn in a rectangle

    /// Where the remote is (any space: device points, view points, window units).
    public var rect: CGRect
    public init(rect: CGRect) { self.rect = rect }

    /// Units per remote unit.
    public var unit: Double { Double(rect.width) / Self.unitWidth }

    /// A remote-unit point in the rectangle's space, and back.
    public func point(_ u: Point) -> Point { Point(Double(rect.minX) + u.x * unit, Double(rect.minY) + u.y * unit) }
    public func unitPoint(_ p: CGPoint) -> Point { Point((Double(p.x) - Double(rect.minX)) / unit, (Double(p.y) - Double(rect.minY)) / unit) }

    /// A round button's centre (remote units; nil for the pad's controls and the volume).
    public static func buttonCentre(_ c: TVRemoteControl) -> Point? {
        switch c {
        case .menu: Point(leftColumn, firstRow)
        case .tv: Point(rightColumn, firstRow)
        case .playPause: Point(leftColumn, secondRow)
        default: nil
        }
    }

    /// The volume pill's halves (remote units): Volume Up the top, Volume Down the bottom.
    public static func volumeHalf(_ up: Bool) -> (x: Double, y: Double, width: Double, height: Double) {
        let v = volumePill
        return (v.x, up ? v.y : v.y + v.height / 2, v.width, v.height / 2)
    }

    /// Where an arrow's chevron sits on the ring (remote units).
    public static func ringPoint(_ c: TVRemoteControl) -> Point? {
        let r = ringChevronRadius, o = padCentre
        switch c {
        case .up: return Point(o.x, o.y - r)
        case .down: return Point(o.x, o.y + r)
        case .left: return Point(o.x - r, o.y)
        case .right: return Point(o.x + r, o.y)
        default: return nil
        }
    }

    // MARK: Hit testing

    /// The control under a point of the rectangle's space (nil: none, the body).
    public func control(at p: CGPoint) -> TVRemoteControl? {
        let u = unitPoint(p)
        if let z = Self.padZone(atUnit: u) { return z }
        for c in [TVRemoteControl.menu, .tv, .playPause] {
            if let o = Self.buttonCentre(c), hypot(u.x - o.x, u.y - o.y) <= Self.buttonRadius + Self.slack { return c }
        }
        let v = Self.volumePill, s = Self.slack
        if u.x >= v.x - s, u.x <= v.x + v.width + s, u.y >= v.y - s, u.y <= v.y + v.height + s {
            return u.y < v.y + v.height / 2 ? .volumeUp : .volumeDown
        }
        return nil
    }

    /// The click pad's part under a remote-unit point: Select in the middle,
    /// the arrow of the ring's quarter (by the dominant axis) on the ring.
    public static func padZone(atUnit u: Point) -> TVRemoteControl? {
        let dx = u.x - padCentre.x, dy = u.y - padCentre.y, d = hypot(dx, dy)
        guard d <= padRadius else { return nil }
        if d <= selectRadius { return .select }
        if abs(dx) >= abs(dy) { return dx < 0 ? .left : .right }
        return dy < 0 ? .up : .down
    }

    /// Whether a point is on the click pad (a drag there is a swipe).
    public func isOnPad(_ p: CGPoint) -> Bool { Self.padZone(atUnit: unitPoint(p)) != nil }

    /// A point's position over the click pad's square, 0…1 each way (the
    /// swipe tracker's input; outside the pad it runs past 0…1).
    public func padPosition(_ p: CGPoint) -> (x: Double, y: Double) {
        let u = unitPoint(p), r = Self.padRadius
        return ((u.x - (Self.padCentre.x - r)) / (2 * r), (u.y - (Self.padCentre.y - r)) / (2 * r))
    }

    /// A control's rectangle in the rectangle's space (tooltips, tests).
    public func frame(of c: TVRemoteControl) -> CGRect {
        func box(_ o: Point, _ r: Double) -> CGRect {
            let a = point(Point(o.x - r, o.y - r))
            return CGRect(x: a.x, y: a.y, width: 2 * r * unit, height: 2 * r * unit)
        }
        switch c {
        case .select: return box(Self.padCentre, Self.selectRadius)
        case .up, .down, .left, .right: return box(Self.ringPoint(c)!, (Self.padRadius - Self.selectRadius) / 2)
        case .menu, .tv, .playPause: return box(Self.buttonCentre(c)!, Self.buttonRadius)
        case .volumeUp, .volumeDown:
            let h = Self.volumeHalf(c == .volumeUp), a = point(Point(h.x, h.y))
            return CGRect(x: a.x, y: a.y, width: h.width * unit, height: h.height * unit)
        }
    }

    // MARK: Colours

    /// The remote's colours (sRGB): a light or dark body like the control
    /// capsules' glass, a rim, the pad and buttons a step darker (lighter in
    /// dark), the glyphs black or white; a pressed control in the accent
    /// colour over its light fill, as the current pose (§11.1, §13.1).
    public struct Palette: Equatable, Sendable {
        public var shadow: UInt32, shadowAlpha: Double
        public var rim: UInt32, body: UInt32, pad: UInt32, select: UInt32, button: UInt32
        public var glyph: UInt32, accent: UInt32, accentFill: UInt32

        public static let light = Palette(shadow: 0x000000, shadowAlpha: 0.14, rim: 0xD6D6D9, body: 0xF7F7F8, pad: 0xE4E4E7,
                                          select: 0xF2F2F4, button: 0xE4E4E7, glyph: 0x1C1C1E, accent: 0x007AFF, accentFill: 0xBFDDFE)
        public static let dark = Palette(shadow: 0x000000, shadowAlpha: 0.4, rim: 0x5A5A5E, body: 0x2C2C2E, pad: 0x3F3F42,
                                         select: 0x4C4C50, button: 0x3F3F42, glyph: 0xFFFFFF, accent: 0x0A84FF, accentFill: 0x0A3D73)
        public static func of(dark: Bool) -> Palette { dark ? .dark : .light }
    }

    // MARK: Drawing

    /// One thing to draw: a filled convex polygon, or a polyline stroked
    /// with round joins. Points are in the rectangle's space.
    public enum Paint: Equatable, Sendable {
        case fill([Point], color: UInt32, alpha: Double)
        case stroke([Point], width: Double, closed: Bool, color: UInt32, alpha: Double)
    }

    /// The glyph scale on the remote (the capsules' glyphs, slightly smaller).
    public static let glyphScale: Double = 0.78

    /// The whole remote, back to front, with `pressed` highlighted.
    public func paints(pressed: TVRemoteControl? = nil, dark: Bool) -> [Paint] {
        let p = Palette.of(dark: dark), u = unit
        var out: [Paint] = []
        func pts(_ list: [Point]) -> [Point] { list.map(point) }
        let w = Self.unitWidth, h = Self.unitHeight
        // A soft shadow under the body, the rim, the body.
        out.append(.fill(pts(Self.rounded(x: -0.6, y: 0.9, width: w + 1.2, height: h + 1.2, radius: Self.bodyCorner + 0.6)),
                         color: p.shadow, alpha: p.shadowAlpha))
        out.append(.fill(pts(Self.rounded(x: 0, y: 0, width: w, height: h, radius: Self.bodyCorner)), color: p.rim, alpha: 1))
        let rimWidth = max(0.5, 0.75 / max(u, 0.01)) // about three-quarters of a point however small
        out.append(.fill(pts(Self.rounded(x: rimWidth, y: rimWidth, width: w - 2 * rimWidth, height: h - 2 * rimWidth,
                                          radius: Self.bodyCorner - rimWidth)), color: p.body, alpha: 1))
        // The click pad: its disc, a pressed arrow's spot, Select, the chevrons.
        out.append(.fill(pts(Self.circle(Self.padCentre, Self.padRadius, steps: 48)), color: p.pad, alpha: 1))
        for c in [TVRemoteControl.up, .down, .left, .right] where c == pressed {
            out.append(.fill(pts(Self.circle(Self.ringPoint(c)!, 8, steps: 24)), color: p.accentFill, alpha: 1))
        }
        out.append(.fill(pts(Self.circle(Self.padCentre, Self.selectRadius, steps: 36)),
                         color: pressed == .select ? p.accentFill : p.select, alpha: 1))
        out.append(.stroke(pts(Self.circle(Self.padCentre, Self.selectRadius, steps: 36)), width: max(0.5, 0.5 * u), closed: true,
                           color: p.rim, alpha: 0.8))
        for c in [TVRemoteControl.up, .down, .left, .right] {
            let o = Self.ringPoint(c)!
            out += Self.glyphPaints(DeviceControlGlyphs.remoteArrow(c, small: true), at: o, scale: 1, geometry: self,
                                    color: pressed == c ? p.accent : p.glyph, alpha: pressed == c ? 1 : 0.6)
        }
        // Back, TV, Play/Pause.
        for c in [TVRemoteControl.menu, .tv, .playPause] {
            let o = Self.buttonCentre(c)!
            out.append(.fill(pts(Self.circle(o, Self.buttonRadius, steps: 32)), color: pressed == c ? p.accentFill : p.button, alpha: 1))
            out += Self.glyphPaints(DeviceControlGlyphs.remote(c), at: o, scale: Self.glyphScale, geometry: self,
                                    color: pressed == c ? p.accent : p.glyph, alpha: 1)
        }
        // The Volume pill: a pressed half, the divider, + and −.
        let v = Self.volumePill
        out.append(.fill(pts(Self.rounded(x: v.x, y: v.y, width: v.width, height: v.height, radius: v.width / 2)), color: p.button, alpha: 1))
        for c in [TVRemoteControl.volumeUp, .volumeDown] where c == pressed {
            let half = Self.volumeHalf(c == .volumeUp), r = v.width / 2
            let radii = c == .volumeUp ? (r, r, 0.0, 0.0) : (0.0, 0.0, r, r)
            out.append(.fill(pts(Self.rounded(x: half.x, y: half.y, width: half.width, height: half.height, radii: radii)),
                             color: p.accentFill, alpha: 1))
        }
        let mid = v.y + v.height / 2
        out.append(.stroke(pts([Point(v.x + 6, mid), Point(v.x + v.width - 6, mid)]), width: max(0.5, 0.5 * u), closed: false,
                           color: p.rim, alpha: 0.9))
        for c in [TVRemoteControl.volumeUp, .volumeDown] {
            let half = Self.volumeHalf(c == .volumeUp)
            let o = Point(half.x + half.width / 2, half.y + half.height / 2 + (c == .volumeUp ? 1.5 : -1.5))
            out += Self.glyphPaints(DeviceControlGlyphs.remote(c), at: o, scale: Self.glyphScale, geometry: self,
                                    color: pressed == c ? p.accent : p.glyph, alpha: 1)
        }
        return out
    }

    /// A shared glyph (`DeviceControlGlyphs`, glyph points) as paints centred
    /// at a remote-unit point, `scale` remote units per glyph point.
    static func glyphPaints(_ g: DeviceControlGlyphs.Glyph, at o: Point, scale s: Double, geometry: TVRemoteGeometry, color: UInt32,
                            alpha: Double) -> [Paint] {
        func map(_ q: [Point]) -> [Point] { q.map { geometry.point(Point(o.x + $0.x * s, o.y + $0.y * s)) } }
        let line = max(0.5, g.lineWidth * s * geometry.unit)
        var out: [Paint] = []
        for shape in g.fills + g.strokes {
            let (q, closed) = shapePoints(shape)
            out.append(.stroke(map(q), width: line, closed: closed, color: color, alpha: alpha))
        }
        for shape in g.solids { out.append(.fill(map(shapePoints(shape).points), color: color, alpha: alpha)) }
        return out
    }

    /// A glyph shape's outline points and whether it is closed.
    public static func shapePoints(_ s: DeviceControlGlyphs.Shape) -> (points: [Point], closed: Bool) {
        switch s {
        case .roundedRect(let x, let y, let w, let h, let r): (DeviceControlGlyphs.outline(x: x, y: y, width: w, height: h, radius: r), true)
        case .arc(let c, let r, let f, let t): (DeviceControlGlyphs.arcPoints(centre: c, radius: r, from: f, to: t), false)
        case .polygon(let p): (p, true)
        case .polyline(let p): (p, false)
        case .disc(let c, let r): (circle(c, r, steps: 16), true)
        }
    }

    /// A circle's points (clockwise on screen from +x).
    public static func circle(_ c: Point, _ r: Double, steps: Int) -> [Point] {
        (0..<steps).map { i in
            let a = Double(i) / Double(steps) * 2 * Double.pi
            return Point(c.x + cos(a) * r, c.y + sin(a) * r)
        }
    }

    /// A rounded rectangle's outline with one radius.
    public static func rounded(x: Double, y: Double, width: Double, height: Double, radius: Double) -> [Point] {
        rounded(x: x, y: y, width: width, height: height, radii: (radius, radius, radius, radius))
    }

    /// A rounded rectangle's outline, radii top left, top right, bottom
    /// right, bottom left (each limited to half the shorter side).
    public static func rounded(x: Double, y: Double, width: Double, height: Double,
                               radii: (Double, Double, Double, Double), steps: Int = 8) -> [Point] {
        let lim = min(width, height) / 2
        let corners: [(Double, Double, Double, Double)] = [
            (x + min(radii.0, lim), y + min(radii.0, lim), min(radii.0, lim), Double.pi),
            (x + width - min(radii.1, lim), y + min(radii.1, lim), min(radii.1, lim), 1.5 * Double.pi),
            (x + width - min(radii.2, lim), y + height - min(radii.2, lim), min(radii.2, lim), 0),
            (x + min(radii.3, lim), y + height - min(radii.3, lim), min(radii.3, lim), 0.5 * Double.pi),
        ]
        var out: [Point] = []
        for (cx, cy, r, start) in corners {
            if r <= 0 { out.append(Point(cx, cy)); continue }
            for i in 0...steps {
                let a = start + Double(i) / Double(steps) * Double.pi / 2
                out.append(Point(cx + cos(a) * r, cy + sin(a) * r))
            }
        }
        return out
    }
}

// MARK: - The remote's glyphs (the capsules' and the remote's)

extension DeviceControlGlyphs {
    /// A remote control's glyph, in the capsules' size (about 14 points):
    ///
    ///   Back         a chevron pointing left (on the remote; the
    ///                capsules' is `remoteBackArrow`)
    ///   TV           a wide screen outline on a short stand
    ///   Play/Pause   a play triangle and two upright bars
    ///   Volume       a plus, a minus
    ///   Arrows       a chevron pointing that way
    ///   Select       a ring with a small dot (a click)
    public static func remote(_ c: TVRemoteControl) -> Glyph {
        switch c {
        case .menu:
            return Glyph(size: (8, 13), lineWidth: 1.7, fills: [], strokes: [.polyline([Point(2.6, -5.6), Point(-2.8, 0), Point(2.6, 5.6)])], solids: [])
        case .tv:
            return Glyph(size: (16, 14.5), lineWidth: 1.35, fills: [],
                         strokes: [.roundedRect(x: -7.3, y: -6, width: 14.6, height: 9.6, radius: 1.6),
                                   .polyline([Point(-3.4, 6.2), Point(3.4, 6.2)])], solids: [])
        case .playPause:
            return Glyph(size: (16, 11), lineWidth: 1, fills: [], strokes: [],
                         solids: [.polygon([Point(-7.4, -5), Point(-0.6, 0), Point(-7.4, 5)]),
                                  .roundedRect(x: 1.4, y: -5, width: 2.1, height: 10, radius: 0.6),
                                  .roundedRect(x: 5.2, y: -5, width: 2.1, height: 10, radius: 0.6)])
        case .volumeUp:
            return Glyph(size: (12, 12), lineWidth: 1.6, fills: [],
                         strokes: [.polyline([Point(-4.8, 0), Point(4.8, 0)]), .polyline([Point(0, -4.8), Point(0, 4.8)])], solids: [])
        case .volumeDown:
            return Glyph(size: (12, 12), lineWidth: 1.6, fills: [], strokes: [.polyline([Point(-4.8, 0), Point(4.8, 0)])], solids: [])
        case .select:
            return Glyph(size: (15, 15), lineWidth: 1.35, fills: [], strokes: [.arc(centre: Point(0, 0), radius: 6.3, from: 0, to: 2 * Double.pi)],
                         solids: [.disc(centre: Point(0, 0), radius: 1.9)])
        case .up, .down, .left, .right:
            return remoteArrow(c, small: false)
        }
    }

    /// An arrow's chevron: the capsules' (about 13 long) or the pad ring's (smaller).
    public static func remoteArrow(_ c: TVRemoteControl, small: Bool) -> Glyph {
        let a = small ? 2.6 : 3.4, b = small ? 4.6 : 6.0, lw = small ? 1.4 : 1.7
        // Pointing right: the tip at +a, the arms back at -a, ±b.
        let base = [Point(-a, -b), Point(a, 0), Point(-a, b)]
        let turned: [Point] = base.map { p in
            switch c {
            case .left: Point(-p.x, p.y)
            case .up: Point(p.y, -p.x)
            case .down: Point(p.y, p.x)
            default: p
            }
        }
        let box = small ? (2 * a + 2, 2 * b + 2) : (2 * b + 2, 2 * b + 2)
        return Glyph(size: box, lineWidth: lw, fills: [], strokes: [.polyline(turned)], solids: [])
    }

    /// Back in the capsules: an arrow turning back (the remote's own Back
    /// button is a round button with a chevron; a bare chevron in the
    /// capsules would read as Left, which sits beside it).
    public static let remoteBackArrow = Glyph(
        size: (13, 13), lineWidth: 1.6, fills: [],
        strokes: [.polyline([Point(-2.2, -5.9), Point(-5.6, -2.5), Point(-2.2, 0.9)]),
                  .polyline([Point(-5.6, -2.5), Point(1.4, -2.5)]),
                  .arc(centre: Point(1.4, 1.2), radius: 3.7, from: -Double.pi / 2, to: Double.pi / 2),
                  .polyline([Point(1.4, 4.9), Point(-2.4, 4.9)])],
        solids: [])

    /// A capsule command's remote glyph (nil: not a remote command).
    public static func remote(command c: DeviceCommand) -> Glyph? {
        if c == .remoteBack { return remoteBackArrow }
        return c.remoteControl.map { remote($0) }
    }
}
