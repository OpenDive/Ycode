import Foundation
import Observation
import YcodeIDECore
import YcodeProject

/// The project editor on Linux (P-107, L-150; `specs/ide/project-editor.md`,
/// `reference-ui-3.md` §1): the PROJECT / TARGETS list, the tab bar, and
/// each tab's content, one to one with the macOS IDE's
/// `ProjectEditorController` (YcodeUI). The content comes from the shared
/// `ProjectEditorModel` (YcodeIDECore); this model keeps what the AppKit
/// controller keeps in its views (the selection, the tab, the shown
/// configuration, collapsed sections, filters, scopes, table selections)
/// and runs every edit through the shared model. Each edit is reported
/// with `onChange`; the window writes the project through the pbxproj
/// writer at once, as the macOS window does (`projectChanged`).
///
/// No toolkit types: it runs and is tested headless on macOS and Linux.
@MainActor
@Observable
public final class ProjectEditorShellModel {
    /// The tabs, by title (the macOS `ProjectEditorController.Tab`).
    public enum Tab: String, CaseIterable, Sendable {
        case general = "General", signing = "Signing & Capabilities", resourceTags = "Resource Tags", info = "Info",
             buildSettings = "Build Settings", buildPhases = "Build Phases", buildRules = "Build Rules",
             packageDependencies = "Package Dependencies"
    }

    public enum SettingsView: Int, Sendable { case combined, levels }

    /// The `.xcodeproj` shown.
    public let path: String
    public internal(set) var model: ProjectEditorModel
    /// Bumped by every edit and reload: the views redraw from the model.
    public internal(set) var revision = 0
    /// An edit was made: the window writes the project.
    @ObservationIgnored public var onChange: ((PBXProj) -> Void)?
    /// Whether the active scheme builds a target (nil: no active scheme),
    /// and the setter; the window sets both (Build in Active Scheme, P-103).
    @ObservationIgnored public var buildsInActiveScheme: ((String) -> Bool?)?
    @ObservationIgnored public var setBuildsInActiveScheme: ((String, Bool) -> Void)?
    /// Why the last edit failed (a banner over the tab).
    public var problem: String?

    /// nil = the project.
    public internal(set) var selectedTarget: String?
    public internal(set) var tab: Tab = .general
    public internal(set) var configuration = "Debug"
    /// The person picked a configuration; until then the list's
    /// `defaultConfigurationName` is shown (project-editor.md §Layout).
    var configurationChosen = false

    // MARK: The project and targets list (P-102, P-103)

    /// The list is hidden (its button stays).
    public internal(set) var isSidebarCollapsed = false
    /// The list's Filter field.
    public internal(set) var sidebarFilter = ""

    // MARK: Tab state (the macOS controller's)

    /// Collapsed sections of General, Info, Signing, Build Phases and
    /// Project Info (by title without its count). The Info type sections
    /// start collapsed, as on macOS.
    public var collapsedSections: Set<String> = ["Document Types", "Exported Type Identifiers", "Imported Type Identifiers", "URL Types", "Services"]
    /// Sections that start collapsed and were opened (Build Phases' phases,
    /// P-104: they open collapsed as header rows with their counts).
    public var openedSections: Set<String> = []
    /// Expanded entry rows of the Info type sections ("<plist key>#<index>").
    public var expandedInfoEntries: Set<String> = []
    /// Expanded container rows of the Info table (raw key paths).
    public var expandedInfoKeys: Set<String> = []
    /// Filter fields of Resource Tags, Build Phases and Build Rules, by tab key.
    public var tabFilters: [String: String] = [:]
    /// Resource Tags scope (All, Prefetched) and Build Rules scope (All, Custom).
    public internal(set) var resourceTagScope = "All"
    public internal(set) var buildRuleScope = "All"
    /// Expanded rows of Project ▸ Info's Configurations table.
    public var expandedConfigurations: Set<String> = []
    /// Signing & Capabilities scope: All, or one configuration.
    public internal(set) var signingScope = "All"
    /// The selected row of each small table (table key → row item ID),
    /// for its "−" and Set Default.
    public var tableSelection: [String: String] = [:]

    // MARK: Build Settings (reference-ui-3.md §1.8)

    public internal(set) var filter: ProjectEditorModel.Filter = .basic
    public internal(set) var settingsView: SettingsView = .combined
    public internal(set) var search = ""
    public internal(set) var showsTitles = true
    public internal(set) var showsDefinitions = false
    public var collapsedSettingSections: Set<String> = []
    public var expandedSettings: Set<String> = []
    /// The selected setting (its row is highlighted; "→" reveals one).
    public var selectedSetting: String?

    // MARK: Sheets

    /// The New Target sheet, while it is up (L-152).
    public internal(set) var newTarget: NewTargetShellModel?
    /// The capability library, while it is up.
    public internal(set) var capabilityLibrary: CapabilityLibraryShellModel?
    /// The capability library's filter, kept between openings (§5).
    public internal(set) var capabilityLibraryFilter = ""
    /// The Add Package sheet, while it is up.
    public internal(set) var addPackage: AddPackageShellModel?
    /// A target's deletion waiting for the person's answer.
    public internal(set) var pendingTargetDeletion: String?

    public init(path: String, proj: PBXProj) {
        self.path = path
        model = ProjectEditorModel(proj: proj, xcodeprojURL: URL(fileURLWithPath: path))
        select(target: model.targets.first?.string("name"), tab: .general)
    }

    public var projectName: String { model.projectName }

    /// The tabs for the project or a target, in the reference's order.
    public static func tabs(forTarget: Bool) -> [Tab] {
        forTarget ? [.general, .signing, .resourceTags, .info, .buildSettings, .buildPhases, .buildRules] : [.info, .buildSettings, .packageDependencies]
    }

    public var availableTabs: [Tab] { Self.tabs(forTarget: selectedTarget != nil) }

    /// Reports an edit: the views redraw and the window writes the project.
    func commit() {
        revision += 1
        onChange?(model.proj)
    }

    /// The project changed elsewhere (a package resolved, a recommended
    /// setting): the editor shows it, keeping its selection.
    public func reload(proj: PBXProj) {
        model.proj = proj
        if let t = selectedTarget, model.target(named: t) == nil { select(target: model.targets.first?.string("name")) } else { revision += 1 }
    }

    // MARK: Selection

    /// A list row: a header (PROJECT, TARGETS), the project or a target.
    public struct SidebarRow: Equatable, Sendable {
        public var title: String
        /// The target's name (nil: the project or a header).
        public var target: String?
        public var isHeader: Bool
        /// The row's glyph (`ProjectEditorMetrics.glyphSymbol`).
        public var symbol: String?
    }

    /// PROJECT, the project, TARGETS, then the targets the filter keeps.
    public var sidebarRows: [SidebarRow] {
        let q = sidebarFilter.trimmingCharacters(in: .whitespaces)
        let targets = model.targets.filter { t in q.isEmpty || (t.string("name") ?? "").localizedCaseInsensitiveContains(q) }
        return [SidebarRow(title: "PROJECT", target: nil, isHeader: true),
                SidebarRow(title: projectName, target: nil, isHeader: false, symbol: ProjectEditorMetrics.projectSymbol),
                SidebarRow(title: "TARGETS", target: nil, isHeader: true)]
            + targets.compactMap { t in
                t.string("name").map { SidebarRow(title: $0, target: $0, isHeader: false, symbol: ProjectEditorMetrics.glyphSymbol(ProjectEditorChrome.targetGlyph(productType: t.string("productType")))) }
            }
    }

    /// Whether a list row is the selected one.
    public func isSelected(_ row: SidebarRow) -> Bool {
        !row.isHeader && row.target == selectedTarget && (selectedTarget != nil || row.title == projectName)
    }

    /// Selects the project (nil) or a target, and a tab (else, between
    /// targets, the shown tab; from the project to a target or back, the
    /// tab each showed last: B7-F14-SETTINGS item 3, as macOS).
    public func select(target: String?, tab: Tab? = nil) {
        let wasTarget = selectedTarget != nil
        selectedTarget = target
        let available = Self.tabs(forTarget: target != nil)
        self.tab = tab.flatMap { available.contains($0) ? $0 : nil }
            ?? Tab(rawValue: ProjectEditorChrome.tabAfterSelecting(isTarget: target != nil, wasTarget: wasTarget, current: self.tab.rawValue,
                                                                   lastTargetTab: lastTargetTab?.rawValue, lastProjectTab: lastProjectTab?.rawValue,
                                                                   available: available.map(\.rawValue))) ?? available[0]
        if target != nil { lastTargetTab = self.tab } else { lastProjectTab = self.tab }
        let (names, def) = model.configurations(of: target)
        configuration = configurationChosen && names.contains(configuration) ? configuration : (def ?? names.first ?? "Debug")
        if signingScope != "All", !names.contains(signingScope) { signingScope = "All" }
        revision += 1
    }

    public func select(tab: Tab) { select(target: selectedTarget, tab: tab) }

    /// The tab last shown for a target and for the project (item 3).
    var lastTargetTab: Tab?
    var lastProjectTab: Tab?

    /// The jump bar's items (B7-F14-SETTINGS item 8): "<Project> › <the
    /// selected project or target>", as macOS.
    public var jumpBarItems: [String] { ProjectEditorChrome.jumpBarItems(projectName: projectName, selection: selectedTarget) }

    /// The configurations the pop-up lists, for the selection.
    public var configurationNames: [String] { model.configurations(of: selectedTarget).names }

    /// The configuration pop-up's choice.
    public func chooseConfiguration(_ name: String) {
        guard configurationNames.contains(name) else { return }
        configuration = name
        configurationChosen = true
        revision += 1
    }

    /// Whether the shown tab has the configuration pop-up
    /// (`ProjectEditorChrome.configurationFilterTabs`, P-102: none).
    public var showsConfigurationPopUp: Bool { ProjectEditorChrome.configurationFilterTabs.contains(tab.rawValue) }

    // MARK: The list's bar (reference-ui-5.md §11.1.2)

    public func setSidebarCollapsed(_ c: Bool) { isSidebarCollapsed = c }

    public func toggleSidebar() { isSidebarCollapsed.toggle() }

    public func setSidebarFilter(_ text: String) { sidebarFilter = text }

    /// The list's "−" acts on a target only.
    public var canRemoveTarget: Bool { selectedTarget != nil }

    /// "+": the New Target sheet (L-152).
    @discardableResult
    public func showNewTargetSheet() -> NewTargetShellModel {
        let names = model.targets.compactMap { $0.string("name") }
        let apps = model.targets.filter { $0.string("productType") == "com.apple.product-type.application" }.compactMap { $0.string("name") }
        let first = model.targets.first?.string("name")
        let platform = first.map { model.supportedDestinations(target: $0, configuration: configuration).first?.sdk == "macOS" ? "macOS" : "iOS" } ?? "iOS"
        let sheet = NewTargetShellModel(platform: platform, hostTargets: apps + names.filter { !apps.contains($0) })
        sheet.onFinish = { [weak self] platform, template, name, host in
            guard let self else { return nil }
            do {
                try self.addTarget(template: template, platform: platform, name: name, hostTarget: host)
                self.newTarget = nil
                return nil
            } catch { return "\(error)" }
        }
        newTarget = sheet
        return sheet
    }

    public func cancelNewTarget() { newTarget = nil }

    /// Adds a target from a template and selects it.
    @discardableResult
    public func addTarget(template: String, platform: String, name: String, hostTarget: String?) throws -> String {
        let n = try model.addTarget(template: template, platform: platform, name: name, hostTarget: hostTarget)
        commit()
        select(target: n, tab: .general)
        return n
    }

    /// The deletion question's title and text (the macOS controller's).
    public static func deleteTargetMessage(_ name: String) -> (String, String) {
        ("Delete the target \u{201C}\(name)\u{201D}?", "Its build settings, build phases and product are removed from the project. Its files stay on disk.")
    }

    /// "−" (or the row's Delete): asks first.
    public func requestDeleteTarget(_ name: String? = nil) {
        guard let t = name ?? selectedTarget else { return }
        pendingTargetDeletion = t
    }

    /// The question's answer.
    public func answerDeleteTarget(_ delete: Bool) {
        guard let t = pendingTargetDeletion else { return }
        pendingTargetDeletion = nil
        if delete { deleteTarget(t) }
    }

    /// Deletes a target and selects the first remaining one, or the project.
    public func deleteTarget(_ name: String) {
        model.removeTarget(named: name)
        commit()
        let next = model.targets.first?.string("name")
        select(target: next, tab: next == nil ? .info : .general)
    }

    // MARK: Target context menu (P-103)

    /// A target row's context menu (`ProjectEditorChrome.targetMenu`):
    /// Duplicate, Delete, —, Build in Active Scheme, checked while the
    /// active scheme builds the target and enabled with an active scheme
    /// the window can change, as on macOS.
    public func targetMenu(_ name: String) -> [ProjectEditorChrome.MenuItem] {
        let state = buildsInActiveScheme?(name)
        return ProjectEditorChrome.targetMenu(buildsInActiveScheme: state ?? false,
                                              hasActiveScheme: state != nil && setBuildsInActiveScheme != nil)
    }

    /// A target row's menu item chosen. Duplicate selects the copy.
    public func performTargetMenu(_ action: ProjectEditorChrome.MenuItem.Action, target name: String) {
        switch action {
        case .duplicate: duplicateTarget(name)
        case .delete: requestDeleteTarget(name)
        case .buildInActiveScheme:
            guard let builds = buildsInActiveScheme?(name) else { return }
            setBuildsInActiveScheme?(name, !builds)
            revision += 1
        case .separator: break
        }
    }

    /// Duplicates a target (`ProjectEditorModel.duplicateTarget`) and
    /// selects the copy, on the tab shown.
    @discardableResult
    public func duplicateTarget(_ name: String) -> String? {
        guard let copy = model.duplicateTarget(named: name) else { return nil }
        commit()
        select(target: copy, tab: tab)
        return copy
    }
}

/// The project editor's measurements and choices, in one place so a spec
/// update changes one line (`docs/beta7/b7-project-linux.md` names the
/// values still to observe).
public enum ProjectEditorMetrics {
    /// P-102 (`workflows-observed.md` §4): the targets list is 163 points
    /// wide, rows 23 and group headers 31; the bar's + and − are 26 × 36
    /// and its filter 103 × 24.
    public static let sidebarWidth = ProjectEditorChrome.targetListWidth
    public static let sidebarRowHeight = ProjectEditorChrome.targetListRowHeight
    public static let sidebarHeaderHeight = ProjectEditorChrome.targetListGroupHeaderHeight
    public static let sidebarBarHeight = ProjectEditorChrome.targetListBarHeight
    public static let sidebarBarButtonWidth = ProjectEditorChrome.targetListBarButtonWidth
    public static let sidebarFilterWidth = ProjectEditorChrome.targetListFilterWidth
    /// P-102: target tabs as small centred buttons, 11-point labels, a blue
    /// capsule for the selected one, no pressed state.
    public static let tabLabelSize = ProjectEditorChrome.tabFontSize
    public static let tabHeight = ProjectEditorChrome.tabHeight
    public static let tabHorizontalPadding = ProjectEditorChrome.tabHorizontalPadding
    /// Signing & Capabilities' tab is 131 points (§4), wider than its label needs.
    public static let signingTabWidth = ProjectEditorChrome.signingTabWidth
    /// Every tab's measured width (§4), nil for a tab not measured.
    public static func tabWidth(_ title: String) -> Double? { ProjectEditorChrome.tabWidth(title) }
    public static let tabSpacing = ProjectEditorChrome.tabSpacing
    public static let tabBarHeight = 34.0
    /// P-102: General's labels 11 points, right-aligned; fields 225 wide
    /// with placeholders; borderless + / −; rules between sections.
    public static let labelSize = ProjectEditorChrome.formLabelFontSize
    public static let labelColumnWidth = ProjectEditorChrome.formLabelColumnWidth
    public static let fieldWidth = ProjectEditorChrome.formFieldWidth
    public static let sectionSpacing = 12.0
    public static let pageInset = 20.0
    public static let tableRowHeight = 20.0
    public static let tableWidth = 520.0
    public static let wideTableWidth = 640.0
    /// §3, §4: the Build Phases and Build Rules search fields are 252
    /// wide; a phase or rule group is 686 wide.
    public static let searchFieldWidth = 252.0
    public static let ruleGroupWidth = 686.0
    /// §4: Compile Sources' and Link Binary With Libraries' tables: Name
    /// 412 and Compiler Flags or Status 122, a 28-point header, 22-point rows.
    public static let phaseNameWidth = ProjectEditorModel.buildPhaseColumnWidths[0]
    public static let phaseSecondWidth = ProjectEditorModel.buildPhaseColumnWidths[1]
    public static let phaseTableWidth = phaseNameWidth + phaseSecondWidth
    public static let phaseHeaderHeight = ProjectEditorModel.buildPhaseHeaderHeight
    public static let phaseRowHeight = ProjectEditorModel.buildPhaseRowHeight
    /// §4: Signing's Team pop-up and Bundle Identifier field are 271
    /// wide; a test bundle's Host Application pop-up 277.
    public static let signingFieldWidth = 271.0
    public static let hostPopUpWidth = 277.0
    /// §4: General's frameworks tables: Name 374, Embed 151.
    public static let frameworksNameWidth = 374.0
    public static let frameworksEmbedWidth = 151.0
    /// P-101: Build Settings' rows 15 points, 11-point text.
    public static let settingRowHeight = BuildSettingsTable.rowHeight
    /// The row being edited is as tall as its field.
    public static let settingEditingRowHeight = 19.0
    public static let settingTextSize = BuildSettingsTable.fontSize
    /// P-103 (§4): the first change is 27 ms after the click, then the
    /// list moves for about 250 ms (to +325 ms) both ways: ease-in-out
    /// hiding, linear showing (`ProjectEditorChrome`).
    public static let sidebarSlideDelay = ProjectEditorChrome.targetListSlideDelay
    public static let sidebarHideDuration = ProjectEditorChrome.targetListHideDuration
    public static let sidebarShowDuration = ProjectEditorChrome.targetListShowDuration
    public static let sidebarShowIsLinear = ProjectEditorChrome.targetListShowEasing == .linear
    /// The list's glyphs: Ycode's own symbol names (OpenViews' artwork on
    /// Linux). The project row's glyph is the small Ycode mark, as the
    /// navigator's project row (owner decision 2026-11-08); the views draw it.
    public static let projectSymbol = "ycode.mark"

    /// The symbol for a `ProjectEditorChrome.targetGlyph` kind. macOS draws
    /// app, rectangle.and.hand.point.up.left, puzzlepiece.extension,
    /// books.vertical and target; OpenViews has none of those yet
    /// (toolkit request), so the nearest of its symbols stand in.
    public static func glyphSymbol(_ glyph: String) -> String {
        switch glyph {
        case "application": "square.grid.2x2"
        case "unitTest", "uiTest": "checkmark.diamond"
        case "extension": "cube"
        case "framework", "library": "building.columns"
        case "tool": "terminal"
        default: "hammer"
        }
    }

    /// Symbols OpenViews draws that the capability catalog names; any
    /// other catalog symbol shows `capabilityFallbackSymbol` on Linux
    /// until OpenViews has it (toolkit request).
    public static let capabilitySymbolsDrawn: Set<String> = [
        "shippingbox", "waveform", "square.stack.3d.up", "square.and.arrow.down", "point.3.connected.trianglepath.dotted", "play.rectangle",
        "message", "house", "heart", "gamecontroller", "globe", "cloud", "bell", "person", "cpu", "doc", "folder", "gearshape", "hammer",
        "tag", "timer", "iphone", "tv", "star", "camera.viewfinder", "desktopcomputer", "eye", "checkmark.circle", "sparkles", "number",
    ]
    public static let capabilityFallbackSymbol = "checkmark.circle"

    public static func capabilitySymbol(_ d: CapabilityDefinition) -> String {
        let s = CapabilityCatalog.badge(d).symbol
        return capabilitySymbolsDrawn.contains(s) || CapabilityCatalog.listedOnlyGlyphs.contains(s) ? s : capabilityFallbackSymbol
    }

    /// The symbol for a `BuildPhaseItem.glyph` kind (macOS's, but h.square
    /// and character.bubble, which OpenViews lacks).
    public static func fileGlyphSymbol(_ glyph: String) -> String {
        switch glyph {
        case "swift", "c": "chevron.left.forwardslash.chevron.right"
        case "header": "doc.text"
        case "assetCatalog": "photo.on.rectangle"
        case "interfaceBuilder": "rectangle.on.rectangle"
        case "framework", "library": "building.columns"
        case "plist": "list.bullet.rectangle"
        case "strings": "text.bubble"
        case "script": "terminal"
        case "folder": "folder"
        case "package": "shippingbox"
        case "target": "square.grid.2x2"
        default: "doc"
        }
    }
}
