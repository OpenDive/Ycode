// The on-screen remote's input (b7-tvos; docs/beta7/b7-tvos.md §2.2), shared
// by every viewer: the click pad's gesture (a click on Select or on the
// ring's top, bottom, left or right; a drag as a swipe through
// `TVRemote.SwipeTracker`; a still hold as a held button) and the rule for
// keys on a TV. The drawing and the hit testing are `TVRemoteGeometry`
// (YcodeDeviceModel); viewers send the events here as button messages,
// only for buttons the server's hello lists.

import Foundation

extension TVRemote {
    /// The button a key stands for on a TV whose hello lists `offered`:
    /// `button(forKeyUsage:)`'s, when the server takes it; nil: the key is
    /// sent as a key (typing, or an older server).
    public static func routedButton(forKeyUsage usage: UInt32, offered: [String]?) -> DisplayButton? {
        guard let b = button(forKeyUsage: usage), offered?.contains(b.name) == true else { return nil }
        return b
    }

    /// Whether the server takes this button (its hello lists it).
    public static func isOffered(_ b: DisplayButton, in offered: [String]?) -> Bool { offered?.contains(b.name) == true }

    /// One finger (the mouse) on the remote's click pad.
    ///
    /// - A press that ends where it began, before `holdDelay`, clicks the
    ///   part it began on: Select in the middle, an arrow on the ring.
    /// - A press that stays still for `holdDelay` holds that part (down at
    ///   `tick`, up when it ends): a long press.
    /// - A press that moves more than the tracker's `tapSlop` is a swipe:
    ///   each quarter of the pad travelled along the dominant axis clicks
    ///   that arrow (`SwipeTracker`).
    ///
    /// Positions are normalized over the pad's square (0…1, origin top
    /// left); times in seconds.
    public struct PadGesture: Sendable {
        public enum Event: Equatable, Sendable {
            case down(DisplayButton)
            case up(DisplayButton)
        }

        public var tracker = SwipeTracker()
        /// A still press this long holds its part.
        public var holdDelay = 0.4
        public private(set) var part: DisplayButton?
        public private(set) var isSwiping = false
        public private(set) var isHolding = false
        private var start: (x: Double, y: Double, time: Double)?

        public init() {}

        /// The press is on the pad.
        public var isActive: Bool { start != nil }

        /// What a drawing shows pressed: the held or pressed part (none while swiping).
        public var highlighted: DisplayButton? { isActive && !isSwiping ? part : nil }

        /// The mouse went down on `part` (Select or an arrow) at a position.
        public mutating func began(x: Double, y: Double, time: Double, part: DisplayButton) -> [Event] {
            self.part = part
            start = (x, y, time)
            isSwiping = false
            isHolding = false
            tracker.began(x: x, y: y, time: time)
            return []
        }

        /// The mouse moved: a swipe's arrows (each a click), once it moved.
        public mutating func moved(x: Double, y: Double, time: Double) -> [Event] {
            guard let s = start else { return [] }
            if !isHolding, !isSwiping, hypot(x - s.x, y - s.y) > tracker.tapSlop { isSwiping = true }
            let arrows = tracker.moved(x: x, y: y)
            guard isSwiping else { return [] }
            return arrows.flatMap { [Event.down($0), .up($0)] }
        }

        /// Time passed: a still press past `holdDelay` holds its part.
        public mutating func tick(time: Double) -> [Event] {
            guard let s = start, let part, !isSwiping, !isHolding, time - s.time >= holdDelay else { return [] }
            isHolding = true
            return [.down(part)]
        }

        /// The mouse went up: the held part's release, or a click of the part.
        public mutating func ended(x: Double, y: Double, time: Double) -> [Event] {
            defer { reset() }
            guard start != nil, let part else { return [] }
            _ = tracker.ended(x: x, y: y, time: time)
            if isHolding { return [.up(part)] }
            if isSwiping { return [] }
            return [.down(part), .up(part)]
        }

        /// The press was cancelled (focus lost): a held part is released.
        public mutating func cancelled() -> [Event] {
            defer { reset() }
            tracker.cancelled()
            guard isHolding, let part else { return [] }
            return [.up(part)]
        }

        private mutating func reset() {
            start = nil
            part = nil
            isSwiping = false
            isHolding = false
        }
    }

    /// What a viewer sends for gesture events: a down followed at once by
    /// the same button's up is one press (the viewers' `press`, down and up
    /// 100 ms apart, so the guest sees a real click); a lone down or up is
    /// sent as it is (a hold).
    public enum PadAction: Equatable, Sendable {
        case press(DisplayButton)
        case down(DisplayButton)
        case up(DisplayButton)
    }

    public static func actions(_ events: [PadGesture.Event]) -> [PadAction] {
        var out: [PadAction] = []
        var i = 0
        while i < events.count {
            if case .down(let b) = events[i], i + 1 < events.count, events[i + 1] == .up(b) {
                out.append(.press(b))
                i += 2
                continue
            }
            switch events[i] {
            case .down(let b): out.append(.down(b))
            case .up(let b): out.append(.up(b))
            }
            i += 1
        }
        return out
    }
}
