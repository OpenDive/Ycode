import Foundation
import Observation
import YcodeSimControl
import YcodeSimShare

/// Share… in the Linux IDE's Device Hub (docs/beta7/b7-share.md): where a
/// running device's display is, for the share server (`ycrun share start`
/// with `--socket`, `--ssh` or `--link-host`), and the popover's state.
@MainActor
@Observable
public final class DeviceHubSharing {
    public static let shared = DeviceHubSharing()
    public let panel = SharePanelModel()
    /// The popover is open.
    public var shown = false
    /// The panel's `layoutKey` the open popover was sized for (OpenViews'
    /// pop-ups keep the size they opened with).
    public var presentedKey: String?

    public init() {}

    /// Opens the popover for a device (nothing to share when it is not running).
    public func open(_ d: DeviceHubDevice?, in model: DeviceHubShellModel) {
        panel.show(d.flatMap { model.shareTarget(for: $0) })
        shown = true
        Task { await panel.refresh() }
    }
}

extension DeviceHubShellModel {
    /// The share server's view of a device: its display socket on this
    /// machine, on a simulator host over ssh, or the link's display.
    public func shareTarget(for d: DeviceHubDevice) -> SharePanelModel.Target? {
        guard d.isRunning else { return nil }
        return Self.shareTarget(d, backend: backend)
    }

    nonisolated static func shareTarget(_ d: DeviceHubDevice, backend: any DeviceHubBackend) -> SharePanelModel.Target? {
        if let all = backend as? DeviceHubAllHostsBackend {
            let (b, o) = all.route(d)
            return shareTarget(o, backend: b)
        }
        if let sim = backend as? DeviceHubSimHostBackend {
            guard let (ctx, dev) = sim.resolve(d) else { return nil }
            let socket = ctx.remote(dev).displaySocketPath
            return SharePanelModel.Target(udid: dev.udid, name: d.name,
                                          upstream: ctx.entry.isLocal ? .socket(path: socket) : .ssh(destination: ctx.settings.destination, socket: socket))
        }
        if let standIn = backend as? DeviceHubStandInBackend, let path = standIn.displaySocket(d.id) {
            return SharePanelModel.Target(udid: ShareFolders.safe("stand-in-" + d.name), name: d.name, upstream: .socket(path: path))
        }
        if backend is DeviceHubLinkBackend {
            return SharePanelModel.Target(udid: ShareFolders.safe(d.host + "-" + d.name), name: d.name, upstream: .link(host: d.host, device: d.name))
        }
        return nil
    }
}
