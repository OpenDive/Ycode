import Foundation
import YcodeSimFeatures

/// A simulator that isn't there: one device running a small sample app
/// ("Trails") whose screen has an issue of every kind the audit checks.
/// Tests, offscreen UI tests, walks and screenshots use it; until the live
/// source is wired (B7-SIMAGENT's contract) the windows can open on it
/// with `YCODE_AXINSPECT_FIXTURE=1`. Actions change the sample's state
/// (the switch toggles, the slider moves, a tab is selected) and settings
/// are remembered, so every control of the window does something.
public actor AXFixtureSource: AXInspectorSource {
    public static let target = AXInspectorTarget(id: "fixture/ycode-axinspect-sample", deviceName: "iPhone 18 Pro", platform: "iOS",
                                                 osVersion: "27.1", appName: "Trails", bundleID: "dev.ycode.sample.trails")

    /// Whether `YCODE_AXINSPECT_FIXTURE` asks for the sample.
    public static var isRequested: Bool {
        let v = ProcessInfo.processInfo.environment["YCODE_AXINSPECT_FIXTURE"] ?? ""
        return !v.isEmpty && v != "0"
    }

    private var screen: AXInspectorSnapshot
    private var paint: [String: Paint]
    private var state = SimSettingsState()
    private var posted: [AXNotificationRecord] = []
    public private(set) var sent: [[String]] = []
    public private(set) var performed: [String] = []
    private let available: Bool

    /// How the sample draws an element: a fill, and an "ink" bar standing
    /// for its text or glyph.
    public struct Paint: Sendable {
        public var fill: AXColor?
        public var ink: AXColor?
        public init(fill: AXColor? = nil, ink: AXColor? = nil) { (self.fill, self.ink) = (fill, ink) }
    }

    /// `available: false` lists no targets (the "no simulators" state).
    public init(available: Bool = true) {
        self.available = available
        (screen, paint) = Self.sample()
    }

    public init(snapshot: AXInspectorSnapshot, paint: [String: Paint] = [:]) {
        available = true
        screen = snapshot
        self.paint = paint
    }

    public func targets() async -> [AXInspectorTarget] { available ? [Self.target] : [] }

    public func snapshot(of target: AXInspectorTarget) async throws -> AXInspectorSnapshot {
        var s = screen
        s.info.contentSize = state.contentSize.rawValue
        return s
    }

    public func screenshot(of target: AXInspectorTarget) async -> AXPixels? { Self.render(screen, paint: paint) }

    public func perform(_ action: AXInspectorAction, on element: AXInspectorElement, target: AXInspectorTarget) async throws -> String {
        performed.append("\(action.name) \(element.id)")
        func update(_ e: inout AXInspectorElement) -> Bool {
            if e.id == element.id {
                switch action {
                case .activate where e.has(.toggleButton):
                    e.value = e.value == "1" ? "0" : "1"
                case .activate where e.role == "Tab":
                    return true
                case .increment, .decrement:
                    let n = Int((e.value ?? "0").prefix { $0.isNumber }) ?? 0
                    e.value = "\(max(0, n + (action == .increment ? 1 : -1))) mi"
                default: break
                }
                return true
            }
            for i in e.children.indices where update(&e.children[i]) {
                if action == .activate, e.children[i].role == "Tab" {
                    for j in e.children.indices { e.children[j].traits.removeAll { $0 == .selected } }
                    e.children[i].traits.append(.selected)
                }
                return true
            }
            return false
        }
        guard element.actions.contains(action) || action == .activate else {
            throw AXInspectorError("\(element.displayName) doesn't answer \(action.title)")
        }
        _ = update(&screen.root)
        let changed = screen.element(element.id)
        if changed?.value != element.value {
            posted.append(AXNotificationRecord(time: Date(), name: "Value Changed", elementID: element.id, text: changed?.spokenDescription))
        } else if changed?.traits != element.traits || action == .activate {
            posted.append(AXNotificationRecord(time: Date(), name: "Layout Changed", elementID: element.id, text: changed?.spokenDescription))
        }
        return "\(action.title): \(element.displayName)"
    }

    public func settings(of target: AXInspectorTarget) async -> AXTargetSettings { AXTargetSettings(state: state) }

    public func notifications(of target: AXInspectorTarget) async -> [AXNotificationRecord]? {
        defer { posted = [] }
        return posted
    }

    public func send(_ words: [String], to target: AXInspectorTarget) async throws -> String {
        sent.append(words)
        switch try SimSettingsCommand.parse(words) {
        case .set(.accessibility(let s, let on)): state.switches[s] = on
        case .set(.contentSize(let c)): state.contentSize = c
        case .set(.colorFilter(let f, _)): state.colorFilter = f
        default: break
        }
        return "ok"
    }

    // MARK: The sample

    /// Draws the sample: white, each element's fill, then its ink bar
    /// (60 % of the width, 45 % of the height, centred).
    public static func render(_ s: AXInspectorSnapshot, paint: [String: Paint]) -> AXPixels {
        let scale = s.info.scale
        var p = AXPixels(width: Int(s.info.screenWidth * scale), height: Int(s.info.screenHeight * scale), scale: scale, fill: .white)
        for e in s.allElements {
            guard let look = paint[e.id] else { continue }
            if let f = look.fill { p.fillRect(e.frame, f) }
            if let ink = look.ink {
                let f = e.frame
                p.fillRect(AXRect(x: f.x + f.width * 0.2, y: f.y + f.height * 0.275, width: f.width * 0.6, height: f.height * 0.45), ink)
            }
        }
        return p
    }

    static func sample() -> (AXInspectorSnapshot, [String: Paint]) {
        let ink = AXColor(r: 0x1C, g: 0x1C, b: 0x1E)
        let tint = AXColor(r: 0x00, g: 0x5F, b: 0xCC)
        let pale = AXColor(r: 0xA8, g: 0xA8, b: 0xAC)
        let bar = AXColor(r: 0xF2, g: 0xF2, b: 0xF7)
        func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> AXRect { AXRect(x: x, y: y, width: w, height: h) }
        let tabs = ["Explore", "Saved", "Profile"].enumerated().map { i, name in
            AXInspectorElement(id: "tab-\(name.lowercased())", role: "Tab", label: name, traits: i == 0 ? [.button, .selected] : [.button],
                      frame: r(Double(i) * 131, 770, 131, 50), actions: [.activate])
        }
        let content: [AXInspectorElement] = [
            AXInspectorElement(id: "title", role: "StaticText", label: "Today\u{2019}s Hikes", traits: [.header, .staticText], frame: r(20, 64, 353, 41),
                      text: AXTextInfo(fontSize: 34, isBold: true, lines: 0, scalesWithDynamicType: true)),
            AXInspectorElement(id: "hero", role: "Image", identifier: "hero_photo", traits: [.image], frame: r(20, 118, 353, 190)),
            AXInspectorElement(id: "trail-name", role: "StaticText", label: "Pine Ridge Loop", traits: [.staticText], frame: r(20, 322, 240, 26),
                      text: AXTextInfo(fontSize: 20, isBold: true, lines: 0, scalesWithDynamicType: true)),
            AXInspectorElement(id: "favorite", role: "Button", traits: [.button], frame: r(306, 322, 28, 28), actions: [.activate]),
            AXInspectorElement(id: "share", role: "Button", label: "share_icon", traits: [.button], frame: r(343, 322, 30, 30), actions: [.activate]),
            AXInspectorElement(id: "details", role: "StaticText", label: "4.2 mi \u{00B7} Moderate \u{00B7} Updated 2 hours ago", traits: [.staticText],
                      frame: r(20, 352, 250, 20), text: AXTextInfo(fontSize: 15, lines: 1, scalesWithDynamicType: true)),
            AXInspectorElement(id: "elevation", role: "StaticText", label: "Elevation gain 1,240 ft", traits: [.staticText], frame: r(20, 378, 200, 18),
                      text: AXTextInfo(fontSize: 13, lines: 1, scalesWithDynamicType: false)),
            AXInspectorElement(id: "start", role: "Button", label: "Start Hike", hint: "Starts recording your route.", identifier: "startButton",
                      traits: [.button], frame: r(20, 412, 353, 50), actions: [.activate],
                      text: AXTextInfo(fontSize: 17, isBold: true, lines: 1, scalesWithDynamicType: true),
                      userInputLabels: ["Start Hike", "Start", "Go"], language: "en"),
            AXInspectorElement(id: "distance", role: "Slider", label: "Distance", value: "5 mi", identifier: "distanceSlider", traits: [.adjustable],
                      frame: r(20, 486, 353, 44), actions: [.activate]),
            AXInspectorElement(id: "alerts", role: "Switch", label: "Trail alerts button", value: "0", traits: [.button, .toggleButton],
                      frame: r(20, 546, 353, 44), actions: [.activate]),
            AXInspectorElement(id: "synced", role: "StaticText", label: "Last synced 5 minutes ago", traits: [.staticText], frame: r(20, 606, 220, 18),
                      isAccessibilityElement: false, text: AXTextInfo(fontSize: 13, lines: 1, scalesWithDynamicType: true)),
        ]
        let root = AXInspectorElement(id: "app", role: "Application", label: "Trails", frame: r(0, 0, 393, 852), isAccessibilityElement: false, children: [
            AXInspectorElement(id: "window", role: "Window", frame: r(0, 0, 393, 852), isAccessibilityElement: false, children: [
                AXInspectorElement(id: "content", role: "Other", identifier: "trailList", frame: r(0, 54, 393, 700), isAccessibilityElement: false, children: content),
                AXInspectorElement(id: "tab-bar", role: "TabBar", traits: [.tabBar], frame: r(0, 770, 393, 82), isAccessibilityElement: false, children: tabs),
            ]),
        ])
        let info = AXInspectorScreenInfo(appName: "Trails", bundleID: target.bundleID, platform: "iOS", screenWidth: 393, screenHeight: 852, scale: 2,
                                  contentSize: ContentSize.large.rawValue)
        let paint: [String: Paint] = [
            "title": Paint(ink: ink),
            "hero": Paint(fill: AXColor(r: 0x3A, g: 0x6E, b: 0x4F)),
            "trail-name": Paint(ink: ink),
            "favorite": Paint(ink: tint),
            "share": Paint(ink: tint),
            "details": Paint(ink: pale),
            "elevation": Paint(ink: AXColor(r: 0x63, g: 0x63, b: 0x66)),
            "start": Paint(fill: tint, ink: .white),
            "distance": Paint(ink: tint),
            "alerts": Paint(ink: ink),
            "synced": Paint(ink: AXColor(r: 0x3C, g: 0x3C, b: 0x43)),
            "tab-bar": Paint(fill: bar),
            "tab-explore": Paint(ink: tint),
            "tab-saved": Paint(ink: AXColor(r: 0x8E, g: 0x8E, b: 0x93)),
            "tab-profile": Paint(ink: AXColor(r: 0x8E, g: 0x8E, b: 0x93)),
        ]
        return (AXInspectorSnapshot(info: info, root: root), paint)
    }
}
