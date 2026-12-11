// The Accessibility Inspector's live source (B7-AXINSPECT,
// specs/ide/accessibility-inspector.md; docs/beta7/b7-axinspect.md): the
// booted Ycode simulators of ycrun's host (this machine on arm64 Linux, else
// the simulator host over ssh), each with the app whose UI agent is in front.
// The hierarchy and the actions go through B7-SIMAGENT's agent commands
// (`SimAgentClient`, docs/beta7/b7-simagent.md §1–§4), the picture through
// the device's screenshot, the settings through its settings commands.

import Foundation
import YcodeAssetCatalog
import YcodeIDECore
import YcodeSimFeatures

public struct AXInspectorLiveSource: AXInspectorSource {
    /// ycrun's settings and runner (a new one per call: it is not Sendable).
    public var makeEnvironment: @Sendable () -> YcrunEnvironment
    private let screens = ScreenCache()

    public init(makeEnvironment: @escaping @Sendable () -> YcrunEnvironment = {
        YcrunEnvironment(out: { _ in }, err: { _ in }, outData: { _ in })
    }) {
        self.makeEnvironment = makeEnvironment
    }

    /// Makes the IDEs' inspector windows read the simulators (once).
    public static func register() {
        if AXInspectorSources.live == nil { AXInspectorSources.live = { AXInspectorLiveSource() } }
    }

    /// A client for the target's device, made where it is used (it is not Sendable).
    private func client(_ target: AXInspectorTarget) -> @Sendable () -> SimAgentClient {
        let (mk, udid) = (makeEnvironment, Self.udid(of: target))
        return { SimAgentClient(env: mk(), device: udid) }
    }

    /// The device's UDID: the part of the target's id after the host.
    static func udid(of target: AXInspectorTarget) -> String {
        target.id.split(separator: "/").last.map(String.init) ?? target.id
    }

    public func targets() async -> [AXInspectorTarget] {
        let mk = makeEnvironment
        return await Self.offMain {
            let env = mk()
            guard let ctx = try? Simctl(env: env).context() else { return [] }
            return ctx.withStates().filter { $0.state == .booted }.map { d in
                let front = Self.frontApp(SimAgentClient(env: env, device: d.udid))
                return AXInspectorTarget(id: "\(ctx.label)/\(d.udid)", deviceName: d.name, platform: d.runtime.platform,
                                         osVersion: d.runtime.version ?? "", appName: front?.name, bundleID: front?.bundleID)
            }
        }
    }

    /// The app whose agent is in front: the active one, else the last to connect.
    static func frontApp(_ c: SimAgentClient) -> (name: String, bundleID: String)? {
        guard let apps = (try? c.apps())?["apps"] as? [[String: Any]], !apps.isEmpty else { return nil }
        let a = apps.first { ($0["state"] as? String) == "active" } ?? apps[apps.count - 1]
        guard let id = a["bundleID"] as? String else { return nil }
        return ((a["name"] as? String) ?? id, id)
    }

    public func snapshot(of target: AXInspectorTarget) async throws -> AXInspectorSnapshot {
        let make = client(target)
        let (snap, size) = try await Self.offMain { () throws -> (AXSnapshot, String?) in
            let c = make()
            let r: AXActionResult
            do { r = try c.act(.snapshot) } catch { throw Self.inspectorError(error) }
            guard r.ok, let s = r.snapshot else { throw Self.inspectorError(r.message) }
            let state = (try? c.settings("settings", [])).map { SimSettingsState(lines: $0.components(separatedBy: "\n")) }
            return (s, state?.contentSize.rawValue)
        }
        if AXInspectorSnapshot.isBackground(snap) { throw AXInspectorError(AXInspectorConstants.homeScreen) }
        screens.set(target.id, width: snap.screen.width)
        return AXInspectorSnapshot(live: snap.withoutGuestIDs, platform: target.platform, contentSize: size)
    }

    public func screenshot(of target: AXInspectorTarget) async -> AXPixels? {
        let make = client(target)
        let width = screens.width(target.id)
        return await Self.offMain {
            let c = make()
            guard let png = try? c.screenshot(), let bmp = try? PNG.decode(png) else { return nil }
            let scale = width.map { Double(bmp.width) / $0 } ?? 3
            return AXPixels(width: bmp.width, height: bmp.height, scale: scale, rgba: bmp.rgba)
        }
    }

    public func perform(_ action: AXInspectorAction, on element: AXInspectorElement, target: AXInspectorTarget) async throws -> String {
        guard let ref = element.liveRef else { throw AXInspectorError("\(element.displayName) has no reference on the simulator") }
        let make = client(target)
        return try await Self.offMain {
            let c = make()
            let r: AXActionResult
            do { r = try c.act(action.liveAction(on: ref)) } catch { throw Self.inspectorError(error) }
            guard r.ok else { throw AXInspectorError(r.message) }
            return "\(action.title): \(r.message)"
        }
    }

    public func settings(of target: AXInspectorTarget) async -> AXTargetSettings {
        let make = client(target)
        return await Self.offMain {
            let c = make()
            guard let text = try? c.settings("settings", []) else { return AXTargetSettings() }
            return AXTargetSettings(state: SimSettingsState(lines: text.components(separatedBy: "\n")))
        }
    }

    public func send(_ words: [String], to target: AXInspectorTarget) async throws -> String {
        guard let verb = words.first else { throw AXInspectorError("no settings command") }
        let make = client(target)
        return try await Self.offMain {
            do { return try make().settings(verb, Array(words.dropFirst())) } catch { throw Self.inspectorError(error) }
        }
    }

    /// The device's answer as the window's status line; no agent in front
    /// (the home screen) is said as such.
    static func inspectorError(_ error: Error) -> AXInspectorError {
        inspectorError((error as? YcrunError)?.description ?? "\(error)")
    }

    static func inspectorError(_ message: String) -> AXInspectorError {
        if message.contains("no app with Ycode's UI agent") || message.contains("has no UI agent connected") {
            return AXInspectorError(AXInspectorConstants.homeScreen)
        }
        return AXInspectorError(message)
    }

    /// Runs blocking work (ssh, the control socket) off the cooperative pool.
    static func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { k in
            DispatchQueue.global(qos: .userInitiated).async {
                do { k.resume(returning: try work()) } catch { k.resume(throwing: error) }
            }
        }
    }

    static func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { k in
            DispatchQueue.global(qos: .userInitiated).async { k.resume(returning: work()) }
        }
    }
}

/// The screen width in points of each target's last snapshot (the
/// screenshot's scale).
private final class ScreenCache: @unchecked Sendable {
    private let lock = NSLock()
    private var widths: [String: Double] = [:]
    func set(_ id: String, width: Double) { lock.withLock { widths[id] = width } }
    func width(_ id: String) -> Double? { lock.withLock { widths[id] } }
}
