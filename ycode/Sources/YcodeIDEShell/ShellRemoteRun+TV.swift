// Apple TVs of a simulator host as the Linux IDE's run destinations
// (b7-tvos; `specs/ide/destinations.md`): a TV device of a paired host is a
// tvOS simulator row (platform tvOS, `generic/platform=tvOS Simulator`), the
// destination of tvOS schemes, as the macOS IDE lists Ycode's Apple TVs.

import Foundation
import YcodeBuild
import YcodeDeviceModel
import YcodeIDECore
import YcodeSimLink

extension ShellRemoteRun {
    /// Whether a host's device is an Apple TV: its type is one of Ycode's
    /// TV types, else its runtime's folder names tvOS.
    public static func isTV(_ device: LinkDeviceInfo) -> Bool {
        if let t = YcodeSimulatorDeviceType.named(device.deviceType) { return t.isTV }
        if DeviceFrameSpec.named(typeID: device.deviceType)?.family == .tv { return true }
        return DeviceHubDevice.runtimeParts(device.runtime).platform == "tvOS"
    }

    /// The row of a host's device with its platform: an Apple TV's is a
    /// tvOS simulator row; other rows stay as they are.
    static func withPlatform(_ d: Destination, of device: LinkDeviceInfo) -> Destination {
        guard isTV(device) else { return d }
        var d = d
        d.platform = "tvOS"
        d.specifier = RemoteSimulatorTarget.tvSpecifier
        return d
    }

    /// The simulator hosts' rows a product can run on: a tvOS product's
    /// are the Apple TVs, any other product's the rest (the Linux IDE lists
    /// no destination a scheme cannot run on; its Incompatible ▸ stays
    /// empty). A host's offline row stays.
    public static func groups(_ groups: [DestinationGroup], forPlatform platform: String?) -> [DestinationGroup] {
        let tv = platform == "tvOS"
        return groups.map { g in
            var g = g
            g.destinations = g.destinations.filter { d in
                let offline = target(of: d).map { $0.device.isEmpty } ?? false
                return offline || (d.platform == "tvOS") == tv
            }
            return g
        }
    }

    /// How Run builds for a host's destination: an Apple TV's app with
    /// `scripts/ycode-tvos-build-linux` (or `YCODE_TVOS_BUILD`) into
    /// `Debug-appletvsimulator`; any other with the iOS script (or
    /// `YCODE_IOS_BUILD`) into `Debug-iphonesimulator`.
    public struct BuildRecipe: Equatable, Sendable {
        public var script: String
        public var scriptName: String
        public var variable: String
        public var platformName: String
        public var productsFolder: String
    }

    public static func buildRecipe(for d: Destination, packageRoot: URL,
                                   environment: [String: String] = ProcessInfo.processInfo.environment) -> BuildRecipe {
        let tv = d.platform == "tvOS"
        let name = tv ? "ycode-tvos-build-linux" : "ycode-ios-build-linux", variable = tv ? "YCODE_TVOS_BUILD" : "YCODE_IOS_BUILD"
        return BuildRecipe(script: environment[variable] ?? packageRoot.appendingPathComponent("scripts/" + name).path, scriptName: name,
                           variable: variable, platformName: tv ? "tvOS Simulator" : "iOS Simulator",
                           productsFolder: tv ? "Debug-appletvsimulator" : "Debug-iphonesimulator")
    }

    /// `groups(_:forPlatform:)` for the workspace's first project's platform.
    public static func groups(_ groups: [DestinationGroup], forProductOf model: WorkspaceModel) -> [DestinationGroup] {
        let proj = model.projects.keys.sorted().first.flatMap { model.projects[$0] }
        return Self.groups(groups, forPlatform: proj.flatMap { DestinationMenuModel.productPlatform(of: $0).platform })
    }
}

extension WorkspaceShellModel {
    /// Lists these destination groups in place of the ones the workspace
    /// opened with (a walk's stand-in host), each simulator host's rows
    /// filtered for the product (`ShellRemoteRun.groups(_:forProductOf:)`),
    /// and chooses the product's default among them.
    public func replaceDestinationGroups(_ groups: [DestinationGroup]) {
        let shown = [groups.first].compactMap { $0 } + ShellRemoteRun.groups(Array(groups.dropFirst()), forProductOf: session.model)
        session.model.destinationGroups = shown
        destinations = shown.flatMap(\.destinations)
        destination = ShellRemoteRun.defaultDestination(shown, model: session.model) ?? destinations.first
    }
}
