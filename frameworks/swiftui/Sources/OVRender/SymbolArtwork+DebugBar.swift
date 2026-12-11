// Symbols the Linux debugger asks for (beta 7, relayed from B7-DEBUG), drawn
// for Ycode in the same plain style as SymbolArtwork.swift: outlines on the
// 24 × 24 grid, stroke 1.5 to 1.75, round caps and joins. Original drawings;
// no symbol depicts a product or a trademark. Licence: the repository's
// (MIT).

import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension SymbolArtwork {
    static let debugBarSymbols: [SymbolArtwork] = {
        typealias S = Shapes
        let size = CGSize(width: 62.0 / 3, height: 62.0 / 3)
        func make(_ name: String, _ ops: [Operation]) -> SymbolArtwork {
            SymbolArtwork(name: name, operations: ops, bodySize: size, bodyBaselineOffset: 11.0 / 3)
        }
        func s(_ p: RenderPath, _ width: Double = 1.75) -> Operation { .stroke(p, width: width) }
        func f(_ p: RenderPath) -> Operation { .fill(p, evenOdd: false) }

        let octagon = S.poly([(8.3, 2.5), (15.7, 2.5), (21.5, 8.3), (21.5, 15.7), (15.7, 21.5), (8.3, 21.5), (2.5, 15.7), (2.5, 8.3)],
                             closed: true)
        let cross = S.join([S.poly([(9, 9), (15, 15)]), S.poly([(15, 9), (9, 15)])])
        // A pointer arrow aimed up and right (a heading).
        let arrow = S.poly([(20, 4), (13.2, 20.2), (11.2, 12.8), (3.8, 10.8)], closed: true)
        // A small hexagon, flat top and bottom.
        func hexagon(_ cx: Double, _ cy: Double, _ r: Double) -> RenderPath {
            S.poly((0..<6).map { i in
                let a = Double(i) * .pi / 3
                return (cx + r * cos(a), cy + r * sin(a))
            }, closed: true)
        }
        // Seven cells: one in the middle and six around it.
        var cells = [hexagon(12, 12, 1.9)]
        for i in 0..<6 {
            let a = (Double(i) * 60 + 30) * .pi / 180
            cells.append(hexagon(12 + 4.2 * cos(a), 12 + 4.2 * sin(a), 1.9))
        }

        return [
            // The debug gauge's record button: a ring round a dot.
            make("record.circle", [s(S.circle(12, 12, 9)), f(S.circle(12, 12, 4.75))]),
            make("xmark.octagon.fill", [f(octagon), .knockout(cross, width: 2)]),
            // Three layers going back down and to the right (view debugging).
            make("square.3.layers.3d.down.right", [s(S.roundedRect(3, 3, 11, 11, 1.5)),
                                                    s(S.poly([(14, 6), (17, 6), (17, 17), (6, 17), (6, 14)]), 1.5),
                                                    s(S.poly([(17, 9), (20, 9), (20, 20), (9, 20), (9, 17)]), 1.5)]),
            // A ring holding a honeycomb (memory graph).
            make("circle.hexagongrid", [s(S.circle(12, 12, 9.5), 1.5), f(S.join(cells))]),
            make("location", [s(arrow)]),
            make("location.fill", [f(arrow), s(arrow, 1)]),
        ]
    }()
}
