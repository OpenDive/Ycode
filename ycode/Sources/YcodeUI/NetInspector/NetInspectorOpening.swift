import AppKit
import YcodeBuild
import YcodeIDECore
import YcodeSimControl
import YcodeSimFeatures

// Opening the Network inspector from the Debug navigator
// (docs/beta7/b7-netinspect.md §UI): selecting the Network gauge row of a
// run on a Ycode simulator opens the window for that device, as
// `ShellNetInspectorModel.debugRowSelected` does on Linux. Other run
// destinations get the window with its "works with a Ycode simulator" text.

extension NetInspectorWindowController {
    /// The store of a Ycode simulator destination and the device's name:
    /// its device folder on the simulator host, read through the host's
    /// shell (ssh with a key, or this machine). Tests replace it.
    static var storeProvider: @MainActor (Destination) -> (NetDeviceStore, String)? = { d in
        let remote = RemoteSimulator(settings: RemoteSimulatorSettings.load(Preferences.shared.defaults), destination: d)
        let host = remote.settings.destination.trimmingCharacters(in: .whitespaces)
        let location: SimShell.Location = host.isEmpty || host == "localhost" ? .local : .ssh(destination: host)
        let shell = SimShell(location: location, ssh: remote.settings.ssh)
        return (NetDeviceStore(access: ShellNetAccess(shell: shell, devicePath: remote.remoteDevicePath)), d.name)
    }

    /// Whether a Debug navigator row is the Network gauge (under the process row).
    static func isNetworkGauge(_ item: OutlineItem) -> Bool {
        item.title == "Network" && item.badge != nil && item.children.isEmpty
            && item.rowHeight == CGFloat(DebugNavigatorLayout.gaugeRowHeight)
    }
}

extension WorkspaceWindowController {
    /// Opens the Network inspector for the run destination: its device when
    /// it is a Ycode simulator, else the window's placeholder.
    @discardableResult
    public func openNetworkInspector() -> NetInspectorWindowController {
        if let d = session.destination, d.isYcodeRemoteSimulator, let (store, name) = NetInspectorWindowController.storeProvider(d) {
            return NetInspectorWindowController.open(store: store, device: name)
        }
        return NetInspectorWindowController.openPlaceholder()
    }
}

extension NavigatorAreaController {
    /// The Debug navigator's hook (`outlineViewSelectionDidChange`): the
    /// Network gauge row opens the Network inspector.
    func openNetworkInspectorForSelectedGauge() {
        guard selectedIndex == 6, outline.selectedRowIndexes.count == 1,
              let item = outline.item(atRow: outline.selectedRow) as? OutlineItem, NetInspectorWindowController.isNetworkGauge(item),
              let wc = view.window?.windowController as? WorkspaceWindowController else { return }
        wc.openNetworkInspector()
    }
}
