// Product ▸ Test (⌘U) on a Ycode simulator from the Linux IDE
// (docs/beta7/b7-simtest.md): a simulator destination of a host on Ycode's
// link runs its tests through ycodebuild, on this machine's simulator when
// the host is this machine, else on the ycrun host of the same address
// (`ycrun remote setup`, ssh with a key); the same environment `ycrun test`
// gives ycodebuild. Results stream into the test navigator and the report.

import Foundation
import YcodeBuild
import YcodeIDECore
import YcodeSimControl
import YcodeSimLink

public enum ShellSimTest {
    /// Where a link host is: its paired address, else its name.
    public static func address(ofLinkHost name: String, peers: [TrustedPeer]) -> String {
        peers.first { $0.name == name }.flatMap(LinkHost.init)?.host ?? name
    }

    /// The ycrun placement for a link host's address: this machine, or the
    /// ycrun host of that address or name; nil when ycrun knows none.
    public static func placement(address: String, linkName: String, hosts: [SimHostEntry],
                                 isThisMachine: (String) -> Bool = { ShellSimulatorDebug.isThisMachine($0) }) -> SimPlacement? {
        if isThisMachine(address) { return .local }
        let e = hosts.first { SimHostEntry.hostName(of: $0.destination) == address || $0.name == linkName || $0.name == address }
        return e.map { .remote(host: $0.name) }
    }

    /// ycodebuild's environment for a destination; nil when it is not a
    /// Ycode simulator ycrun reaches (the run then goes on unchanged).
    public static func environment(for d: Destination, store: LinkStore = LinkStore(), ycrun: YcrunEnvironment = YcrunEnvironment()) -> [String: String]? {
        guard let target = ShellRemoteRun.target(of: d) else { return nil }
        let at = address(ofLinkHost: target.host, peers: store.peers())
        guard let placed = placement(address: at, linkName: target.host, hosts: ycrun.store.remoteHosts()) else { return nil }
        do {
            let ctx = try ycrun.context(placed)
            let device = ctx.devices.first { $0.name == target.device || $0.directory == target.device }
            var e = try YcrunTest.environment(YcrunTest.Options(), context: ctx, device: device, base: ycrun.environment)
            // A device folder the host's list does not name (made by an earlier run): by its folder name.
            if device == nil, ctx.shell.run("[ -d \(shq(ctx.data + "/devices/" + target.device)) ]", timeout: 30).ok {
                e["YCODE_SIM_DEVICE"] = target.device
            }
            return e
        } catch {
            FileHandle.standardError.write(Data("ycode-ide: tests on \(d.name): \(error)\n".utf8))
            return nil
        }
    }

    /// Wires a session: the Linux IDE's simulator destinations test on Ycode's simulator.
    @MainActor public static func connect(_ session: WorkspaceSession) {
        session.simulatorTestEnvironment = { environment(for: $0) }
    }
}
