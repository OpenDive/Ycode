// An Apple TV in the Linux IDE's Device Hub (b7-tvos; docs/beta7/b7-tvos.md
// §2.2): the capsules' remote buttons, the on-screen remote's pressed state
// for the canvas (the session's pointer hooks press its buttons), and keys
// with a remote meaning sent as the remote's buttons (other keys are typed).

import Foundation
import YcodeDeviceModel
import YcodeDisplayStream
import YcodeRemoteViewer

extension DeviceHubScreen {
    /// Follows the session's pressed remote control (the canvas redraws on a change).
    func syncRemote() {
        let p = session.remotePressed
        if remotePressed != p { remotePressed = p }
    }

    /// A key of the canvas on a TV, down or up (`KeyPress`'s key or its
    /// text): the arrows, Return, Escape and Space are the remote's
    /// (the session's key hook); other keys are typed as HID usages.
    public func tvKey(usage: UInt16?, character: Character?, down: Bool) {
        if let usage {
            session.key(usage: usage, down: down)
        } else if let ch = character, let k = HIDKeys.usage(for: ch) {
            if k.shift, down { session.key(usage: 0xE1, down: true) }
            session.key(usage: k.usage, down: down)
            if k.shift, !down { session.key(usage: 0xE1, down: false) }
        }
        syncRemote()
    }

    /// The HID usage of a named key (arrows, Return, Escape, Space, Tab,
    /// Delete); nil: a character key (typed by its text).
    public static func usage(namedKey ch: Character) -> UInt16? {
        switch ch {
        case "\u{F700}": 0x52
        case "\u{F701}": 0x51
        case "\u{F702}": 0x50
        case "\u{F703}": 0x4F
        case "\r": 0x28
        case "\u{1B}": 0x29
        case " ": 0x2C
        case "\t": 0x2B
        case "\u{8}": 0x2A
        default: nil
        }
    }
}

extension DeviceHubShellModel {
    /// An Apple TV's commands in the hub: Show / Hide Remote (any state),
    /// and the capsules' remote buttons on a live TV (a banner when the
    /// server does not take one). False: the usual path.
    func performTV(_ c: DeviceCommand) -> Bool {
        if c == .toggleRemote {
            showsRemote.toggle()
            for s in screens.values {
                s.session.showsRemote = showsRemote
                s.pump()
            }
            return true
        }
        guard let control = c.remoteControl, let d = selected, let s = screens[d.id], s.isLive,
              let b = TVRemote.button(named: control.rawValue) else { return false }
        if !s.session.pressRemote(b) { showBanner("This device doesn\u{2019}t take \(TVRemote.label(of: b)).", seconds: 3) }
        return true
    }

    /// The selected device is an Apple TV.
    public var selectedIsTV: Bool { selected?.spec.family == .tv }
}
