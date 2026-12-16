// An Apple TV's frame and on-screen remote (b7-tvos; docs/beta7/b7-tvos.md
// §2): the 16:9 picture in a thin dark bezel with no buttons, 4K at the
// same point size as 1080p, the remote beside the picture in the same
// drawing (so fit and zoom include it), its hit testing, and the TV's
// control capsules. Runs on Linux too.

import Foundation
import Testing
@testable import YcodeDeviceModel

@Suite struct TVFrameTests {
    @Test func theTVIsAPictureInAThinBezelWithoutButtons() {
        let g = DeviceFrameGeometry(spec: .appleTV4K1080p)
        #expect(g.screen.size == CGSize(width: 1920, height: 1080))
        #expect(g.buttons.isEmpty && g.innerBand == nil)
        #expect(g.body.width == 1920 + 2 * DeviceFrameGeometry.tvBand && g.body.height == 1080 + 2 * DeviceFrameGeometry.tvBand)
        #expect(g.bodyRadii == CornerRadii(all: DeviceFrameGeometry.tvBodyCorner))
        #expect(g.bandRings.map(\.color) == [DeviceFrameGeometry.Palette.tvRim, DeviceFrameGeometry.Palette.tvBezel])
        #expect(!DeviceFrameSpec.appleTV4K1080p.rotates && !DeviceFrameSpec.appleTV4K1080p.hasVolumeButtons)
    }

    @Test func fourKShowsTheSameSizeAs1080p() {
        let a = DeviceFrameGeometry(spec: .appleTV4K1080p), b = DeviceFrameGeometry(spec: .appleTV4K)
        #expect(a.screen == b.screen && a.body == b.body && a.remote == b.remote && a.size == b.size)
    }

    @Test func theRemoteSitsBesideThePictureInTheSameDrawing() throws {
        let g = DeviceFrameGeometry(spec: .appleTV4K1080p)
        let r = try #require(g.remote)
        let h = Double(g.body.height)
        #expect(abs(Double(r.height) - h * TVRemoteGeometry.heightShare) < 0.01)
        #expect(abs(Double(r.width) / Double(r.height) - TVRemoteGeometry.unitWidth / TVRemoteGeometry.unitHeight) < 0.001)
        #expect(abs(Double(r.minX - g.body.maxX) - h * TVRemoteGeometry.gapShare) < 0.01)
        #expect(abs(Double(r.midY - g.body.midY)) < 0.01)
        #expect(g.size.width >= r.maxX && g.outerBox.contains(r))
        // Hidden: the drawing is the TV alone.
        let bare = DeviceFrameGeometry(spec: .appleTV4K1080p, remote: false)
        #expect(bare.remote == nil && bare.size.width < g.size.width && bare.body == g.body)
        // Only a TV has one.
        #expect(DeviceFrameGeometry(spec: .iPhone18Pro).remote == nil)
        // The hub fits the remote too: narrower than the TV alone.
        let area = CGSize(width: 1100, height: 700)
        #expect(DeviceZoom.hubFit(geometry: g, foldable: false, in: area) < DeviceZoom.hubFit(geometry: bare, foldable: false, in: area))
    }

    @Test func everyControlIsHitWhereItIsDrawn() {
        let g = TVRemoteGeometry(rect: CGRect(x: 100, y: 50, width: 140, height: 400))
        #expect(g.unit == 2)
        for c in TVRemoteControl.allCases {
            let f = g.frame(of: c)
            #expect(g.control(at: CGPoint(x: f.midX, y: f.midY)) == c, "\(c)")
        }
        // The body between the controls, and outside, is nothing.
        #expect(g.control(at: CGPoint(x: 101, y: 440)) == nil)
        #expect(g.control(at: CGPoint(x: 90, y: 100)) == nil)
    }

    @Test func thePadsRingIsSplitByTheDominantAxis() {
        let o = TVRemoteGeometry.padCentre
        #expect(TVRemoteGeometry.padZone(atUnit: o) == .select)
        #expect(TVRemoteGeometry.padZone(atUnit: .init(o.x + 5, o.y + 20)) == .down)
        #expect(TVRemoteGeometry.padZone(atUnit: .init(o.x - 20, o.y + 5)) == .left)
        #expect(TVRemoteGeometry.padZone(atUnit: .init(o.x + 20, o.y - 19)) == .right)
        #expect(TVRemoteGeometry.padZone(atUnit: .init(o.x, o.y - 25)) == .up)
        #expect(TVRemoteGeometry.padZone(atUnit: .init(o.x, o.y - 30)) == nil)
        let g = TVRemoteGeometry(rect: CGRect(x: 0, y: 0, width: 70, height: 200))
        let p = g.padPosition(CGPoint(x: o.x, y: o.y))
        #expect(abs(p.x - 0.5) < 1e-9 && abs(p.y - 0.5) < 1e-9)
        let corner = g.padPosition(CGPoint(x: o.x - TVRemoteGeometry.padRadius, y: o.y + TVRemoteGeometry.padRadius))
        #expect(abs(corner.x) < 1e-9 && abs(corner.y - 1) < 1e-9)
        #expect(g.isOnPad(CGPoint(x: o.x, y: o.y)) && !g.isOnPad(CGPoint(x: 20, y: 90)))
    }

    @Test func pressedControlsAreDrawnInTheAccent() {
        let g = TVRemoteGeometry(rect: CGRect(x: 0, y: 0, width: 70, height: 200))
        func accents(_ p: [TVRemoteGeometry.Paint], _ pal: TVRemoteGeometry.Palette) -> Int {
            p.filter { if case .fill(_, let c, _) = $0 { return c == pal.accentFill || c == pal.accent }; return false }.count
        }
        #expect(accents(g.paints(dark: false), .light) == 0)
        for c in TVRemoteControl.allCases {
            #expect(accents(g.paints(pressed: c, dark: false), .light) >= 1, "\(c)")
            #expect(accents(g.paints(pressed: c, dark: true), .dark) >= 1, "\(c)")
        }
        // Every paint stays on the remote (its shadow may run a little past).
        for p in g.paints(dark: true) {
            let pts: [TVRemoteGeometry.Point]
            switch p { case .fill(let q, _, _): pts = q; case .stroke(let q, _, _, _, _): pts = q }
            let inside = pts.allSatisfy { (p: TVRemoteGeometry.Point) -> Bool in (-4.0...74.0).contains(p.x) && (-4.0...204.0).contains(p.y) }
            #expect(inside)
        }
    }

    @Test func theTVsCapsulesHoldTheRemotesButtons() {
        let d = DeviceControlsLayout.Device(spec: .appleTV4K)
        #expect(d.tv && !d.showsHome && !d.rotates)
        let groups = DeviceControlsLayout.groups(d)
        #expect(groups == DeviceControlsLayout.tvGroups)
        #expect(groups.joined().filter { $0.remoteControl != nil }.count == 8)
        let second = groups[1]
        #expect(DeviceControlsLayout.hasDivider(after: .remotePlayPause, in: second))
        let secondWidth: Double = 247.5, firstWidth: Double = 108  // 2 × 20 + 6 × 34 + 3.5; 2 × 20 + 2 × 34
        #expect(DeviceControlsLayout.width(of: second) == secondWidth)
        #expect(DeviceControlsLayout.width(of: groups[0]) == firstWidth)
        // Every remote capsule has a glyph and a title.
        for c in groups.joined() where c.remoteControl != nil {
            #expect(DeviceControlGlyphs.remote(command: c) != nil && !c.title.isEmpty, "\(c)")
        }
        #expect(DeviceCommand.toggleRemote.title == "Hide Remote")
    }
}
