// An Apple TV in the Linux device window and the Linux IDE's hub (b7-tvos;
// docs/beta7/b7-tvos.md §2): the TV frame with the on-screen remote in the
// window's layout, the pointer on the remote pressing its buttons (round
// buttons held, the pad clicked, swiped and held), keys with a remote
// meaning sent as its buttons, nothing sent to a server whose hello does
// not list them, the TV's capsules and More Actions ▸ Hide Remote. One to
// one with the macOS window (`TVWindowTests`). Runs on Linux too.

import Foundation
import Testing
import YcodeDeviceModel
import YcodeDisplayStream
@testable import YcodeRemoteViewer

final class SentLog: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ s: String) { lock.withLock { lines.append(s) } }
    var all: [String] { lock.withLock { lines } }
    func clear() { lock.withLock { lines.removeAll() } }
}

struct TVRemoteViewerTests {
    struct Refused: Error {}
    static let remoteButtons = ["volumeUp", "volumeDown", "menu", "tv", "playPause", "select", "up", "down", "left", "right"]

    func tv(_ spec: DeviceFrameSpec = .appleTV4K1080p, buttons: [String] = remoteButtons, log: SentLog) -> RemoteDeviceSession {
        let s = RemoteDeviceSession(client: DisplayStreamClient(settings: DisplayClientHello(client: "t"), connect: { throw Refused() }))
        let p = spec.panels[0]
        var h = DisplayServerHello(deviceName: "ycode-test-tv", model: spec.modelIdentifier, pixelWidth: p.pixelWidth, pixelHeight: p.pixelHeight,
                                   scale: p.scale, encodings: ["jpeg"], touch: false, keyboard: true, buttons: buttons, rotation: false)
        h.deviceType = spec.typeID
        h.osVersion = "tvOS 27.0"
        s.post(.hello(h))
        s.drain()
        s.hubFit = true
        s.windowWidth = 1100
        s.windowHeight = 700
        s.remotePointer.onSend = { log.add($0) }
        return s
    }

    func centre(_ s: RemoteDeviceSession, _ c: TVRemoteControl) -> (Double, Double) {
        let f = s.remoteGeometry!.frame(of: c)
        return (Double(f.midX), Double(f.midY))
    }

    @Test func theTVIsDrawnWithItsRemoteBesideThePicture() throws {
        let log = SentLog()
        for spec in DeviceFrameSpec.tvs {
            let s = tv(spec, log: log)
            #expect(s.isTV && s.spec == spec && s.osTitle == "tvOS 27.0")
            let l = s.layout
            #expect(l.geometry.buttons.isEmpty && l.geometry.screen.size == CGSize(width: 1920, height: 1080))
            let r = try #require(s.remoteGeometry)
            #expect(Double(r.rect.minX) > l.screen.x + l.screen.width, "beside the picture")
            #expect(Double(r.rect.maxX) <= s.windowWidth, "inside the window")
            #expect(s.controlGroups == DeviceControlsLayout.tvGroups)
            #expect(s.controls.allSatisfy { !$0.help.isEmpty })
            // More Actions ▸ Hide Remote; no volume or rotate items (the remote has them).
            let items = s.moreItems(muted: nil, statusLine: false)
            #expect(items.contains { $0.title == "Hide Remote" } && !items.contains { $0.title == "Rotate Right" || $0.title == "Volume Up" || $0.title == "Lock" })
            s.showsRemote = false
            #expect(s.remoteGeometry == nil && s.moreItems(muted: nil, statusLine: false).contains { $0.title == "Show Remote" })
        }
        // 4K and 1080p take the same room.
        let a = tv(.appleTV4K1080p, log: log), b = tv(.appleTV4K, log: log)
        #expect(a.layout.screen == b.layout.screen && a.remoteGeometry == b.remoteGeometry)
    }

    @Test func thePointerPressesTheRemotesButtons() throws {
        let log = SentLog()
        let s = tv(log: log)
        for c in [TVRemoteControl.menu, .tv, .playPause, .volumeUp, .volumeDown] {
            log.clear()
            let (x, y) = centre(s, c)
            s.pointerDown(x: x, y: y, multiTouch: false, shift: false)
            #expect(s.remotePressed == c)
            s.pointerUp(x: x, y: y)
            #expect(s.remotePressed == nil && log.all == ["down \(c.rawValue)", "up \(c.rawValue)"], "\(c)")
        }
        // The pad: clicks.
        for c in [TVRemoteControl.select, .up, .down, .left, .right] {
            log.clear()
            let (x, y) = centre(s, c)
            s.pointerDown(x: x, y: y, multiTouch: false, shift: false)
            #expect(s.remotePressed == c)
            s.pointerUp(x: x, y: y)
            #expect(log.all == ["press \(c.rawValue)"], "\(c)")
        }
        // A drag down the pad: arrows, no click.
        log.clear()
        let g = try #require(s.remoteGeometry)
        let (ox, oy) = centre(s, .select), r = TVRemoteGeometry.padRadius * g.unit
        s.pointerDown(x: ox, y: oy - r * 0.8, multiTouch: false, shift: false)
        s.pointerMoved(x: ox, y: oy, multiTouch: false, shift: false)
        s.pointerMoved(x: ox, y: oy + r * 0.8, multiTouch: false, shift: false)
        s.pointerUp(x: ox, y: oy + r * 0.8)
        #expect(!log.all.isEmpty && log.all.allSatisfy { $0 == "press down" }, "\(log.all)")
        // A still press held: down at the hold, up on release.
        log.clear()
        s.pointerDown(x: ox, y: oy, multiTouch: false, shift: false)
        s.remoteIdle(now: Double(viewerNanoseconds()) / 1e9 + 1)
        #expect(log.all == ["down select"])
        s.pointerUp(x: ox, y: oy)
        #expect(log.all == ["down select", "up select"])
        // Focus lost while a button is held: released.
        log.clear()
        let (mx, my) = centre(s, .menu)
        s.pointerDown(x: mx, y: my, multiTouch: false, shift: false)
        s.cancelInput()
        #expect(log.all == ["down menu", "up menu"] && s.remotePressed == nil)
        // The tooltip names the control.
        #expect(s.remoteControl(atWindow: mx, my) == .menu && s.remoteTooltip("remote.menu")?.1 == "Back")
    }

    @Test func keysWithARemoteMeaningAreSentAsItsButtons() {
        let log = SentLog()
        let s = tv(log: log)
        s.key(usage: 0x29, down: true)
        s.key(usage: 0x29, down: false)
        s.key(usage: 0x52, down: true)
        s.key(usage: 0x52, down: true)  // auto-repeat: one down
        s.key(usage: 0x52, down: false)
        s.key(usage: 0x04, down: true)  // A: typed
        s.key(usage: 0x04, down: false)
        #expect(log.all == ["down menu", "up menu", "down up", "up up"])
        // A key held when focus goes: released.
        log.clear()
        s.key(usage: 0x2C, down: true)
        s.cancelInput()
        #expect(log.all == ["down playPause", "up playPause"])
    }

    @Test func nothingGoesToAServerThatDoesNotListTheButtons() {
        let log = SentLog()
        let s = tv(buttons: ["home", "lock"], log: log)
        let (x, y) = centre(s, .tv)
        s.pointerDown(x: x, y: y, multiTouch: false, shift: false)
        s.pointerUp(x: x, y: y)
        s.key(usage: 0x29, down: true)
        s.key(usage: 0x29, down: false)
        #expect(log.all.isEmpty)
        #expect(!s.pressRemote(.select) && !s.sendRemote(.menu, down: true))
    }

    @Test func aPhoneHasNoRemote() {
        let s = RemoteDeviceSession(client: DisplayStreamClient(settings: DisplayClientHello(client: "t"), connect: { throw Refused() }))
        let h = DisplayServerHello(deviceName: "p", model: "iPhone18,1", pixelWidth: 1206, pixelHeight: 2622, scale: 3, encodings: ["jpeg"],
                                   touch: true, keyboard: true, buttons: ["home", "lock", "up"], rotation: true)
        s.post(.hello(h))
        s.drain()
        #expect(!s.isTV && s.remoteGeometry == nil)
        let log = SentLog()
        s.remotePointer.onSend = { log.add($0) }
        s.key(usage: 0x52, down: true)
        s.key(usage: 0x52, down: false)
        #expect(log.all.isEmpty)
    }
}
