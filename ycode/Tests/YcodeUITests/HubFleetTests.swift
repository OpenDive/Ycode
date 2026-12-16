import AppKit
import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeSimControl
@testable import YcodeUI

/// B7-POOL (docs/beta7/b7-pool.md §6): Device Hub's Pools section and a
/// Ycode simulator's fleet items, on the sample host (`FleetSample`: a pool
/// "ci" of three iPhone Duo devices, two saved states), offscreen. With
/// `YCODE_B7_SHOTS=<dir>` it saves pictures (never the screen).
@MainActor
@Suite(.serialized) struct HubFleetTests {
    struct Setup {
        let hub: DevicesController
        let window: NSWindow
        let runner: FleetSample.Runner
        let t: TestDefaults
        let file: URL
    }

    func make(_ tag: String, selected: String = "ci-2") async throws -> Setup {
        _ = NSApplication.shared
        let t = TestDefaults("hub-fleet-\(tag)")
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hub-fleet-\(tag)-\(UUID().uuidString).json")
        let runner = FleetSample.Runner()
        let fleetHub = try #require(FleetSample.hub(defaults: t.defaults, file: file, runner: runner))
        let s = fleetHub.host.ctx.settings
        let rows = (1...3).map { n in
            DeviceRow.ycodeRemote(RemoteSimulator(settings: s, target: s.target(directory: "ci-\(n)")), running: n != 3)
        }
        let hub = DevicesController(devices: [], simulators: rows)
        hub.defaults = t.defaults
        hub.fleet.makeHub = { fleetHub }
        let w = hub.makeWindow()
        w.isExcludedFromWindowsMenu = true
        w.setFrameAutosaveName("")
        hub.splitView.autosaveName = nil
        w.setContentSize(NSSize(width: 1100, height: 760))
        w.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        w.orderBack(nil)
        w.contentView?.layoutSubtreeIfNeeded()
        hub.placeFirstDividers()
        await hub.fleet.refresh()?.value
        if let i = hub.rows.firstIndex(where: { $0.deviceDirectory == selected }) { hub.select(row: i) }
        w.contentView?.layoutSubtreeIfNeeded()
        return Setup(hub: hub, window: w, runner: runner, t: t, file: file)
    }

    func done(_ s: Setup) {
        s.window.close()
        s.t.remove()
        try? FileManager.default.removeItem(at: s.file)
    }

    func buttons(_ v: NSView) -> [NSButton] {
        ((v as? NSButton).map { [$0] } ?? []) + v.subviews.flatMap(buttons)
    }

    func labels(_ v: NSView) -> [String] {
        var out: [String] = []
        func walk(_ v: NSView) {
            if let f = v as? NSTextField { out.append(f.stringValue) }
            if let b = v as? NSButton { out.append(b.title) }
            v.subviews.forEach(walk)
        }
        walk(v)
        return out
    }

    @Test func poolsSectionShowsThePool() async throws {
        let s = try await make("section")
        defer { done(s) }
        let pools = try #require(s.hub.poolsView)
        let text = labels(pools)
        #expect(text.contains("Pools"))
        #expect(text.contains("ci"))
        #expect(text.contains("iPhone Duo · iOS 27.2"))
        #expect(text.contains("1 ready · 1 leased · 1 resetting"))
        #expect(text.contains(FleetHubText.takeFromPool))
        let take = try #require(buttons(pools).first { $0.title == FleetHubText.takeFromPool })
        #expect(take.isEnabled)
        // The table scrolls above the section.
        #expect((s.hub.table.enclosingScrollView?.contentInsets.bottom ?? 0) > 60)
        DeviceHubR7Tests.shot(s.window, "b7-pool-mac-hub-pools.png")
    }

    @Test func leasedDeviceMenu() async throws {
        let s = try await make("menu")
        defer { done(s) }
        let row = try #require(s.hub.rows.firstIndex { $0.deviceDirectory == "ci-2" })
        let titles = s.hub.contextMenu(forRow: row).items.map(\.title)
        for t in ["Pause", "Save State…", "Restore State", "Resource Limits…", "Return to Pool"] { #expect(titles.contains(t), "\(t) in \(titles)") }
        let items = s.hub.contextMenu(forRow: row).items
        // Running: Save and Restore wait for a shut-down device.
        #expect(items.first { $0.title == "Pause" }?.isEnabled == true)
        #expect(items.first { $0.title == "Save State…" }?.isEnabled == false)
        let restore = try #require(items.first { $0.title == "Restore State" })
        #expect(restore.submenu?.items.map(\.title) == ["onboarding-done", "signed-in"])
    }

    @Test func shutDownDeviceCanSaveAndRestore() async throws {
        let s = try await make("off", selected: "ci-3")
        defer { done(s) }
        let row = try #require(s.hub.rows.firstIndex { $0.deviceDirectory == "ci-3" })
        let items = s.hub.contextMenu(forRow: row).items
        #expect(items.first { $0.title == "Pause" }?.isEnabled == false)
        #expect(items.first { $0.title == "Save State…" }?.isEnabled == true)
        #expect(items.first { $0.title == "Restore State" }?.isEnabled == true)
        #expect(!items.contains { $0.title == "Return to Pool" })
    }

    @Test func pauseRunsOnTheHostAndSaysHowLong() async throws {
        let s = try await make("pause")
        defer { done(s) }
        s.runner.answers = [("kill -STOP", SimCommandResult(status: 0, text: "YCRUN-PAUSED 830 4 57\n"))]
        let row = try #require(s.hub.rows.first { $0.deviceDirectory == "ci-2" })
        await s.hub.fleet.perform(.pause, on: row)?.value
        #expect(s.runner.commands.contains { $0.contains("kill -STOP") })
        #expect(s.hub.fleet.status == "Paused ci 2 in 0.8 ms")
        #expect(labels(try #require(s.hub.poolsView)).contains("Paused ci 2 in 0.8 ms"))
    }

    /// The fleet belongs to its hub and goes with it. It was kept in a table
    /// keyed by the hub's address, so a hub made later at a freed hub's
    /// address took over the old fleet, whose changes went to the freed hub:
    /// the new hub's Pools section never showed an action's outcome (seen on
    /// CI as `pauseRunsOnTheHostAndSaysHowLong` failing, B7-CI-FLAKES).
    @Test func fleetGoesWithItsHub() {
        weak var gone: HubFleet?
        autoreleasepool {
            let hub = DevicesController(devices: [], simulators: [])
            gone = hub.fleet
            #expect(gone != nil)
        }
        #expect(gone == nil, "the fleet outlived its hub")
    }

    @Test func saveStateAsksForAName() async throws {
        let s = try await make("save", selected: "ci-3")
        defer { done(s) }
        var asked: String?
        s.hub.fleet.askStateName = { device, suggested in
            asked = device
            #expect(suggested.hasPrefix("ci-3-"))
            return "after-login"
        }
        s.runner.answers = [("YCRUN-SAVED", SimCommandResult(status: 0, text: "YCRUN-SAVED yes 1840 full 2147483648 1073741824\n"))]
        let row = try #require(s.hub.rows.first { $0.deviceDirectory == "ci-3" })
        // The save asks the launcher which saved run the device has.
        s.runner.answers.append(("YCODE_WARM_QUERY", SimCommandResult(status: 0, text: """
            YCODE-WARM fingerprint \(String(repeating: "a", count: 64))
            YCODE-WARM snapshots /data/sim/snapshots/ci-3
            YCODE-WARM runs /data/sim/runs/ci-3
            YCODE-WARM simd /data/ycode/bin/ycode-simd
            YCODE-WARM timeout-ms 1500000
            """)))
        await s.hub.fleet.perform(.saveState, on: row)?.value
        #expect(asked == row.name)
        #expect(s.runner.commands.contains { $0.contains("after-login") && $0.contains("YCRUN-SAVED") })
        #expect(s.hub.fleet.status?.hasPrefix("Saved ci 3 as after-login") == true)
    }

    @Test func limitsSheetAppliesTheChoice() async throws {
        let s = try await make("limits")
        defer { done(s) }
        var shown: FleetLimits.DeviceLimits?
        s.hub.fleet.askLimits = { _, summary, current in
            shown = current
            #expect(summary.contains("memory 6.0 GB, 4 CPUs"))
            return .init(memory: 8 << 30, cpus: 2)
        }
        let row = try #require(s.hub.rows.first { $0.deviceDirectory == "ci-2" })
        await s.hub.fleet.perform(.limits, on: row)?.value
        #expect(shown == .init(memory: 6 << 30, cpus: 4))
        #expect(s.runner.commands.contains { $0.contains("memory=8G") && $0.contains("cpu-quota=200%") && $0.contains("ci-2.conf") })
    }
}
