// An Apple TV's remote input (b7-tvos; docs/beta7/b7-tvos.md §2.2): the
// touch surface's swipes and taps (`TVRemote.SwipeTracker`), keys standing
// for remote buttons on a TV, only when the server's hello lists them, and
// the on-screen click pad's clicks, holds and swipes (`TVRemote.PadGesture`)
// as the presses and held buttons viewers send. Runs on Linux too.

import Foundation
import Testing
import YcodeDisplayStream

@Suite struct TVRemotePadTests {
    static let offered = ["volumeUp", "volumeDown", "menu", "tv", "playPause", "select", "up", "down", "left", "right"]

    @Test func aSwipeSendsAnArrowPerQuarterAlongItsDominantAxis() {
        var t = TVRemote.SwipeTracker()
        t.began(x: 0.5, y: 0.5, time: 0)
        #expect(t.moved(x: 0.6, y: 0.52).isEmpty)
        #expect(t.moved(x: 0.76, y: 0.55) == [.right])
        #expect(t.moved(x: 1.3, y: 0.55) == [.right, .right])
        #expect(t.ended(x: 1.3, y: 0.55, time: 0.2).isEmpty)
        t.began(x: 0.5, y: 0.9, time: 1)
        #expect(t.moved(x: 0.45, y: 0.3) == [.up, .up])
        #expect(t.ended(x: 0.45, y: 0.3, time: 1.3).isEmpty)
    }

    @Test func aShortStillTouchIsSelect() {
        var t = TVRemote.SwipeTracker()
        t.began(x: 0.5, y: 0.5, time: 0)
        #expect(t.moved(x: 0.52, y: 0.5).isEmpty)
        #expect(t.ended(x: 0.52, y: 0.5, time: 0.2) == [.select])
        // Too long, or moved away and back: no Select.
        t.began(x: 0.5, y: 0.5, time: 0)
        #expect(t.ended(x: 0.5, y: 0.5, time: 0.5).isEmpty)
        t.began(x: 0.5, y: 0.5, time: 0)
        _ = t.moved(x: 0.6, y: 0.5)
        _ = t.moved(x: 0.5, y: 0.5)
        #expect(t.ended(x: 0.5, y: 0.5, time: 0.2).isEmpty)
    }

    @Test func keysStandForRemoteButtonsOnlyWhenOffered() {
        #expect(TVRemote.button(forKeyUsage: 0x52) == .up && TVRemote.button(forKeyUsage: 0x51) == .down)
        #expect(TVRemote.button(forKeyUsage: 0x50) == .left && TVRemote.button(forKeyUsage: 0x4F) == .right)
        #expect(TVRemote.button(forKeyUsage: 0x28) == .select && TVRemote.button(forKeyUsage: 0x58) == .select)
        #expect(TVRemote.button(forKeyUsage: 0x29) == .menu && TVRemote.button(forKeyUsage: 0x2C) == .playPause)
        #expect(TVRemote.button(forKeyUsage: 0x04) == nil)  // A is typed
        #expect(TVRemote.routedButton(forKeyUsage: 0x29, offered: Self.offered) == .menu)
        #expect(TVRemote.routedButton(forKeyUsage: 0x04, offered: Self.offered) == nil)
        // An older server (no remote buttons in its hello), or no hello: keys stay keys.
        #expect(TVRemote.routedButton(forKeyUsage: 0x29, offered: ["home", "lock"]) == nil)
        #expect(TVRemote.routedButton(forKeyUsage: 0x29, offered: nil) == nil)
        #expect(TVRemote.isOffered(.tv, in: Self.offered) && !TVRemote.isOffered(.home, in: Self.offered))
        #expect(TVRemote.onScreenButtons.allSatisfy { TVRemote.isOffered($0, in: Self.offered) })
    }

    @Test func aClickOnThePadPressesThePartItBeganOn() {
        var g = TVRemote.PadGesture()
        #expect(g.began(x: 0.5, y: 0.5, time: 0, part: .select).isEmpty)
        #expect(g.isActive && g.highlighted == .select)
        #expect(g.tick(time: 0.1).isEmpty)
        #expect(g.ended(x: 0.51, y: 0.5, time: 0.15) == [.down(.select), .up(.select)])
        #expect(!g.isActive && g.highlighted == nil)
        _ = g.began(x: 0.5, y: 0.1, time: 1, part: .up)
        #expect(TVRemote.actions(g.ended(x: 0.5, y: 0.1, time: 1.1)) == [.press(.up)])
    }

    @Test func aStillPressHoldsItsPart() {
        var g = TVRemote.PadGesture()
        _ = g.began(x: 0.9, y: 0.5, time: 0, part: .right)
        #expect(g.tick(time: 0.39).isEmpty)
        #expect(g.tick(time: 0.41) == [.down(.right)] && g.isHolding)
        #expect(g.tick(time: 0.8).isEmpty)
        // A held press does not turn into a swipe.
        #expect(g.moved(x: 0.5, y: 0.5, time: 0.9).isEmpty)
        #expect(TVRemote.actions(g.ended(x: 0.5, y: 0.5, time: 1)) == [.up(.right)])
        // Focus lost while held: released.
        _ = g.began(x: 0.5, y: 0.5, time: 2, part: .select)
        _ = g.tick(time: 2.5)
        #expect(g.cancelled() == [.up(.select)] && !g.isActive)
        _ = g.began(x: 0.5, y: 0.5, time: 3, part: .select)
        #expect(g.cancelled().isEmpty)
    }

    @Test func aDragOnThePadSwipes() {
        var g = TVRemote.PadGesture()
        _ = g.began(x: 0.2, y: 0.5, time: 0, part: .left)
        #expect(g.moved(x: 0.3, y: 0.5, time: 0.05).isEmpty && g.isSwiping && g.highlighted == nil)
        #expect(TVRemote.actions(g.moved(x: 0.75, y: 0.55, time: 0.1)) == [.press(.right), .press(.right)])
        // A swipe never holds, and ends without a click.
        #expect(g.tick(time: 1).isEmpty)
        #expect(g.ended(x: 0.75, y: 0.55, time: 1.1).isEmpty)
    }

    @Test func actionsKeepLoneDownsAndUps() {
        #expect(TVRemote.actions([.down(.select), .up(.select), .down(.up)]) == [.press(.select), .down(.up)])
        #expect(TVRemote.actions([.up(.up), .down(.left), .up(.right)]) == [.up(.up), .down(.left), .up(.right)])
        #expect(TVRemote.actions([]).isEmpty)
    }
}
