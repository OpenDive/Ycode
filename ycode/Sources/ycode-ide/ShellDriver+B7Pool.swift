import Foundation
import SwiftUI
import YcodeIDEShell
import YcodeSimControl

// B7-POOL's walk (docs/beta7/b7-pool.md §6), started from ShellDriver:
//
//   YCODE_IDE_B7POOL=<p>     open Device Hub, photograph the Pools section,
//                            a running device's menu (Pause, Save State…,
//                            Restore State, Resource Limits…, Return to
//                            Pool), its Restore State submenu, the Resource
//                            Limits sheet and a shut-down device's Save
//                            State sheet. Photographs <p>-*.png; prints one
//                            "b7pool: …" line per check and "b7pool: ok" or
//                            "b7pool: FAILED …".
//   YCODE_IDE_POOL_SAMPLE=1  the sample host (`FleetSample`, the macOS
//                            test's), with stand-in devices; otherwise the
//                            hosts ycrun knows and their real pools.

#if os(Linux)
extension ShellDriver {
    static func b7PoolWalk(_ app: ShellAppModel, prefix: String) async {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            say("b7pool: \(what) \(ok ? "yes" : "NO")")
            if !ok { failures.append(what) }
        }
        let hub = app.deviceHub
        let fleet = DeviceHubFleet.shared
        let sample = env["YCODE_IDE_POOL_SAMPLE"] == "1"
        if sample {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7pool-walk-\(getpid()).json")
            let suite = "ycode-b7pool-walk-\(getpid())"
            guard let defaults = UserDefaults(suiteName: suite), let h = FleetSample.hub(defaults: defaults, file: file) else {
                say("b7pool: FAILED no sample host"); return
            }
            fleet.hubs = { [h] }
            let host = DeviceHubFleet.hostName(h)
            let rt = FleetSample.runtimeRoot
            let standIn = DeviceHubStandInBackend(devices: (1...3).map {
                DeviceHubDevice(host: host, name: "ci \($0)", deviceType: "iphone-duo", runtime: rt, state: "shutdown")
            })
            for n in 1...2 { _ = standIn.boot(DeviceHubDevice(host: host, name: "ci \(n)", deviceType: "iphone-duo", runtime: rt, state: "shutdown")) }
            hub.backend = standIn
        }
        say("b7pool: host \(sample ? "sample" : "ycrun's hosts")")
        app.performMenuAction("showDevices:")
        let w = { OpenViewsAutomation.windowIndex(sceneID: ShellAppModel.deviceHubWindowID) ?? 1 }
        check(await DeviceHubDriver.waitFor(10) { OpenViewsAutomation.windowIndex(sceneID: ShellAppModel.deviceHubWindowID) != nil }, "hub window shown")
        check(await DeviceHubDriver.waitFor(30) { hub.loaded }, "devices listed")
        await fleet.refresh().value
        check(await DeviceHubDriver.waitFor(30) { !fleet.poolRows.isEmpty }, "pools listed")
        say("b7pool: pools \(fleet.poolRows.map { "\($0.row.name): \($0.row.summary)" })")
        func shot(_ name: String, popups: Bool = false) async {
            await pause(0.8)
            let path = "\(prefix)-\(name).png"
            say("b7pool \(name): " + (popups ? OpenViewsAutomation.screenshotWithPopups(w(), to: path) : OpenViewsAutomation.screenshot(w(), to: path)))
        }
        // A leased, running device: the sample's ci 2, or the first leased member of a real pool.
        let leased = fleet.snapshots.values.flatMap { s in s.pools.flatMap { p in p.members.filter { $0.state == .leased }.map { FleetMember.name(pool: p.name, index: $0.index) } } }
        let running = sample ? "ci 2" : leased.first ?? hub.devices.first { $0.isRunning }?.name ?? ""
        guard let d = hub.devices.first(where: { $0.name == running }) else {
            say("b7pool: FAILED no running device (\(hub.devices.map(\.name)))"); return
        }
        check(await DeviceHubDriver.click("hub row \(d.name)"), "row \(d.name) selected")
        check(DeviceHubDriver.frame("hub pools") != nil, "Pools section shown")
        await shot("pools")

        // The row's menu: the fleet items after Open in New Window.
        let titles = fleet.items(for: d).map(\.title)
        say("b7pool: items \(titles)")
        check(titles.contains(FleetHubText.pause) || titles.contains(FleetHubText.resume), "Pause or Resume")
        check(titles.contains(FleetHubText.saveState) && titles.contains(FleetHubText.restoreState) && titles.contains(FleetHubText.limits),
              "Save State…, Restore State, Resource Limits…")
        if sample { check(titles.contains(FleetHubText.returnToPool), "Return to Pool on a leased device") }
        check(await DeviceHubDriver.click("hub row \(d.name)", button: 3), "row menu opened")
        await shot("menu", popups: true)
        if let r = OpenViewsAutomation.texts().first(where: { $0.inPopup && $0.text == FleetHubText.restoreState }) {
            OpenViewsAutomation.move(to: CGPoint(x: r.frame.midX, y: r.frame.midY))
            await pause(0.8)
            await shot("menu-restore", popups: true)
        }
        OpenViewsAutomation.press(.escape)
        await pause(0.4)
        if OpenViewsAutomation.texts().contains(where: { $0.inPopup }) { _ = await DeviceHubDriver.click("hub title") }
        check(!OpenViewsAutomation.texts().contains { $0.inPopup }, "row menu closed")

        // Resource Limits… (the sheet; Cancel leaves the limits alone).
        fleet.perform(.limits, on: d)
        check(await DeviceHubDriver.waitFor(5) { DeviceHubDriver.frame("hub limits") != nil }, "Resource Limits sheet shown")
        await shot("limits")
        check(await DeviceHubDriver.click("hub limits cancel"), "Resource Limits cancelled")

        // Save State… on a shut-down device (the sample's ci 3).
        if let off = hub.devices.first(where: { $0.isStopped }) {
            check(await DeviceHubDriver.click("hub row \(off.name)"), "row \(off.name) selected")
            check(fleet.items(for: off).first { $0.title == FleetHubText.saveState }?.enabled == true, "Save State… enabled when shut down")
            fleet.perform(.saveState, on: off)
            check(await DeviceHubDriver.waitFor(5) { DeviceHubDriver.frame("hub save state") != nil }, "Save State sheet shown")
            if let f = DeviceHubDriver.frame("hub save state name") {
                await OpenViewsAutomation.click(at: CGPoint(x: f.midX, y: f.midY), window: w())
                OpenViewsAutomation.type("after-login", window: w())
            }
            await shot("save-state")
            check(await DeviceHubDriver.click("hub save state cancel"), "Save State cancelled")
        }
        if sample {
            // Take Device on the sample's pool (its answer is the sample's: nothing is leased).
            check(DeviceHubDriver.frame("hub pool ci take") != nil, "Take Device shown")
        }
        await shot("end")
        say(failures.isEmpty ? "b7pool: ok" : "b7pool: FAILED \(failures)")
    }
}
#endif
