import Foundation
import OVPlatform
import Testing
#if OPENVIEWS_RENAMED
@testable import OpenViews
@testable import OpenViewsCore
#else
@testable import SwiftUI
@testable import SwiftUICore
#endif

// Beta 7 (a beta 6 leftover): per-run text backgrounds (`Text.runBackground`,
// OpenViews only) — filled behind a run's glyphs line by line, so a
// highlighted run inside a wrapping concatenated text breaks with it.

@MainActor
@Suite("Beta 7: text run backgrounds")
struct TextRunBackgroundTests {
    /// Rows (y) and the x extent of the pure-red pixels in the window.
    func redPixels(_ h: Harness) -> (rows: Set<Int>, minX: Int, maxX: Int) {
        guard let hw = h.backend.windows.first as? HeadlessWindow, let f = hw.lastFrame else { return ([], 0, -1) }
        var rows = Set<Int>(), minX = Int.max, maxX = -1
        for y in 0..<f.height {
            for x in 0..<f.width {
                let i = (y * f.width + x) * 4
                if f.bytes[i] > 240, f.bytes[i + 1] < 20, f.bytes[i + 2] < 20 {
                    rows.insert(y)
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
        }
        return (rows, minX, maxX)
    }

    @Test func aRunBackgroundCoversOnlyItsRun() {
        let h = Harness(size: CGSize(width: 400, height: 60), presenter: true) {
            (Text("before ") + Text("match").runBackground(Color(red: 1, green: 0, blue: 0)) + Text(" after"))
                .foregroundColor(.black)
                .fixedSize()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.white)
        }
        h.run(until: 1.0)
        let red = redPixels(h)
        #expect(!red.rows.isEmpty)
        // The band lies inside the text: after "before " and before " after".
        let ink = darkExtent(h)
        #expect(red.minX > ink.minX + 15)
        #expect(red.maxX < ink.maxX - 15)
        // It spans the line's height, not just the glyphs' ink.
        #expect(red.rows.count >= 12)
    }

    /// The x extent of dark (text) pixels.
    func darkExtent(_ h: Harness) -> (minX: Int, maxX: Int) {
        guard let hw = h.backend.windows.first as? HeadlessWindow, let f = hw.lastFrame else { return (0, -1) }
        var minX = Int.max, maxX = -1
        for y in 0..<f.height {
            for x in 0..<f.width {
                let i = (y * f.width + x) * 4
                if f.bytes[i] < 80, f.bytes[i + 1] < 80, f.bytes[i + 2] < 80 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
        }
        return (minX, maxX)
    }

    @Test func aWrappedRunKeepsItsBackgroundOnEachLine() {
        let h = Harness(size: CGSize(width: 140, height: 120), presenter: true) {
            (Text("one two ") + Text("three four five six").runBackground(Color(red: 1, green: 0, blue: 0)) + Text(" seven"))
                .foregroundColor(.black)
                .frame(width: 120, alignment: .topLeading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.white)
        }
        h.run(until: 1.0)
        // One line's band, for scale.
        let one = Harness(size: CGSize(width: 140, height: 120), presenter: true) {
            Text("three").runBackground(Color(red: 1, green: 0, blue: 0))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.white)
        }
        one.run(until: 1.0)
        let lineRows = redPixels(one).rows.count
        // The run wraps: its bands (which may touch, line to line) cover at
        // least two lines' height.
        let rows = redPixels(h).rows.count
        #expect(lineRows >= 12)
        #expect(Double(rows) >= 1.8 * Double(lineRows), "rows \(rows), one line \(lineRows)")
    }
}
