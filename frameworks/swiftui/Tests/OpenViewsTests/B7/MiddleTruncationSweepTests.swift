import Foundation
import OVPlatform
import OVRender
import OVText
import Testing
#if OPENVIEWS_RENAMED
@testable import OpenViews
@testable import OpenViewsCore
#else
@testable import SwiftUI
@testable import SwiftUICore
#endif

// Beta 7 round 3 (B7-PROJECT-LINUX): middle truncation leaves no partial
// glyph. Swept over widths, strings, sizes and scales: the ink of a
// middle-truncated text in a clipped cell ends inside the cell.

@MainActor
@Suite("Beta 7: middle truncation sweep")
struct MiddleTruncationSweepTests {
    static let strings = [
        "Library Search Paths and a long value to cut in the middle",
        "$(PROJECT_DIR)/Sources/Generated/Resources/Assets.xcassets",
        "com.example.MyApplication.WidgetExtension.Intents",
        "WWWWWWWWMMMMMMMMWWWWWWWWMMMMMMMM",
        "iiiiiillllllliiiiiilllllllfffffff",
        "AVAudioSession Tvoa Yoyo AWAY Tw Ty Vo",
    ]

    /// The rightmost dark column of a rendered window (-1: no ink).
    static func inkMaxX(_ h: Harness) -> Int {
        guard let hw = h.backend.windows.first as? HeadlessWindow, let f = hw.lastFrame else { return -2 }
        var maxX = -1
        for y in 0..<f.height {
            for x in stride(from: f.width - 1, through: 0, by: -1) where x > maxX {
                let i = (y * f.width + x) * 4
                if f.bytes[i] < 200, f.bytes[i + 1] < 200, f.bytes[i + 2] < 200 {
                    maxX = x
                    break
                }
            }
        }
        return maxX
    }

    func sweep(scale: Double, size: CGFloat) -> [String] {
        var bad: [String] = []
        for s in Self.strings {
            for width in stride(from: 40, through: 220, by: 7) {
                let h = Harness(size: CGSize(width: 300, height: 40), scale: scale, presenter: true) {
                    HStack(spacing: 0) {
                        Text(s)
                            .font(.system(size: size))
                            .truncationMode(.middle)
                            .lineLimit(1)
                            .foregroundColor(.black)
                            .frame(width: CGFloat(width), alignment: .leading)
                            .clipped()
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color.white)
                }
                h.run(until: 0.3)
                let maxX = Self.inkMaxX(h)
                // The clip's last pixel column is width·scale − 1; a whole
                // last glyph ends at least half a point inside.
                let limit = Int((Double(width) - 0.5) * scale)
                if maxX > limit || maxX < 0 { bad.append("\(s.prefix(12))… w=\(width) ink=\(maxX) limit=\(limit)") }
            }
        }
        return bad
    }

    @Test(arguments: [(1.0, CGFloat(13)), (2, 13), (1, 11), (2, 17)])
    func noPartialGlyphAtTheCellEdge(scale: Double, size: CGFloat) {
        let bad = sweep(scale: scale, size: size)
        #expect(bad.isEmpty, "\(bad.count) cuts: \(bad.prefix(8).joined(separator: "; "))")
    }
}
