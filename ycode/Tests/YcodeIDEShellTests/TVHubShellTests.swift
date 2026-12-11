// An Apple TV in the Linux IDE's Device Hub (b7-tvos; docs/beta7/b7-tvos.md
// §2) end to end with the stand-in host: the TV's frame and on-screen remote
// in the canvas, the remote's buttons reaching the device from the pointer,
// the capsules and the keyboard, and More Actions ▸ Hide Remote. One to one
// with the macOS hub (`TVWindowTests`).

import Foundation
import Testing
import YcodeDeviceModel
import YcodeDisplayStream
@testable import YcodeIDEShell
@testable import YcodeRemoteViewer

@MainActor
@Suite(.serialized) struct TVHubShellTests {
    func wait(_ what: String, seconds: Double = 10, _ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { Issue.record("timed out: \(what)"); return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    static let tv = DeviceHubDevice(host: "stand-in", name: "Apple TV 4K (3rd generation)", deviceType: "apple-tv-4k-3rd-gen",
                                    runtime: "/stand-in/tvOS-27.2-23K5000a/RuntimeRoot", state: "shutdown")

    @Test func aStartedTVTakesTheRemotesButtons() async throws {
        let standIn = DeviceHubStandInBackend(devices: [Self.tv], bootSeconds: 0.2)
        let hub = DeviceHubShellModel(backend: standIn)
        await hub.refresh()?.value
        hub.select(Self.tv.id)
        let d = try #require(hub.selected)
        #expect(d.spec == .appleTV4K && hub.selectedIsTV && d.platform == "tvOS")
        // Stopped: Hide Remote works without a live screen.
        hub.perform(.toggleRemote)
        #expect(!hub.showsRemote)
        hub.perform(.toggleRemote)
        #expect(hub.showsRemote)
        await hub.start(d)?.value
        guard await wait("running", { hub.selected?.state == "running" || { hub.refresh(); return false }() }) else { return }
        let running = try #require(hub.selected)
        let screen = try #require(hub.screen(for: running))
        screen.setCanvas(width: 1100, height: 700, pixelDensity: 1)
        guard await wait("a picture", { screen.picture != nil && screen.isLive }) else { return }
        #expect(screen.session.isTV && screen.session.hello?.buttons.contains("playPause") == true)
        let remote = try #require(screen.session.remoteGeometry)
        #expect(Double(remote.rect.minX) > screen.layout.screen.x + screen.layout.screen.width)
        func centre(_ c: TVRemoteControl) -> (Double, Double) { let f = remote.frame(of: c); return (Double(f.midX), Double(f.midY)) }
        // The pointer on Back and on the pad's Select.
        for c in [TVRemoteControl.menu, .select] {
            let (x, y) = centre(c)
            screen.pointerDown(x: x, y: y)
            #expect(screen.remotePressed == c)
            screen.pointerUp(x: x, y: y)
            #expect(screen.remotePressed == nil)
        }
        // A capsule: Play/Pause. A key: the up arrow; a letter is typed.
        hub.perform(.remotePlayPause)
        screen.tvKey(usage: DeviceHubScreen.usage(namedKey: "\u{F700}"), character: nil, down: true)
        screen.tvKey(usage: DeviceHubScreen.usage(namedKey: "\u{F700}"), character: nil, down: false)
        screen.tvKey(usage: nil, character: "a", down: true)
        screen.tvKey(usage: nil, character: "a", down: false)
        _ = await wait("the remote's buttons", {
            let got = standIn.received(running.id)
            return ["button menu", "button select", "button playPause", "button up"].allSatisfy(got.contains)
        })
        #expect(!standIn.received(running.id).contains("button home"))
        // Hide Remote on the live screen: the TV alone, bigger.
        let width = screen.layout.screen.width
        hub.perform(.toggleRemote)
        #expect(screen.session.remoteGeometry == nil && screen.layout.screen.width > width)
        hub.perform(.toggleRemote)
        #expect(screen.session.remoteGeometry != nil)
        await hub.shutDown(running)?.value
    }
}
