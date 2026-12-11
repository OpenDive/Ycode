// The Apple TV device types (b7-tvos; docs/beta7/b7-tvos.md). Two types run
// on tvOS 27.2: Apple TV 4K (3rd generation) with a 3840 × 2160 display at
// scale 2, and the same box "at 1080p", 1920 × 1080 at scale 1, Ycode's
// default (the brief's 1080p display; the 4K one is the option).
//
// **Provisional Ycode decisions.** No spec describes the tvOS runtime's
// device-type files yet (an observation round for them is a question in
// docs/beta7/b7-tvos.md §8). The values below are public facts (the model
// identifier AppleTV14,1, the A15's Metal GPU family Apple 8, the 3840 ×
// 2160 and 1920 × 1080 display modes, a 1920 × 1080 point UI) and Ycode's
// own choices made the way the other records make them: software keys true
// as on every record (accessibility, application installation,
// international settings: an app's `UIRequiredDeviceCapabilities` is
// checked against them), the hardware a TV box lacks false (cellular,
// telephony, GPS, compass, motion, microphone, battery, biometrics), and
// everything else absent. Ycode ships no device-type file, chrome or mask.

import Foundation

extension DeviceType {
    /// The hardware features of a TV type (the host's input and display
    /// services read these): a remote instead of a touch screen.
    static let tvFeatures: Set<String> = ["dev.ycode.hid.tv-remote"]

    /// One Apple TV record.
    static func appleTV(id: String, name: String, screen: DeviceScreen) -> DeviceType {
        let model = "AppleTV14,1"
        let fallbacks = "APPLE7:APPLE6:APPLE5:APPLE4:APPLE3:APPLE3v1:APPLE2:APPLE1:GLES2,0"
        let values: [String: CapabilityValue] = [
            "ArtworkTraits": .dictionary([
                "ArtworkDeviceIdiom": .string("tv"),
                "ArtworkDeviceProductDescription": .string("Apple TV 4K"),
                "ArtworkDeviceScaleFactor": .real(screen.scale),
                "ArtworkDeviceSubType": .integer(screen.height),
                "ArtworkDisplayGamut": .string("P3"),
                "ArtworkDynamicDisplayMode": .string("0"),
                "DevicePerformanceMemoryClass": .integer(4),
                "GraphicsFeatureSetClass": .string("APPLE8"),
                "GraphicsFeatureSetFallbacks": .string(fallbacks),
            ]),
            "ScreenDimensionsCapability": .dictionary([
                "main-screen-class": .integer(0),
                "main-screen-height": .integer(screen.height),
                "main-screen-orientation": .real(0),
                "main-screen-pitch": .integer(Int(screen.pitch)),
                "main-screen-scale": .real(screen.scale),
                "main-screen-width": .integer(screen.width),
            ]),
            "idiom": .string("tv"),
            "modelIdentifier": .string(model),
            "ThinningProductType": .string(model),
            "device-name": .string("Apple TV Simulator"),
            "DeviceCornerRadius": .real(0),
            "HomeButtonType": .integer(0),
            "memoryClass": .integer(4),
            "subtype": .integer(screen.height),
            "software-dimming-alpha": .integer(0),
            "graphicsClass": .integer(3),
            "displayGamut": .string("P3"),
            "graphicsFeatureSetClass": .string("APPLE8"),
            "graphicsFeatureSetFallbacks": .string(fallbacks),
        ]
        let trueKeys = [
            "720p", "1080p", "accessibility", "applicationInstallation", "arm64", "ASTC", "bluetooth", "bluetooth-le",
            "encrypted-data-partition", "gamekit", "HEVCDecoder8bitSupported", "HEVCDecoder10bitSupported",
            "HEVCDecoder12bitSupported", "international-settings", "location-services", "metal", "peer-peer", "wifi",
        ] + (screen.scale >= 2 ? ["hidpi"] : [])
        let falseKeys = [
            "accelerometer", "always-on-time", "cellular-data", "contains-cellular-radio", "DeviceSupportsDynamicIsland",
            "gas-gauge-battery", "GPSCapability", "ipad", "magnetometer", "microphone", "pearl-id", "sms", "telephony",
            "touch-id", "watch-companion",
        ]
        var type = DeviceType(id: id, name: name, family: .tv, modelIdentifier: model, productClass: "J255",
                              legacyAssetSuffix: "", screen: screen, extendedDisplayProperties: false, pointerSystem: false,
                              capabilities: capabilities(values, true: trueKeys, false: falseKeys))
        type.platform = .tvOS
        type.minRuntimeVersion = "16.1"
        type.features = tvFeatures
        return type
    }

    /// Apple TV 4K (3rd generation) (at 1080p): the default TV.
    static let appleTV4K1080p = appleTV(id: "apple-tv-4k-3rd-gen-1080p", name: "Apple TV 4K (3rd generation) (at 1080p)",
                                        screen: DeviceScreen(width: 1920, height: 1080, scale: 1.0, pitch: 72.0))
    /// Apple TV 4K (3rd generation): the 4K display.
    static let appleTV4K = appleTV(id: "apple-tv-4k-3rd-gen", name: "Apple TV 4K (3rd generation)",
                                   screen: DeviceScreen(width: 3840, height: 2160, scale: 2.0, pitch: 72.0))

    /// Every TV type, the default first.
    static let tvs: [DeviceType] = [appleTV4K1080p, appleTV4K]
}
