import Foundation
import Testing
import YcodeIDECore
@testable import YcodeSimControl

/// B7-RT272: `ycrun simctl list runtimes` names the 27.2 runtimes and the
/// device types each offers.
@Suite struct Runtime272SimctlTests {
    @Test func identifiersAndNames() {
        let ios = SimRuntime(platform: "iOS", version: "27.2", build: "24B8117", root: "/rt/iOS-27.2-24B8117/RuntimeRoot")
        #expect(ios.identifier == "iOS-27-2" && ios.name == "iOS 27.2")
        #expect(ios.matches("com.apple.CoreSimulator.SimRuntime.iOS-27-2") && ios.matches("27.2"))
        let watch = SimRuntime(platform: "watchOS", version: "27.2", build: "24S118", root: "/rt/watchOS-27.2-24S118/RuntimeRoot")
        #expect(watch.identifier == "watchOS-27-2")
        let xr = SimRuntime(platform: "visionOS", version: "27.2", build: "24N120", root: "/rt/xrOS-27.2-24N120/RuntimeRoot")
        #expect(xr.name == "visionOS 27.2")
    }

    @Test func supportedDeviceTypesPerRuntime() {
        func ids(_ p: String, _ v: String) -> [String] { SimDeviceTypes.supported(on: SimRuntime(platform: p, version: v, root: "/r")).map(\.id) }
        #expect(ids("iOS", "27.2") == ["iphone-duo", "iphone-18-pro", "ipad-a16", "ipad-pro-13-m5"])
        #expect(ids("iOS", "27.1") == ["iphone-duo", "ipad-a16", "ipad-pro-13-m5"])
        #expect(ids("iOS", "27.0") == ["iphone-18-pro", "ipad-a16", "ipad-pro-13-m5"])
        #expect(ids("watchOS", "27.2").first == "apple-watch-series-12-46mm")
        #expect(ids("visionOS", "27.2") == ["vision-pro"])
        // b7-tvos: tvOS 27.2 offers both Apple TVs, the 1080p one (the default) first.
        #expect(ids("tvOS", "27.2") == ["apple-tv-4k-3rd-gen-1080p", "apple-tv-4k-3rd-gen"])
    }

    /// `create` takes the runtime's own list: the iPhone 18 Pro on 27.2
    /// (the newest that offers it), not on 27.1, which accepts the iPhone Duo only.
    @Test func createFollowsTheRuntimesDeviceTypes() {
        let h = Harness()
        let r271 = "/data/ycode/runtimes/iOS-27.1-24A94401/RuntimeRoot", r272 = "/data/ycode/runtimes/iOS-27.2-24B8117/RuntimeRoot"
        var s = RemoteSimulatorSettings(destination: "me@sim-host", dataDirectory: "/data/ycode", runtimeRoot: r271,
                                        simdPath: "/data/ycode/bin/ycode-sim")
        s.otherRuntimeRoots = [r272]
        s.save(h.defaults)
        RemoteSimulatorSettings.saveRuntimeVersion("27.1", root: r271, h.defaults)
        RemoteSimulatorSettings.saveRuntimeVersion("27.2", root: r272, h.defaults, primary: false)
        #expect(Ycrun.main(["simctl", "create", "P", "iphone-18-pro"], env: h.env()) == 0)
        #expect(RemoteSimulatorSettings.createdDevices(h.defaults).last?.runtimeRoot == r272)
        #expect(Ycrun.main(["simctl", "create", "Q", "iphone-18-pro", "iOS-27-1"], env: h.env()) == 1)
        #expect(h.err.joined().contains("does not run on iOS 27.1"))
        #expect(Ycrun.main(["simctl", "create", "D", "iphone-duo", "iOS-27-1"], env: h.env()) == 0)
        #expect(Ycrun.main(["simctl", "create", "E", "iphone-duo", "iOS-27-2"], env: h.env()) == 0)
        #expect(RemoteSimulatorSettings.createdDevices(h.defaults).count == 3)
    }
}
