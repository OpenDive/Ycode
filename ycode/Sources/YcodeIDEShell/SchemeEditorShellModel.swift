import Foundation
import Observation
import YcodeIDECore
import YcodeWorkspace

/// The Linux scheme editor (parity inventory L-155, P-114, P-115): the
/// macOS sheet's actions, tabs and rows (`YcodeUI` `SchemeEditorController`,
/// one to one) as plain rows the SwiftUI sheet draws. Every control writes
/// the scheme through the same `Scheme` editors as macOS; Close writes the
/// file when the text changed. No toolkit types.
@MainActor
@Observable
public final class SchemeEditorShellModel {
    /// A pane row: the right-aligned label and one control.
    public struct Row: Identifiable, Equatable {
        public var id: String
        public var label: String
        public var control: Control
        public var isEnabled: Bool

        public init(_ id: String, _ label: String, _ control: Control, enabled: Bool = true) {
            self.id = id
            self.label = label
            self.control = control
            self.isEnabled = enabled
        }
    }

    public enum Control: Equatable {
        case check(String, on: Bool)
        case popUp([String], selected: Int)
        case radios([String], selected: Int)
        case field(String, placeholder: String)
        /// "Use custom working directory:" and its path.
        case checkField(String, on: Bool, value: String, placeholder: String)
        case text(String)
        /// A push button (More Info, Convert…, Set Breakpoint).
        case button(String)
        /// Arguments or Environment Variables list (`listID`).
        case list(String)
        case table(Table)
        /// A small caption under a control ("Requires recompilation").
        case note(String)
    }

    public struct Table: Equatable {
        public var columns: [String]
        public var rows: [TableRow]
        public var filter: String
        public var empty: String
        public var canAdd: Bool
        /// The "+" menu's choices (title, id).
        public var addChoices: [(String, String)]

        public static func == (a: Table, b: Table) -> Bool {
            a.columns == b.columns && a.rows == b.rows && a.filter == b.filter && a.empty == b.empty && a.canAdd == b.canAdd
                && a.addChoices.map(\.1) == b.addChoices.map(\.1)
        }
    }

    public struct TableRow: Identifiable, Equatable {
        public var id: String
        public var cells: [Cell]
        public var depth = 0
        public var isExpandable = false
        public var isExpanded = false
        public var isBold = false
        public var isEnabled = true
        /// Columns whose control is shown but fixed (an implicit test
        /// target's Test box in Build).
        public var fixedColumns: Set<Int> = []
    }

    public enum Cell: Equatable {
        case text(String, subtitle: String?)
        /// A title (and subtitle) with a pull-down at the right: a test
        /// bundle's Options... and its parallel modes.
        case textWithMenu(String, subtitle: String?, menu: String, items: [String], selected: Int)
        case check(Bool)
        case popUp([String], selected: Int)
        case radio(Bool)
        case empty
    }

    /// An Arguments / Environment list row.
    public struct ListRow: Equatable {
        public var enabled: Bool
        public var fields: [String]
        public init(enabled: Bool, fields: [String]) {
            self.enabled = enabled
            self.fields = fields
        }
    }

    public private(set) var scheme: Scheme
    public let configurations: [String]
    public var availableTargets: [Scheme.BuildableReference] = []
    /// The platforms of the scheme's run target: a macOS app's Run ▸
    /// Options have no iOS-only rows (B7-F14-SCHEME item 7).
    public var runPlatforms: Set<String> = []
    public var schemeNames: [String] = []
    public var discoveredTests: [DiscoveredTest] = []
    public var testTargetOf: (DiscoveredTest) -> String = { _ in "" }
    /// The folder `container:` paths start from (Convert to use Test Plans…).
    public var containerDirectory: URL?
    public var user = NSUserName()
    /// The scheme as opened; an autocreated scheme is written only once it
    /// differs from this (P-108).
    public let openedText: String
    public let isAutocreated: Bool
    public private(set) var autocreatedWritten = false

    public private(set) var action = 1
    public private(set) var tab = 0
    public private(set) var expandedActions: Set<Int> = []
    public var showsArchitecturesHelp = false
    public var buildTargetsFilter = ""
    public var testsFilter = ""
    public var testPlansFilter = ""
    public var testsExpanded: Set<String> = []
    /// Bumped by every edit so views redraw.
    public private(set) var revision = 0

    /// Close, a switch to another scheme, Manage Schemes… and a duplicate.
    @ObservationIgnored public var onClose: ((Scheme) -> Void)?
    @ObservationIgnored public var onSwitchScheme: ((String) -> Void)?
    @ObservationIgnored public var onManage: (() -> Void)?
    @ObservationIgnored public var onAutocreatedSaved: ((Scheme) -> Void)?
    @ObservationIgnored public var onDuplicate: ((Scheme) -> Void)?
    @ObservationIgnored public var onSelect: ((Int, Int) -> Void)?

    public init(scheme: Scheme, configurations: [String], action: Int = 1, tab: Int = 0) {
        self.scheme = scheme
        self.configurations = configurations
        openedText = scheme.serialized()
        isAutocreated = scheme.url.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false
        self.action = action
        self.tab = tab
    }

    func edit(_ change: (inout Scheme) -> Void) {
        change(&scheme)
        revision += 1
    }

    // MARK: Actions and tabs

    public var actions: [SchemeActionInfo] { SchemeEditorSpec.actions }
    public var tabs: [String] { SchemeEditorSpec.tabs(forAction: action) }
    public var tabTitle: String { tabs.isEmpty ? "" : tabs[min(tab, tabs.count - 1)] }
    public func subtitle(_ a: Int) -> String { SchemeEditorSpec.subtitle(scheme, action: a) }

    public func select(action a: Int, tab t: Int = 0) {
        commitListEdit()
        action = a
        tab = min(t, max(0, SchemeEditorSpec.tabs(forAction: a).count - 1))
        onSelect?(action, tab)
    }

    public func setExpanded(_ on: Bool, action a: Int) {
        if on { expandedActions.insert(a) } else { expandedActions.remove(a) }
    }

    var element: String { SchemeEditorSpec.actions[action].element }

    // MARK: Rows

    /// The rows of the selected action and tab, as the macOS pane lists them.
    public var rows: [Row] {
        _ = revision
        let e = element
        switch (action, tabTitle) {
        case (0, _): return buildRows()
        case (1, "Info"): return [configurationRow(e), executableRow(e)] + debuggerRows(e, label: "") + [bound(.launchStyle, "Launch", e, radios: true)]
        case (_, "Arguments"): return argumentsRows(e)
        case (1, "Options"): return runOptionRows()
        case (_, "Diagnostics"): return diagnosticsRows(e)
        case (2, "Info"): return testInfoRows()
        case (2, "Options"): return testOptionRows()
        case (3, "Info"):
            return [configurationRow(e), executableRow(e), Row("ProfileAction.instrument", "Instrument", .popUp(["Ask on Launch"], selected: 0))]
        case (3, "Options"):
            return SchemeEditorSpec.profileOptions.map { o in
                let b = SchemeOptionBinding(o.attribute, .flag(on: o.on, off: o.off, defaultOn: o.defaultOn))
                return Row("\(e).\(o.attribute)", o.label, .check(o.title, on: b.isOn(in: scheme, element: e)))
            } + [workingDirectoryRow()]
        case (5, _):
            return [configurationRow(e),
                    Row("\(e).customArchiveName", "Archive Name", .field(scheme.attribute("customArchiveName", of: e) ?? scheme.name, placeholder: scheme.name)),
                    Row("\(e).revealArchiveInOrganizer", "Options",
                        .check("Reveal Archive in Organizer", on: SchemeOptionBinding.revealArchive.isOn(in: scheme, element: e))),
                    Row("archive.simulator", "", .check("Allow Archiving for Simulator", on: false), enabled: false)]
        default: return [configurationRow(e)]
        }
    }

    func configurationRow(_ e: String) -> Row {
        let current = scheme.configuration(for: e)
        let titles = configurations.contains(current) ? configurations : configurations + [current]
        return Row("\(e).buildConfiguration", "Build Configuration", .popUp(titles, selected: titles.firstIndex(of: current) ?? 0))
    }

    func bound(_ b: SchemeOptionBinding, _ label: String, _ e: String, radios: Bool = false, enabled: Bool = true) -> Row {
        switch b.kind {
        case .flag: return Row("\(e).\(b.attribute)", label, .check(label, on: b.isOn(in: scheme, element: e)), enabled: enabled)
        case .choice(let items):
            let i = b.selectedIndex(in: scheme, element: e)
            return Row("\(e).\(b.attribute)", label, radios ? .radios(items.map(\.title), selected: i) : .popUp(items.map(\.title), selected: i),
                       enabled: enabled)
        }
    }

    var executableRefs: [Scheme.BuildableReference] { SchemeEditorSpec.executableTargets(scheme, available: availableTargets) }

    func executableRow(_ e: String) -> Row {
        let refs = executableRefs
        let titles = ["None"] + refs.map(\.buildableName) + ["Ask on Launch"]
        let asks = scheme.attribute("askForAppToLaunch", of: e).map { $0 == "YES" || $0 == "Yes" } == true
        let target = e == "LaunchAction" ? scheme.launchTarget : scheme.profileTarget
        let current = asks ? titles.count - 1 : target.flatMap { t in refs.firstIndex { $0.blueprintIdentifier == t.blueprintIdentifier }.map { $0 + 1 } } ?? 0
        return Row("\(e).executable", "Executable", .popUp(titles, selected: current))
    }

    func debuggerRows(_ e: String, label: String) -> [Row] {
        [Row("\(e).debugExecutable", label, .check("Debug executable", on: scheme.debugsExecutable(e))),
         // Test ▸ Info shows Debug Process As disabled (workflows-observed.md §1).
         bound(.debugProcessAs(user: user), "Debug Process As", e, radios: true, enabled: e != "TestAction"),
         Row("\(e).customLLDBInitFile", "LLDB Init File", .field(scheme.attribute("customLLDBInitFile", of: e) ?? "", placeholder: "$(SRCROOT)/LLDBInitFile"))]
    }

    func buildRows() -> [Row] {
        let e = "BuildAction"
        var out = [bound(.buildOrder, "Build Order", e, radios: true),
                   Row("BuildAction.buildImplicitDependencies", "Build Options", .check("Find Implicit Dependencies", on: scheme.buildImplicitDependencies)),
                   bound(.overrideArchitectures, "Override Architectures", e),
                   Row("BuildAction.moreInfo", "", .button(SchemeEditorSpec.moreInfo))]
        if showsArchitecturesHelp { out.append(Row("BuildAction.help", "", .text(SchemeEditorSpec.overrideArchitecturesHelp))) }
        out.append(Row("build.taskBacktraces", "Build Debugging", .check("Task Backtraces", on: false), enabled: false))
        out.append(Row("build.modulesReport", "", .check("Modules Report", on: false), enabled: false))
        let f = buildTargetsFilter
        // Every target of the build action, and the Test action's test
        // targets it does not list (B7-F14-SCHEME item 4).
        let all = SchemeEditorSpec.buildRows(scheme)
        let entries = all.filter { f.isEmpty || $0.reference.blueprintName.localizedCaseInsensitiveContains(f) }
        let have = Set(all.map(\.reference.blueprintIdentifier))
        let addable = availableTargets.filter { !have.contains($0.blueprintIdentifier) }
        let testColumn = (SchemeEditorSpec.buildColumnActions.firstIndex(of: .testing) ?? 1) + 1
        let table = Table(columns: SchemeEditorSpec.buildColumns,
                          rows: entries.map { en in
                              TableRow(id: en.reference.blueprintIdentifier,
                                       cells: [.text(en.reference.blueprintName, subtitle: nil)] + SchemeEditorSpec.buildColumnActions.map { .check(en.actions.contains($0)) },
                                       fixedColumns: en.isImplicit ? [testColumn] : [])
                          },
                          filter: f, empty: "No Targets", canAdd: !addable.isEmpty, addChoices: addable.map { ($0.blueprintName, $0.blueprintIdentifier) })
        out.append(Row("BuildAction.targets", "", .table(table)))
        return out
    }

    func argumentsRows(_ e: String) -> [Row] {
        var out: [Row] = []
        let uses = e != "LaunchAction" && scheme.usesLaunchArguments(e)
        if e != "LaunchAction" {
            out.append(Row("\(e).shouldUseLaunchSchemeArgsEnv", "", .check(SchemeEditorSpec.usesRunArguments, on: uses)))
        }
        out.append(Row("\(e).arguments", "", .list("arguments"), enabled: !uses))
        out.append(Row("\(e).environment", "", .list("environment"), enabled: !uses))
        var refs: [Scheme.BuildableReference] = []
        for r in scheme.buildEntries.map(\.reference) + availableTargets where !refs.contains(where: { $0.blueprintIdentifier == r.blueprintIdentifier }) {
            refs.append(r)
        }
        let shown = e == "LaunchAction" ? (scheme.macroExpansion() ?? scheme.launchTarget) : scheme.macroExpansion(e)
        let current = shown.flatMap { t in refs.firstIndex { $0.blueprintIdentifier == t.blueprintIdentifier }.map { $0 + 1 } } ?? 0
        out.append(Row("\(e).MacroExpansion", "Expand Variables Based On", .popUp(["None"] + refs.map(\.blueprintName), selected: current)))
        return out
    }

    /// The rows the two lists of the Arguments tab show.
    public func listRows(_ list: String) -> [ListRow] {
        _ = revision
        let e = element
        let uses = e != "LaunchAction" && scheme.usesLaunchArguments(e)
        if list == "arguments" {
            return (uses || e == "LaunchAction" ? scheme.launchArguments : scheme.arguments(of: e)).map { ListRow(enabled: $0.isEnabled, fields: [$0.value]) }
        }
        return (uses || e == "LaunchAction" ? scheme.launchEnvironment : scheme.environment(of: e)).map { ListRow(enabled: $0.isEnabled, fields: [$0.key, $0.value]) }
    }

    public static let listTitles = ["arguments": "Arguments Passed On Launch", "environment": "Environment Variables"]
    public static let listColumns = ["arguments": ["Argument"], "environment": ["Name", "Value"]]
    public static let listEmpty = ["arguments": "No Arguments", "environment": "No Environment Variables"]

    // MARK: List editing (workflows-observed.md §1)

    /// The field in editing: its list, row, field and the typed text.
    public struct ListEdit: Equatable, Sendable {
        public var list: String
        public var row: Int
        public var field: Int
        public var text: String
    }
    public var listEdit: ListEdit?
    /// The selected row of each list.
    public var listSelection: [String: Int] = [:]
    /// A list row's height (observed).
    public static let listRowHeight = 19.0

    /// "+": commits the row in editing, then adds a row (the first at the
    /// top), selected, checked and already in editing.
    public func addListRow(_ list: String) {
        commitListEdit()
        let columns = Self.listColumns[list]?.count ?? 1
        let rows = listRows(list) + [ListRow(enabled: true, fields: Array(repeating: "", count: columns))]
        setListRows(list, rows)
        listSelection[list] = rows.count - 1
        listEdit = ListEdit(list: list, row: rows.count - 1, field: 0, text: "")
    }

    /// "−": removes the selected row.
    public func removeSelectedListRow(_ list: String) {
        commitListEdit()
        guard let i = listSelection[list] else { return }
        var rows = listRows(list)
        guard rows.indices.contains(i) else { return }
        rows.remove(at: i)
        setListRows(list, rows)
        listSelection[list] = nil
    }

    /// A click on a field: it goes into editing (the one before is kept).
    public func beginListEdit(_ list: String, row: Int, field: Int) {
        commitListEdit()
        let rows = listRows(list)
        guard rows.indices.contains(row) else { return }
        listSelection[list] = row
        listEdit = ListEdit(list: list, row: row, field: field, text: field < rows[row].fields.count ? rows[row].fields[field] : "")
    }

    public func updateListEdit(_ text: String) { listEdit?.text = text }

    /// Return, a second "+", another row, Close: the typed text is kept.
    public func commitListEdit() {
        guard let e = listEdit else { return }
        listEdit = nil
        var rows = listRows(e.list)
        guard rows.indices.contains(e.row) else { return }
        while rows[e.row].fields.count <= e.field { rows[e.row].fields.append("") }
        guard rows[e.row].fields[e.field] != e.text else { return }
        rows[e.row].fields[e.field] = e.text
        setListRows(e.list, rows)
    }

    /// Escape: the typed text is discarded; a row left with every field
    /// empty (a "+" not typed into) is removed, not saved as an empty value
    /// (B7-F15-SCHEME item 3).
    public func cancelListEdit() {
        guard let e = listEdit else { return }
        listEdit = nil
        var rows = listRows(e.list)
        guard rows.indices.contains(e.row), rows[e.row].fields.allSatisfy(\.isEmpty) else { return }
        rows.remove(at: e.row)
        setListRows(e.list, rows)
        if listSelection[e.list] == e.row { listSelection[e.list] = nil }
    }

    public func setListRows(_ list: String, _ rows: [ListRow]) {
        let e = element
        edit { s in
            if list == "arguments" {
                s.setArguments(rows.map { Scheme.Argument($0.fields.first ?? "", enabled: $0.enabled) }, of: e)
            } else {
                s.setEnvironment(rows.map { Scheme.EnvironmentVariable($0.fields.first ?? "", $0.fields.count > 1 ? $0.fields[1] : "", enabled: $0.enabled) }, of: e)
            }
        }
    }

    func runOptionRows() -> [Row] {
        var out: [Row] = []
        let e = "LaunchAction"
        for (label, value) in SchemeEditorSpec.runOptions(platforms: runPlatforms) {
            if label == "Working Directory" {
                out.append(workingDirectoryRow())
            } else if let b = SchemeOptionBinding.checkboxes[value] {
                out.append(Row("\(e).\(b.attribute)", label, .check(value, on: b.isOn(in: scheme, element: e))))
                if label == "Core Location" { out.append(Row("options.defaultLocation", "Default Location", .popUp(["None"], selected: 0), enabled: false)) }
            } else if SchemeEditorSpec.checkboxRows.contains(label) {
                out.append(Row("options.\(label)", label, .check(value, on: SchemeEditorSpec.checkedByDefault.contains(value)), enabled: false))
            } else if let b = SchemeOptionBinding.popUps[label] {
                out.append(bound(b, label, e))
            } else {
                out.append(Row("options.\(label)", label, .popUp([value], selected: 0), enabled: false))
            }
        }
        return out
    }

    func workingDirectoryRow() -> Row {
        Row("LaunchAction.customWorkingDirectory", "Working Directory",
            .checkField("Use custom working directory:", on: scheme.customWorkingDirectory != nil, value: scheme.customWorkingDirectory ?? "",
                        placeholder: "$(BUILT_PRODUCTS_DIR)"))
    }

    public static let sanitizerRows: [String: WritableKeyPath<SchemeDiagnostics, Bool>] = [
        "Address Sanitizer": \.addressSanitizer, "Detect use of stack after return": \.stackUseAfterReturn,
        "Thread Sanitizer": \.threadSanitizer, "Undefined Behavior Sanitizer": \.undefinedBehaviorSanitizer,
    ]

    func diagnosticsRows(_ e: String) -> [Row] {
        var out: [Row] = []
        let testOwn: Set<String> = ["Main Thread Checker"]
        let d = scheme.diagnostics(for: e)
        for r in SchemeEditorSpec.diagnosticRows(for: e) {
            let title = (r.indent ? "    " : "") + r.title
            if r.title == SchemeEditorSpec.metalValidationRow {
                // The Validation radio group and Set Breakpoint: disabled
                // (workflows-observed.md §1, Run ▸ Diagnostics).
                out.append(Row("\(e).metalValidation", "", .radios(SchemeEditorSpec.metalValidation, selected: 0), enabled: false))
                out.append(Row("\(e).metalSetBreakpoint", "", .button(SchemeEditorSpec.setBreakpoint), enabled: false))
                out.append(Row("\(e).metalHelp", "", .note(SchemeEditorSpec.metalHelp)))
                continue
            }
            if let key = Self.sanitizerRows[r.title] {
                out.append(Row("\(e).\(r.title)", r.section, .check(title, on: d[keyPath: key]), enabled: key != \.stackUseAfterReturn || d.addressSanitizer))
                if r.section == "Runtime Sanitization" { out.append(Row("\(e).requiresRecompilation", "", .note("Requires recompilation"))) }
            } else if let b = SchemeOptionBinding.checkboxes[r.title], e == "LaunchAction" || testOwn.contains(r.title) {
                out.append(Row("\(e).\(b.attribute)", r.section, .check(title, on: b.isOn(in: scheme, element: e))))
            } else {
                out.append(Row("\(e).diag.\(r.title)", r.section, .check(title, on: r.on), enabled: false))
            }
            if r.title == "Fall back to Guard Malloc" { out.append(Row("\(e).guardMallocNote", "", .text("Not checking allocations."))) }
        }
        return out
    }

    // MARK: Test

    public var testRows: [SchemeTestRow] {
        SchemeTestTable.rows(scheme, tests: discoveredTests, targetOf: testTargetOf, expanded: testsExpanded, filter: testsFilter)
    }

    func testInfoRows() -> [Row] {
        let e = "TestAction"
        var out = [configurationRow(e)] + debuggerRows(e, label: "Debugger")
        if scheme.testPlans.isEmpty {
            let choices = SchemeEditorSpec.parallelChoices
            let addable = SchemeTestTable.addableTargets(scheme, available: availableTargets)
            let table = Table(columns: SchemeEditorSpec.testColumns, rows: testRows.map { r in
                TableRow(id: r.id, cells: [.check(r.included),
                                           r.parallelization.map { p in
                                               .textWithMenu(r.title, subtitle: SchemeEditorSpec.parallelSubtitle(p), menu: SchemeEditorSpec.testOptionsButton,
                                                             items: choices.map(\.title), selected: choices.firstIndex { $0.value == p } ?? 0)
                                           } ?? .text(r.title, subtitle: nil)],
                         depth: r.depth, isExpandable: r.isExpandable, isExpanded: r.isExpanded, isBold: r.kind == .target, isEnabled: r.enabled)
            }, filter: testsFilter, empty: "No Test Targets", canAdd: !addable.isEmpty, addChoices: addable.map { ($0.blueprintName, $0.blueprintIdentifier) })
            out.append(Row("TestAction.testables", "", .table(table)))
            out.append(Row("TestAction.convertToTestPlans", "", .button(SchemeEditorSpec.convertToTestPlans),
                           enabled: !scheme.testableEntries.isEmpty && containerDirectory != nil))
        } else {
            let plans = scheme.testPlans.filter { testPlansFilter.isEmpty || Self.planName($0.reference).localizedCaseInsensitiveContains(testPlansFilter) }
            let table = Table(columns: ["Test Plans", "Default"], rows: plans.map { p in
                TableRow(id: p.reference, cells: [.text(Self.planName(p.reference), subtitle: p.reference.replacingOccurrences(of: "container:", with: "")),
                                                  .radio(p.isDefault)])
            }, filter: testPlansFilter, empty: "No Test Plans", canAdd: false, addChoices: [])
            out.append(Row("TestAction.testPlans", "", .table(table)))
        }
        return out
    }

    static func planName(_ reference: String) -> String {
        URL(fileURLWithPath: reference.replacingOccurrences(of: "container:", with: "")).deletingPathExtension().lastPathComponent
    }

    func testOptionRows() -> [Row] {
        let e = "TestAction"
        var out: [Row] = []
        for label in ["App Language", "App Region"] { if let b = SchemeOptionBinding.popUps[label] { out.append(bound(b, label, e)) } }
        // UI Testing and Attachments (workflows-observed.md §1, Test ▸ Options).
        let ui = SchemeEditorSpec.uiTesting
        let captures = SchemeEditorSpec.capturesAutomatically(scheme)
        out.append(Row("TestAction.automaticallyCapture", ui.label, .check(ui.capture, on: captures)))
        out.append(Row("TestAction.preferredScreenCaptureFormat", "", .popUp(ui.choices, selected: scheme.capturesScreenshots ? 1 : 0), enabled: captures))
        out.append(Row("TestAction.systemAttachmentLifetime", "", .check("    " + ui.delete, on: SchemeEditorSpec.deletesCaptures(scheme)), enabled: captures))
        let at = SchemeEditorSpec.attachments
        out.append(Row("TestAction.userAttachmentLifetime", at.label, .check(at.title, on: SchemeEditorSpec.deletesAttachments(scheme))))
        let cv = SchemeEditorSpec.coverage
        out.append(Row("TestAction.codeCoverageEnabled", cv.label, .check(cv.check, on: scheme.gathersCoverage)))
        out.append(Row("TestAction.onlyGenerateCoverageForSpecifiedTargets", "", .popUp(cv.choices, selected: scheme.coverageOnlySpecifiedTargets ? 1 : 0),
                       enabled: scheme.gathersCoverage))
        out.append(Row("TestAction.coverageNote", "", .note(cv.note)))
        if scheme.gathersCoverage && scheme.coverageOnlySpecifiedTargets {
            let have = Set(scheme.coverageTargets.map(\.blueprintIdentifier))
            let addable = availableTargets.filter { !have.contains($0.blueprintIdentifier) }
            out.append(Row("TestAction.coverageTargets", "", .table(Table(
                columns: ["Targets"], rows: scheme.coverageTargets.map { TableRow(id: $0.blueprintIdentifier, cells: [.text($0.blueprintName, subtitle: nil)]) },
                filter: "", empty: "No Targets", canAdd: !addable.isEmpty, addChoices: addable.map { ($0.blueprintName, $0.blueprintIdentifier) }))))
        }
        return out
    }

    // MARK: Changes

    /// A checkbox row changed.
    public func setCheck(_ id: String, _ on: Bool) {
        let (e, key) = split(id)
        if let k = Self.sanitizerRows[key] {
            edit { s in
                var d = s.diagnostics(for: e)
                d.set(k, on)
                s.setDiagnostics(d, for: e)
            }
            return
        }
        switch key {
        case "buildImplicitDependencies": edit { $0.setBuildImplicitDependencies(on) }
        case "debugExecutable": edit { $0.setDebugsExecutable(on, action: e) }
        case "shouldUseLaunchSchemeArgsEnv": edit { $0.setUsesLaunchArguments(on, action: e) }
        case "codeCoverageEnabled": edit { $0.setGathersCoverage(on) }
        case "automaticallyCapture": edit { SchemeEditorSpec.setCapturesAutomatically(on, in: &$0) }
        case "systemAttachmentLifetime": edit { SchemeEditorSpec.setDeletesCaptures(on, in: &$0) }
        case "userAttachmentLifetime": edit { SchemeEditorSpec.setDeletesAttachments(on, in: &$0) }
        case "customWorkingDirectory": edit { $0.setCustomWorkingDirectory(on ? ($0.customWorkingDirectory ?? "") : nil) }
        case "revealArchiveInOrganizer": edit { SchemeOptionBinding.revealArchive.set(on, in: &$0, element: e) }
        default:
            if let o = SchemeEditorSpec.profileOptions.first(where: { $0.attribute == key }), e == "ProfileAction" {
                edit { SchemeOptionBinding(o.attribute, .flag(on: o.on, off: o.off, defaultOn: o.defaultOn)).set(on, in: &$0, element: e) }
            } else if let b = SchemeOptionBinding.checkboxes.values.first(where: { $0.attribute == key }) {
                edit { b.set(on, in: &$0, element: e) }
            }
        }
    }

    /// A pop-up or radio group row chose item `i`.
    public func choose(_ id: String, _ i: Int) {
        let (e, key) = split(id)
        switch key {
        case "buildConfiguration":
            guard case .popUp(let titles, _)? = rows.first(where: { $0.id == id })?.control, titles.indices.contains(i) else { return }
            edit { $0.setConfiguration(titles[i], for: e) }
        case "executable":
            let refs = executableRefs
            edit { s in
                if i == refs.count + 1 {
                    s.setAttribute("askForAppToLaunch", "YES", of: e)
                } else {
                    s.setAttribute("askForAppToLaunch", nil, of: e)
                    s.setRunnable(i == 0 ? nil : refs[i - 1], action: e)
                }
            }
        case "MacroExpansion":
            var refs: [Scheme.BuildableReference] = []
            for r in scheme.buildEntries.map(\.reference) + availableTargets where !refs.contains(where: { $0.blueprintIdentifier == r.blueprintIdentifier }) {
                refs.append(r)
            }
            let ref = i == 0 || i > refs.count ? nil : refs[i - 1]
            edit { e == "LaunchAction" ? $0.setMacroExpansion(ref) : $0.setMacroExpansionOrdered(ref, action: e) }
        case "preferredScreenCaptureFormat": edit { $0.setCapturesScreenshots(i == 1) }
        case "onlyGenerateCoverageForSpecifiedTargets": edit { $0.setCoverageOnlySpecifiedTargets(i == 1) }
        default:
            let bindings: [SchemeOptionBinding] = [.buildOrder, .overrideArchitectures, .launchStyle, .debugProcessAs(user: user),
                                                   ]
                + Array(SchemeOptionBinding.popUps.values)
            guard let b = bindings.first(where: { $0.attribute == key }) else { return }
            edit { b.choose(i, in: &$0, element: e) }
        }
    }

    /// A text field row committed.
    public func setText(_ id: String, _ text: String) {
        let (e, key) = split(id)
        switch key {
        case "customLLDBInitFile": edit { $0.setAttribute("customLLDBInitFile", text.isEmpty ? nil : text, of: e) }
        case "customArchiveName": edit { $0.setAttribute("customArchiveName", text.isEmpty || text == $0.name ? nil : text, of: e) }
        case "customWorkingDirectory": edit { $0.setCustomWorkingDirectory(text) }
        default: break
        }
    }

    /// A button row was pressed.
    public func press(_ id: String) {
        switch id {
        case "BuildAction.moreInfo": showsArchitecturesHelp.toggle(); revision += 1
        case "TestAction.convertToTestPlans": convertToTestPlans()
        default: break
        }
    }

    @discardableResult
    public func convertToTestPlans() -> URL? {
        guard let dir = containerDirectory else { return nil }
        let container = scheme.testableEntries.first?.reference.referencedContainer.replacingOccurrences(of: "container:", with: "") ?? ""
        var url: URL?
        edit { url = try? SchemeTestTable.convertToTestPlan(&$0, containerDirectory: dir, containerName: container) }
        return url
    }

    // MARK: Tables

    /// A table cell's checkbox, pop-up or radio changed.
    public func setCell(_ tableID: String, row: String, column: Int, check on: Bool? = nil, choice: Int? = nil) {
        switch tableID {
        case "BuildAction.targets":
            guard let on, column >= 1, column - 1 < SchemeEditorSpec.buildColumnActions.count,
                  let r = SchemeEditorSpec.buildRows(scheme).first(where: { $0.reference.blueprintIdentifier == row }) else { return }
            edit { SchemeEditorSpec.setBuild(SchemeEditorSpec.buildColumnActions[column - 1], on, row: r, in: &$0) }
        case "TestAction.testables":
            guard let r = testRows.first(where: { $0.id == row }) else { return }
            // Included is column 0; the bundle's Options... menu is in column 1.
            if column == 0, let on { edit { SchemeTestTable.setIncluded(on, row: r, in: &$0) } }
            if column == 1, let choice, SchemeEditorSpec.parallelChoices.indices.contains(choice) {
                edit { $0.setTestableParallelization(SchemeEditorSpec.parallelChoices[choice].value, blueprintIdentifier: r.blueprint) }
            }
        case "TestAction.testPlans":
            edit { $0.setDefaultTestPlan(reference: row) }
        default: break
        }
    }

    /// A table's "+" menu chose `id`.
    public func add(_ tableID: String, _ id: String) {
        guard let t = availableTargets.first(where: { $0.blueprintIdentifier == id }) else { return }
        switch tableID {
        case "BuildAction.targets": edit { $0.addBuildEntry(t, actions: Set(Scheme.Action.allCases)) }
        case "TestAction.testables": edit { $0.addTestable(t) }
        case "TestAction.coverageTargets": edit { $0.setCoverageTargets($0.coverageTargets + [t]) }
        default: break
        }
    }

    /// A table's "−" removed row `id`.
    public func remove(_ tableID: String, _ id: String) {
        switch tableID {
        case "BuildAction.targets": edit { $0.removeBuildEntry(blueprintIdentifier: id) }
        case "TestAction.testables":
            guard id.hasPrefix("target:") else { return }
            edit { $0.removeTestable(blueprintIdentifier: String(id.dropFirst(7))) }
        case "TestAction.coverageTargets": edit { $0.setCoverageTargets($0.coverageTargets.filter { $0.blueprintIdentifier != id }) }
        case "TestAction.testPlans": edit { $0.removeTestPlan(reference: id) }
        default: break
        }
    }

    public func setFilter(_ tableID: String, _ text: String) {
        switch tableID {
        case "BuildAction.targets": buildTargetsFilter = text
        case "TestAction.testables": testsFilter = text
        case "TestAction.testPlans": testPlansFilter = text
        default: break
        }
        revision += 1
    }

    public func setRowExpanded(_ id: String, _ on: Bool) {
        if on { testsExpanded.insert(id) } else { testsExpanded.remove(id) }
        revision += 1
    }

    func split(_ id: String) -> (String, String) {
        guard let dot = id.firstIndex(of: ".") else { return ("", id) }
        return (String(id[..<dot]), String(id[id.index(after: dot)...]))
    }

    // MARK: Bottom bar

    /// Shared: moves the file (an autocreated scheme is written first).
    public func setShared(_ on: Bool) throws {
        if let url = scheme.url, !FileManager.default.fileExists(atPath: url.path) { write(force: true) }
        var s = scheme
        try s.setShared(on, user: user)
        edit { $0 = s }
    }

    /// Duplicate Scheme: "<name> Copy" next to the file.
    @discardableResult
    public func duplicate() -> Scheme? {
        guard let url = scheme.url else { return nil }
        if isAutocreated { write(force: true) }
        let dir = url.deletingLastPathComponent()
        var name = "\(scheme.name) Copy"
        var n = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(name).xcscheme").path) {
            name = "\(scheme.name) Copy \(n)"
            n += 1
        }
        var copy = scheme
        copy.name = name
        copy.url = dir.appendingPathComponent("\(name).xcscheme")
        guard (try? copy.save()) != nil else { return nil }
        onDuplicate?(copy)
        return copy
    }

    /// Close: writes the scheme when it changed.
    public func close() {
        // Close keeps the rows, the empty ones and the one in editing too.
        commitListEdit()
        write(force: false)
        onClose?(scheme)
    }

    /// Escape and ⌘.: the first ends the editing in progress, discarding
    /// the typed text (P-110, as macOS); otherwise they close the sheet as
    /// Close does.
    public func escapePressed() {
        if listEdit != nil { cancelListEdit() } else { close() }
    }

    /// The scheme pop-up: writes this scheme, then asks for the other.
    public func switchScheme(to name: String) {
        guard name != scheme.name else { return }
        write(force: false)
        onClose?(scheme)
        onSwitchScheme?(name)
    }

    func write(force: Bool) {
        let firstWrite = isAutocreated && !autocreatedWritten
        if firstWrite && !force && scheme.serialized() == openedText { return }
        guard (try? scheme.save()) == true || !firstWrite else { return }
        if firstWrite {
            autocreatedWritten = true
            onAutocreatedSaved?(scheme)
        }
    }
}
