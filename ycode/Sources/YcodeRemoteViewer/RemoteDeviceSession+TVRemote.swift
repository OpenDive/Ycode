// An Apple TV's remote in the portable viewer (b7-tvos; docs/beta7/b7-tvos.md
// §2.2), used by the Linux device window (YcodeRemoteViewerSDL) and the
// Linux IDE's Device Hub (`DeviceHubScreen`): the pointer on the on-screen
// remote (`TVRemoteGeometry`, drawn beside the TV picture) presses its
// buttons, the click pad clicks, swipes and holds (`TVRemote.PadGesture`),
// and keys with a remote meaning are sent as the remote's buttons on a TV.
// Buttons go out only when the server's hello lists them.

import Foundation
import YcodeDeviceModel
import YcodeDisplayStream

/// The remote's pointer state of one session.
public struct TVRemotePointerState: Sendable {
    var gesture = TVRemote.PadGesture()
    /// A round button or a volume half held with the pointer.
    var held: TVRemoteControl?
    /// Keys sent as remote buttons and not yet released (usage → button).
    var keys: [UInt16: DisplayButton] = [:]
    /// Observes what the remote sends ("down select", "up select", "press menu"; tests).
    public var onSend: (@Sendable (String) -> Void)?
    public init() {}
}

extension RemoteDeviceSession {
    /// The device is an Apple TV (driven by the remote).
    public var isTV: Bool { spec.family == .tv }

    /// The remote in window units (nil: none shown).
    public var remoteGeometry: TVRemoteGeometry? {
        let l = layout
        guard let r = l.geometry.remote else { return nil }
        let w = l.window(r)
        return TVRemoteGeometry(rect: CGRect(x: w.x, y: w.y, width: w.width, height: w.height))
    }

    /// The control drawn pressed (a held button, the pad's pressed part).
    public var remotePressed: TVRemoteControl? {
        remotePointer.held ?? remotePointer.gesture.highlighted.flatMap { TVRemoteControl(rawValue: $0.name) }
    }

    /// The control under a window point (tooltips).
    public func remoteControl(atWindow x: Double, _ y: Double) -> TVRemoteControl? {
        remoteGeometry?.control(at: CGPoint(x: x, y: y))
    }

    /// A tooltip's text and the control's rectangle (window units) for a hover key `remote.<name>`.
    public func remoteTooltip(_ key: String) -> (ViewerRect, String)? {
        guard key.hasPrefix("remote."), let c = TVRemoteControl(rawValue: String(key.dropFirst(7))), let g = remoteGeometry,
              let b = TVRemote.button(named: c.rawValue) else { return nil }
        return (ViewerRect(g.frame(of: c)), TVRemote.label(of: b))
    }

    // MARK: Sending

    /// A remote button down or up, when the server takes it; false: not sent.
    @discardableResult
    public func sendRemote(_ b: DisplayButton, down: Bool) -> Bool {
        guard TVRemote.isOffered(b, in: hello?.buttons) else { return false }
        client.sendInput(label: down ? b.name : nil) { .button(sequence: $0, button: b, down: down) }
        remotePointer.onSend?((down ? "down " : "up ") + b.name)
        return true
    }

    /// A remote button clicked (down, up 100 ms later), when the server takes it.
    @discardableResult
    public func pressRemote(_ b: DisplayButton) -> Bool {
        guard TVRemote.isOffered(b, in: hello?.buttons) else { return false }
        press(b)
        remotePointer.onSend?("press " + b.name)
        return true
    }

    func sendRemote(_ events: [TVRemote.PadGesture.Event]) {
        for a in TVRemote.actions(events) {
            switch a {
            case .press(let b): pressRemote(b)
            case .down(let b): sendRemote(b, down: true)
            case .up(let b): sendRemote(b, down: false)
            }
        }
    }

    // MARK: Pointer hooks (window units; true: the remote took it)

    func remotePointerDown(x: Double, y: Double, time: Double = Double(viewerNanoseconds()) / 1e9) -> Bool {
        guard let g = remoteGeometry, g.rect.contains(CGPoint(x: x, y: y)) else { return false }
        let p = CGPoint(x: x, y: y)
        guard let c = g.control(at: p), let b = TVRemote.button(named: c.rawValue) else { return true }
        if c.isOnPad {
            let pos = g.padPosition(p)
            sendRemote(remotePointer.gesture.began(x: pos.x, y: pos.y, time: time, part: b))
        } else {
            remotePointer.held = c
            sendRemote(b, down: true)
        }
        return true
    }

    func remotePointerMoved(x: Double, y: Double, time: Double = Double(viewerNanoseconds()) / 1e9) -> Bool {
        if remotePointer.held != nil { return true }
        guard remotePointer.gesture.isActive, let g = remoteGeometry else { return false }
        let pos = g.padPosition(CGPoint(x: x, y: y))
        sendRemote(remotePointer.gesture.moved(x: pos.x, y: pos.y, time: time))
        return true
    }

    func remotePointerUp(x: Double, y: Double, time: Double = Double(viewerNanoseconds()) / 1e9) -> Bool {
        if let c = remotePointer.held {
            remotePointer.held = nil
            if let b = TVRemote.button(named: c.rawValue) { sendRemote(b, down: false) }
            return true
        }
        guard remotePointer.gesture.isActive else { return false }
        let pos = remoteGeometry?.padPosition(CGPoint(x: x, y: y)) ?? (x: 0.5, y: 0.5)
        sendRemote(remotePointer.gesture.ended(x: pos.x, y: pos.y, time: time))
        return true
    }

    /// Time passed (the front end's loop): a still press on the pad becomes a hold.
    func remoteIdle(now: Double) {
        guard remotePointer.gesture.isActive else { return }
        sendRemote(remotePointer.gesture.tick(time: now))
    }

    /// Focus lost: held remote buttons and keys are released.
    func remoteCancel() {
        sendRemote(remotePointer.gesture.cancelled())
        if let c = remotePointer.held, let b = TVRemote.button(named: c.rawValue) { sendRemote(b, down: false) }
        remotePointer.held = nil
        for b in remotePointer.keys.values { sendRemote(b, down: false) }
        remotePointer.keys.removeAll()
    }

    // MARK: Keys (the `key` hook)

    /// On a TV a key with a remote meaning goes out as that remote button
    /// (down on key down, up on key up); true: it did (not sent as a key).
    func remoteKey(usage: UInt16, down: Bool) -> Bool {
        if !down, let b = remotePointer.keys.removeValue(forKey: usage) {
            sendRemote(b, down: false)
            return true
        }
        guard down, isTV, let b = TVRemote.routedButton(forKeyUsage: UInt32(usage), offered: hello?.buttons) else { return false }
        if remotePointer.keys[usage] == nil {
            remotePointer.keys[usage] = b
            sendRemote(b, down: true)
        }
        return true
    }
}
