// Runs AXActions against one device the way a tester's hands would
// (docs/beta7/b7-simagent.md §4): taps, presses, swipes and keys go in as
// the viewer's touch and keyboard input (the device's HID path); the screen
// comes back as a snapshot from the UI agent. After every action the driver
// waits for the screen to settle and returns the next snapshot. The device
// side is a backend, so the engine runs (and is tested) anywhere.

import Foundation

/// One step of a one-finger touch path.
public struct AXTouchStep: Equatable, Sendable {
    public enum Phase: String, Sendable { case began, moved, ended }
    public var x: Double
    public var y: Double
    public var phase: Phase
    /// Seconds to wait before this step.
    public var delay: Double
    public init(x: Double, y: Double, phase: Phase, delay: Double = 0) {
        self.x = x
        self.y = y
        self.phase = phase
        self.delay = delay
    }
}

/// The device as the driver sees it. ycode-simd's UI host implements it on
/// the device's HID input and the UI agent's channel; tests use a fake.
public protocol AXDeviceBackend: AnyObject {
    /// The frontmost app's screen in the guest form (guest IDs, no references).
    func rawSnapshot(timeout: Double) throws -> AXSnapshot
    /// Sends a one-finger path (steps' delays included).
    func touch(_ steps: [AXTouchStep]) throws
    /// A keyboard key (HID page 7 usage).
    func key(usage: UInt16, down: Bool) throws
    func button(_ button: AXButton, down: Bool) throws
    /// An accessibility action of a guest element.
    func perform(_ action: String, guestID: String) throws
    /// Text inserted by the agent into the first responder (characters a
    /// US keyboard cannot type).
    func insertText(_ text: String) throws
    func sleep(_ seconds: Double)
    /// Seconds on a monotonic clock.
    func now() -> Double
}

extension AXDeviceBackend {
    public func sleep(_ seconds: Double) { if seconds > 0 { Thread.sleep(forTimeInterval: seconds) } }
    public func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
}

public final class AXDriver: @unchecked Sendable {
    public let backend: AXDeviceBackend
    public let references = AXReferenceTable()
    public var device: String?

    // Tunables (seconds).
    /// The least time an action waits before its snapshot.
    public var settleMinimum = 0.25
    /// The most time it waits for the screen to settle.
    public var settleMaximum = 5.0
    /// The screen has settled when its shape has not changed for this long
    /// (a bar that comes back after a transition, a list that loads).
    public var settleQuiet = 0.5
    /// How long an action waits for its element target to appear on the
    /// screen before it fails (references never wait: a stale one fails at once).
    public var autoWait = 5.0
    /// Between polls of `wait`.
    public var pollInterval = 0.25
    /// One snapshot's timeout in the guest.
    public var snapshotTimeout = 15.0
    /// Key timing (down, up), as the viewer's scripts type.
    public var keyDown = 0.03, keyUp = 0.02

    private let lock = NSLock()
    private var sequence = 0
    public private(set) var last: AXSnapshot?

    public init(backend: AXDeviceBackend, device: String? = nil) {
        self.backend = backend
        self.device = device
    }

    // MARK: Snapshots

    /// A new snapshot with references.
    public func snapshot() throws -> AXSnapshot {
        var s = try backend.rawSnapshot(timeout: snapshotTimeout)
        references.assign(&s)
        lock.lock()
        sequence += 1
        s.sequence = sequence
        lock.unlock()
        s.device = device ?? s.device
        if !s.notes.contains(AXSnapshot.scopeNote) { s.notes.append(AXSnapshot.scopeNote) }
        last = s
        return s
    }

    /// What two snapshots must share to count as the same screen.
    static func shape(_ s: AXSnapshot) -> String {
        var parts: [String] = [s.app.bundleID, String(s.app.pid), String(s.keyboardShown)]
        for root in s.elements {
            root.walk { e, d in
                parts.append("\(d)|\(e.ref?.number ?? 0)|\(e.role.rawValue)|\(e.label ?? "")|\(e.value ?? "")|\(e.frame)|\(e.onScreen)|\(e.enabled)|\(e.selected)|\(e.focused)")
            }
        }
        return parts.joined(separator: "\n")
    }

    /// Waits at least `settleMinimum`, then until two snapshots in a row
    /// are the same screen or `settleMaximum` has passed; the last one.
    public func settled(since start: Double, timings: inout [String: Double]) throws -> AXSnapshot {
        let t0 = backend.now()
        backend.sleep(max(0, settleMinimum - (t0 - start)))
        var previous = try snapshot()
        var shape = Self.shape(previous)
        var since = backend.now()
        var polls = 1
        while backend.now() - t0 < settleMaximum {
            backend.sleep(min(pollInterval, settleQuiet / 2))
            let next = try snapshot()
            polls += 1
            let nextShape = Self.shape(next)
            previous = next
            if nextShape != shape { shape = nextShape; since = backend.now(); continue }
            if backend.now() - since >= settleQuiet { break }
        }
        timings["settle", default: 0] += (backend.now() - t0) * 1000
        timings["snapshots", default: 0] += Double(polls)
        return previous
    }

    // MARK: Targets

    /// The element a query names in a fresh snapshot.
    public func resolve(_ q: AXQuery, in s: AXSnapshot) throws -> AXElement {
        if let e = q.first(in: s) { return e }
        if let r = q.ref, q.label == nil {
            throw AXDriverError("\(r) is not on the screen any more (it changed or went away); take a new snapshot")
        }
        if q.onScreenOnly ?? true, q.ref == nil {
            var off = q
            off.onScreenOnly = false
            if let e = off.first(in: s) {
                throw AXDriverError("\(describe(e)) matches \(q) but is off the screen (\(e.frame)); scroll it into view first (ui scroll-to)")
            }
        }
        throw AXDriverError("no element matches \(q) on the screen")
    }

    /// Where to touch an element: the centre of its part inside the screen.
    public static func point(of e: AXElement, screen: AXScreen) throws -> (x: Double, y: Double) {
        let visible = e.frame.clipped(to: screen.bounds)
        guard !visible.isEmpty else {
            throw AXDriverError("\(e.ref.map(\.description) ?? "the element") \(e.name.map { "\"\($0)\" " } ?? "")is off the screen (\(e.frame)); scroll it into view first")
        }
        return (visible.midX, visible.midY)
    }

    func point(_ t: AXTarget, _ s: AXSnapshot) throws -> (x: Double, y: Double, element: AXElement?) {
        switch t {
        case .point(let x, let y):
            guard s.screen.bounds.contains(x: x, y: y) else {
                throw AXDriverError("(\(x), \(y)) is outside the screen (\(AXFrame.number(s.screen.width))x\(AXFrame.number(s.screen.height)) pt)")
            }
            return (x, y, s.hitTest(x: x, y: y))
        case .element(let q):
            let e = try resolve(q, in: s)
            let p = try Self.point(of: e, screen: s.screen)
            return (p.x, p.y, e)
        }
    }

    // MARK: Input

    func tapSteps(x: Double, y: Double, hold: Double) -> [AXTouchStep] {
        [AXTouchStep(x: x, y: y, phase: .began), AXTouchStep(x: x, y: y, phase: .ended, delay: hold)]
    }

    /// A straight finger path at about 60 Hz.
    static func swipeSteps(from a: (x: Double, y: Double), to b: (x: Double, y: Double), seconds: Double) -> [AXTouchStep] {
        let n = max(2, Int((seconds * 60).rounded()))
        var steps = [AXTouchStep(x: a.x, y: a.y, phase: .began)]
        for i in 1...n {
            let t = Double(i) / Double(n)
            steps.append(AXTouchStep(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, phase: .moved, delay: seconds / Double(n)))
        }
        // A short rest at the end so the release carries no fling beyond the path's own speed.
        steps.append(AXTouchStep(x: b.x, y: b.y, phase: .ended, delay: 0.02))
        return steps
    }

    /// The finger path that scrolls content in `direction` (the content
    /// moves to show what is that way: down = the finger goes up).
    static func scrollPath(_ direction: AXDirection, around c: (x: Double, y: Double), screen: AXScreen,
                           area: AXFrame?, pages: Double) -> (from: (x: Double, y: Double), to: (x: Double, y: Double)) {
        // Inside the area and away from the screen's edges (an edge swipe is a system gesture).
        let bounds = (area ?? screen.bounds).clipped(to: AXFrame(x: screen.width * 0.08, y: screen.height * 0.15,
                                                                width: screen.width * 0.84, height: screen.height * 0.7))
        let box = bounds.isEmpty ? AXFrame(x: screen.width * 0.2, y: screen.height * 0.3, width: screen.width * 0.6, height: screen.height * 0.4) : bounds
        let cx = min(max(c.x, box.x), box.maxX), cy = min(max(c.y, box.y), box.maxY)
        let dy = min(box.height, screen.height * pages) / 2, dx = min(box.width, screen.width * pages) / 2
        switch direction {
        case .down: return ((cx, min(box.maxY, cy + dy)), (cx, max(box.y, cy - dy)))
        case .up: return ((cx, max(box.y, cy - dy)), (cx, min(box.maxY, cy + dy)))
        case .right: return ((min(box.maxX, cx + dx), cy), (max(box.x, cx - dx), cy))
        case .left: return ((max(box.x, cx - dx), cy), (min(box.maxX, cx + dx), cy))
        }
    }

    /// Types `text`: US-keyboard characters as key events, the rest through
    /// the agent.
    func typeText(_ text: String) throws {
        var pending = ""
        func flush() throws {
            if !pending.isEmpty { try backend.insertText(pending); pending = "" }
        }
        for ch in text {
            guard let (usage, shift) = AXKeys.usage(for: ch) else { pending.append(ch); continue }
            try flush()
            if shift { try backend.key(usage: AXKeys.leftShift, down: true) }
            try backend.key(usage: usage, down: true)
            backend.sleep(keyDown)
            try backend.key(usage: usage, down: false)
            if shift { try backend.key(usage: AXKeys.leftShift, down: false) }
            backend.sleep(keyUp)
        }
        try flush()
    }

    func chord(_ modifier: UInt16, _ usage: UInt16) throws {
        try backend.key(usage: modifier, down: true)
        try backend.key(usage: usage, down: true)
        backend.sleep(keyDown)
        try backend.key(usage: usage, down: false)
        try backend.key(usage: modifier, down: false)
        backend.sleep(keyUp)
    }

    // MARK: Running actions

    /// Runs one action and returns its result with the next snapshot. Errors
    /// become a failed result (the agent reads the message).
    public func run(_ action: AXAction) -> AXActionResult {
        let start = backend.now()
        var timings: [String: Double] = [:]
        var r: AXActionResult
        do {
            r = try perform(action, start: start, timings: &timings)
        } catch {
            r = AXActionResult(ok: false, message: (error as? AXDriverError)?.description ?? "\(error)", snapshot: last)
        }
        r.milliseconds = (backend.now() - start) * 1000
        r.timings = timings
        return r
    }

    private func fresh(_ timings: inout [String: Double]) throws -> AXSnapshot {
        let t = backend.now()
        let s = try snapshot()
        timings["resolve", default: 0] += (backend.now() - t) * 1000
        return s
    }

    /// A fresh snapshot and the target's point in it, waiting up to
    /// `autoWait` for an element target (not a reference) to appear.
    private func located(_ t: AXTarget, _ timings: inout [String: Double]) throws -> (AXSnapshot, (x: Double, y: Double, element: AXElement?)) {
        let t0 = backend.now()
        while true {
            let s = try fresh(&timings)
            do {
                return (s, try point(t, s))
            } catch let e as AXDriverError {
                guard case .element(let q) = t, q.ref == nil, backend.now() - t0 < autoWait else { throw e }
                backend.sleep(pollInterval)
            }
        }
    }

    private func input(_ timings: inout [String: Double], _ body: () throws -> Void) throws -> Double {
        let t = backend.now()
        try body()
        let end = backend.now()
        timings["input", default: 0] += (end - t) * 1000
        return end
    }

    private func describe(_ e: AXElement?) -> String {
        guard let e else { return "" }
        return (e.ref.map { "\($0) " } ?? "") + e.role.rawValue + (e.name.map { " \"\($0)\"" } ?? "")
    }

    func perform(_ action: AXAction, start: Double, timings: inout [String: Double]) throws -> AXActionResult {
        switch action {
        case .snapshot:
            let s = try fresh(&timings)
            return AXActionResult(ok: true, message: "\(s.elementCount) elements", snapshot: s)

        case .tap(let target, let count):
            let (_, p) = try located(target, &timings)
            let end = try input(&timings) {
                for i in 0..<max(1, count) {
                    if i > 0 { backend.sleep(0.08) }
                    try backend.touch(tapSteps(x: p.x, y: p.y, hold: 0.06))
                }
            }
            let after = try settled(since: end, timings: &timings)
            let what = p.element.map(describe) ?? "nothing"
            return AXActionResult(ok: true, message: "\(count > 1 ? "\(count)× tapped" : "tapped") \(what) at (\(AXFrame.number(p.x)), \(AXFrame.number(p.y)))",
                                  element: p.element, snapshot: after)

        case .longPress(let target, let seconds):
            let (_, p) = try located(target, &timings)
            let end = try input(&timings) { try backend.touch(tapSteps(x: p.x, y: p.y, hold: max(0.1, seconds))) }
            let after = try settled(since: end, timings: &timings)
            return AXActionResult(ok: true, message: "pressed \(describe(p.element)) for \(seconds) s", element: p.element, snapshot: after)

        case .type(let text, let into, let replace, let submit):
            var element: AXElement?
            var end = backend.now()
            if let into {
                let (_, p) = try located(into, &timings)
                element = p.element
                if !(p.element?.focused ?? false) {
                    end = try input(&timings) { try backend.touch(tapSteps(x: p.x, y: p.y, hold: 0.06)) }
                    // The field takes focus and the keyboard comes up.
                    let focused = try settled(since: end, timings: &timings)
                    if let ref = p.element?.ref, let now = focused.element(ref), !now.focused, focused.focused == nil {
                        throw AXDriverError("\(describe(p.element)) did not take keyboard focus after a tap")
                    }
                }
            } else if let s = last ?? (try? fresh(&timings)), s.focused == nil {
                throw AXDriverError("no element has keyboard focus: name the field to type into")
            }
            end = try input(&timings) {
                if replace { try chord(AXKeys.leftGUI, AXKeys.usage(for: "a")!.usage) }
                if replace && text.isEmpty { try backend.key(usage: AXKeys.deleteBackspace, down: true); try backend.key(usage: AXKeys.deleteBackspace, down: false) }
                try typeText(text)
                if submit {
                    try backend.key(usage: AXKeys.returnKey, down: true)
                    backend.sleep(keyDown)
                    try backend.key(usage: AXKeys.returnKey, down: false)
                }
            }
            let after = try settled(since: end, timings: &timings)
            let field = element?.ref.flatMap { after.element($0) } ?? after.focused.flatMap { after.element($0) }
            return AXActionResult(ok: true, message: "typed \(AXText.quoted(text))\(submit ? " and Return" : "")\(element.map { " into " + describe($0) } ?? "")",
                                  element: field?.leaf ?? element, snapshot: after)

        case .swipe(let from, let to, let seconds):
            let s = try fresh(&timings)
            let a = try point(from, s), b = try point(to, s)
            let end = try input(&timings) { try backend.touch(Self.swipeSteps(from: (a.x, a.y), to: (b.x, b.y), seconds: max(0.05, seconds))) }
            let after = try settled(since: end, timings: &timings)
            return AXActionResult(ok: true, message: "swiped from (\(AXFrame.number(a.x)), \(AXFrame.number(a.y))) to (\(AXFrame.number(b.x)), \(AXFrame.number(b.y)))",
                                  element: a.element, snapshot: after)

        case .scroll(let direction, let inside, let pages):
            let s = try fresh(&timings)
            let (_, after, element) = try scroll(direction, inside: inside, pages: pages, s, &timings)
            return AXActionResult(ok: true, message: "scrolled \(direction.rawValue)\(element.map { " in " + describe($0) } ?? "")", element: element, snapshot: after)

        case .scrollTo(let query, let direction, let maxSwipes):
            var s = try fresh(&timings)
            for swipe in 0...max(0, maxSwipes) {
                // Read fresh after every swipe: its settled screen can be
                // from before the content came to rest.
                if swipe > 0 { s = try fresh(&timings) }
                if let e = query.first(in: s), !e.frame.clipped(to: s.screen.bounds).isEmpty,
                   e.frame.clipped(to: s.screen.bounds).height >= min(e.frame.height, 20) {
                    return AXActionResult(ok: true, message: "\(describe(e)) is on screen after \(swipe) swipe\(swipe == 1 ? "" : "s")", element: e, snapshot: s)
                }
                guard swipe < maxSwipes else { break }
                // The end: this swipe left the screen as it was just before
                // it, looked at once more after a quiet period (its content
                // may not have moved yet when the first look settled).
                let before = Self.shape(s)
                let r = try scroll(direction, inside: nil, pages: 0.6, s, &timings)
                if Self.shape(r.after) == before {
                    let again = try settled(since: backend.now(), timings: &timings)
                    if Self.shape(again) == before {
                        throw AXDriverError("reached the end scrolling \(direction.rawValue) without finding \(query)")
                    }
                }
            }
            throw AXDriverError("\(query) is not on screen after \(maxSwipes) swipes \(direction.rawValue)")

        case .press(let button, let seconds):
            let end = try input(&timings) {
                try backend.button(button, down: true)
                backend.sleep(max(0.05, seconds))
                try backend.button(button, down: false)
            }
            let after = try settled(since: end, timings: &timings)
            return AXActionResult(ok: true, message: "pressed \(button.rawValue)", snapshot: after)

        case .perform(let name, let q):
            let s = try fresh(&timings)
            let e = try resolve(q, in: s)
            guard let id = e.guestID else { throw AXDriverError("\(describe(e)) cannot be reached for actions") }
            let known = e.actions.contains(name) || name == "activate"
            guard known else {
                throw AXDriverError("\(describe(e)) has no action \(name) (it has: \(e.actions.isEmpty ? "none" : e.actions.joined(separator: ", ")))")
            }
            let end = try input(&timings) { try backend.perform(name, guestID: id) }
            let after = try settled(since: end, timings: &timings)
            return AXActionResult(ok: true, message: "\(name) on \(describe(e))", element: e, snapshot: after)

        case .wait(let condition, let timeout):
            let t0 = backend.now()
            var s = try fresh(&timings)
            var verdict = condition.evaluate(s)
            while !verdict.ok && backend.now() - t0 < timeout {
                backend.sleep(pollInterval)
                s = try snapshot()
                timings["snapshots", default: 0] += 1
                verdict = condition.evaluate(s)
            }
            let waited = backend.now() - t0
            timings["wait"] = waited * 1000
            let picked = condition.query.first(in: s)
            return AXActionResult(ok: verdict.ok,
                                  message: verdict.ok ? "\(condition) after \(String(format: "%.1f", waited)) s"
                                                      : "timed out after \(String(format: "%.1f", timeout)) s waiting until \(condition): \(verdict.detail)",
                                  element: picked, snapshot: s)

        case .expect(let condition):
            let s = try fresh(&timings)
            let verdict = condition.evaluate(s)
            return AXActionResult(ok: verdict.ok, message: verdict.ok ? "ok: \(condition)" : "expectation failed: \(condition): \(verdict.detail)",
                                  element: condition.query.first(in: s), snapshot: s)
        }
    }

    private func scroll(_ direction: AXDirection, inside: AXTarget?, pages: Double, _ s: AXSnapshot,
                        _ timings: inout [String: Double]) throws -> (before: AXSnapshot, after: AXSnapshot, element: AXElement?) {
        var c = (x: s.screen.width / 2, y: s.screen.height / 2)
        var element: AXElement?
        var area: AXFrame?
        if let inside {
            let p = try point(inside, s)
            c = (p.x, p.y)
            element = p.element
            area = p.element?.frame
        }
        let path = Self.scrollPath(direction, around: c, screen: s.screen, area: area, pages: max(0.1, pages))
        // A slow, held drag: content follows the finger and stops where it ends.
        let end = try input(&timings) { try backend.touch(Self.swipeSteps(from: path.from, to: path.to, seconds: 0.5)) }
        let after = try settled(since: end, timings: &timings)
        return (s, after, element)
    }
}

/// Keyboard usages for typing (USB HID Usage Tables §10, page 7), US layout.
public enum AXKeys {
    public static let leftShift: UInt16 = 0xE1
    public static let leftGUI: UInt16 = 0xE3
    public static let returnKey: UInt16 = 0x28
    public static let deleteBackspace: UInt16 = 0x2A

    /// A character → (usage, shift), or nil when a US keyboard has no key for it.
    public static func usage(for ch: Character) -> (usage: UInt16, shift: Bool)? {
        guard let a = ch.asciiValue else { return nil }
        switch a {
        case 0x61...0x7A: return (UInt16(a - 0x61) + 0x04, false)
        case 0x41...0x5A: return (UInt16(a - 0x41) + 0x04, true)
        case 0x31...0x39: return (UInt16(a - 0x31) + 0x1E, false)
        case 0x30: return (0x27, false)
        default: break
        }
        let plain: [Character: UInt16] = [
            "\n": 0x28, "\t": 0x2B, " ": 0x2C, "-": 0x2D, "=": 0x2E, "[": 0x2F, "]": 0x30, "\\": 0x31,
            ";": 0x33, "'": 0x34, "`": 0x35, ",": 0x36, ".": 0x37, "/": 0x38,
        ]
        if let u = plain[ch] { return (u, false) }
        let shifted: [Character: UInt16] = [
            "!": 0x1E, "@": 0x1F, "#": 0x20, "$": 0x21, "%": 0x22, "^": 0x23, "&": 0x24, "*": 0x25, "(": 0x26, ")": 0x27,
            "_": 0x2D, "+": 0x2E, "{": 0x2F, "}": 0x30, "|": 0x31, ":": 0x33, "\"": 0x34, "~": 0x35, "<": 0x36,
            ">": 0x37, "?": 0x38,
        ]
        if let u = shifted[ch] { return (u, true) }
        return nil
    }
}
