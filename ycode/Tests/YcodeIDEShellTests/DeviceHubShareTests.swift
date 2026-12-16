import Foundation
import Testing
@testable import YcodeIDEShell
import YcodeSimControl
import YcodeSimLink
import YcodeSimShare

/// Share… in the Linux IDE's Device Hub (docs/beta7/b7-share.md): which
/// display the share server reads for a hub device, and the popover's
/// model. ycrun is a fake.
@MainActor
struct DeviceHubShareTests {
    @Test func targetsFollowTheBackend() {
        let running = DeviceHubDevice(host: "thor", name: "iPhone Duo", deviceType: "iphone-duo", runtime: "/r/iOS-27.1-24A1/RuntimeRoot", state: "running")
        // A paired host over Ycode's link: the link's display.
        let store = LinkStore(directory: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ysh-link-\(UUID().uuidString)"))
        let t = DeviceHubShellModel.shareTarget(running, backend: DeviceHubLinkBackend(store: store))
        #expect(t?.upstream == .link(host: "thor", device: "iPhone Duo") && t?.name == "iPhone Duo")
        // A stand-in device's own display socket once it is started.
        var stopped = running
        stopped.state = "shutdown"
        let standIn = DeviceHubStandInBackend(devices: [stopped], bootSeconds: 0)
        #expect(DeviceHubShellModel.shareTarget(running, backend: standIn) == nil)
        _ = standIn.boot(stopped)
        defer { _ = standIn.shutdown(stopped) }
        guard case .socket(let path)? = DeviceHubShellModel.shareTarget(running, backend: standIn)?.upstream else { Issue.record("no socket"); return }
        #expect(FileManager.default.fileExists(atPath: path))
    }

    @Test func panelRunsYcrun() async {
        actor Calls { var all: [[String]] = []; func add(_ a: [String]) { all.append(a) } }
        let calls = Calls()
        let m = SharePanelModel(runner: { args in
            await calls.add(args)
            if args[1] == "start" {
                return (1, "{\"ok\":false,\"error\":\"iPhone Duo is not booted\"}")
            }
            return (0, "{\"ok\":true,\"shares\":[]}")
        })
        m.show(SharePanelModel.Target(udid: "U1", name: "iPhone Duo", upstream: .link(host: "thor", device: "iPhone Duo")))
        m.expiry = 900
        await m.createLink()
        let all = await calls.all
        #expect(all.first == ["share", "start", "--udid", "U1", "--name", "iPhone Duo", "--mode", "watch", "--expires", "900", "--json",
                              "--link-host", "thor", "--link-device", "iPhone Duo"])
        #expect(m.failure == "iPhone Duo is not booted" && m.lastLink == nil && !m.isShared)
        await m.refresh()
        #expect(m.summary == "Not shared")
    }
}
