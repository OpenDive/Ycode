import Foundation
import YcodeSimFeatures

/// Something the inspector can inspect: an app on a running Ycode
/// simulator (docs: "select the name of the device on which the app is
/// running, then pick the app"; the front app by default).
public struct AXInspectorTarget: Equatable, Hashable, Sendable, Identifiable {
    /// "<host>/<device>".
    public var id: String
    public var deviceName: String
    public var platform: String
    public var osVersion: String
    /// The front app; nil: the home screen or not known yet.
    public var appName: String?
    public var bundleID: String?

    public init(id: String, deviceName: String, platform: String = "iOS", osVersion: String = "", appName: String? = nil, bundleID: String? = nil) {
        (self.id, self.deviceName, self.platform, self.osVersion, self.appName, self.bundleID) = (id, deviceName, platform, osVersion, appName, bundleID)
    }

    /// The target menu's title ("iPhone 18 Pro — Trails").
    public var title: String { appName.map { "\(deviceName) \u{2014} \($0)" } ?? deviceName }
    /// The menu's second line ("iOS 27.1").
    public var subtitle: String { osVersion.isEmpty ? platform : "\(platform) \(osVersion)" }
}

/// The Settings section's switches (spec §5, in its order), each with the
/// Ycode simulator setting it changes (§8).
public enum AXInspectorSetting: String, CaseIterable, Sendable {
    case invertColors = "invert-colors"
    case increaseContrast = "increase-contrast"
    case reduceTransparency = "reduce-transparency"
    case reduceMotion = "reduce-motion"
    case fullKeyboardAccess = "full-keyboard-access"
    case differentiateWithoutColor = "differentiate-without-color"
    case grayscale
    case buttonShapes = "button-shapes"
    case onOffLabels = "on-off-labels"
    case boldText = "bold-text"

    public var title: String {
        switch self {
        case .invertColors: "Invert colors"
        case .increaseContrast: "Increase contrast"
        case .reduceTransparency: "Reduce transparency"
        case .reduceMotion: "Reduce motion"
        case .fullKeyboardAccess: "Full Keyboard Access"
        case .differentiateWithoutColor: "Differentiate without color"
        case .grayscale: "Grayscale"
        case .buttonShapes: "Button shapes"
        case .onOffLabels: "On/Off labels"
        case .boldText: "Bold text"
        }
    }

    /// The device setting (`SimSettingsCommand`'s accessibility switches).
    public var deviceSwitch: AccessibilitySwitch? {
        switch self {
        case .increaseContrast: .increaseContrast
        case .reduceTransparency: .reduceTransparency
        case .reduceMotion: .reduceMotion
        case .buttonShapes: .showBorders
        default: nil
        }
    }

    /// A Ycode simulator can change it (§8: the others' guest keys are
    /// OPEN, so their switches stay disabled with a tooltip).
    public var isSupportedOnSimulator: Bool { deviceSwitch != nil || self == .grayscale }

    /// The settings command that turns it on or off; nil when unsupported.
    public func commandWords(on: Bool) -> [String]? {
        if let s = deviceSwitch { return ["accessibility", s.rawValue, on ? "on" : "off"] }
        if self == .grayscale { return ["ui", "color-filter", on ? "grayscale" : "none"] }
        return nil
    }
}

/// The target's settings as the Settings section shows them.
public struct AXTargetSettings: Equatable, Sendable {
    public var switches: [AXInspectorSetting: Bool] = [:]
    public var contentSize: ContentSize = .large

    public init(switches: [AXInspectorSetting: Bool] = [:], contentSize: ContentSize = .large) {
        (self.switches, self.contentSize) = (switches, contentSize)
    }

    /// From the device's `settings` answer.
    public init(state: SimSettingsState) {
        contentSize = state.contentSize
        for s in AXInspectorSetting.allCases {
            if let d = s.deviceSwitch { switches[s] = state.isOn(d) } else if s == .grayscale { switches[s] = state.colorFilter == .grayscale }
        }
    }

    public func isOn(_ s: AXInspectorSetting) -> Bool { switches[s] ?? false }

    /// The Dynamic Type command.
    public static func contentSizeWords(_ size: ContentSize) -> [String] { ["ui", "content_size", size.rawValue] }
}

/// One accessibility notification the target app posted (§3.1 Notifications).
public struct AXNotificationRecord: Equatable, Sendable, Codable {
    public var time: Date
    /// "Layout Changed", "Screen Changed", "Announcement", "Value Changed".
    public var name: String
    public var elementID: String?
    /// The announcement's text or the element's description.
    public var text: String?
    public init(time: Date, name: String, elementID: String? = nil, text: String? = nil) {
        (self.time, self.name, self.elementID, self.text) = (time, name, elementID, text)
    }
}

/// Where the inspector's data comes from: the simulators (B7-SIMAGENT's
/// accessibility snapshot and actions, over Ycode's link) or, in tests and
/// walks, `AXFixtureSource`.
public protocol AXInspectorSource: Sendable {
    /// The running Ycode simulators, each with its front app.
    func targets() async -> [AXInspectorTarget]
    /// The current screen's hierarchy.
    func snapshot(of target: AXInspectorTarget) async throws -> AXInspectorSnapshot
    /// A picture of the same screen (for contrast); nil when there is none.
    func screenshot(of target: AXInspectorTarget) async -> AXPixels?
    /// Performs an action on an element; the answer for the status line.
    func perform(_ action: AXInspectorAction, on element: AXInspectorElement, target: AXInspectorTarget) async throws -> String
    /// The device's accessibility settings and the front app's overrides.
    func settings(of target: AXInspectorTarget) async -> AXTargetSettings
    /// Sends one settings command (`SimSettingsCommand` words).
    func send(_ words: [String], to target: AXInspectorTarget) async throws -> String
    /// The notifications the target app posted since the last call; nil
    /// when the back end can't tell.
    func notifications(of target: AXInspectorTarget) async -> [AXNotificationRecord]?
}

extension AXInspectorSource {
    public func notifications(of target: AXInspectorTarget) async -> [AXNotificationRecord]? { nil }
}

/// A failure the window shows in its status line.
public struct AXInspectorError: Error, Equatable, CustomStringConvertible, Sendable {
    public var description: String
    public init(_ d: String) { description = d }
}
