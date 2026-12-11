// The Apple TV remote on the display stream (b7-tvos; docs/beta7/b7-tvos.md).
//
// A TV has no touch screen: everything reaches it as the remote's presses.
// The wire carries the remote's buttons by meaning (DisplayButton 7–14, plus
// the volume buttons 3 and 4); the host turns each into a HID usage pair
// here and sends it from the guest HID bundle's keyboard service (pairs on
// the keyboard page, 7) or its buttons service (every other page;
// hid-input.md §5.4, §5.5, §7). Viewers map the Mac's or the PC's keys and
// the on-screen remote's touch surface to the same buttons, so one table
// decides what the guest sees.
//
// **Ycode decisions** (black-box runs of Ycode's own simulator, recorded in
// docs/beta7/b7-tvos.md): the remote's navigation and Select are the
// keyboard keys device-hub.md §4.5 names for a TV (arrows move focus,
// Return selects, Escape goes back); TV/Home and Play/Pause are consumer
// usages (hid-input.md §5.5: Home 0x40, Play/Pause 0xCD). A swipe on the
// touch surface becomes arrow presses, one per quarter of the surface
// travelled along the dominant axis; a short touch that hardly moves is a
// Select. `YCODE_TV_REMOTE_MAP` (host only; `name=page/usage,…`, hex or
// decimal) replaces single entries for experiments.

import Foundation

public enum TVRemote {
    /// The wire name of a remote button (the hello's `buttons`).
    public static func name(of button: DisplayButton) -> String {
        switch button {
        case .menu: "menu"
        case .tv: "tv"
        case .playPause: "playPause"
        case .select: "select"
        case .up: "up"
        case .down: "down"
        case .left: "left"
        case .right: "right"
        case .home: "home"
        case .lock: "lock"
        case .volumeUp: "volumeUp"
        case .volumeDown: "volumeDown"
        case .side: "side"
        case .action: "action"
        }
    }

    /// The button a hello name stands for.
    public static func button(named name: String) -> DisplayButton? {
        DisplayButton.allCases.first { $0.name == name }
    }

    /// Keyboard page (USB HID Usage Tables, page 7).
    public static let keyboardPage: UInt32 = 7
    public static let returnKey: UInt32 = 0x28
    public static let escapeKey: UInt32 = 0x29
    public static let spaceKey: UInt32 = 0x2C
    public static let rightArrow: UInt32 = 0x4F
    public static let leftArrow: UInt32 = 0x50
    public static let downArrow: UInt32 = 0x51
    public static let upArrow: UInt32 = 0x52
    public static let keypadEnter: UInt32 = 0x58

    /// The default pairs (Ycode decisions above).
    public static let defaultTable: [DisplayButton: HIDUsagePair] = [
        .up: HIDUsagePair(page: keyboardPage, usage: upArrow),
        .down: HIDUsagePair(page: keyboardPage, usage: downArrow),
        .left: HIDUsagePair(page: keyboardPage, usage: leftArrow),
        .right: HIDUsagePair(page: keyboardPage, usage: rightArrow),
        .select: HIDUsagePair(page: keyboardPage, usage: returnKey),
        .menu: HIDUsagePair(page: keyboardPage, usage: escapeKey),
        .tv: DeviceButtonTable.home,
        .playPause: HIDUsagePair(page: 0x0C, usage: 0xCD),
        .volumeUp: DeviceButtonTable.volumeUp,
        .volumeDown: DeviceButtonTable.volumeDown,
    ]

    /// The table in use: the defaults with `YCODE_TV_REMOTE_MAP`'s entries.
    public static let table: [DisplayButton: HIDUsagePair] =
        overridden(defaultTable, by: ProcessInfo.processInfo.environment["YCODE_TV_REMOTE_MAP"])

    /// `name=page/usage` entries, comma-separated; malformed entries are skipped.
    public static func overridden(_ base: [DisplayButton: HIDUsagePair], by text: String?) -> [DisplayButton: HIDUsagePair] {
        guard let text, !text.isEmpty else { return base }
        var t = base
        for entry in text.split(separator: ",") {
            let kv = entry.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2, let b = button(named: kv[0]) else { continue }
            let pu = kv[1].split(separator: "/").map(String.init)
            guard pu.count == 2, let page = number(pu[0]), let usage = number(pu[1]) else { continue }
            t[b] = HIDUsagePair(page: page, usage: usage)
        }
        return t
    }

    static func number(_ s: String) -> UInt32? {
        let t = s.lowercased()
        return t.hasPrefix("0x") ? UInt32(t.dropFirst(2), radix: 16) : UInt32(t)
    }

    /// The pair a remote button sends, or nil (not a remote button).
    public static func usage(of button: DisplayButton) -> HIDUsagePair? { table[button] }

    /// Whether the pair goes out from the keyboard service (kind 2) rather
    /// than the buttons service (kind 3).
    public static func isKeyboard(_ pair: HIDUsagePair) -> Bool { pair.page == keyboardPage }

    /// The remote button a keyboard key stands for on a TV (device-hub.md
    /// §4.5: arrows move focus, Return selects, Escape goes back; Space is
    /// Play/Pause, a Ycode decision), or nil: the key is typed as a key.
    public static func button(forKeyUsage usage: UInt32) -> DisplayButton? {
        switch usage {
        case upArrow: .up
        case downArrow: .down
        case leftArrow: .left
        case rightArrow: .right
        case returnKey, keypadEnter: .select
        case escapeKey: .menu
        case spaceKey: .playPause
        default: nil
        }
    }

    /// The buttons a remote's on-screen drawing shows, in its order
    /// (top to bottom): the touch surface (select and the four directions),
    /// Back (menu), TV, Play/Pause, Volume up and down.
    public static let onScreenButtons: [DisplayButton] = [.select, .up, .down, .left, .right, .menu, .tv, .playPause,
                                                          .volumeUp, .volumeDown]

    /// A human label for a remote button (tooltips, menus, accessibility).
    public static func label(of button: DisplayButton) -> String {
        switch button {
        case .menu: "Back"
        case .tv: "TV"
        case .playPause: "Play/Pause"
        case .select: "Select"
        case .up: "Up"
        case .down: "Down"
        case .left: "Left"
        case .right: "Right"
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        case .home: "Home"
        case .lock: "Lock"
        case .side: "Side Button"
        case .action: "Action Button"
        }
    }
}

// MARK: - The touch surface

extension TVRemote {
    /// Turns one finger on the remote's touch surface into presses: a swipe
    /// sends an arrow each time the finger has travelled `step` (a fraction
    /// of the surface's width) along its dominant axis; a touch that ends
    /// within `tapSlop` of where it began, before `tapTime`, is a Select.
    /// Positions are normalized (0…1, origin top left); times in seconds.
    public struct SwipeTracker: Sendable {
        public var step = 0.25
        public var tapSlop = 0.06
        public var tapTime = 0.35
        private var start: (x: Double, y: Double, t: Double)?
        private var anchor: (x: Double, y: Double) = (0, 0)
        private var travelled = false

        public init() {}

        /// A finger touched down.
        public mutating func began(x: Double, y: Double, time: Double) {
            start = (x, y, time)
            anchor = (x, y)
            travelled = false
        }

        /// The finger moved: the arrows to send now, in order.
        public mutating func moved(x: Double, y: Double) -> [DisplayButton] {
            guard let s = start else { return [] }
            if hypot(x - s.x, y - s.y) > tapSlop { travelled = true }
            var out: [DisplayButton] = []
            var dx = x - anchor.x, dy = y - anchor.y
            while max(abs(dx), abs(dy)) >= step {
                if abs(dx) >= abs(dy) {
                    out.append(dx > 0 ? .right : .left)
                    anchor.x += dx > 0 ? step : -step
                } else {
                    out.append(dy > 0 ? .down : .up)
                    anchor.y += dy > 0 ? step : -step
                }
                dx = x - anchor.x
                dy = y - anchor.y
            }
            return out
        }

        /// The finger lifted: `.select` for a tap, else nothing more.
        public mutating func ended(x: Double, y: Double, time: Double) -> [DisplayButton] {
            defer { start = nil }
            guard let s = start else { return [] }
            let tap = !travelled && hypot(x - s.x, y - s.y) <= tapSlop && time - s.t <= tapTime
            return tap ? [.select] : []
        }

        /// The touch was cancelled.
        public mutating func cancelled() { start = nil }
    }
}
