import Foundation
import Observation
import YcodeIDECore
import YcodeSimFeatures
import YcodeSimControl

/// The Accessibility Inspector's window on Linux (B7-AXINSPECT), over the
/// shared `AXInspectorModel` the macOS window uses. Views read `revision`
/// (bumped on every change of the core model) and the core's derived
/// values. No toolkit types.
@MainActor
@Observable
public final class ShellAXInspectorModel {
    @ObservationIgnored public let core: AXInspectorModel
    /// Bumped whenever the core model changes (views redraw).
    public private(set) var revision = 0
    /// The window should be open.
    public var wantsWindow = false

    public init(source: AXInspectorSource = AXInspectorSources.standard()) {
        core = AXInspectorModel(source: source)
        core.onChange = { [weak self] in self?.revision += 1 }
    }

    /// Lists the targets again (the window's Refresh and its opening).
    public func refresh() { Task { await core.refreshTargets() } }
    public func choose(_ t: AXInspectorTarget) { Task { await core.choose(t) } }
    public func perform(_ a: AXInspectorAction) { Task { await core.perform(a) } }
    public func runAudit() { Task { await core.runAudit() } }
    public func set(_ s: AXInspectorSetting, on: Bool) { Task { await core.set(s, on: on) } }
    public func setContentSize(_ c: ContentSize) { Task { await core.setContentSize(c) } }
}

/// The app's one inspector (the window's model outlives the window).
@MainActor
public enum ShellAXInspector {
    /// Replaced by tests and walks before the window opens.
    public static var makeSource: () -> AXInspectorSource = {
        AXInspectorLiveSource.register()
        return AXInspectorSources.standard()
    }
    public static var shared: ShellAXInspectorModel {
        if let m = model { return m }
        let m = ShellAXInspectorModel(source: makeSource())
        model = m
        return m
    }
    private static var model: ShellAXInspectorModel?

    /// Forgets the model (tests).
    public static func reset() { model = nil }
}

extension ShellAppModel {
    /// The Accessibility Inspector window's scene id.
    public static let accessibilityInspectorWindowID = "accessibility-inspector"

    /// Ycode ▸ Open Developer Tool ▸ Accessibility Inspector: opens the
    /// window (or brings it forward) and lists the targets.
    public func showAccessibilityInspector() {
        let m = ShellAXInspector.shared
        m.wantsWindow = true
        openWindow(Self.accessibilityInspectorWindowID)
        m.refresh()
    }
}
