import AppKit
import CYcodeTestOffscreen
import Darwin
import Foundation
import Testing

private let onScreenRunStress = ProcessInfo.processInfo.environment["YCODE_TESTS_ON_SCREEN"] == "1"

/// The offscreen guard under load (README "Nothing on screen"). The checks
/// in `OffscreenGuardTests` pass on a quiet machine; these run them while
/// busy loops (started here, stopped by their exact PIDs) keep every core
/// busy, with windows of every kind ordered in back to back: plain and
/// deferred windows by each ordering call, sheets, child windows and
/// popovers. A watcher thread samples the window server the whole time, so
/// a window that is on a display (or opaque) for only one frame is caught.
@MainActor
@Suite(.serialized, .disabled(if: onScreenRunStress, "YCODE_TESTS_ON_SCREEN=1 shows windows on purpose"))
struct OffscreenGuardStressTests {
    /// Busy loops, one per core up to 12: `/bin/sh` spinning, so they need
    /// nothing but the shell. Stopped by exact PID.
    final class Load {
        private(set) var pids: [pid_t] = []

        init(_ count: Int) {
            for _ in 0..<count {
                var pid: pid_t = 0
                let args = ["/bin/sh", "-c", "while :; do :; done"]
                var argv: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
                defer { argv.forEach { free($0) } }
                if posix_spawn(&pid, "/bin/sh", nil, nil, &argv, environ) == 0 { pids.append(pid) }
            }
        }

        func stop() {
            for pid in pids {
                kill(pid, SIGKILL)
                var status: Int32 = 0
                waitpid(pid, &status, 0)
            }
            pids = []
        }

        deinit { stop() }
    }

    /// Samples the window server on its own thread until stopped: every
    /// window of this process on a display, how long each stayed there at
    /// most, and every window of this process the server shows opaque (each
    /// such line once).
    final class Watcher: @unchecked Sendable {
        private let lock = NSLock()
        private var running = true
        private var onDisplays: [String] = []
        private var opaque: Set<String> = []
        private var samples = 0
        private var since: [Int: Date] = [:]
        private var longest: [Int: TimeInterval] = [:]
        private var finished = false
        private let numbers: @Sendable () -> [Int: String]

        init(watching numbers: @escaping @Sendable () -> [Int: String]) {
            self.numbers = numbers
            Thread.detachNewThread { [self] in run() }
        }

        private func run() {
            while lock.withLock({ running }) {
                let on = YcodeOffscreenWindowsOnDisplays()
                let seen = Self.opaqueWindows(of: numbers())
                let now = Date()
                let numbersOn = Set(on.compactMap { Int($0.split(separator: " ")[1]) })
                lock.withLock {
                    onDisplays += on
                    opaque.formUnion(seen)
                    samples += 1
                    for n in numbersOn where since[n] == nil { since[n] = now }
                    for (n, start) in since {
                        longest[n] = max(longest[n] ?? 0, now.timeIntervalSince(start))
                        if !numbersOn.contains(n) { since[n] = nil }
                    }
                }
                usleep(2000)
            }
            lock.withLock { finished = true }
        }

        /// Windows in `numbers` that the window server lists on screen with
        /// an alpha above zero.
        static func opaqueWindows(of numbers: [Int: String]) -> Set<String> {
            guard !numbers.isEmpty,
                  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
            var out: Set<String> = []
            for info in list {
                guard let n = info[kCGWindowNumber as String] as? Int, let kind = numbers[n],
                      let alpha = info[kCGWindowAlpha as String] as? Double, alpha > 0 else { continue }
                out.insert("\(kind) (window \(n)) alpha \(alpha == 1 ? "1" : "below 1")")
            }
            return out
        }

        func stop() -> (onDisplays: [String], opaque: Set<String>, samples: Int, longest: [Int: TimeInterval]) {
            lock.withLock { running = false }
            while !lock.withLock({ finished }) { usleep(1000) }
            return lock.withLock { (onDisplays, opaque, samples, longest) }
        }
    }

    func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    func window(_ frame: NSRect, deferred: Bool, style: NSWindow.StyleMask = [.titled, .closable, .resizable]) -> NSWindow {
        let w = NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: deferred)
        w.isReleasedWhenClosed = false
        w.isExcludedFromWindowsMenu = true
        return w
    }

    /// One round: a window ordered in by each call (alternately deferred),
    /// a sheet on it, a child window, a panel and a popover, all at frames
    /// on the main display were it not for the guard; then all ordered out.
    func round(_ i: Int, made: inout [Int: String]) {
        let hows = ["makeKeyAndOrderFront", "orderFront", "orderFrontRegardless", "orderBack", "orderWindow", "isVisible", "showWindow"]
        var windows: [NSWindow] = []
        for (k, how) in hows.enumerated() {
            let w = window(NSRect(x: 40 + 20 * k, y: 40, width: 1400, height: 880), deferred: (i + k) % 2 == 1)
            switch how {
            case "makeKeyAndOrderFront": w.makeKeyAndOrderFront(nil)
            case "orderFront": w.orderFront(nil)
            case "orderFrontRegardless": w.orderFrontRegardless()
            case "orderBack": w.orderBack(nil)
            case "orderWindow": w.order(.above, relativeTo: 0)
            case "isVisible": w.setIsVisible(true)
            default: NSWindowController(window: w).showWindow(nil)
            }
            windows.append(w)
        }
        let parent = windows[0]
        let sheet = window(NSRect(x: 0, y: 0, width: 480, height: 300), deferred: true, style: [.titled])
        parent.beginSheet(sheet, completionHandler: nil)
        let child = window(NSRect(x: 100, y: 100, width: 300, height: 60), deferred: true, style: [.borderless])
        parent.addChildWindow(child, ordered: .above)
        let panel = NSPanel(contentRect: NSRect(x: 200, y: 200, width: 340, height: 280), styleMask: [.titled, .utilityWindow],
                            backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.orderFront(nil)
        let popover = NSPopover()
        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 120))
        popover.contentViewController = content
        popover.animates = true
        popover.show(relativeTo: NSRect(x: 20, y: 20, width: 20, height: 20), of: parent.contentView!, preferredEdge: .maxY)
        pump(0.05)
        for (k, w) in windows.enumerated() { made[w.windowNumber] = "\(hows[k])\((i + k) % 2 == 1 ? " deferred" : "")" }
        made[sheet.windowNumber] = "sheet"
        made[child.windowNumber] = "child window"
        made[panel.windowNumber] = "panel"
        if let pw = content.view.window { made[pw.windowNumber] = "popover" }
        popover.close()
        parent.endSheet(sheet)
        parent.removeChildWindow(child)
        child.orderOut(nil)
        panel.orderOut(nil)
        for w in windows { w.orderOut(nil) }
    }

    /// Windows of every kind ordered in back to back while every core is
    /// busy: none is ever on a display, none is ever opaque on the window
    /// server, and the guard's sentinel notes nothing.
    @Test func everyKindOfWindowStaysOffAndTransparentUnderLoad() throws {
        try #require(YcodeOffscreenIsActive(), "the guard is not installed: no window is made")
        _ = NSApplication.shared
        let violationsBefore = YcodeOffscreenViolations().count
        let load = Load(min(12, max(4, ProcessInfo.processInfo.activeProcessorCount)))
        defer { load.stop() }
        #expect(!load.pids.isEmpty)
        let made = StressBox<[Int: String]>([:])
        let watcher = Watcher { made.withLock { $0 } }
        let end = Date().addingTimeInterval(5)
        var rounds = 0
        while Date() < end {
            var these: [Int: String] = [:]
            round(rounds, made: &these)
            made.withLock { $0.merge(these) { _, new in new } }
            rounds += 1
        }
        pump(0.3)
        let seen = watcher.stop()
        load.stop()
        #expect(rounds >= 3 && seen.samples > 20, "\(rounds) rounds, \(seen.samples) samples")
        #expect(seen.onDisplays.isEmpty, "\(Set(seen.onDisplays).sorted())")
        #expect(seen.opaque.isEmpty, "\(seen.opaque.sorted())")
        #expect(YcodeOffscreenViolations().count == violationsBefore, "\(YcodeOffscreenViolations().dropFirst(violationsBefore))")
    }
}

extension OffscreenGuardStressTests {
    /// What made full runs fail (B7-GUARD): the main display dropped out for
    /// a second and came back, and the window server put every window that
    /// was off all displays at the main display's top left, without telling
    /// AppKit. Here the window server moves windows the same way
    /// (`YcodeOffscreenMoveOnWindowServerForTesting`) while every core is
    /// busy and the main thread is held for 1.5 s, as a test doing
    /// synchronous work holds it: each window is off the displays again
    /// within a few of the sentinel's 100 ms ticks, and off for good.
    @Test func windowsTheWindowServerMovesAreMovedBackWhileTheMainThreadIsBusy() throws {
        try #require(YcodeOffscreenIsActive(), "the guard is not installed: no window is made")
        _ = NSApplication.shared
        let load = Load(min(12, max(4, ProcessInfo.processInfo.activeProcessorCount)))
        defer { load.stop() }
        var windows: [NSWindow] = []
        defer { windows.forEach { $0.orderOut(nil) } }
        for i in 0..<6 {
            let w = window(NSRect(x: 40, y: 40, width: 1400, height: 880), deferred: i % 2 == 1)
            if i % 2 == 0 { w.orderFront(nil) } else { w.orderBack(nil) }
            windows.append(w)
        }
        pump(0.3)
        let numbers = Dictionary(uniqueKeysWithValues: windows.enumerated().map { ($1.windowNumber, "window \($0)") })
        let watcher = Watcher { numbers }
        let parked = windows.map(\.frame)
        for (i, w) in windows.enumerated() {
            try #require(YcodeOffscreenMoveOnWindowServerForTesting(w, NSPoint(x: 0, y: 30 * i)),
                         "the window server's move call is not available")
        }
        let held = Date().addingTimeInterval(1.5)
        while Date() < held {}
        let stillOnWhileHeld = YcodeOffscreenWindowsOnDisplays()
        pump(0.5)
        let seen = watcher.stop()
        load.stop()
        #expect(stillOnWhileHeld.isEmpty, "on a display while the main thread was held: \(stillOnWhileHeld)")
        #expect(YcodeOffscreenWindowsOnDisplays().isEmpty, "\(YcodeOffscreenWindowsOnDisplays())")
        let worst = seen.longest.values.max() ?? 0
        #expect(worst < 0.6, "a window stayed on a display \(worst) s: \(seen.longest)")
        #expect(windows.map(\.frame) == parked, "AppKit's frames are kept")
        #expect(seen.opaque.isEmpty, "\(seen.opaque.sorted())")
    }
}

/// A value behind a lock, shared with the watcher thread.
private final class StressBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&value) } }
}
