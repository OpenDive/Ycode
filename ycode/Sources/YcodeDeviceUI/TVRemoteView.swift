// The on-screen Apple TV remote on macOS (b7-tvos; docs/beta7/b7-tvos.md
// §2.2): Ycode's own drawing beside the TV picture, from the shapes the
// Linux viewers draw too (`TVRemoteGeometry.paints`). A click on the pad's
// centre is Select, on its ring's top, bottom, left or right an arrow; a
// drag on the pad swipes (arrows, `TVRemote.PadGesture`); a still press
// holds. Back, TV, Play/Pause and the volume are held while the mouse is
// down. Buttons go to the device's session only when its hello lists them.
// The pressed control is drawn in the accent colour; tooltips and
// accessibility names are `TVRemote.label`.

#if os(macOS)
import AppKit
import YcodeDeviceModel
import YcodeDisplayStream

@MainActor
public final class TVRemoteView: NSView {
    /// Where a button goes (tests record here); nil: the frame's session.
    public var onButton: ((DisplayButton, Bool) -> Void)?
    /// The pad's gesture events (tests); nil: the frame's session.
    public var onPadActions: (([TVRemote.PadAction]) -> Void)?
    /// The control drawn pressed.
    public private(set) var pressed: TVRemoteControl? { didSet { if pressed != oldValue { needsDisplay = true } } }
    private var held: TVRemoteControl?
    private var gesture = TVRemote.PadGesture()
    private var holdTimer: Timer?
    private var elements: [TVRemoteAccessibilityButton] = []

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        identifier = .init("tv-remote")
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Remote")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override var isFlipped: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The remote's geometry in this view's coordinates.
    public var geometry: TVRemoteGeometry { TVRemoteGeometry(rect: bounds) }

    /// The device's session (the frame's screen's input).
    var session: DeviceLiveSession? { (superview as? DeviceFrameView)?.screen.input as? DeviceLiveSession }

    // MARK: Drawing

    public override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        Self.draw(geometry.paints(pressed: pressed, dark: dark))
    }

    /// Fills and strokes the shared paints in the current (flipped) context.
    static func draw(_ paints: [TVRemoteGeometry.Paint]) {
        for p in paints {
            switch p {
            case .fill(let pts, let color, let alpha):
                guard pts.count >= 3 else { continue }
                Self.color(color, alpha).setFill()
                path(pts, closed: true).fill()
            case .stroke(let pts, let width, let closed, let color, let alpha):
                guard pts.count >= 2 else { continue }
                Self.color(color, alpha).setStroke()
                let b = path(pts, closed: closed)
                b.lineWidth = width
                b.lineCapStyle = .round
                b.lineJoinStyle = .round
                b.stroke()
            }
        }
    }

    static func path(_ pts: [TVRemoteGeometry.Point], closed: Bool) -> NSBezierPath {
        let b = NSBezierPath()
        for (i, q) in pts.enumerated() {
            let p = NSPoint(x: q.x, y: q.y)
            if i == 0 { b.move(to: p) } else { b.line(to: p) }
        }
        if closed { b.close() }
        return b
    }

    static func color(_ hex: UInt32, _ alpha: Double) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255,
                alpha: CGFloat(alpha))
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: Mouse

    private func local(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    public override func mouseDown(with event: NSEvent) { press(at: local(event), time: Self.now) }
    public override func mouseDragged(with event: NSEvent) { drag(to: local(event), time: Self.now) }
    public override func mouseUp(with event: NSEvent) { release(at: local(event), time: Self.now) }

    /// A press at a point of this view (the mouse, tests).
    public func press(at p: CGPoint, time: Double) {
        guard let c = geometry.control(at: p), let b = TVRemote.button(named: c.rawValue) else { return }
        if c.isOnPad {
            let pos = geometry.padPosition(p)
            deliver(gesture.began(x: pos.x, y: pos.y, time: time, part: b))
            holdTimer?.invalidate()
            holdTimer = Timer.scheduledTimer(withTimeInterval: gesture.holdDelay + 0.01, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick(time: Self.now) }
            }
            refreshPressed()
            return
        }
        held = c
        pressed = c
        send(b, down: true)
    }

    /// The pointer moved with the button down.
    public func drag(to p: CGPoint, time: Double) {
        guard gesture.isActive else { return }
        let pos = geometry.padPosition(p)
        deliver(gesture.moved(x: pos.x, y: pos.y, time: time))
        refreshPressed()
    }

    /// Time passed with the pad pressed (a still press becomes a hold).
    public func tick(time: Double) {
        deliver(gesture.tick(time: time))
        refreshPressed()
    }

    /// The button went up.
    public func release(at p: CGPoint, time: Double) {
        holdTimer?.invalidate()
        holdTimer = nil
        if gesture.isActive {
            let pos = geometry.padPosition(p)
            deliver(gesture.ended(x: pos.x, y: pos.y, time: time))
            refreshPressed()
            return
        }
        guard let c = held, let b = TVRemote.button(named: c.rawValue) else { return }
        held = nil
        pressed = nil
        send(b, down: false)
    }

    private func refreshPressed() {
        guard held == nil else { return }
        pressed = gesture.highlighted.flatMap { TVRemoteControl(rawValue: $0.name) }
    }

    private func send(_ b: DisplayButton, down: Bool) {
        if let onButton { onButton(b, down); return }
        session?.sendRemote(b, down: down)
    }

    private func deliver(_ events: [TVRemote.PadGesture.Event]) {
        guard !events.isEmpty else { return }
        let actions = TVRemote.actions(events)
        if let onPadActions { onPadActions(actions); return }
        if let onButton {
            for a in actions {
                switch a {
                case .press(let b): onButton(b, true); onButton(b, false)
                case .down(let b): onButton(b, true)
                case .up(let b): onButton(b, false)
                }
            }
            return
        }
        session?.sendRemote(actions)
    }

    // MARK: Tooltips and accessibility

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas where a.owner === self { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// The tooltip names the control under the pointer.
    public override func mouseMoved(with event: NSEvent) {
        toolTip = geometry.control(at: local(event)).flatMap { TVRemote.button(named: $0.rawValue) }.map(TVRemote.label(of:))
    }

    /// The tooltip a point shows (tests).
    public func help(at p: CGPoint) -> String? {
        geometry.control(at: p).flatMap { TVRemote.button(named: $0.rawValue) }.map(TVRemote.label(of:))
    }

    public override func accessibilityChildren() -> [Any]? {
        let g = geometry
        if elements.count != TVRemoteControl.allCases.count {
            elements = TVRemoteControl.allCases.map { c in
                let e = TVRemoteAccessibilityButton()
                e.control = c
                e.owner = self
                e.setAccessibilityRole(.button)
                e.setAccessibilityLabel(TVRemote.button(named: c.rawValue).map(TVRemote.label(of:)) ?? c.title)
                e.setAccessibilityParent(self)
                return e
            }
        }
        for e in elements { e.setAccessibilityFrameInParentSpace(g.frame(of: e.control)) }
        return elements
    }

    /// The accessibility element of a control (tests, VoiceOver).
    public func accessibilityButton(_ c: TVRemoteControl) -> NSAccessibilityElement? {
        _ = accessibilityChildren()
        return elements.first { $0.control == c }
    }

    /// An accessibility press: the control clicked.
    func accessibilityPress(_ c: TVRemoteControl) {
        guard let b = TVRemote.button(named: c.rawValue) else { return }
        if let onButton { onButton(b, true); onButton(b, false); return }
        session?.pressRemote(b)
    }
}

/// One control of the remote for accessibility (a button that presses it).
final class TVRemoteAccessibilityButton: NSAccessibilityElement {
    nonisolated(unsafe) var control: TVRemoteControl = .select
    nonisolated(unsafe) weak var owner: TVRemoteView?

    override func accessibilityPerformPress() -> Bool {
        let c = control, o = owner
        MainActor.assumeIsolated { o?.accessibilityPress(c) }
        return true
    }
}
#endif
