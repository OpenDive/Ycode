import Foundation
import YcodeBuild

// Apple TV on Ycode's simulator in the IDEs (b7-tvos, `docs/beta7/b7-tvos.md`
// §2.1): the TV device types, the tvOS runtime roots' Apple TVs (Device Hub
// rows and run destinations of tvOS schemes, as the watches are for watchOS
// schemes, `specs/ide/destinations.md`), and how a runtime root is known to
// be a tvOS one.

extension YcodeSimulatorDeviceType {
    static func tv(_ id: String, _ name: String) -> YcodeSimulatorDeviceType {
        var t = YcodeSimulatorDeviceType(id: id, name: name, minRuntimeVersion: "16.1")
        t.platform = "tvOS"
        return t
    }

    /// Apple TV 4K (3rd generation) (at 1080p): ycode-simd's default TV
    /// (1920 × 1080 at scale 1).
    public static let appleTV4K1080p = tv("apple-tv-4k-3rd-gen-1080p", "Apple TV 4K (3rd generation) (at 1080p)")
    /// Apple TV 4K (3rd generation): the 4K display (3840 × 2160 at scale 2).
    public static let appleTV4K = tv("apple-tv-4k-3rd-gen", "Apple TV 4K (3rd generation)")

    /// The Apple TV types, the default first (ycode-simd's `TVDeviceTypes`).
    public static let tvs: [YcodeSimulatorDeviceType] = [appleTV4K1080p, appleTV4K]

    /// The TV types a tvOS runtime of this version offers (both run on
    /// every tvOS runtime Ycode boots); the first is the default.
    public static func tvs(onRuntimeVersion version: String?) -> [YcodeSimulatorDeviceType] {
        tvs.filter { $0.runs(onRuntimeVersion: version) }
    }

    /// An Apple TV type.
    public var isTV: Bool { platform == "tvOS" }
}

extension RemoteSimulatorTarget {
    /// An Apple TV target (a tvOS runtime): a run destination of tvOS schemes.
    public var isTV: Bool { deviceType.isTV }

    /// The generic tvOS simulator destination's specifier (builds use the
    /// `appletvsimulator` SDK).
    public static let tvSpecifier = "generic/platform=tvOS Simulator"
}

extension RemoteSimulatorSettings {
    /// Whether a runtime's own name says tvOS: "tvOS-27.2-24K150",
    /// "tvOS_27.2.simruntime", "AppleTVOS…" (the last path component that
    /// names the runtime, `runtimeName(inPath:)`).
    static func runtimeNameIsTV(_ name: String) -> Bool {
        name.range(of: "tvOS", options: .caseInsensitive) != nil || name.range(of: "appletv", options: .caseInsensitive) != nil
    }

    /// The Apple TVs: for each tvOS runtime root the TV types it offers,
    /// each with its own device directory `<deviceName>-<type id>-<runtime
    /// version>`, then the TVs the user created (Add Device ▸ Apple TV…,
    /// `ycrun simctl create`). Device Hub rows and run destinations of
    /// tvOS schemes.
    public var tvTargets: [RemoteSimulatorTarget] {
        var out: [RemoteSimulatorTarget] = []
        for root in allRuntimeRoots where runtimePlatform(forRoot: root) == "tvOS" {
            let version = runtimeVersion(forRoot: root)
            for type in YcodeSimulatorDeviceType.tvs(onRuntimeVersion: version) {
                let dir = "\(deviceName)-\(type.id)-\(RemoteSimulatorTarget.runtimeTag(root: root, version: version))"
                out.append(RemoteSimulatorTarget(runtimeRoot: root, runtimeVersion: version, deviceType: type,
                                                 deviceDirectoryName: dir, isPrimary: false))
            }
        }
        return out + createdTargets.filter(\.isTV)
    }
}
