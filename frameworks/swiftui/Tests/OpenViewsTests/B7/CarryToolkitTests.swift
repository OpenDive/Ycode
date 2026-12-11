import Foundation
import OVPlatform
import Testing
#if OPENVIEWS_RENAMED
@testable import OpenViewsCore
@testable import OpenViews
#else
@testable import SwiftUICore
@testable import SwiftUI
#endif

// Beta 7 toolkit requests from B7-CARRY: a settable title-bar band
// (`WindowControls.titleBarHeight`: the window buttons' centre and the drag
// area follow it), and P-078 on Linux (frames and the touchpad momentum's
// steps follow the window's refresh rate).

/// Reads the window's controls from the environment.
@MainActor
final class B7ControlsProbe {
    var controls: WindowControls?
}

struct B7ControlsView: View {
    let probe: B7ControlsProbe
    @Environment(\.windowControls) private var controls

    var body: some View {
        let _ = { probe.controls = controls }()
        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
@Suite("Beta 7: window band and refresh rate")
struct CarryToolkitTests {
    @Test func theTitleBandHeightIsSettableAndTheButtonsAndDragAreaFollow() throws {
        let probe = B7ControlsProbe()
        let h = DecoratedHarness { B7ControlsView(probe: probe) }
        let controls = try #require(probe.controls)
        #expect(controls.titleBarHeight == 52)
        func closeMidY() throws -> CGFloat { try #require(h.button("Close")).frame.midY }
        let y0 = try closeMidY()
        #expect(abs(y0 - 26) < 0.01)
        #expect(h.platform.hitRegion(at: CGPoint(x: 600, y: 45)) == .draggable)

        // The toolbar hidden: a 32-point band (B7-CARRY's measured value).
        controls.titleBarHeight = 32
        h.run(until: 1.0)
        #expect(controls.titleBarHeight == 32)
        let y1 = try closeMidY()
        #expect(abs(y1 - 16) < 0.01, "close at \(y1)")
        #expect(h.platform.hitRegion(at: CGPoint(x: 600, y: 20)) == .draggable)
        #expect(h.platform.hitRegion(at: CGPoint(x: 600, y: 45)) == .normal)

        // Shown again: 52.
        controls.titleBarHeight = 52
        h.run(until: 1.5)
        let y2 = try closeMidY()
        #expect(abs(y2 - 26) < 0.01)
        #expect(h.platform.hitRegion(at: CGPoint(x: 600, y: 45)) == .draggable)
        // Nonsense stays usable.
        controls.titleBarHeight = 4
        #expect(controls.titleBarHeight == 20)
    }

    /// The momentum steps of a flick on a window whose display refreshes
    /// at `rate` Hz.
    func momentumIntervals(rate: Double) -> [Double] {
        let log = ScrollLog()
        let h = Harness(size: CGSize(width: 400, height: 300), refreshRate: rate) {
            Color.blue.frame(width: 400, height: 300)
                .textSurfaceScroll(events: { e in log.events.append(e); return true })
        }
        // The council's flick: 8 precise events of 40 points 8.3 ms apart.
        for i in 0..<8 {
            let t = 1 + Double(i) * 0.0083
            h.backend.post(.scroll(ScrollEvent(window: h.windowID, location: CGPoint(x: 100, y: 100),
                                               delta: CGSize(width: 0, height: 40), isPrecise: true, timestamp: t)), at: t)
        }
        h.run(until: 4)
        let times = log.events.filter { $0.momentumPhase == .changed }.map(\.timestamp)
        return zip(times.dropFirst(), times).map { $0 - $1 }
    }

    @Test func momentumStepsFollowTheRefreshRate() {
        var counts: [Double: Int] = [:]
        for rate in [60.0, 120.0] {
            let gaps = momentumIntervals(rate: rate).sorted()
            counts[rate] = gaps.count
            #expect(gaps.count >= 30, "\(rate) Hz: \(gaps.count) steps")
            guard !gaps.isEmpty else { continue }
            let median = gaps[gaps.count / 2]
            #expect(abs(median - 1 / rate) < 0.0015, "\(rate) Hz: median step \(median)")
        }
        // The same coast in twice the steps at 120 Hz.
        if let a = counts[60], let b = counts[120] { #expect(Double(b) > 1.6 * Double(a), "\(a) → \(b)") }
    }
}
