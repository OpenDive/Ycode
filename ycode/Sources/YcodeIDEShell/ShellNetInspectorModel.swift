import Foundation
import Observation
import YcodeBuild
import YcodeIDECore
import YcodeSimFeatures
import YcodeSimLink

/// The Network inspector's window on Linux (docs/beta7/b7-netinspect.md),
/// over the shared `NetInspectorCore` the macOS window uses: the request
/// table with its filter, app menu, sorting and status colours; the detail
/// (Headers, Request, Response, Timing); the Mocks pane with its rule list
/// and form. It reads the device's capture once a second while the window
/// is open. Views read `revision` (bumped on every change). No toolkit types.
@MainActor
@Observable
public final class ShellNetInspectorModel {
    public static let windowID = "network-inspector"
    public static let windowTitle = NetInspectorTexts.windowTitle
    /// The window's model (one Network window, as Gauge).
    public static let shared = ShellNetInspectorModel()

    @ObservationIgnored public private(set) var core: NetInspectorCore?
    public private(set) var revision = 0
    /// Why the window has nothing to show (no device yet, the host failed).
    public private(set) var placeholder: String? = NetInspectorTexts.notYcode
    /// A message under the Mocks form (a refused value, a failed write).
    public var formMessage: String?
    /// The Linux toolkit opens windows by id (ShellAppModel.openWindow).
    @ObservationIgnored public var openWindow: (String) -> Void = { _ in }
    @ObservationIgnored private var poller: Task<Void, Never>?
    @ObservationIgnored private var reading = false

    public init() {}

    // MARK: Opening

    /// Shows the device's capture (the Network gauge row of a run on a Ycode
    /// simulator, or a test with a local device folder).
    public func show(store: NetDeviceStore, device: String) {
        let c = NetInspectorCore(store: store, deviceName: device)
        c.changed = { [weak self] in self?.revision &+= 1 }
        core = c
        placeholder = nil
        formMessage = nil
        revision &+= 1
        startPolling()
        openWindow(Self.windowID)
    }

    /// The store of a Ycode simulator destination: a link destination's
    /// device on its paired host. Nil for other destinations.
    public static func store(for destination: Destination?) -> (NetDeviceStore, String)? {
        guard let d = destination, let t = ShellRemoteRun.target(of: d), !t.device.isEmpty,
              let host = try? LinkClient().host(named: t.host) else { return nil }
        return (NetDeviceStore(access: LinkNetAccess(host: host, device: t.device)), d.name)
    }

    /// The Debug navigator's hook: the Network gauge row of a run on a Ycode
    /// simulator opens the window. True when the row was the Network gauge.
    @discardableResult
    public static func debugRowSelected(_ id: String, destination: Destination?) -> Bool {
        guard id == "gauge:Network" else { return false }
        guard let (store, name) = store(for: destination) else {
            shared.core = nil
            shared.placeholder = NetInspectorTexts.notYcode
            shared.revision &+= 1
            shared.openWindow(windowID)
            return true
        }
        shared.show(store: store, device: name)
        return true
    }

    // MARK: Reading

    public var title: String { core.map { NetInspectorTexts.title(device: $0.deviceName) } ?? NetInspectorTexts.windowTitle }

    /// Reads the capture now (off the main actor) and applies it.
    public func refresh() async {
        guard let c = core, !reading else { return }
        reading = true
        defer { reading = false }
        await c.refresh()
    }

    func startPolling() {
        poller?.cancel()
        poller = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(NetInspectorLayout.refreshInterval))
            }
        }
    }

    /// The window closed: stop reading.
    public func windowClosed() {
        poller?.cancel()
        poller = nil
    }

    // MARK: Actions

    func perform(_ work: @escaping @MainActor (NetInspectorCore) async throws -> Void) {
        guard let c = core else { return }
        Task {
            do { try await work(c); formMessage = nil } catch { formMessage = "\(error)" }
            await refresh()
            revision &+= 1
        }
    }

    public func togglePause() {
        perform { try await $0.setPaused(!$0.paused) }
    }

    public func clear() { perform { try await $0.clear() } }

    public func select(_ id: String?) { core?.select(id) }
    public func sort(by column: NetColumn) { core?.sort(by: column) }

    public var filter: String {
        get { _ = revision; return core?.filter ?? "" }
        set { core?.filter = newValue; revision &+= 1 }
    }

    public func setApp(_ app: String?) { core?.app = app; revision &+= 1 }
    public func setShowSockets(_ on: Bool) { core?.showSockets = on; revision &+= 1 }
    public func setPane(_ p: NetInspectorCore.Pane) { core?.show(p) }
    public func setTab(_ t: NetInspectorCore.DetailTab) { core?.show(t) }

    /// The selected response's image as a file the Linux toolkit can load
    /// (it reads images from files): `<temp>/ycode-net-<pid>/<id>.<ext>`.
    public func imageFile(for r: NetRecord) -> URL? {
        guard let data = core?.responseImage(r) else { return nil }
        let ext = r.contentType.contains("png") ? "png" : (r.contentType.contains("jpeg") || r.contentType.contains("jpg") ? "jpg" : "")
        guard !ext.isEmpty else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-net-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = r.id.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        let url = dir.appendingPathComponent(String(safe) + "." + ext)
        if !FileManager.default.fileExists(atPath: url.path) { try? data.write(to: url) }
        return url
    }

    /// Writes the HAR of the shown requests to `path`.
    public func exportHAR(to path: String) -> Bool {
        guard let c = core else { return false }
        return (try? c.har().write(to: URL(fileURLWithPath: path))) != nil
    }

    // MARK: Mocks

    public func mockThis(_ id: String) {
        guard let c = core, let r = c.capture.records.first(where: { $0.id == id }), r.kind == .http else { return }
        formMessage = nil
        c.newRule(from: r)
    }

    public func addRule() { formMessage = nil; core?.newRule() }
    public func selectRule(_ id: String?) { formMessage = nil; core?.selectRule(id) }

    public func editDraft(_ change: (inout NetRuleDraft) -> Void) {
        guard var d = core?.draft else { return }
        change(&d)
        core?.draft = d
        revision &+= 1
    }

    public func applyDraft() {
        guard let c = core else { return }
        Task {
            do { formMessage = try await c.applyDraft() } catch { formMessage = "\(error)" }
            revision &+= 1
        }
    }

    public func revertDraft() {
        guard let c = core else { return }
        formMessage = nil
        if c.draft?.isNew == true { c.selectRule(nil) } else { c.selectRule(c.selectedRuleID) }
    }

    public func removeRule(_ id: String) { perform { try await $0.removeRule(id) } }
    public func setRule(_ id: String, enabled: Bool) { perform { try await $0.setRule(id, enabled: enabled) } }
}
