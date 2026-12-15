import Foundation
import YcodeIDECore
import YcodeProject

/// The File inspector for a project document (P-090) and for several files
/// selected together (P-091) on Linux, as the macOS inspector shows them
/// (`InspectorAreaController.fileInspector`, `ProjectDocumentInspector`;
/// `specs/ide/parity-inventory.md` P-090, P-091):
///
/// - a `.xcodeproj`: Identity (Location "Absolute", disabled, with the
///   "Containing directory" note), then Project Document (Compatibility,
///   Encoding: Minimize Project References, Decoding: Strictly Validate,
///   Organization, Class Prefix), then Text Settings;
/// - two or more files: Identity with an empty Name and Full Path (the
///   values differ), Target Membership as a checkbox per target (on, off,
///   or mixed when only some of the files are in it), then Text Settings.
extension WorkspaceShellModel {
    // MARK: Project document (P-090)

    /// The note under a project's Location.
    public static let projectLocationNote = "Containing directory"
    /// The Project Document rows' keys, in order.
    public static let projectDocumentKeys = ["Compatibility", "Encoding", "Decoding", "Organization", "Class Prefix"]
    /// The checkboxes' titles.
    public static let minimizeReferencesTitle = "Minimize Project References"
    public static let strictlyValidateTitle = "Strictly Validate"

    /// The project file behind a `.xcodeproj` path: the workspace's copy, else
    /// the file on disk.
    func projectFile(at path: String) -> PBXProj? {
        session.model.projects[path] ?? (try? PBXProj(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("project.pbxproj")))
    }

    /// The Project Document section of a `.xcodeproj`, or nil when the
    /// project can't be read.
    func projectDocumentSection(_ path: String) -> InspectorSection? {
        guard let proj = projectFile(at: path) else { return nil }
        let s = ProjectEditorModel(proj: proj, xcodeprojURL: URL(fileURLWithPath: path)).projectDocumentSection
        return InspectorSection(title: "Project Document", rows: [
            InspectorRow(key: "Compatibility", value: .popUp(s.compatibility)),
            InspectorRow(key: "Encoding", value: .checkbox(Self.minimizeReferencesTitle, on: s.minimizeProjectReferences, enabled: true)),
            // Not written by the macOS inspector either: shown, not acted on.
            InspectorRow(key: "Decoding", value: .checkbox(Self.strictlyValidateTitle, on: s.strictlyValidate, enabled: false)),
            InspectorRow(key: "Organization", value: .textField(s.organization)),
            InspectorRow(key: "Class Prefix", value: .textField(s.classPrefix)),
        ])
    }

    /// Edits the inspected project through `ProjectEditorModel` and writes
    /// it (the macOS `ProjectDocumentInspector.edit`); an open project
    /// editor shows the change. False when nothing changed.
    @discardableResult
    public func editInspectedProject(_ change: (inout ProjectEditorModel) -> Void) -> Bool {
        guard let path = inspectedPath, Self.opensProjectEditor(path), let proj = projectFile(at: path) else { return false }
        var m = ProjectEditorModel(proj: proj, xcodeprojURL: URL(fileURLWithPath: path))
        change(&m)
        guard m.proj.objects != proj.objects || m.proj.objectVersion != proj.objectVersion else { return false }
        projectEditorChanged(path: path, m.proj)
        projectEditors.editors[path]?.reload(proj: m.proj)
        return true
    }

    /// Encoding ▸ Minimize Project References.
    public func setInspectedMinimizeProjectReferences(_ on: Bool) {
        editInspectedProject { $0.setMinimizeProjectReferences(on) }
    }

    /// Organization (`ORGANIZATIONNAME`) or Class Prefix (`CLASSPREFIX`)
    /// edited: written when editing ends (P-090, as macOS).
    @discardableResult
    public func setInspectorTextField(_ key: String, to value: String) -> Bool {
        switch key {
        case "Organization": editInspectedProject { $0.setOrganization(value) }
        case "Class Prefix": editInspectedProject { $0.setClassPrefix(value) }
        default: false
        }
    }

    /// A checkbox row clicked.
    public func toggleInspectorCheckbox(_ key: String, on: Bool) {
        if key == "Encoding" { setInspectedMinimizeProjectReferences(on) }
    }

    // MARK: Multiple selection (P-091)

    /// The help on Target Membership's Add for several files
    /// (`MultipleFileInspector.addHelp`).
    public static let membershipHelpForFiles = MultipleFileInspector.addHelp

    /// The files selected together in the project navigator (more than
    /// one file row); empty for a single selection.
    public var inspectedFiles: [String] {
        let ids = navigatorState.multiSelection
        guard ids.count > 1 else { return [] }
        let paths = ids.compactMap { root.find(id: $0) }.filter(\.isFile).compactMap(\.path)
        return paths.count > 1 ? paths : []
    }

    /// Each target of the project holding the files, checked when every
    /// file is in it, mixed when some are, editable when every file's
    /// membership can change.
    public var inspectedFilesMemberships: [InspectorCheck] {
        let paths = inspectedFiles
        guard !paths.isEmpty else { return [] }
        let root = Preferences.shared.sourceControlEnabled ? sourceControl.repository?.root : nil
        let infos = paths.map { FileInspectorInfo.make(for: URL(fileURLWithPath: $0), in: session.model, repositoryRoot: root) }
        // The shared rule (`MultipleFileInspector.targets`, as the macOS
        // inspector): the first file's targets in its order.
        return MultipleFileInspector.targets(infos).map { t in
            let state: InspectorCheck.State = switch t.state { case .on: .on; case .off: .off; case .mixed: .mixed }
            let type = session.model.projects.values.lazy.compactMap { $0[t.targetID]?.string("productType") }.first
            return InspectorCheck(id: t.targetID, title: t.name, state: state, enabled: t.isEditable,
                                  symbol: ProjectEditorMetrics.glyphSymbol(ProjectEditorChrome.targetGlyph(productType: type)))
        }
    }

    /// A target's checkbox clicked: every file joins it, or (when all are
    /// in it) every file leaves it. False when nothing changed.
    @discardableResult
    public func toggleFilesMembership(_ targetID: String) -> Bool {
        guard let check = inspectedFilesMemberships.first(where: { $0.id == targetID }), check.enabled else { return false }
        let member = check.state != .on
        var changed = false
        for path in inspectedFiles where setTargetMembership(of: path, target: targetID, member: member) { changed = true }
        return changed
    }

    /// What a row shows when the selected files differ (§4).
    public static let multipleValuesText = MultipleFileInspector.multipleValues
    /// Target Membership's buttons for several files and their help (§4).
    public static let membershipButtons = [("Add", MultipleFileInspector.addHelp),
                                           ("Remove", MultipleFileInspector.removeHelp),
                                           ("Edit", MultipleFileInspector.editHelp)]

    /// The File inspector for several files (`workflows-observed.md` §4):
    /// Identity and Type (Name empty with the "Multiple Values"
    /// placeholder, the shared Type, Location "Relative to Group" disabled
    /// with its folder button, Full Path and Relative Path "Multiple
    /// Values", the Working Copy), On Demand Resource Tags (disabled), the
    /// Target Membership checkboxes, then Text Settings.
    func multipleFilesInspector(_ paths: [String]) -> [InspectorSection] {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        let root = Preferences.shared.sourceControlEnabled ? sourceControl.repository?.root : nil
        let infos = urls.map { FileInspectorInfo.make(for: $0, in: session.model, repositoryRoot: root) }
        // One to one with the macOS inspector, from the shared
        // `MultipleFileInspector`.
        typealias M = MultipleFileInspector
        let types = zip(urls, infos).map { WorkspaceChrome.fileTypeName(for: $0, recordedType: $1.recordedType) }
        // B7-F14-SETTINGS item 7: what the files share, else "Multiple Values".
        let shared = M.identity(urls: urls, infos: infos, typeNames: types)
        var identity = [
            InspectorRow(key: "Name", value: .field(shared.name)),
            InspectorRow(key: "Type", value: .popUp(shared.type), ruleAfter: true),
            InspectorRow(key: "Location", value: .popUp(shared.location, button: "folder", enabled: false)),
            InspectorRow(key: "Full Path", value: .text(shared.fullPath), ruleAfter: true),
        ]
        if let wc = shared.workingCopy, let rel = shared.relativePath {
            identity.append(InspectorRow(key: "Working Copy", value: .text(wc)))
            identity.append(InspectorRow(key: "Relative Path", value: .text(rel)))
        }
        var sections = [InspectorSection(title: M.sections[0], rows: identity),
                        InspectorSection(title: M.sections[1],
                                         rows: [InspectorRow(key: "", value: .tags(placeholder: M.tagsPlaceholder, enabled: false))])]
        let checks = inspectedFilesMemberships
        if !checks.isEmpty {
            sections.append(InspectorSection(title: M.sections[2],
                                             rows: [InspectorRow(key: "", value: .checkboxes(checks, help: Self.membershipHelpForFiles))]))
        }
        let p = Preferences.shared
        let config = EditorConfig.settings(for: urls[0])
        let tabs = config.indentStyle.map { $0 == .tab } ?? p.indentWithTabs
        var text = [
            InspectorRow(key: "Text Encoding", value: .popUp(WorkspaceChrome.textEncodingItems[0], dimmed: true)),
            InspectorRow(key: "Line Endings", value: .popUp(WorkspaceChrome.lineEndingItems[0], dimmed: true), ruleAfter: true),
            InspectorRow(key: "Indent Using", value: .popUp(tabs ? "Tabs" : "Spaces", enabled: !config.providesIndentation)),
            InspectorRow(key: "Widths", value: .steppers([("Tab", config.tabWidth ?? p.tabWidth), ("Indent", config.indentSize ?? p.indentWidth)],
                                                         enabled: !config.providesIndentation)),
        ]
        if config.providesIndentation { text.append(InspectorRow(key: "", value: .text(EditorConfig.indentationNote))) }
        sections.append(InspectorSection(title: M.sections[3], rows: text))
        return sections
    }
}

/// A checkbox in an inspector list (Target Membership for several files).
public struct InspectorCheck: Equatable, Sendable {
    public enum State: Equatable, Sendable { case on, off, mixed }
    public var id: String
    public var title: String
    public var state: State
    public var enabled: Bool
    /// The target's glyph (`ProjectEditorMetrics.glyphSymbol`).
    public var symbol = "hammer"
}
