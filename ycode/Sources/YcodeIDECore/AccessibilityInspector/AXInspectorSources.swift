import Foundation

/// Which source a new inspector window reads: the sample with
/// `YCODE_AXINSPECT_FIXTURE=1`, else the live simulators (the source the
/// IDE registers in `live`), else nothing to inspect.
public enum AXInspectorSources {
    /// Makes the live source (set by the IDE once the simulators' snapshot
    /// service is wired).
    nonisolated(unsafe) public static var live: (@Sendable () -> AXInspectorSource)?

    public static func standard() -> AXInspectorSource {
        if AXFixtureSource.isRequested { return AXFixtureSource() }
        return live?() ?? AXNoSource()
    }
}

/// No simulators to inspect.
public struct AXNoSource: AXInspectorSource {
    public init() {}
    public func targets() async -> [AXInspectorTarget] { [] }
    public func snapshot(of target: AXInspectorTarget) async throws -> AXInspectorSnapshot { throw AXInspectorError(AXInspectorConstants.noTargets) }
    public func screenshot(of target: AXInspectorTarget) async -> AXPixels? { nil }
    public func perform(_ action: AXInspectorAction, on element: AXInspectorElement, target: AXInspectorTarget) async throws -> String {
        throw AXInspectorError(AXInspectorConstants.noTargets)
    }
    public func settings(of target: AXInspectorTarget) async -> AXTargetSettings { AXTargetSettings() }
    public func send(_ words: [String], to target: AXInspectorTarget) async throws -> String { throw AXInspectorError(AXInspectorConstants.noTargets) }
}
