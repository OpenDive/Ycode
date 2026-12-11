import Foundation
import SwiftUI
import YcodeDeviceModel
import YcodeIDECore
import YcodeIDEShell
import YcodeRemoteViewer
#if os(Linux)
import OVPlatform
#endif

// B7-TVOS's walk of an Apple TV in Device Hub (b7-tvos; docs/beta7/b7-tvos.md
// §2), started from ShellDriver:
//
//   YCODE_IDE_B7TVUI=<p>  open Device Hub on the in-process stand-in host with
//                         two Apple TVs, select the 4K one: its frame and
//                         on-screen remote not running; Start it, wait for the
//                         live screen, click the remote's Back, the pad's
//                         Select and the TV button, the Play/Pause capsule,
//                         press Escape on the canvas, Hide Remote (the row's
//                         menu, which More Actions shares, and on the live
//                         TV), and Shut Down.
//                         Photographs <p>-tv-*.png; prints one "tv: …" line
//                         per check and "tv: ok" or "tv: FAILED …".
//   YCODE_IDE_B7TVUI_HOLD=<s>  once live, print the stand-in display's socket
//                         ("tv: display […]") and hold the TV live that long.

#if os(Linux)
@MainActor
enum B7TVOSDriver {
    static var say: (String) -> Void { ShellDriver.say }

    static func run(_ app: ShellAppModel, prefix: String) async {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            say("tv: \(what) \(ok ? "yes" : "NO")")
            if !ok { failures.append(what) }
        }
        func shot(_ name: String, popups: Bool = false) async {
            await ShellDriver.pause(0.8)
            let w = DeviceHubDriver.window, path = "\(prefix)-tv-\(name).png"
            say("tv \(name): " + (popups ? OpenViewsAutomation.screenshotWithPopups(w, to: path) : OpenViewsAutomation.screenshot(w, to: path)))
        }
        let runtime = "/stand-in/tvOS-27.2-23K5000a/RuntimeRoot"
        let tvs = [DeviceHubDevice(host: "stand-in", name: "Apple TV 4K (3rd generation)", deviceType: DeviceFrameSpec.appleTV4K.typeID,
                                   runtime: runtime, state: "shutdown"),
                   DeviceHubDevice(host: "stand-in", name: "Apple TV 4K (3rd generation) (at 1080p)",
                                   deviceType: DeviceFrameSpec.appleTV4K1080p.typeID, runtime: runtime, state: "shutdown")]
        let standIn = DeviceHubStandInBackend(devices: tvs)
        let hub = app.deviceHub
        hub.backend = standIn
        app.performMenuAction("showDevices:")
        check(await DeviceHubDriver.waitFor(5) { OpenViewsAutomation.windowIndex(sceneID: ShellAppModel.deviceHubWindowID) != nil }, "hub window shown")
        hub.refresh()
        check(await DeviceHubDriver.waitFor(20) { hub.loaded && hub.devices.count == 2 }, "the two TVs listed")
        let d = tvs[0]
        check(await DeviceHubDriver.click("hub row \(d.name)"), "row \(d.name) clicked")
        check(hub.selectedID == d.id && hub.selectedIsTV, "a TV selected")
        // Not running: the frame and the remote.
        await shot("stopped")
        // The row's menu (the same items as More Actions) ▸ Hide Remote, stopped.
        _ = await DeviceHubDriver.click("hub row \(d.name)", button: 3)
        let items = OpenViewsAutomation.texts(DeviceHubDriver.window).filter(\.inPopup).map(\.text)
        // A popup menu does not open under automation on every host (the
        // hub's More Actions neither); then the walk says so and uses the
        // command the item runs. TVRemoteViewerTests and TVHubShellTests
        // check the item itself.
        if items.isEmpty { say("tv: note: the row's menu did not open under automation; Hide Remote by its command") } else { check(items.contains("Hide Remote"), "the row's menu has Hide Remote \(items)") }
        await shot("row-menu", popups: true)
        if let t = OpenViewsAutomation.texts(DeviceHubDriver.window).first(where: { $0.inPopup && $0.text == "Hide Remote" }) {
            await OpenViewsAutomation.click(at: CGPoint(x: t.frame.midX, y: t.frame.midY), window: DeviceHubDriver.window)
        } else {
            OpenViewsAutomation.press(.escape, window: DeviceHubDriver.window)
            hub.perform(.toggleRemote)
        }
        await ShellDriver.pause(0.5)
        check(!hub.showsRemote, "Hide Remote hides it")
        await shot("stopped-no-remote")
        hub.perform(.toggleRemote)

        // Start and the live screen.
        check(await DeviceHubDriver.click("hub start"), "Start clicked")
        let live = await DeviceHubDriver.waitFor(60) {
            if hub.selected?.isRunning != true { hub.refresh() }
            return hub.screens[d.id]?.picture != nil && hub.screens[d.id]?.isLive == true
        }
        check(live, "live screen in the canvas")
        guard live, let screen = hub.screens[d.id] else { say("tv: FAILED \(failures)"); return }
        await ShellDriver.pause(1)
        await shot("live")
        // YCODE_IDE_B7TVUI_HOLD=<s>: print the stand-in's display socket and
        // keep the TV live that long (the Linux device window's pictures).
        if let hold = Double(ShellDriver.env["YCODE_IDE_B7TVUI_HOLD"] ?? "") {
            let socks = (try? FileManager.default.contentsOfDirectory(atPath: standIn.directory.path))?.filter { $0.hasSuffix(".sock") } ?? []
            say("tv: display \(socks.map { standIn.directory.appendingPathComponent($0).path })")
            await ShellDriver.pause(hold)
        }
        for c in DeviceControlsLayout.tvGroups.joined() { check(DeviceHubDriver.frame("hub control \(c.rawValue)") != nil, "capsule \(c.rawValue)") }
        say("tv: hello buttons \(screen.session.hello?.buttons ?? []), live \(screen.isLive)")

        // The canvas's origin in the window: the live screen's drawing fills the canvas.
        guard let canvas = DeviceHubDriver.frame("hub screen"), let remote = screen.session.remoteGeometry else {
            say("tv: FAILED no canvas or remote"); return
        }
        let ox = Double(canvas.minX), oy = Double(canvas.minY)
        func clickRemote(_ c: TVRemoteControl) async {
            let f = remote.frame(of: c)
            await OpenViewsAutomation.click(at: CGPoint(x: ox + Double(f.midX), y: oy + Double(f.midY)), window: DeviceHubDriver.window)
            await ShellDriver.pause(0.4)
        }
        say("tv: canvas origin \(ox), \(oy); remote \(remote.rect)")
        await clickRemote(.menu)
        say("tv: after Back: received \(standIn.received(d.id)), banner \(hub.banner ?? "none")")
        await clickRemote(.select)
        await clickRemote(.tv)
        // The Play/Pause capsule, where the canvas lays it out.
        let rects = DeviceControlsLayout.controlRects(DeviceControlsLayout.tvGroups, canvasWidth: Double(canvas.width), canvasHeight: Double(canvas.height))
        if let r = rects.first(where: { $0.0 == .remotePlayPause })?.1 {
            say("tv: Play/Pause capsule at \(ox + Double(r.midX)), \(oy + Double(r.midY)); its target \(DeviceHubDriver.frame("hub control remotePlayPause").map { "\($0)" } ?? "none")")
            await OpenViewsAutomation.click(at: CGPoint(x: ox + Double(r.midX), y: oy + Double(r.midY)), window: DeviceHubDriver.window)
            await ShellDriver.pause(0.5)
        }
        say("tv: after Play/Pause: received \(standIn.received(d.id)), banner \(hub.banner ?? "none")")
        // A key on the canvas: Escape is Back. Focus the canvas first (a click on the picture).
        let pic = screen.layout.screen
        await OpenViewsAutomation.click(at: CGPoint(x: ox + pic.x + pic.width / 2, y: oy + pic.y + pic.height / 2), window: DeviceHubDriver.window)
        await ShellDriver.pause(0.3)
        let menusBefore = standIn.received(d.id).filter { $0 == "button menu" }.count
        OpenViewsAutomation.press(.escape, window: DeviceHubDriver.window)
        await ShellDriver.pause(0.6)
        let got = standIn.received(d.id)
        say("tv: the device received \(got)")
        for b in ["menu", "select", "tv", "playPause"] { check(got.contains("button \(b)"), "the device received \(b)") }
        check(got.filter { $0 == "button menu" }.count > menusBefore, "Escape on the canvas is Back")
        // A press held on the remote's Back: drawn pressed.
        let back = remote.frame(of: .menu)
        OpenViewsAutomation.move(to: CGPoint(x: ox + Double(back.midX), y: oy + Double(back.midY)), window: DeviceHubDriver.window)
        await shot("live-remote")

        // Hide Remote on the live TV: the picture grows.
        let width = screen.layout.screen.width
        hub.perform(.toggleRemote)
        await ShellDriver.pause(0.8)
        check(screen.layout.screen.width > width, "the TV is bigger without the remote")
        await shot("live-no-remote")
        hub.perform(.toggleRemote)

        let running = hub.devices.first { $0.id == d.id } ?? d
        say("tv: shutting down \(running.name) (\(running.state)), can \(hub.canShutDown(running))")
        hub.shutDown(running)
        check(await DeviceHubDriver.waitFor(30) { hub.refresh(); return hub.devices.first { $0.id == d.id }?.isStopped == true }, "Shut Down stops it")
        say(failures.isEmpty ? "tv: ok" : "tv: FAILED \(failures)")
    }
}
#endif
