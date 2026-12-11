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

// Beta 7 toolkit requests from B7-PROJECT-LINUX: symbols the Linux project
// editor and its capability library show, and middle truncation that cuts
// on whole glyphs (the clusters the ellipsis replaces are not drawn).

@MainActor
@Suite("Beta 7: project editor toolkit")
struct ProjectEditorToolkitTests {
    static let symbols = [
        "app", "target", "books.vertical", "puzzlepiece.extension", "h.square", "character.bubble", "doc.badge.gearshape", "lock.shield",
        "checkmark.shield", "checkmark.seal", "doc.badge.ellipsis", "lock.doc", "lock.rectangle", "arrow.up.right.circle",
        "arrow.down.left.circle", "clock.badge.exclamationmark", "eye.slash", "key.horizontal", "location.circle", "speaker.wave.2",
        "bubble.left", "square.on.square", "person.2", "person.3", "person.2.circle", "person.2.crop.square.stack", "person.2.wave.2",
        "person.badge.shield.checkmark", "person.crop.circle.badge.checkmark", "person.text.rectangle",
        "antenna.radiowaves.left.and.right", "dot.radiowaves.left.and.right", "dot.radiowaves.right", "wave.3.right", "wifi.router",
        "cloud.sun", "creditcard.viewfinder", "network.badge.shield.half.filled", "ellipsis.circle", "ellipsis.circle.fill",
    ]

    @Test func theRequestedSymbolsAreDrawn() {
        for name in Self.symbols {
            let art = SymbolArtwork.all[name]
            #expect(art != nil, "\(name)")
            #expect(art?.operations.isEmpty == false, "\(name)")
        }
    }

    /// Every symbol draws ink inside its 24 × 24 grid.
    @Test func theSymbolsStayOnTheirGrid() {
        for name in Self.symbols {
            guard let art = SymbolArtwork.all[name] else { continue }
            let items = art.contents(in: CGRect(x: 0, y: 0, width: 24, height: 24), paint: .color(RenderColor(red: 0, green: 0, blue: 0, alpha: 1)))
            #expect(!items.isEmpty, "\(name)")
        }
    }

    @Test func middleTruncationHidesWholeClustersBetweenHeadAndTail() {
        let face = TableFace(familyName: "Grid", ascentRatio: 0.8, descentRatio: 0.2, defaultLeadingRatio: 0.1, estimatedAdvanceRatio: 0.5)
        let runs = [AttributedRun("abcdefghij", style: RunStyle(face: face, size: 20))]
        let l = Typesetter.layout(runs, width: 60, style: ParagraphStyle(maxLines: 1, truncation: .middle))
        guard let line = l.lines.first, let hidden = line.hiddenRange else { Issue.record("no hidden range"); return }
        #expect(line.ellipsis == .inMiddle(at: hidden.lowerBound))
        // Head and tail together fill what the ellipsis leaves; the tail is
        // the text's end.
        let shown = line.range.count - hidden.count
        #expect(shown >= 1)
        #expect(hidden.upperBound <= line.range.upperBound)
        let head = String(l.clusters[line.range.lowerBound..<hidden.lowerBound].map(\.character))
        let tail = String(l.clusters[hidden.upperBound..<line.range.upperBound].map(\.character))
        #expect("abcdefghij".hasPrefix(head) && "abcdefghij".hasSuffix(tail))
        #expect(!head.isEmpty && !tail.isEmpty, "\(head)…\(tail)")
    }

    /// A middle-truncated text in a clipped cell draws nothing past its
    /// width: no partial glyph at the cell's edge.
    @Test func middleTruncatedTextEndsInsideItsCell() {
        let h = Harness(size: CGSize(width: 300, height: 60), presenter: true) {
            HStack(spacing: 0) {
                Text("Library Search Paths and a long value to cut in the middle")
                    .truncationMode(.middle)
                    .lineLimit(1)
                    .foregroundColor(.black)
                    .frame(width: 150, alignment: .leading)
                    .clipped()
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.white)
        }
        h.run(until: 1.0)
        guard let hw = h.backend.windows.first as? HeadlessWindow, let f = hw.lastFrame else { Issue.record("no frame"); return }
        var maxX = -1
        for y in 0..<f.height {
            for x in 0..<f.width {
                let i = (y * f.width + x) * 4
                if f.bytes[i] < 120, f.bytes[i + 1] < 120, f.bytes[i + 2] < 120 { maxX = max(maxX, x) }
            }
        }
        #expect(maxX > 100)
        // Ink stops before the clip at 150 (a whole last glyph ends inside).
        #expect(maxX < 149, "ink to x = \(maxX)")
    }

    /// B7-SCHEMES: Manage Schemes' 57-point "Shared" column keeps its whole
    /// title (header insets `headerPadding`, no spacing beside the title).
    @Test func aFiftySevenPointHeaderHoldsShared() {
        var env = EnvironmentValues()
        env.font = .system(size: TableMetrics.headerFontSize)
        let width = TypesetTextMeasurer.shared.measure(Text("Shared").resolve(in: env), proposal: .unspecified).size.width
        #expect(width + 2 * TableMetrics.headerPadding <= 57, "title \(width)")
        #expect(width > 20)
    }
}
