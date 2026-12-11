// An Apple TV in the macOS device window and hub canvas (b7-tvos;
// docs/beta7/b7-tvos.md §2): the 16:9 picture in its thin bezel at the
// same size for 1080p and 4K, the on-screen remote beside it (pressed,
// clicked, swiped, held, tooltips and accessibility), the TV's capsules,
// View ▸ Show / Hide Remote, remote buttons sent only when the hello lists
// them, and keys with a remote meaning sent as the remote's buttons. The
// session is fed through its delegate calls (no server); nothing on screen
// (CYcodeTestOffscreen). With `YCODE_B7_SHOTS=<dir>` it saves pictures.

#if os(macOS)
import AppKit
import Testing
import YcodeDeviceModel
import YcodeDisplayStream
@testable import YcodeDeviceUI

@MainActor
@Suite(.serialized) struct TVWindowTests {
    static let remoteButtons = ["volumeUp", "volumeDown", "menu", "tv", "playPause", "select", "up", "down", "left", "right"]

    func liveTV(_ spec: DeviceFrameSpec = .appleTV4K1080p, buttons: [String] = remoteButtons, picture: Bool = true) -> DeviceLiveSession {
        let c = ViewerConnection(address: .tcp(host: "127.0.0.1", port: 9), settings: DisplayClientHello(client: "test"))
        let s = DeviceLiveSession(connection: c, spec: nil)
        let p = spec.panels[0]
        var h = DisplayServerHello(deviceName: "Ycode", model: spec.modelIdentifier, pixelWidth: p.pixelWidth, pixelHeight: p.pixelHeight,
                                   scale: p.scale, encodings: ["jpeg"], touch: false, keyboard: true, buttons: buttons, rotation: false,
                                   foldable: nil, displays: nil)
        h.deviceType = spec.typeID
        h.osVersion = "tvOS 27.0"
        s.connection(s.connection, hello: h)
        s.connection(s.connection, status: DisplayStatus(phase: "live", uptimeMilliseconds: 1000, guestFrames: 1))
        if picture {
            s.connection(s.connection, image: Self.picture(p.pixelWidth / 4, p.pixelHeight / 4),
                         frame: DisplayFrame(sequence: 1, guestFrame: 1, serverNanoseconds: 0, inputSequence: 0, width: 1, height: 1,
                                             encoding: .jpeg, isFull: true, tiles: []), receivedAt: 0)
        }
        return s
    }

    /// A stand-in picture: a dark backdrop with a row of lighter tiles (a TV home screen's shape, Ycode's own drawing).
    static func picture(_ w: Int, _ h: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 0.10, green: 0.14, blue: 0.22, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let tile = Double(w) / 6.5
        for i in 0..<5 {
            ctx.setFillColor(red: 0.25 + 0.1 * Double(i), green: 0.45, blue: 0.75 - 0.08 * Double(i), alpha: 1)
            ctx.addPath(CGPath(roundedRect: CGRect(x: tile * 0.5 + Double(i) * tile * 1.2, y: Double(h) * 0.55, width: tile, height: tile * 0.6),
                               cornerWidth: 6, cornerHeight: 6, transform: nil))
            ctx.fillPath()
        }
        return ctx.makeImage()!
    }

    static func shot(_ view: NSView, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["YCODE_B7_SHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }

    func window(_ s: DeviceLiveSession, _ suite: String) -> DeviceWindowController {
        let w = DeviceWindowController(session: s)
        w.defaults = UserDefaults(suiteName: suite)!
        w.defaults.removePersistentDomain(forName: suite)
        w.present()
        return w
    }

    @Test func theHelloGivesTheTVFrameWithTheRemote() throws {
        for spec in DeviceFrameSpec.tvs {
            let s = liveTV(spec)
            #expect(s.spec == spec && s.isTV && !s.canRotate && s.title == spec.name && s.subtitle == "tvOS 27.0")
            #expect(s.shownPointSize == CGSize(width: 1920, height: 1080), "\(spec.typeID): 4K shows the same size")
            let g = s.frameGeometry(bezels: true, remote: true)
            #expect(g.buttons.isEmpty && g.remote != nil)
            s.close()
        }
    }

    @Test func theCompactWindowShowsTheTVAndItsRemote() throws {
        for (spec, name) in [(DeviceFrameSpec.appleTV4K1080p, "1080p"), (.appleTV4K, "4k")] {
            let s = liveTV(spec)
            let w = window(s, "ycode-tv-window-tests-\(name)")
            let win = try #require(w.window)
            #expect(win.title == spec.name)
            let f = w.canvas.frameView
            f.layout()
            let remote = try #require(f.tvRemoteView)
            let r = try #require(f.geometry.remote)
            #expect(abs(remote.frame.minX - r.minX * f.scale) < 0.5 && abs(remote.frame.width - r.width * f.scale) < 0.5)
            #expect(remote.frame.minX > f.screen.frame.maxX, "beside the picture")
            #expect(f.hitTest(f.convert(NSPoint(x: remote.frame.midX, y: remote.frame.midY), to: f.superview)) === remote)
            // The capsules: TV · Screenshot · Record │ Back · Play/Pause ┊ arrows · Select.
            #expect(w.canvas.controls.groups == DeviceControlsLayout.tvGroups)
            Self.shot(win.contentView!, "mac-tv-\(name)-window.png")
            // View ▸ Hide Remote: the TV alone, narrower.
            let width = w.canvas.deviceSize.width
            #expect(w.canvas.canPerform(.toggleRemote))
            w.canvas.perform(.toggleRemote)
            #expect(!w.canvas.showsRemote && f.geometry.remote == nil && w.canvas.deviceSize.width < width)
            f.layout()
            #expect(f.tvRemoteView == nil)
            w.canvas.perform(.toggleRemote)
            f.layout()
            #expect(w.canvas.showsRemote && f.tvRemoteView != nil)
            w.close()
            s.close()
        }
    }

    @Test func aStoppedTVShowsItsFrameAndRemote() throws {
        let canvas = DeviceCanvasView(mode: .hub)
        canvas.frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        canvas.showStopped(spec: .appleTV4K, name: "Apple TV 4K (3rd generation)", os: "tvOS 27.0", action: "Start")
        canvas.layoutSubtreeIfNeeded()
        canvas.frameView.layout()
        #expect(canvas.frameView.geometry.remote != nil && canvas.frameView.tvRemoteView != nil)
        #expect(canvas.canPerform(.toggleRemote) && !canvas.canPerform(.remoteSelect))
        // Zoom to Fit takes the remote in.
        let fit = DeviceZoom.hubFit(geometry: canvas.frameView.geometry, foldable: false, in: canvas.deviceArea.size)
        #expect(abs(Double(canvas.frameView.scale) - fit) < 1e-9)
        canvas.appearance = NSAppearance(named: .darkAqua)
        Self.shot(canvas, "mac-tv-4k-hub-not-running.png")
    }

    @Test func theHubCanvasOffersTheRemotesCommands() {
        let canvas = DeviceCanvasView(mode: .hub)
        canvas.frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        let s = liveTV()
        canvas.show(session: s)
        canvas.layoutSubtreeIfNeeded()
        #expect(canvas.stateDescription == "live")
        for c in DeviceControlsLayout.tvGroups.joined() { #expect(canvas.canPerform(c), "\(c)") }
        // No Home, Lock, App Switcher or Rotate; the volume is the remote's.
        #expect(!canvas.canPerform(.home) && !canvas.canPerform(.lock) && !canvas.canPerform(.appSwitcher) && !canvas.canPerform(.rotateLeft))
        #expect(canvas.canPerform(.volumeUp) && canvas.canPerform(.volumeDown))
        canvas.appearance = NSAppearance(named: .darkAqua)
        Self.shot(canvas, "mac-tv-1080p-hub-live.png")
        // A phone has no remote commands.
        let phone = DeviceCanvasView(mode: .hub)
        phone.frame = canvas.frame
        phone.showStopped(spec: .iPhone18Pro, name: "iPhone 18 Pro", os: "iOS 27.0", action: "Start")
        #expect(!phone.canPerform(.toggleRemote) && !phone.canPerform(.remoteBack))
        s.close()
    }

    @Test func theRemoteClicksSwipesAndHolds() throws {
        let v = TVRemoteView(frame: NSRect(x: 0, y: 0, width: 140, height: 400))
        var sent: [String] = []
        v.onButton = { b, down in sent.append((down ? "down " : "up ") + b.name) }
        let g = v.geometry
        func centre(_ c: TVRemoteControl) -> CGPoint { let f = g.frame(of: c); return CGPoint(x: f.midX, y: f.midY) }
        // Each round button and volume half: down on press, up on release, drawn pressed between.
        for c in [TVRemoteControl.menu, .tv, .playPause, .volumeUp, .volumeDown] {
            sent = []
            v.press(at: centre(c), time: 0)
            #expect(v.pressed == c)
            v.release(at: centre(c), time: 0.1)
            #expect(v.pressed == nil && sent == ["down \(c.rawValue)", "up \(c.rawValue)"], "\(c)")
        }
        // The pad: a click on Select and on each arrow.
        for c in [TVRemoteControl.select, .up, .down, .left, .right] {
            sent = []
            v.press(at: centre(c), time: 1)
            #expect(v.pressed == c)
            v.release(at: centre(c), time: 1.1)
            #expect(sent == ["down \(c.rawValue)", "up \(c.rawValue)"], "\(c)")
        }
        // A drag right across the pad: arrows, no click.
        sent = []
        let o = centre(.select), r = TVRemoteGeometry.padRadius * g.unit
        v.press(at: CGPoint(x: o.x - r * 0.8, y: o.y), time: 2)
        v.drag(to: CGPoint(x: o.x, y: o.y), time: 2.05)
        v.drag(to: CGPoint(x: o.x + r * 0.8, y: o.y), time: 2.1)
        #expect(v.pressed == nil)
        v.release(at: CGPoint(x: o.x + r * 0.8, y: o.y), time: 2.2)
        #expect(!sent.isEmpty && sent.allSatisfy { $0.hasSuffix("right") } && sent.count % 2 == 0, "\(sent)")
        // A still press past the hold delay: down when held, up on release.
        sent = []
        v.press(at: o, time: 3)
        v.tick(time: 3.5)
        #expect(sent == ["down select"] && v.pressed == .select)
        v.release(at: o, time: 4)
        #expect(sent == ["down select", "up select"])
        // Tooltips and accessibility name the controls; an accessibility press clicks.
        #expect(v.help(at: centre(.menu)) == "Back" && v.help(at: centre(.playPause)) == "Play/Pause" && v.help(at: CGPoint(x: 2, y: 390)) == nil)
        let e = try #require(v.accessibilityButton(.tv))
        #expect(e.accessibilityLabel() == "TV" && e.accessibilityRole() == .button)
        sent = []
        #expect(e.accessibilityPerformPress())
        #expect(sent == ["down tv", "up tv"])
        #expect(v.accessibilityLabel() == "Remote")
    }

    @Test func remoteButtonsGoOutOnlyWhenTheHelloListsThem() {
        let s = liveTV()
        #expect(s.sendRemote(.select, down: true) && s.sendRemote(.select, down: false) && s.pressRemote(.tv))
        s.close()
        let old = liveTV(buttons: ["home", "lock"])
        #expect(!old.sendRemote(.select, down: true) && !old.pressRemote(.menu))
        old.close()
    }

    @Test func keysWithARemoteMeaningAreSentAsTheRemotesButtons() {
        let s = liveTV()
        for usage: UInt16 in [0x52, 0x51, 0x50, 0x4F, 0x28, 0x58, 0x29, 0x2C] {
            #expect(s.sendsKeyAsRemote(usage: usage, down: true) && s.sendsKeyAsRemote(usage: usage, down: false), "\(usage)")
        }
        #expect(!s.sendsKeyAsRemote(usage: 0x04, down: true), "A is typed")
        s.close()
        // An older server: keys stay keys. A phone: always keys.
        let old = liveTV(buttons: ["home"])
        #expect(!old.sendsKeyAsRemote(usage: 0x29, down: true))
        old.close()
        let c = ViewerConnection(address: .tcp(host: "127.0.0.1", port: 9), settings: DisplayClientHello(client: "test"))
        let phone = DeviceLiveSession(connection: c, spec: .iPhone18Pro)
        #expect(!phone.isTV && !phone.sendsKeyAsRemote(usage: 0x52, down: true))
        phone.close()
    }

    @Test func theTVGlyphIsYcodesOwn() {
        #expect(DeviceGlyph.of(.tv) == .tv)
        let img = DeviceGlyph.tv.image(height: 17, lit: false)
        #expect(img.isTemplate && img.size.height == 17 && img.size.width > 17)
    }
}
#endif
