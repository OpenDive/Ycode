// Symbols the Linux project editor and its capability library ask for
// (beta 7, relayed from B7-PROJECT-LINUX), drawn for Ycode in the same plain
// style as SymbolArtwork.swift: outlines on the 24 × 24 grid, stroke 1.5 to
// 1.75, round caps and joins. Original drawings; no symbol depicts a
// product or a trademark. Licence: the repository's (MIT).

import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

private func P(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

/// Points on a circular arc (angles in degrees, 0 = right, clockwise as y
/// grows down), as an open polyline smooth enough at symbol sizes.
private func arc(_ cx: Double, _ cy: Double, _ r: Double, _ from: Double, _ to: Double) -> RenderPath {
    let n = 12
    return Shapes.poly((0...n).map { i in
        let a = (from + (to - from) * Double(i) / Double(n)) * .pi / 180
        return (cx + r * cos(a), cy + r * sin(a))
    })
}

/// A gear outline with a hole, for small badges.
private func badgeGear(_ cx: Double, _ cy: Double, outer: Double, inner: Double, hole: Double, teeth: Int = 6) -> RenderPath {
    var pts: [(Double, Double)] = []
    let n = teeth * 4
    for i in 0..<n {
        let a = Double(i) / Double(n) * 2 * .pi - .pi / Double(n)
        let r = (i % 4 == 0 || i % 4 == 1) ? outer : inner
        pts.append((cx + r * cos(a), cy + r * sin(a)))
    }
    return Shapes.join([Shapes.poly(pts, closed: true), Shapes.circle(cx, cy, hole)])
}

extension SymbolArtwork {
    static let projectEditorSymbols: [SymbolArtwork] = {
        typealias S = Shapes
        let size = CGSize(width: 62.0 / 3, height: 62.0 / 3)
        func make(_ name: String, _ ops: [Operation]) -> SymbolArtwork {
            SymbolArtwork(name: name, operations: ops, bodySize: size, bodyBaselineOffset: 11.0 / 3)
        }
        let w = 1.75
        func s(_ p: RenderPath, _ width: Double = w) -> Operation { .stroke(p, width: width) }
        func f(_ p: RenderPath, eo: Bool = false) -> Operation { .fill(p, evenOdd: eo) }
        func lines(_ l: [[(Double, Double)]]) -> RenderPath { S.join(l.map { S.poly($0) }) }
        func moved(_ p: RenderPath, scale k: Double, to x: Double, _ y: Double) -> RenderPath {
            p.applying(RenderTransform(a: k, b: 0, c: 0, d: k, tx: x, ty: y))
        }

        // Shared parts.
        let circle = S.circle(12, 12, 9)
        let doc = S.poly([(6, 3), (14, 3), (19, 8), (19, 21), (6, 21)], closed: true)
        // A document whose lower right corner gives way to a badge.
        let docOpen = S.poly([(11, 21), (6, 21), (6, 3), (14, 3), (19, 8), (19, 11)])
        var shield = RenderPath()
        shield.move(to: P(12, 2.5))
        shield.line(to: P(20, 5.5))
        shield.line(to: P(20, 11))
        shield.cubic(to: P(12, 21.5), control1: P(20, 16), control2: P(16.5, 19.5))
        shield.cubic(to: P(4, 11), control1: P(7.5, 19.5), control2: P(4, 16))
        shield.line(to: P(4, 5.5))
        shield.close()
        var shieldLeft = RenderPath()
        shieldLeft.move(to: P(12, 2.5))
        shieldLeft.line(to: P(12, 21.5))
        shieldLeft.cubic(to: P(4, 11), control1: P(7.5, 19.5), control2: P(4, 16))
        shieldLeft.line(to: P(4, 5.5))
        shieldLeft.close()
        // A padlock centred at (12, y): body and shackle.
        func lock(_ y: Double, _ k: Double = 1) -> [Operation] {
            let body = S.roundedRect(12 - 3.5 * k, y, 7 * k, 5.5 * k, 1 * k)
            var shackle = RenderPath()
            shackle.move(to: P(12 - 2.2 * k, y))
            shackle.line(to: P(12 - 2.2 * k, y - 1.6 * k))
            shackle.cubic(to: P(12 + 2.2 * k, y - 1.6 * k), control1: P(12 - 2.2 * k, y - 4.5 * k), control2: P(12 + 2.2 * k, y - 4.5 * k))
            shackle.line(to: P(12 + 2.2 * k, y))
            return [f(body), s(shackle, 1.5 * k)]
        }
        let bubble = S.poly([(7, 4), (17, 4), (21, 8), (21, 13), (17, 17), (11, 17), (6.5, 21), (7, 17), (3, 13), (3, 8)], closed: true)
        // A person: head and shoulders, centred on x.
        func person(_ x: Double, _ y: Double, _ k: Double = 1) -> RenderPath {
            var b = RenderPath()
            b.move(to: P(x - 6 * k, y + 12 * k))
            b.cubic(to: P(x + 6 * k, y + 12 * k), control1: P(x - 6 * k, y + 5.5 * k), control2: P(x + 6 * k, y + 5.5 * k))
            return S.join([S.circle(x, y + 2.5 * k, 3.3 * k), b])
        }
        let check = S.poly([(8.5, 12), (11, 14.5), (15.5, 9.5)])
        var eye = RenderPath()
        eye.move(to: P(2, 12))
        eye.cubic(to: P(22, 12), control1: P(6, 4.5), control2: P(18, 4.5))
        eye.cubic(to: P(2, 12), control1: P(18, 19.5), control2: P(6, 19.5))
        eye.close()
        var puzzle = RenderPath()
        puzzle.move(to: P(4, 8))
        puzzle.line(to: P(8.5, 8))
        puzzle.cubic(to: P(13.5, 8), control1: P(7, 2.5), control2: P(15, 2.5))
        puzzle.line(to: P(18, 8))
        puzzle.line(to: P(18, 11.5))
        puzzle.cubic(to: P(18, 16.5), control1: P(23.5, 10), control2: P(23.5, 18))
        puzzle.line(to: P(18, 20.5))
        puzzle.line(to: P(4, 20.5))
        puzzle.close()
        let sealPoints: [(Double, Double)] = (0..<24).map { i in
            let a = Double(i) / 24 * 2 * .pi
            let r = i % 2 == 0 ? 9.5 : 8
            return (12 + r * cos(a), 12 + r * sin(a))
        }
        let seal = S.poly(sealPoints, closed: true)
        let corners = lines([[(3, 8), (3, 3), (8, 3)], [(16, 3), (21, 3), (21, 8)], [(21, 16), (21, 21), (16, 21)], [(8, 21), (3, 21), (3, 16)]])

        return [
            // The project editor.
            make("app", [s(S.roundedRect(3.5, 3.5, 17, 17, 4.5))]),
            make("target", [s(S.circle(12, 12, 9)), s(S.circle(12, 12, 5.5)), f(S.circle(12, 12, 2))]),
            make("books.vertical", [s(S.roundedRect(3.5, 5.5, 4.5, 15, 1)), s(S.roundedRect(9, 3.5, 4.5, 17, 1)),
                                    s(S.poly([(14.5, 6.8), (18.6, 5.8), (21.5, 19.4), (17.4, 20.4)], closed: true)),
                                    s(lines([[(3.5, 9), (8, 9)], [(9, 7), (13.5, 7)]]), 1.25)]),
            make("puzzlepiece.extension", [s(puzzle)]),
            make("h.square", [s(S.roundedRect(3.5, 3.5, 17, 17, 3.5)), s(lines([[(9, 7.5), (9, 16.5)], [(15, 7.5), (15, 16.5)], [(9, 12), (15, 12)]]))]),
            make("character.bubble", [s(bubble), s(lines([[(9, 14), (12, 6.5), (15, 14)], [(10.2, 11.2), (13.8, 11.2)]]), 1.5)]),
            make("doc.badge.gearshape", [s(docOpen), f(badgeGear(17.5, 17.5, outer: 5, inner: 3.7, hole: 1.6), eo: true)]),
            make("lock.shield", [s(shield)] + lock(11, 0.85)),
            // The capability library.
            make("checkmark.shield", [s(shield), s(check, 1.75)]),
            make("checkmark.seal", [s(seal), s(check, 1.75)]),
            make("doc.badge.ellipsis", [s(docOpen), s(S.circle(17.5, 17.5, 4.5), 1.5),
                                        f(S.circle(15.6, 17.5, 0.8)), f(S.circle(17.5, 17.5, 0.8)), f(S.circle(19.4, 17.5, 0.8))]),
            make("lock.doc", [s(doc)] + lock(12.5, 0.85)),
            make("lock.rectangle", [s(S.roundedRect(2.5, 5, 19, 14, 3))] + lock(11.5, 0.8)),
            make("arrow.up.right.circle", [s(circle), s(lines([[(8.5, 15.5), (15, 9)], [(10, 9), (15, 9), (15, 14)]]))]),
            make("arrow.down.left.circle", [s(circle), s(lines([[(15.5, 8.5), (9, 15)], [(9, 10), (9, 15), (14, 15)]]))]),
            make("clock.badge.exclamationmark", [s(S.circle(10.5, 13, 8)), s(lines([[(10.5, 8.5), (10.5, 13), (13.5, 14.5)]]), 1.5),
                                                 f(S.circle(18.5, 5.5, 4)), .knockout(S.poly([(18.5, 3.4), (18.5, 6.2)]), width: 1.4),
                                                 .knockout(S.circle(18.5, 8, 0.75), width: nil)]),
            make("eye.slash", [s(eye), s(S.circle(12, 12, 3)), s(S.poly([(4, 3.5), (20, 20.5)]))]),
            make("key.horizontal", [s(S.circle(7, 12, 4)), s(lines([[(11, 12), (21, 12)], [(17, 12), (17, 15.5)], [(20, 12), (20, 15)]]))]),
            make("location.circle", [s(circle), f(S.poly([(16.5, 7.5), (12.8, 16.8), (11.4, 12.6), (7.2, 11.2)], closed: true))]),
            make("speaker.wave.2", [s(S.poly([(3, 9.5), (6.5, 9.5), (11, 5.5), (11, 18.5), (6.5, 14.5), (3, 14.5)], closed: true)),
                                    s(arc(11, 12, 4.5, -45, 45), 1.5), s(arc(11, 12, 8, -45, 45), 1.5)]),
            make("bubble.left", [s(bubble)]),
            make("square.on.square", [s(S.roundedRect(3.5, 7.5, 13, 13, 2.5)), s(S.poly([(7.5, 7.5), (7.5, 3.5), (20.5, 3.5), (20.5, 16.5), (16.5, 16.5)]))]),
            make("person.2", [s(person(9, 6), 1.6), s(S.circle(16.5, 7, 2.8), 1.5), s(arc(16.5, 19, 6, -100, -10), 1.5)]),
            make("person.3", [s(person(12, 6), 1.6), s(S.circle(5, 8, 2.4), 1.4), s(S.circle(19, 8, 2.4), 1.4),
                              s(arc(5, 19.5, 4.5, -150, -80), 1.4), s(arc(19, 19.5, 4.5, -100, -30), 1.4)]),
            make("person.2.circle", [s(circle), s(moved(person(9, 6), scale: 0.6, to: 3.5, 4.5), 1.5),
                                     s(S.circle(15.2, 9.5, 1.9), 1.3), s(arc(15.2, 17.5, 4, -100, -10), 1.3)]),
            make("person.2.crop.square.stack", [s(S.roundedRect(3, 6, 15, 15, 3)), s(S.poly([(7, 3), (18, 3), (21, 6), (21, 17)]), 1.5),
                                                s(moved(person(9, 6), scale: 0.6, to: 1.8, 6), 1.4), s(S.circle(13.6, 11, 1.7), 1.2)]),
            make("person.2.wave.2", [s(moved(person(9, 6), scale: 0.8, to: 1.8, 1.5), 1.6), s(S.circle(15.5, 8.5, 2.4), 1.4),
                                     s(arc(15.5, 6.5, 5.5, -80, -20), 1.3), s(arc(15.5, 6.5, 8, -70, -25), 1.3)]),
            make("person.badge.shield.checkmark", [s(person(8.5, 4.5), 1.6), s(moved(shield, scale: 0.42, to: 12.5, 11.5), 1.4),
                                                   s(S.poly([(15.5, 16.4), (16.9, 17.8), (19, 15.4)]), 1.2)]),
            make("person.crop.circle.badge.checkmark", [s(S.circle(11, 12, 8.5)), s(S.circle(11, 9.5, 3)),
                                                        s(arc(11, 20, 6.5, -150, -30), 1.5), f(S.circle(18.5, 18, 4.5)),
                                                        .knockout(S.poly([(16.4, 18), (18, 19.6), (20.6, 16.6)]), width: 1.4)]),
            make("person.text.rectangle", [s(S.roundedRect(2.5, 5, 19, 14, 2.5)), s(S.circle(8, 10.3, 2), 1.4),
                                           s(arc(8, 17.5, 3.8, -160, -20), 1.4), s(lines([[(13, 10), (18.5, 10)], [(13, 14), (17, 14)]]), 1.5)]),
            make("antenna.radiowaves.left.and.right", [f(S.circle(12, 10, 1.8)), s(S.poly([(12, 12), (12, 21)])),
                                                       s(arc(12, 10, 4.5, 140, 220), 1.5), s(arc(12, 10, 8, 140, 220), 1.5),
                                                       s(arc(12, 10, 4.5, -40, 40), 1.5), s(arc(12, 10, 8, -40, 40), 1.5)]),
            make("dot.radiowaves.left.and.right", [f(S.circle(12, 12, 2)), s(arc(12, 12, 5, 140, 220), 1.5), s(arc(12, 12, 8.5, 140, 220), 1.5),
                                                   s(arc(12, 12, 5, -40, 40), 1.5), s(arc(12, 12, 8.5, -40, 40), 1.5)]),
            make("dot.radiowaves.right", [f(S.circle(6, 12, 2)), s(arc(6, 12, 6, -45, 45), 1.5), s(arc(6, 12, 10.5, -45, 45), 1.5),
                                          s(arc(6, 12, 15, -40, 40), 1.5)]),
            make("wave.3.right", [s(arc(4, 12, 6, -45, 45), 1.6), s(arc(4, 12, 11, -45, 45), 1.6), s(arc(4, 12, 16, -40, 40), 1.6)]),
            make("wifi.router", [s(S.roundedRect(3, 14, 18, 6.5, 2)), f(S.circle(7, 17.25, 0.9)), f(S.circle(10, 17.25, 0.9)),
                                 s(S.poly([(12, 14), (12, 9)]), 1.5), s(arc(12, 9, 3.5, -150, -30), 1.4), s(arc(12, 9, 6.5, -145, -35), 1.4)]),
            make("cloud.sun", [s(S.circle(8.5, 8.5, 3), 1.5),
                               s(lines([[(8.5, 2.5), (8.5, 3.5)], [(2.5, 8.5), (3.5, 8.5)], [(4.3, 4.3), (5, 5)], [(12.7, 4.3), (12, 5)], [(4.3, 12.7), (5, 12)]]), 1.4),
                               s(moved(S.cloud(), scale: 0.68, to: 6.5, 8))]),
            make("creditcard.viewfinder", [s(corners), s(S.roundedRect(6.5, 8, 11, 8, 1.5), 1.5), s(S.poly([(6.5, 10.8), (17.5, 10.8)]), 1.5)]),
            // B7-SCHEMES: Manage Schemes' action button.
            make("ellipsis.circle", [s(circle), f(S.join([S.circle(7.5, 12, 1.3), S.circle(12, 12, 1.3), S.circle(16.5, 12, 1.3)]))]),
            make("ellipsis.circle.fill", [f(S.circle(12, 12, 10)),
                                          .knockout(S.join([S.circle(7.5, 12, 1.4), S.circle(12, 12, 1.4), S.circle(16.5, 12, 1.4)]), width: nil)]),
            make("network.badge.shield.half.filled", [s(S.circle(10, 10, 7.5), 1.5), s(S.poly([(2.5, 10), (17.5, 10)]), 1.25),
                                                      s({ var m = RenderPath(); m.move(to: P(10, 2.5))
                                                          m.cubic(to: P(10, 17.5), control1: P(5.5, 6.5), control2: P(5.5, 13.5))
                                                          m.cubic(to: P(10, 2.5), control1: P(14.5, 13.5), control2: P(14.5, 6.5)); return m }(), 1.25),
                                                      f(moved(shieldLeft, scale: 0.42, to: 12.5, 12)), s(moved(shield, scale: 0.42, to: 12.5, 12), 1.3)]),
        ]
    }()
}
