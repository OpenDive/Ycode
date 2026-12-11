// Ycode's UI automation for UI test bundles on the Ycode simulator
// (specs/ide/testing.md, "UI tests"; docs/beta7/b7-simtest.md).
//
// The simulator has no UI automation service, so a UI test bundle runs
// inside the app it tests, loaded by this agent like a hosted bundle. Before
// its tests run, the agent gives the public UI testing API (`XCUIApplication`,
// `XCUIElement`, `XCUIElementQuery`, as documented on developer.apple.com)
// Ycode's own implementations: queries resolve against the app's
// accessibility tree (UIKit's public `UIAccessibility` properties: elements,
// containers, labels, identifiers, values, traits, frames), and actions use
// public API (`UIControl.sendActions(for:)`, `accessibilityActivate()`,
// `UIKeyInput.insertText(_:)`), each followed by a turn of the main run loop
// so the app's updates land before the next query. The selectors are the
// API's documented Objective-C names; nothing of the frameworks' own code is
// used.
//
// Not yet: launching a second copy of the app (`launch()` after the first is
// an activation: the app runs once per simulator run), `launchArguments` and
// `launchEnvironment` (kept, not applied), screenshots, coordinates and
// gestures other than tap, double tap, press and swipe (swipes scroll the
// enclosing scroll view by a page).
#if canImport(UIKit)
import Foundation
import ObjectiveC
import UIKit

/// One node of the app's accessibility tree, read on the main thread.
final class UINode {
    let object: NSObject
    let type: UInt
    let identifier: String
    let label: String
    let value: String?
    let placeholder: String?
    let frame: CGRect
    let enabled: Bool
    let selected: Bool
    var children: [UINode] = []
    weak var parent: UINode?

    init(object: NSObject, type: UInt, identifier: String, label: String, value: String?, placeholder: String?,
         frame: CGRect, enabled: Bool, selected: Bool) {
        (self.object, self.type, self.identifier, self.label, self.value) = (object, type, identifier, label, value)
        (self.placeholder, self.frame, self.enabled, self.selected) = (placeholder, frame, enabled, selected)
    }

    var descendants: [UINode] { children.flatMap { [$0] + $0.descendants } }

    /// The values an `NSPredicate` of a test sees (`label`, `identifier`, …).
    var attributes: NSDictionary {
        let d = NSMutableDictionary()
        d["label"] = label
        d["identifier"] = identifier
        d["value"] = value ?? NSNull()
        d["title"] = ""
        d["placeholderValue"] = placeholder ?? NSNull()
        d["elementType"] = NSNumber(value: type)
        d["isEnabled"] = NSNumber(value: enabled)
        d["enabled"] = NSNumber(value: enabled)
        d["isSelected"] = NSNumber(value: selected)
        d["selected"] = NSNumber(value: selected)
        return d
    }

    var summary: String {
        let name = UIElementType.name(type)
        var s = "\(name), {{\(Int(frame.minX)), \(Int(frame.minY))}, {\(Int(frame.width)), \(Int(frame.height))}}"
        if !identifier.isEmpty { s += ", identifier: '\(identifier)'" }
        if !label.isEmpty { s += ", label: '\(label)'" }
        if let value, !value.isEmpty { s += ", value: \(value)" }
        return s
    }
}

/// `XCUIElement.ElementType` raw values (the public enumeration's order).
enum UIElementType {
    static let any: UInt = 0, other: UInt = 1, application: UInt = 2, group: UInt = 3, window: UInt = 4, sheet: UInt = 5
    static let alert: UInt = 7, button: UInt = 9, keyboard: UInt = 19, key: UInt = 20, navigationBar: UInt = 21, tabBar: UInt = 22
    static let toolbar: UInt = 24, table: UInt = 26, collectionView: UInt = 32, slider: UInt = 33, pageIndicator: UInt = 34
    static let progressIndicator: UInt = 35, activityIndicator: UInt = 36, segmentedControl: UInt = 37, picker: UInt = 38
    static let pickerWheel: UInt = 39, switchType: UInt = 40, toggle: UInt = 41, link: UInt = 42, image: UInt = 43, icon: UInt = 44
    static let searchField: UInt = 45, scrollView: UInt = 46, staticText: UInt = 48, textField: UInt = 49, secureTextField: UInt = 50
    static let datePicker: UInt = 51, textView: UInt = 52, webView: UInt = 58, cell: UInt = 75, stepper: UInt = 79, tab: UInt = 80

    /// The query properties of `XCUIElementTypeQueryProvider` and their types.
    static let queryProperties: [(String, UInt)] = [
        ("buttons", button), ("staticTexts", staticText), ("textFields", textField), ("secureTextFields", secureTextField),
        ("textViews", textView), ("images", image), ("icons", icon), ("switches", switchType), ("toggles", toggle),
        ("sliders", slider), ("cells", cell), ("tables", table), ("collectionViews", collectionView), ("scrollViews", scrollView),
        ("navigationBars", navigationBar), ("tabBars", tabBar), ("toolbars", toolbar), ("alerts", alert), ("sheets", sheet),
        ("otherElements", other), ("groups", group), ("windows", window), ("links", link), ("searchFields", searchField),
        ("segmentedControls", segmentedControl), ("pickers", picker), ("pickerWheels", pickerWheel), ("datePickers", datePicker),
        ("steppers", stepper), ("keyboards", keyboard), ("keys", key), ("pageIndicators", pageIndicator),
        ("progressIndicators", progressIndicator), ("activityIndicators", activityIndicator), ("webViews", webView), ("tabs", tab),
    ]

    static func name(_ t: UInt) -> String {
        switch t {
        case application: return "Application"
        case window: return "Window"
        case button: return "Button"
        case staticText: return "StaticText"
        case textField: return "TextField"
        case secureTextField: return "SecureTextField"
        case image: return "Image"
        case switchType: return "Switch"
        case cell: return "Cell"
        case navigationBar: return "NavigationBar"
        case scrollView: return "ScrollView"
        case table: return "Table"
        default: return "Other"
        }
    }
}

/// Reads the app's accessibility tree.
/// Accessibility identifiers as the app sets them. Without the system
/// accessibility layer an identifier the app sets may not read back, so the
/// agent keeps its own copy from the setter (installed at the agent's start,
/// before the app's code runs).
enum UIIdentifiers {
    nonisolated(unsafe) private static var key: UInt8 = 0
    nonisolated(unsafe) private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        for name in ["UIView", "UIBarItem", "UIImage", "UIAccessibilityElement"] {
            guard let cls = NSClassFromString(name) else { continue }
            let sel = NSSelectorFromString("setAccessibilityIdentifier:")
            guard let m = class_getInstanceMethod(cls, sel) else { continue }
            typealias Setter = @convention(c) (AnyObject, Selector, NSString?) -> Void
            let original = unsafeBitCast(method_getImplementation(m), to: Setter.self)
            let block: @convention(block) (AnyObject, NSString?) -> Void = { me, id in
                objc_setAssociatedObject(me, &key, id, .OBJC_ASSOCIATION_COPY_NONATOMIC)
                original(me, sel, id)
            }
            class_replaceMethod(cls, sel, imp_implementationWithBlock(block), method_getTypeEncoding(m))
        }
    }

    /// The identifier the object reports, else the one the app set.
    static func identifier(_ o: NSObject) -> String {
        if let id = (o as? UIAccessibilityIdentification)?.accessibilityIdentifier, !id.isEmpty { return id }
        return objc_getAssociatedObject(o, &key) as? String ?? ""
    }
}

enum UITree {
    /// The application node: its windows, key window first.
    static func snapshot() -> UINode {
        let app = UINode(object: UIApplication.shared, type: UIElementType.application, identifier: "",
                         label: Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "",
                         value: nil, placeholder: nil, frame: UIScreen.main.bounds, enabled: true, selected: false)
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .filter { !$0.isHidden }
            .sorted { $0.isKeyWindow && !$1.isKeyWindow }
        for w in windows {
            let node = UINode(object: w, type: UIElementType.window, identifier: UIIdentifiers.identifier(w), label: "",
                              value: nil, placeholder: nil, frame: w.frame, enabled: true, selected: false)
            node.children = walkChildren(of: w, depth: 0)
            node.children.forEach { $0.parent = node }
            node.parent = app
            app.children.append(node)
        }
        return app
    }

    /// An element's accessibility children: `accessibilityElements`, the
    /// container methods, else a view's visible subviews.
    static func children(of o: NSObject) -> [NSObject] {
        if let els = o.accessibilityElements, !els.isEmpty { return els.compactMap { $0 as? NSObject } }
        let n = o.accessibilityElementCount()
        if n > 0, n != NSNotFound { return (0..<n).compactMap { o.accessibilityElement(at: $0) as? NSObject } }
        if let v = o as? UIView { return v.subviews.filter { !$0.isHidden && $0.alpha > 0.01 } }
        return []
    }

    static func walkChildren(of o: NSObject, depth: Int) -> [UINode] {
        guard depth < 60 else { return [] }
        return children(of: o).flatMap { walk($0, depth: depth + 1) }
    }

    /// An accessibility element is a leaf with its attributes; a container
    /// with an identifier (or a known kind) is a node; other containers are
    /// flattened into their children, as the accessibility tree shows them.
    static func walk(_ o: NSObject, depth: Int) -> [UINode] {
        if o.isAccessibilityElement || isElementByKind(o) {
            let n = node(o)
            // Cells and text views keep their parts as children.
            if n.type == UIElementType.cell { n.children = walkChildren(of: o, depth: depth); n.children.forEach { $0.parent = n } }
            return [n]
        }
        let kids = walkChildren(of: o, depth: depth)
        let id = (o as? UIAccessibilityIdentification)?.accessibilityIdentifier ?? ""
        let kind = containerType(o)
        guard !id.isEmpty || kind != UIElementType.other else { return kids }
        let n = node(o, type: kind)
        n.children = kids
        kids.forEach { $0.parent = n }
        return [n]
    }

    /// Views UIKit makes accessibility elements once its accessibility
    /// layer is loaded (VoiceOver, Accessibility Inspector); in an app
    /// without it they still answer `false`, so the walk decides by kind.
    static func isElementByKind(_ o: NSObject) -> Bool {
        guard let v = o as? UIView, !v.isHidden, v.alpha > 0.01, v.accessibilityElementsHidden == false else { return false }
        switch v {
        case is UILabel, is UIButton, is UITextField, is UITextView, is UISwitch, is UISlider, is UISegmentedControl, is UIStepper,
             is UIActivityIndicatorView, is UIProgressView, is UIPageControl: return true
        case let i as UIImageView: return i.image != nil && i.superview is UIButton == false
        default: return false
        }
    }

    /// The label UIKit's accessibility layer would give: the label's text,
    /// the button's title, the text field's placeholder is separate.
    static func kindLabel(_ o: NSObject) -> String? {
        switch o {
        case let l as UILabel: return l.text
        case let b as UIButton: return b.configuration?.title ?? b.currentTitle ?? b.titleLabel?.text ?? b.currentImage?.accessibilityIdentifier
        case let c as UISegmentedControl: return c.selectedSegmentIndex >= 0 ? c.titleForSegment(at: c.selectedSegmentIndex) : nil
        default: return nil
        }
    }

    /// The tree in short (`type:identifier:label`), for a query that found nothing.
    static func outline(_ root: UINode, limit: Int = 60) -> String {
        root.descendants.prefix(limit).map { "\(UIElementType.name($0.type)):\($0.identifier):\($0.label)" }.joined(separator: " | ")
    }

    static func containerType(_ o: NSObject) -> UInt {
        switch o {
        case is UINavigationBar: return UIElementType.navigationBar
        case is UITabBar: return UIElementType.tabBar
        case is UIToolbar: return UIElementType.toolbar
        case is UITableView: return UIElementType.table
        case is UICollectionView: return UIElementType.collectionView
        case is UITableViewCell, is UICollectionViewCell: return UIElementType.cell
        case is UIScrollView: return UIElementType.scrollView
        default: return UIElementType.other
        }
    }

    static func elementType(_ o: NSObject) -> UInt {
        switch o {
        case let f as UITextField: return f.isSecureTextEntry ? UIElementType.secureTextField : UIElementType.textField
        case is UITextView: return UIElementType.textView
        case is UISwitch: return UIElementType.switchType
        case is UISlider: return UIElementType.slider
        case is UISegmentedControl: return UIElementType.segmentedControl
        case is UIStepper: return UIElementType.stepper
        case is UISearchBar: return UIElementType.searchField
        case is UIActivityIndicatorView: return UIElementType.activityIndicator
        case is UIProgressView: return UIElementType.progressIndicator
        case is UIPageControl: return UIElementType.pageIndicator
        case is UITableViewCell, is UICollectionViewCell: return UIElementType.cell
        case is UIImageView: return UIElementType.image
        default: break
        }
        let t = o.accessibilityTraits
        if t.contains(.searchField) { return UIElementType.searchField }
        if t.contains(.keyboardKey) { return UIElementType.key }
        if t.contains(.toggleButton) { return UIElementType.switchType }
        if t.contains(.button) { return UIElementType.button }
        if t.contains(.link) { return UIElementType.link }
        if t.contains(.adjustable) { return UIElementType.slider }
        if t.contains(.image) { return UIElementType.image }
        if t.contains(.staticText) || t.contains(.header) { return UIElementType.staticText }
        if o is UILabel { return UIElementType.staticText }
        if o is UIButton { return UIElementType.button }
        return UIElementType.other
    }

    static func node(_ o: NSObject, type: UInt? = nil) -> UINode {
        let t = o.accessibilityTraits
        var value = o.accessibilityValue
        if value == nil, let s = o as? UISwitch { value = s.isOn ? "1" : "0" }
        if value == nil, let f = o as? UITextField { value = f.text }
        if value == nil, let v = o as? UITextView { value = v.text }
        let frame = o.accessibilityFrame == .zero ? ((o as? UIView).map { $0.convert($0.bounds, to: nil) } ?? .zero) : o.accessibilityFrame
        return UINode(object: o, type: type ?? elementType(o), identifier: UIIdentifiers.identifier(o),
                      label: o.accessibilityLabel ?? kindLabel(o) ?? "", value: value, placeholder: (o as? UITextField)?.placeholder, frame: frame,
                      enabled: !t.contains(.notEnabled) && ((o as? UIControl)?.isEnabled ?? true), selected: t.contains(.selected))
    }
}

/// A query: a chain of steps from the application.
final class UIQuerySpec: NSObject {
    enum Step {
        case descendants(UInt)
        case children(UInt)
        case identifier(String)
        case typeAndIdentifier(UInt, String?)
        case predicate(NSPredicate)
        case containing(UInt, String?)
        case containingPredicate(NSPredicate)
    }
    let steps: [Step]
    init(_ steps: [Step]) { self.steps = steps }

    func adding(_ s: Step) -> UIQuerySpec { UIQuerySpec(steps + [s]) }

    static func matches(_ n: UINode, type: UInt) -> Bool { type == UIElementType.any || n.type == type }

    /// XCUI matches an identifier against the element's identifier and label
    /// (and a text field's placeholder).
    static func matches(_ n: UINode, identifier: String) -> Bool {
        n.identifier == identifier || n.label == identifier || n.placeholder == identifier
    }

    func resolve(from root: UINode) -> [UINode] {
        var set = [root]
        for s in steps {
            switch s {
            case .descendants(let t): set = unique(set.flatMap(\.descendants).filter { Self.matches($0, type: t) })
            case .children(let t): set = unique(set.flatMap(\.children).filter { Self.matches($0, type: t) })
            case .identifier(let id): set = set.filter { Self.matches($0, identifier: id) }
            case .typeAndIdentifier(let t, let id): set = set.filter { n in Self.matches(n, type: t) && (id.map { Self.matches(n, identifier: $0) } ?? true) }
            case .predicate(let p): set = set.filter { p.evaluate(with: $0.attributes) }
            case .containing(let t, let id):
                set = set.filter { n in n.descendants.contains { d in Self.matches(d, type: t) && (id.map { Self.matches(d, identifier: $0) } ?? true) } }
            case .containingPredicate(let p): set = set.filter { n in n.descendants.contains { p.evaluate(with: $0.attributes) } }
            }
        }
        return set
    }

    private func unique(_ nodes: [UINode]) -> [UINode] {
        var seen = Set<ObjectIdentifier>()
        return nodes.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }
}

/// What a Ycode-backed element stands for: the application, or a query's
/// match (its first, or the one at an index).
final class UIElementSpec: NSObject {
    let query: UIQuerySpec?
    let index: Int?
    let isApplication: Bool
    var launchArguments: [String] = []
    var launchEnvironment: [String: String] = [:]
    var launched = false

    init(query: UIQuerySpec?, index: Int?, isApplication: Bool = false) {
        (self.query, self.index, self.isApplication) = (query, index, isApplication)
    }

    func resolve() -> UINode? {
        let root = UITree.snapshot()
        guard let query else { return root }
        let all = query.resolve(from: root)
        if let index { return index < all.count ? all[index] : nil }
        return all.first
    }
}

/// Installs the implementations on the API's classes, once.
enum UIAutomation {
    nonisolated(unsafe) static var installed = false
    nonisolated(unsafe) static var queryKey: UInt8 = 0
    nonisolated(unsafe) static var elementKey: UInt8 = 0
    nonisolated(unsafe) static var report: ([String: Any]) -> Void = { _ in }

    /// Settles the app after an action or between polls.
    static func settle(_ seconds: TimeInterval = 0.25) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    // MARK: Objects of the API's classes carrying Ycode's specs

    static func make(_ className: String) -> NSObject? {
        guard let cls = NSClassFromString(className) else { return nil }
        // +alloc without -init: the instance only carries the spec.
        return (cls as AnyObject).perform(NSSelectorFromString("alloc"))?.takeRetainedValue() as? NSObject
    }

    static func query(_ spec: UIQuerySpec) -> NSObject? {
        guard let q = make("XCUIElementQuery") else { return nil }
        objc_setAssociatedObject(q, &queryKey, spec, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return q
    }

    static func element(_ spec: UIElementSpec) -> NSObject? {
        guard let e = make("XCUIElement") else { return nil }
        objc_setAssociatedObject(e, &elementKey, spec, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return e
    }

    static func querySpec(_ o: AnyObject) -> UIQuerySpec { objc_getAssociatedObject(o, &queryKey) as? UIQuerySpec ?? UIQuerySpec([]) }

    static func elementSpec(_ o: AnyObject) -> UIElementSpec {
        if let s = objc_getAssociatedObject(o, &elementKey) as? UIElementSpec { return s }
        // An application made before install, or by the API itself.
        let s = UIElementSpec(query: nil, index: nil, isApplication: true)
        objc_setAssociatedObject(o, &elementKey, s, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return s
    }

    /// The query an element's own query properties start from.
    static func base(of o: AnyObject) -> UIQuerySpec {
        if let q = objc_getAssociatedObject(o, &queryKey) as? UIQuerySpec { return q }
        let e = elementSpec(o)
        guard let q = e.query else { return UIQuerySpec([]) }
        // A bound element: its match, then the next steps (first match only).
        return q.adding(.predicate(NSPredicate(value: true)))
    }

    // MARK: Install

    static func replace(_ cls: AnyClass, _ name: String, _ block: Any) {
        let sel = NSSelectorFromString(name)
        let imp = imp_implementationWithBlock(block)
        if let m = class_getInstanceMethod(cls, sel) {
            class_replaceMethod(cls, sel, imp, method_getTypeEncoding(m))
        } else {
            class_replaceMethod(cls, sel, imp, "@@:")
        }
    }

    /// Returns false when the API's classes are not loaded (a bundle that
    /// does not link the UI testing API).
    @discardableResult
    static func install(report: @escaping ([String: Any]) -> Void) -> Bool {
        guard let elementClass: AnyClass = NSClassFromString("XCUIElement"), let queryClass: AnyClass = NSClassFromString("XCUIElementQuery"),
              let appClass: AnyClass = NSClassFromString("XCUIApplication") else { return false }
        Self.report = report
        guard !installed else { return true }
        installed = true
        installApplication(appClass)
        installElement(elementClass)
        installQuery(queryClass)
        for cls in [elementClass, queryClass] { installTypeQueries(cls) }
        report(["kind": "uiAutomation", "status": "installed"])
        return true
    }

    typealias InitIMP = @convention(c) (Unmanaged<AnyObject>, Selector) -> Unmanaged<AnyObject>?
    typealias InitWithIMP = @convention(c) (Unmanaged<AnyObject>, Selector, Unmanaged<AnyObject>?) -> Unmanaged<AnyObject>?

    static func installApplication(_ cls: AnyClass) {
        // -init and -initWithBundleIdentifier: consume and return the
        // receiver (+1); the instance is kept, with the application's spec.
        let initIMP: InitIMP = { me, _ in
            objc_setAssociatedObject(me.takeUnretainedValue(), &UIAutomation.elementKey, UIElementSpec(query: nil, index: nil, isApplication: true),
                                     .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return me
        }
        let initWithIMP: InitWithIMP = { me, _, _ in
            objc_setAssociatedObject(me.takeUnretainedValue(), &UIAutomation.elementKey, UIElementSpec(query: nil, index: nil, isApplication: true),
                                     .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return me
        }
        for (name, imp) in [("init", unsafeBitCast(initIMP, to: IMP.self)), ("initWithBundleIdentifier:", unsafeBitCast(initWithIMP, to: IMP.self)),
                            ("initPrivateWithPath:bundleID:", unsafeBitCast(initWithIMP, to: IMP.self))] {
            let sel = NSSelectorFromString(name)
            guard let m = class_getInstanceMethod(cls, sel) else { continue }
            class_replaceMethod(cls, sel, imp, method_getTypeEncoding(m))
        }
        replace(cls, "launch", { (me: AnyObject) in
            let s = elementSpec(me)
            if s.launched { report(["kind": "uiAutomation", "note": "launch() again: the app keeps running (one launch per run)"]) }
            s.launched = true
            settle(0.5)
        } as @convention(block) (AnyObject) -> Void)
        replace(cls, "activate", { (_: AnyObject) in settle() } as @convention(block) (AnyObject) -> Void)
        replace(cls, "terminate", { (me: AnyObject) in elementSpec(me).launched = false } as @convention(block) (AnyObject) -> Void)
        replace(cls, "state", { (me: AnyObject) -> UInt in elementSpec(me).launched ? 4 : 4 } as @convention(block) (AnyObject) -> UInt)
        replace(cls, "launchArguments", { (me: AnyObject) -> NSArray in elementSpec(me).launchArguments as NSArray } as @convention(block) (AnyObject) -> NSArray)
        replace(cls, "setLaunchArguments:", { (me: AnyObject, a: NSArray?) in
            elementSpec(me).launchArguments = (a as? [String]) ?? []
        } as @convention(block) (AnyObject, NSArray?) -> Void)
        replace(cls, "launchEnvironment", { (me: AnyObject) -> NSDictionary in elementSpec(me).launchEnvironment as NSDictionary } as @convention(block) (AnyObject) -> NSDictionary)
        replace(cls, "setLaunchEnvironment:", { (me: AnyObject, d: NSDictionary?) in
            elementSpec(me).launchEnvironment = (d as? [String: String]) ?? [:]
        } as @convention(block) (AnyObject, NSDictionary?) -> Void)
    }

    static func installElement(_ cls: AnyClass) {
        func node(_ me: AnyObject) -> UINode? { elementSpec(me).resolve() }
        replace(cls, "exists", { (me: AnyObject) -> Bool in node(me) != nil } as @convention(block) (AnyObject) -> Bool)
        replace(cls, "waitForExistenceWithTimeout:", { (me: AnyObject, timeout: Double) -> Bool in
            let end = Date().addingTimeInterval(timeout)
            repeat {
                if node(me) != nil { return true }
                settle(0.1)
            } while Date() < end
            return node(me) != nil
        } as @convention(block) (AnyObject, Double) -> Bool)
        replace(cls, "waitForNonExistenceWithTimeout:", { (me: AnyObject, timeout: Double) -> Bool in
            let end = Date().addingTimeInterval(timeout)
            repeat {
                if node(me) == nil { return true }
                settle(0.1)
            } while Date() < end
            return node(me) == nil
        } as @convention(block) (AnyObject, Double) -> Bool)
        replace(cls, "label", { (me: AnyObject) -> NSString in (node(me)?.label ?? "") as NSString } as @convention(block) (AnyObject) -> NSString)
        replace(cls, "identifier", { (me: AnyObject) -> NSString in (node(me)?.identifier ?? "") as NSString } as @convention(block) (AnyObject) -> NSString)
        replace(cls, "title", { (_: AnyObject) -> NSString in "" } as @convention(block) (AnyObject) -> NSString)
        replace(cls, "value", { (me: AnyObject) -> AnyObject? in node(me)?.value as NSString? } as @convention(block) (AnyObject) -> AnyObject?)
        replace(cls, "placeholderValue", { (me: AnyObject) -> NSString? in node(me)?.placeholder as NSString? } as @convention(block) (AnyObject) -> NSString?)
        replace(cls, "elementType", { (me: AnyObject) -> UInt in node(me)?.type ?? 0 } as @convention(block) (AnyObject) -> UInt)
        replace(cls, "isEnabled", { (me: AnyObject) -> Bool in node(me)?.enabled ?? false } as @convention(block) (AnyObject) -> Bool)
        replace(cls, "isSelected", { (me: AnyObject) -> Bool in node(me)?.selected ?? false } as @convention(block) (AnyObject) -> Bool)
        replace(cls, "isHittable", { (me: AnyObject) -> Bool in
            guard let n = node(me) else { return false }
            return n.enabled && !n.frame.isEmpty && n.frame.intersects(UIScreen.main.bounds)
        } as @convention(block) (AnyObject) -> Bool)
        replace(cls, "frame", { (me: AnyObject) -> CGRect in node(me)?.frame ?? .zero } as @convention(block) (AnyObject) -> CGRect)
        replace(cls, "debugDescription", { (me: AnyObject) -> NSString in
            guard let n = node(me) else { return "No matches found for the element" }
            func lines(_ n: UINode, _ indent: String) -> [String] { [indent + n.summary] + n.children.flatMap { lines($0, indent + "  ") } }
            return lines(n, "→").joined(separator: "\n") as NSString
        } as @convention(block) (AnyObject) -> NSString)
        replace(cls, "firstMatch", { (me: AnyObject) -> AnyObject? in me } as @convention(block) (AnyObject) -> AnyObject?)
        replace(cls, "tap", { (me: AnyObject) in perform(me, "tap") { tap($0) } } as @convention(block) (AnyObject) -> Void)
        replace(cls, "doubleTap", { (me: AnyObject) in perform(me, "double tap") { tap($0); tap($0) } } as @convention(block) (AnyObject) -> Void)
        replace(cls, "pressForDuration:", { (me: AnyObject, _: Double) in perform(me, "press") { tap($0) } } as @convention(block) (AnyObject, Double) -> Void)
        replace(cls, "typeText:", { (me: AnyObject, text: NSString) in
            perform(me, "type text") { n in type(String(text), into: n) }
        } as @convention(block) (AnyObject, NSString) -> Void)
        for (name, dir) in [("swipeUp", 0), ("swipeDown", 1), ("swipeLeft", 2), ("swipeRight", 3)] {
            replace(cls, name, { (me: AnyObject) in perform(me, "swipe") { swipe($0, direction: dir) } } as @convention(block) (AnyObject) -> Void)
        }
    }

    static func installQuery(_ cls: AnyClass) {
        func resolve(_ me: AnyObject) -> [UINode] { querySpec(me).resolve(from: UITree.snapshot()) }
        replace(cls, "count", { (me: AnyObject) -> Int in resolve(me).count } as @convention(block) (AnyObject) -> Int)
        replace(cls, "element", { (me: AnyObject) -> AnyObject? in element(UIElementSpec(query: querySpec(me), index: nil)) } as @convention(block) (AnyObject) -> AnyObject?)
        replace(cls, "firstMatch", { (me: AnyObject) -> AnyObject? in element(UIElementSpec(query: querySpec(me), index: 0)) } as @convention(block) (AnyObject) -> AnyObject?)
        replace(cls, "elementBoundByIndex:", { (me: AnyObject, i: Int) -> AnyObject? in
            element(UIElementSpec(query: querySpec(me), index: i))
        } as @convention(block) (AnyObject, Int) -> AnyObject?)
        replace(cls, "allElementsBoundByIndex", { (me: AnyObject) -> NSArray in
            let q = querySpec(me)
            return (0..<resolve(me).count).compactMap { element(UIElementSpec(query: q, index: $0)) } as NSArray
        } as @convention(block) (AnyObject) -> NSArray)
        replace(cls, "allElementsBoundByAccessibilityElement", { (me: AnyObject) -> NSArray in
            let q = querySpec(me)
            return (0..<resolve(me).count).compactMap { element(UIElementSpec(query: q, index: $0)) } as NSArray
        } as @convention(block) (AnyObject) -> NSArray)
        replace(cls, "objectForKeyedSubscript:", { (me: AnyObject, key: NSString) -> AnyObject? in
            element(UIElementSpec(query: querySpec(me).adding(.identifier(String(key))), index: nil))
        } as @convention(block) (AnyObject, NSString) -> AnyObject?)
        replace(cls, "matchingIdentifier:", { (me: AnyObject, key: NSString) -> AnyObject? in
            query(querySpec(me).adding(.identifier(String(key))))
        } as @convention(block) (AnyObject, NSString) -> AnyObject?)
        replace(cls, "matchingType:identifier:", { (me: AnyObject, t: UInt, key: NSString?) -> AnyObject? in
            query(querySpec(me).adding(.typeAndIdentifier(t, key.map(String.init))))
        } as @convention(block) (AnyObject, UInt, NSString?) -> AnyObject?)
        replace(cls, "matchingPredicate:", { (me: AnyObject, p: NSPredicate) -> AnyObject? in
            query(querySpec(me).adding(.predicate(p)))
        } as @convention(block) (AnyObject, NSPredicate) -> AnyObject?)
        replace(cls, "elementMatchingType:identifier:", { (me: AnyObject, t: UInt, key: NSString?) -> AnyObject? in
            element(UIElementSpec(query: querySpec(me).adding(.typeAndIdentifier(t, key.map(String.init))), index: nil))
        } as @convention(block) (AnyObject, UInt, NSString?) -> AnyObject?)
        replace(cls, "elementMatchingPredicate:", { (me: AnyObject, p: NSPredicate) -> AnyObject? in
            element(UIElementSpec(query: querySpec(me).adding(.predicate(p)), index: nil))
        } as @convention(block) (AnyObject, NSPredicate) -> AnyObject?)
        replace(cls, "containingType:identifier:", { (me: AnyObject, t: UInt, key: NSString?) -> AnyObject? in
            query(querySpec(me).adding(.containing(t, key.map(String.init))))
        } as @convention(block) (AnyObject, UInt, NSString?) -> AnyObject?)
        replace(cls, "containingPredicate:", { (me: AnyObject, p: NSPredicate) -> AnyObject? in
            query(querySpec(me).adding(.containingPredicate(p)))
        } as @convention(block) (AnyObject, NSPredicate) -> AnyObject?)
        replace(cls, "debugDescription", { (me: AnyObject) -> NSString in
            resolve(me).map(\.summary).joined(separator: "\n") as NSString
        } as @convention(block) (AnyObject) -> NSString)
    }

    /// `buttons`, `staticTexts`, …, `descendantsMatchingType:` and
    /// `childrenMatchingType:` on elements and queries.
    static func installTypeQueries(_ cls: AnyClass) {
        for (name, type) in UIElementType.queryProperties {
            replace(cls, name, { (me: AnyObject) -> AnyObject? in query(base(of: me).adding(.descendants(type))) } as @convention(block) (AnyObject) -> AnyObject?)
        }
        replace(cls, "descendantsMatchingType:", { (me: AnyObject, t: UInt) -> AnyObject? in
            query(base(of: me).adding(.descendants(t)))
        } as @convention(block) (AnyObject, UInt) -> AnyObject?)
        replace(cls, "childrenMatchingType:", { (me: AnyObject, t: UInt) -> AnyObject? in
            query(base(of: me).adding(.children(t)))
        } as @convention(block) (AnyObject, UInt) -> AnyObject?)
    }

    // MARK: Actions

    /// Resolves the element (waiting a moment for it, as the API does) and
    /// runs the action; a missing element is a test failure at the caller.
    static func perform(_ me: AnyObject, _ what: String, _ action: (UINode) -> Void) {
        let spec = elementSpec(me)
        var node = spec.resolve()
        let end = Date().addingTimeInterval(5)
        while node == nil, Date() < end {
            settle(0.1)
            node = spec.resolve()
        }
        guard let node else {
            let root = UITree.snapshot()
            report(["kind": "uiAutomation", "action": what, "status": "noMatch", "windows": root.children.count, "tree": UITree.outline(root)])
            fail("Failed to \(what): no matching element was found.")
            return
        }
        report(["kind": "uiAutomation", "action": what, "element": node.summary])
        action(node)
        settle()
    }

    /// A failure in the running test (`-[XCTestCase recordIssue:]` through
    /// the public `XCTIssue`, else the older `recordFailure…`).
    static func fail(_ message: String) {
        guard let caseClass: AnyClass = NSClassFromString("XCTestCase"),
              let current = TestAgent.currentTestCase, (current as? NSObject)?.isKind(of: caseClass) == true else { return }
        let sel = NSSelectorFromString("recordFailureWithDescription:inFile:atLine:expected:")
        guard let m = class_getMethodImplementation(object_getClass(current), sel) else { return }
        typealias F = @convention(c) (AnyObject, Selector, NSString, NSString?, Int, Bool) -> Void
        unsafeBitCast(m, to: F.self)(current, sel, message as NSString, nil, 0, true)
    }

    static func tap(_ n: UINode) {
        if let c = n.object as? UIControl, c.isEnabled {
            if c is UITextField || c is UISearchTextField { _ = c.becomeFirstResponder(); return }
            c.sendActions(for: .touchUpInside)
            if let s = c as? UISwitch { s.setOn(!s.isOn, animated: false); s.sendActions(for: .valueChanged) }
            return
        }
        if let v = n.object as? UITextView { _ = v.becomeFirstResponder(); return }
        if n.object.accessibilityActivate() { return }
        // A view that is not an accessibility element: the control under
        // the element's centre.
        let p = CGPoint(x: n.frame.midX, y: n.frame.midY)
        for w in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows) where !w.isHidden {
            guard let hit = w.hitTest(w.convert(p, from: nil), with: nil) else { continue }
            var v: UIView? = hit
            while let cur = v, !(cur is UIControl) { v = cur.superview }
            if let c = v as? UIControl { c.sendActions(for: .touchUpInside); return }
        }
    }

    static func type(_ text: String, into n: UINode) {
        if let r = n.object as? UIResponder, !r.isFirstResponder { _ = r.becomeFirstResponder() }
        if let input = n.object as? UIKeyInput {
            for ch in text {
                if ch == "\u{8}" { input.deleteBackward() } else { input.insertText(String(ch)) }
            }
            (n.object as? UITextField)?.sendActions(for: .editingChanged)
            return
        }
        report(["kind": "uiAutomation", "action": "type text", "status": "notTextInput"])
    }

    /// Scrolls the enclosing scroll view by most of a page.
    static func swipe(_ n: UINode, direction: Int) {
        var v: UIView? = n.object as? UIView
        while let cur = v, !(cur is UIScrollView) { v = cur.superview }
        guard let s = v as? UIScrollView else { return }
        var o = s.contentOffset
        let page = s.bounds.size
        switch direction {
        case 0: o.y += page.height * 0.8   // swipe up shows what is below
        case 1: o.y -= page.height * 0.8
        case 2: o.x += page.width * 0.8
        default: o.x -= page.width * 0.8
        }
        o.x = max(-s.adjustedContentInset.left, min(o.x, s.contentSize.width - page.width + s.adjustedContentInset.right))
        o.y = max(-s.adjustedContentInset.top, min(o.y, s.contentSize.height - page.height + s.adjustedContentInset.bottom))
        s.setContentOffset(o, animated: false)
    }
}
#endif
