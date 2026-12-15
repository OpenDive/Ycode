import Foundation
import YcodePlist
import YcodeProject

/// The project editor's chrome, shared by the macOS editor (YcodeUI) and the
/// Linux editor (ycode-ide): tab bar metrics, the configuration filter's
/// tabs, General's form metrics, the target list and its slide, and the
/// target row's context menu. Values are the parity inventory's measured
/// ones (`specs/ide/parity-inventory.md` P-102, P-103), corrected by the
/// beta 7 capture (`specs/ide/workflows-observed.md` §4). UI-free.
public enum ProjectEditorChrome {
    // MARK: Tab bar (P-102)

    /// Tabs are small centred buttons, not a segmented control spread to
    /// the edge; the selected tab is a blue capsule and a tab has no
    /// pressed state.
    public static let tabFontSize: Double = 11
    /// The measured width of the widest tab, "Signing & Capabilities"
    /// (`workflows-observed.md` §4: 131 pt; the inventory's 114 is replaced).
    public static let signingTabWidth: Double = 131
    /// Each target tab's measured width, in display order (§4).
    public static let targetTabWidths: [(title: String, width: Double)] = [
        ("General", 57), ("Signing & Capabilities", 131), ("Resource Tags", 93), ("Info", 36),
        ("Build Settings", 89), ("Build Phases", 84), ("Build Rules", 74),
    ]
    /// The PROJECT entry's three tabs and their widths (§4).
    public static let projectTabWidths: [(title: String, width: Double)] = [
        ("Info", 36), ("Build Settings", 89), ("Package Dependencies", 138),
    ]
    /// A tab's measured width, or nil for a title the capture did not list.
    public static func tabWidth(_ title: String) -> Double? {
        (targetTabWidths + projectTabWidths).first { $0.title == title }?.width
    }
    /// Horizontal padding inside a tab button whose width was not measured:
    /// about 8 pt a side ("Info" is 36 pt for a 20-pt title).
    public static let tabHorizontalPadding: Double = 8
    public static let tabHeight: Double = 20
    public static let tabSpacing: Double = 2
    /// The tab bar's distance from the editor's top edge.
    public static let tabBarTop: Double = 8

    /// Tabs whose content depends on one configuration and so show a
    /// configuration filter. The reference shows none on the target and
    /// project tabs (Signing has its own All / Debug / Release scope and
    /// Build Settings' Levels view expands per configuration): the
    /// "Release" pop-up Ycode drew on every tab is gone. Kept as one set so
    /// a later capture changes one line.
    public static let configurationFilterTabs: Set<String> = []

    // MARK: General (P-102)

    public static let formLabelFontSize: Double = 11
    /// Text fields of the General form.
    public static let formFieldWidth: Double = 225
    /// Labels are right-aligned in a column this wide.
    public static let formLabelColumnWidth: Double = 180
    /// Placeholders of empty General fields.
    public static let formPlaceholders: [String: String] = [
        "INFOPLIST_KEY_CFBundleDisplayName": "Display Name",
        "PRODUCT_BUNDLE_IDENTIFIER": "Bundle Identifier",
        "MARKETING_VERSION": "Version",
        "CURRENT_PROJECT_VERSION": "Build",
        "ASSETCATALOG_COMPILER_APPICON_NAME": "App Icon",
        "INFOPLIST_KEY_UILaunchStoryboardName": "Storyboard Base Name",
    ]
    /// A one-point rule separates General's sections.
    public static let drawsRulesBetweenSections = true
    /// Table "+" / "−" are borderless glyph buttons (not circled ⊕).
    public static let tableButtonsBordered = false

    // MARK: Target list (P-102, P-103)

    /// The PROJECT / TARGETS list's width (`workflows-observed.md` §4:
    /// 163 pt; the inventory's 133 is replaced).
    public static let targetListWidth: Double = 163
    /// Target rows and the PROJECT / TARGETS group headers (§4).
    public static let targetListRowHeight: Double = 23
    public static let targetListGroupHeaderHeight: Double = 31
    /// The list's bottom bar: "Add target" and "Delete the selected
    /// targets" (26 × 36 each) and a 103 × 24 filter.
    public static let targetListBarHeight: Double = 36
    public static let targetListBarButtonWidth: Double = 26
    public static let targetListFilterWidth: Double = 103
    /// Hiding and showing the list (§4, P-103): the first change comes
    /// 27 ms after the click and the content then moves for about 250 ms,
    /// the same both ways. Both are close to linear; ease-in-out fits the
    /// hide best, so the show is linear.
    public static let targetListHide = Motion.Curve(start: 0.027, end: 0.277, bezier: .easeInOut)
    public static let targetListShow = Motion.Curve(start: 0.027, end: 0.277, bezier: .linear)
    public static let targetListSlideDelay: Double = targetListHide.start
    public static let targetListHideDuration: Double = targetListHide.duration
    public static let targetListShowDuration: Double = targetListShow.duration
    public enum Easing: String, Sendable { case easeInOut, easeIn, linear }
    public static let targetListHideEasing = Easing.easeInOut
    public static let targetListShowEasing = Easing.linear

    /// The glyph kind a target row shows, from its product type.
    public static func targetGlyph(productType: String?) -> String {
        let t = productType ?? ""
        if t.contains("bundle.unit-test") { return "unitTest" }
        if t.contains("bundle.ui-testing") { return "uiTest" }
        if t.contains("app-extension") || t.contains("extensionkit") { return "extension" }
        if t.contains("framework") { return "framework" }
        if t.contains("library") { return "library" }
        if t.contains("tool") { return "tool" }
        if t.contains("application") { return "application" }
        return "target"
    }

    // MARK: Target context menu (P-103)

    public struct MenuItem: Equatable, Sendable {
        public enum Action: String, Sendable { case duplicate, delete, buildInActiveScheme, separator }
        public var title: String
        public var action: Action
        public var checked: Bool
        public var enabled: Bool
    }

    /// A target row's context menu: Duplicate, Delete, —, Build in Active
    /// Scheme (checked when the active scheme builds the target).
    public static func targetMenu(buildsInActiveScheme: Bool, hasActiveScheme: Bool = true) -> [MenuItem] {
        [MenuItem(title: "Duplicate", action: .duplicate, checked: false, enabled: true),
         MenuItem(title: "Delete", action: .delete, checked: false, enabled: true),
         MenuItem(title: "", action: .separator, checked: false, enabled: false),
         MenuItem(title: "Build in Active Scheme", action: .buildInActiveScheme, checked: buildsInActiveScheme, enabled: hasActiveScheme)]
    }

    // MARK: Jump bar (P-102)

    /// The jump bar over the project editor: the project's name, then the
    /// item selected in the project and targets list (the project or a
    /// target), never "No Selection" (B7-F14-SETTINGS item 8).
    public static func jumpBarItems(projectName: String, selection: String? = nil) -> [String] { [projectName, selection ?? projectName] }

    /// The tab shown after selecting another row of the project and
    /// targets list (B7-F14-SETTINGS item 3): an explicit tab wins; between
    /// targets the shown tab stays; from the project to a target or back,
    /// a tab that means the same on both (Build Settings) stays, else the
    /// tab last shown for that kind (General for a target, Info for the
    /// project at first). The project's Info is not a target's Info, so it
    /// never carries over. A tab the selection lacks falls back to its
    /// first tab.
    public static let tabsSharedByProjectAndTargets: Set<String> = ["Build Settings"]

    public static func tabAfterSelecting(isTarget: Bool, wasTarget: Bool, current: String, lastTargetTab: String?, lastProjectTab: String?,
                                         available: [String]) -> String {
        let keeps = isTarget == wasTarget || tabsSharedByProjectAndTargets.contains(current)
        let wanted = keeps ? current : (isTarget ? lastTargetTab : lastProjectTab)
        if let wanted, available.contains(wanted) { return wanted }
        return available.first ?? current
    }
    /// The status bar over the project editor shows only the branch (no
    /// line and column).
    public static let statusBarShowsPosition = false
}

extension ProjectEditorModel {
    /// Duplicates a target (the target row's context menu): a copy named
    /// "<name> copy" (made unique) with copies of its configuration list and
    /// configurations, build phases and their build files (the same file
    /// references), build rules and dependencies, sharing its synchronized
    /// folders and package products. The copy's product reference is new;
    /// `PRODUCT_NAME` follows the new name where the original's matched its
    /// name. Returns the copy's name.
    @discardableResult
    public mutating func duplicateTarget(named name: String) -> String? {
        guard let t = target(named: name), let project = proj.project else { return nil }
        let names = Set(proj.targets.compactMap { $0.string("name") })
        var new = "\(name) copy", n = 1
        while names.contains(new) { n += 1; new = "\(name) copy \(n)" }
        func copy(_ id: String, _ edit: (inout PlistDictionary) -> Void = { _ in }) -> String {
            let c = proj.makeObjectID()
            var attrs = proj[id]?.attributes ?? PlistDictionary()
            // Reserve the ID first: `edit` may copy further objects.
            proj[c] = PBXObject(id: c, attributes: attrs)
            edit(&attrs)
            proj[c] = PBXObject(id: c, attributes: attrs)
            return c
        }
        var attrs = t.attributes
        attrs["name"] = .string(new)
        if let list = t.string("buildConfigurationList") {
            let configs = (proj[list]?.references("buildConfigurations") ?? []).map { c in
                copy(c) { a in
                    guard var s = a["buildSettings"]?.dictionary else { return }
                    if s["PRODUCT_NAME"]?.string == name { s["PRODUCT_NAME"] = .string(new) }
                    a["buildSettings"] = .dictionary(s)
                }
            }
            attrs["buildConfigurationList"] = .string(copy(list) { $0["buildConfigurations"] = .array(configs.map(PlistValue.string)) })
        }
        attrs["buildPhases"] = .array(t.references("buildPhases").map { p -> PlistValue in
            let files = (proj[p]?.references("files") ?? []).map { copy($0) }
            return .string(copy(p) { $0["files"] = .array(files.map(PlistValue.string)) })
        })
        if t["buildRules"] != nil { attrs["buildRules"] = .array(t.references("buildRules").map { .string(copy($0)) }) }
        if t["dependencies"] != nil {
            attrs["dependencies"] = .array(t.references("dependencies").map { d -> PlistValue in
                let c = copy(d) { a in
                    if let proxy = a["targetProxy"]?.string { a["targetProxy"] = .string(copy(proxy)) }
                }
                return .string(c)
            })
        }
        if let product = t.string("productReference"), let ref = proj[product] {
            let oldPath = ref.string("path") ?? ""
            let ext = (oldPath as NSString).pathExtension
            let c = copy(product) { a in a["path"] = .string(ext.isEmpty ? new : "\(new).\(ext)") }
            attrs["productReference"] = .string(c)
            for (gid, var g) in proj.objects where g.isa == "PBXGroup" && g.references("children").contains(product) {
                g["children"] = .array((g.references("children") + [c]).map(PlistValue.string))
                proj[gid] = g
            }
        }
        if t["productName"] != nil { attrs["productName"] = .string(new) }
        let id = proj.makeObjectID()
        proj[id] = PBXObject(id: id, attributes: attrs)
        var p = project
        p["targets"] = .array((p.references("targets") + [id]).map(PlistValue.string))
        if var a = p["attributes"]?.dictionary, var ta = a["TargetAttributes"]?.dictionary, let own = ta[t.id] {
            ta[id] = own
            a["TargetAttributes"] = .dictionary(ta)
            p["attributes"] = .dictionary(a)
        }
        proj[p.id] = p
        return new
    }
}
