// An Apple TV's remote on the macOS session (b7-tvos; docs/beta7/b7-tvos.md
// §2.2): remote buttons go out as button messages only when the server's
// hello lists them, keys with a remote meaning (arrows, Return, Escape,
// Space) are sent as the remote's buttons on a TV, and the frame carries
// the on-screen remote unless View ▸ Hide Remote took it away.

#if os(macOS)
import AppKit
import YcodeDeviceModel
import YcodeDisplayStream

extension DeviceLiveSession {
    /// The device is an Apple TV (driven by the remote).
    public var isTV: Bool { spec.family == .tv }

    /// A remote button down or up, sent when the server takes it; false: not sent.
    @discardableResult
    public func sendRemote(_ b: DisplayButton, down: Bool) -> Bool {
        guard TVRemote.isOffered(b, in: hello?.buttons) else { return false }
        if down { buttonDown(b) } else { buttonUp(b) }
        return true
    }

    /// A remote button clicked (down, up 100 ms later), sent when the server takes it.
    @discardableResult
    public func pressRemote(_ b: DisplayButton) -> Bool {
        guard TVRemote.isOffered(b, in: hello?.buttons) else { return false }
        press(b)
        return true
    }

    /// The pad's events, as presses, downs and ups.
    public func sendRemote(_ actions: [TVRemote.PadAction]) {
        for a in actions {
            switch a {
            case .press(let b): pressRemote(b)
            case .down(let b): sendRemote(b, down: true)
            case .up(let b): sendRemote(b, down: false)
            }
        }
    }

    /// The key hook (`sendKey`): on a TV a key with a remote meaning is sent
    /// as that remote button; true: it was (not sent as a key).
    func sendsKeyAsRemote(usage: UInt16, down: Bool) -> Bool {
        guard isTV, let b = TVRemote.routedButton(forKeyUsage: UInt32(usage), offered: hello?.buttons) else { return false }
        return sendRemote(b, down: down)
    }

    /// The frame for the current panel, orientation and pose, with or without the remote.
    public func frameGeometry(bezels: Bool, remote: Bool) -> DeviceFrameGeometry {
        DeviceFrameGeometry(spec: spec, panelIndex: panelIndex, clockwiseQuarterTurns: orientation.clockwiseQuarterTurns,
                            posture: posture, bezels: bezels, remote: remote)
    }
}

extension DeviceCanvasView {
    /// The canvas's own handling of an Apple TV's commands (the remote's
    /// buttons in the capsules, View ▸ Show / Hide Remote; a TV has no
    /// Home, Lock or App Switcher, its volume is the remote's); nil: not one.
    func canPerformTV(_ c: DeviceCommand) -> Bool? {
        let spec = session?.spec ?? stoppedSpec
        if c == .toggleRemote { return spec?.family == .tv }
        if spec?.family == .tv {
            switch c {
            case .home, .lock, .appSwitcher: return false
            case .volumeUp, .volumeDown:
                guard let s = session else { return false }
                return s.isLive && TVRemote.isOffered(c == .volumeUp ? .volumeUp : .volumeDown, in: s.hello?.buttons)
            default: break
            }
        }
        guard c.remoteControl != nil else { return nil }
        guard let s = session else { return false }
        return s.isLive && s.isTV
    }

    /// Carries out an Apple TV's command; false: the canvas's usual path
    /// (a device that is not live says why).
    func performTV(_ c: DeviceCommand) -> Bool {
        if c == .toggleRemote {
            showsRemote.toggle()
            return true
        }
        guard let control = c.remoteControl, let s = session, s.isLive, s.isTV,
              let b = TVRemote.button(named: control.rawValue) else { return false }
        if !s.pressRemote(b) { NSSound.beep() }
        return true
    }
}

extension DeviceFrameView {
    /// The on-screen remote's view (nil: the device has none).
    public var tvRemoteView: TVRemoteView? { subviews.lazy.compactMap { $0 as? TVRemoteView }.first }

    /// The remote under a point (this view's coordinates).
    func tvRemoteHit(_ local: NSPoint) -> NSView? {
        guard let v = tvRemoteView, !v.isHidden, v.frame.contains(local) else { return nil }
        return v
    }

    /// Places the remote where the geometry has it (adding or removing its view).
    func layoutTVRemote(scale s: CGFloat) {
        guard let r = geometry.remote else {
            tvRemoteView?.removeFromSuperview()
            return
        }
        let v = tvRemoteView ?? {
            let v = TVRemoteView(frame: .zero)
            addSubview(v)
            return v
        }()
        let f = CGRect(x: r.minX * s, y: r.minY * s, width: r.width * s, height: r.height * s)
        if v.frame != f {
            v.frame = f
            v.needsDisplay = true
        }
    }
}
#endif
