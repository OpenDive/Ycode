import Foundation
import YcodeSimFeatures

/// The inspector's view of a simulator snapshot (B7-SIMAGENT's `AXSnapshot`,
/// docs/beta7/b7-simagent.md §1): the app becomes the root ("Application"),
/// its windows and their elements the children, in VoiceOver's order.
extension AXInspectorSnapshot {
    /// The id of the root element (the app).
    public static let applicationID = "app"

    public init(live s: AXSnapshot, platform: String = "iOS", contentSize: String? = nil) {
        let name = s.app.name ?? s.app.bundleID
        let info = AXInspectorScreenInfo(appName: name, bundleID: s.app.bundleID, platform: platform, screenWidth: s.screen.width,
                                         screenHeight: s.screen.height, scale: s.screen.scale, contentSize: contentSize)
        var counter = 0
        let children = s.elements.map { AXInspectorElement(live: $0, counter: &counter) }
        let root = AXInspectorElement(id: Self.applicationID, role: "Application", label: name,
                                      frame: AXRect(x: 0, y: 0, width: s.screen.width, height: s.screen.height),
                                      isAccessibilityElement: false, children: children)
        self.init(info: info, root: root)
    }

    /// The snapshot has no elements because the app is not in front (the
    /// home screen, or an app without Ycode's UI agent): SpringBoard is not
    /// readable yet (b7-simagent.md §7).
    public static func isBackground(_ s: AXSnapshot) -> Bool {
        s.app.state == "background" || (s.elements.isEmpty && s.notes.contains { $0.contains("in the background") })
    }
}

extension AXInspectorElement {
    /// One simulator element and its children; `counter` names elements
    /// that came without a reference.
    public init(live e: AXElement, counter: inout Int) {
        counter += 1
        let id = e.ref?.description ?? "#\(counter)"
        var traits = e.traits.compactMap { AXInspectorTrait(name: $0.rawValue) }
        if e.selected && !traits.contains(.selected) { traits.append(.selected) }
        if !e.enabled && !traits.contains(.notEnabled) { traits.append(.notEnabled) }
        var kids: [AXInspectorElement] = []
        for c in e.children { kids.append(AXInspectorElement(live: c, counter: &counter)) }
        self.init(id: id, role: Self.liveRole(e.role), label: e.label, value: e.value ?? e.placeholder, hint: e.hint,
                  identifier: e.identifier, traits: traits,
                  frame: AXRect(x: e.frame.x, y: e.frame.y, width: e.frame.width, height: e.frame.height),
                  isAccessibilityElement: e.isAccessibilityElement, actions: e.actions.compactMap(AXInspectorAction.init(name:)),
                  isFocused: e.focused, children: kids)
    }

    /// The snapshot's role word as the inspector names element types
    /// ("text" → "StaticText", "group" → "Other", "navigationBar" →
    /// "NavigationBar").
    public static func liveRole(_ role: AXRole) -> String {
        switch role.rawValue {
        case "text": return "StaticText"
        case "group", "element": return "Other"
        case "collection": return "CollectionView"
        case "progress": return "ProgressIndicator"
        case "": return "Other"
        default:
            let r = role.rawValue
            return r.prefix(1).uppercased() + r.dropFirst()
        }
    }

    /// The simulator's reference for this element; nil for the app root and
    /// elements without one.
    public var liveRef: AXRef? { AXRef(id) }
}

extension AXInspectorAction {
    /// The simulator action that does it: the guest's accessibility action
    /// (`activate`, `increment`, `decrement`, `escape`, `magicTap`,
    /// `custom:<name>`), or a scroll of the element's content.
    public func liveAction(on ref: AXRef) -> AXAction {
        switch self {
        case .scrollUp: .scroll(.up, in: .ref(ref), pages: 1)
        case .scrollDown: .scroll(.down, in: .ref(ref), pages: 1)
        case .scrollLeft: .scroll(.left, in: .ref(ref), pages: 1)
        case .scrollRight: .scroll(.right, in: .ref(ref), pages: 1)
        case .magicTap: .perform("magicTap", on: .ref(ref))
        default: .perform(name, on: .ref(ref))
        }
    }
}
