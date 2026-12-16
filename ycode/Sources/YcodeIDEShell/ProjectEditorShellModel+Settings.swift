import Foundation
import YcodeIDECore

/// The Build Settings tab on Linux (P-107; `reference-ui-3.md` §1.8,
/// `project-editor.md` §Build Settings), as the macOS controller's table
/// (`ProjectEditorTabs.swift`): Basic / Customized / All, Combined /
/// Levels, Names / Titles, Definitions / Values, the search field;
/// sections with disclosure rows, bold settings defined at the shown
/// level, per-configuration rows under a setting with multiple values, and
/// the cell of the level that supplies the value outlined.
extension ProjectEditorShellModel {
    /// One row of the table.
    public enum SettingsLine: Equatable, Sendable, Hashable {
        case section(String)
        case setting(String)
        case configuration(setting: String, name: String)
    }

    /// A column: its ID and title.
    public struct SettingsColumn: Equatable, Sendable {
        public var id: String
        public var title: String
        public var width: Double
    }

    /// What the table shows: the lines, the rows by setting, the rows per
    /// configuration (Levels), the configurations and the columns.
    public struct SettingsTable: Sendable {
        public var lines: [SettingsLine] = []
        public var rows: [String: ProjectEditorModel.SettingRow] = [:]
        public var perConfiguration: [String: [String: ProjectEditorModel.SettingRow]] = [:]
        public var configurations: [String] = []
        public var columns: [SettingsColumn] = []
    }

    public func setFilter(_ f: ProjectEditorModel.Filter) { filter = f; revision += 1 }
    public func setSettingsView(_ v: SettingsView) { settingsView = v; revision += 1 }
    public func setSearch(_ s: String) { search = s; revision += 1 }
    public func setShowsTitles(_ on: Bool) { showsTitles = on; revision += 1 }
    public func setShowsDefinitions(_ on: Bool) { showsDefinitions = on; revision += 1 }

    public func toggleSettingSection(_ title: String) {
        if collapsedSettingSections.contains(title) { collapsedSettingSections.remove(title) } else { collapsedSettingSections.insert(title) }
    }

    public func toggleSettingExpansion(_ name: String) {
        if expandedSettings.contains(name) { expandedSettings.remove(name) } else { expandedSettings.insert(name) }
    }

    /// Display title of a setting (Titles), or its name.
    public func displayName(_ name: String) -> String {
        showsTitles ? (ProjectEditorModel.settingTitles[name] ?? name) : name
    }

    /// The shown filter's sections: Basic's fixed sections, or the
    /// customized / all settings grouped the same way (the rest under
    /// User-Defined), matching the search by name or title.
    public func settingSections() -> [ProjectEditorModel.SettingSection] {
        let q = search.lowercased()
        func matches(_ n: String) -> Bool {
            q.isEmpty || n.lowercased().contains(q) || (ProjectEditorModel.settingTitles[n]?.lowercased().contains(q) ?? false)
        }
        if filter == .basic {
            return model.basicSettingSections(target: selectedTarget, configuration: configuration)
                .map { .init(title: $0.title, names: $0.names.filter(matches)) }.filter { !$0.names.isEmpty }
        }
        let names = model.settingRows(target: selectedTarget, configuration: configuration, filter: filter).map(\.name).filter(matches)
        var left = Set(names)
        var out: [ProjectEditorModel.SettingSection] = []
        for b in BuildSettingsCatalog.sections {
            let inSection = b.settings.map(\.name).filter(left.contains)
            if !inSection.isEmpty { out.append(.init(title: b.title, names: inSection)); left.subtract(inSection) }
        }
        if !left.isEmpty { out.append(.init(title: "User-Defined", names: left.sorted())) }
        return out
    }

    /// The table for the shown state.
    public var settingsTable: SettingsTable {
        var t = SettingsTable()
        let sections = settingSections()
        let names = sections.flatMap(\.names)
        let rows = model.settingRows(names: names, target: selectedTarget, configuration: configuration)
        t.rows = Dictionary(rows.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        t.configurations = model.configurations(of: selectedTarget).names
        if settingsView == .levels {
            for c in t.configurations {
                t.perConfiguration[c] = Dictionary(model.settingRows(names: names, target: selectedTarget, configuration: c).map { ($0.name, $0) },
                                                   uniquingKeysWith: { a, _ in a })
            }
        }
        for s in sections {
            t.lines.append(.section(s.title))
            guard !collapsedSettingSections.contains(s.title) else { continue }
            for n in s.names {
                t.lines.append(.setting(n))
                if hasMultipleValues(n, in: t), expandedSettings.contains(n) {
                    t.lines += t.configurations.map { .configuration(setting: n, name: $0) }
                }
            }
        }
        t.columns = columns(rows: rows)
        return t
    }

    func columns(rows: [ProjectEditorModel.SettingRow]) -> [SettingsColumn] {
        if settingsView == .combined {
            return [SettingsColumn(id: "name", title: "Setting", width: 300),
                    SettingsColumn(id: "resolved", title: ProjectEditorModel.levelsColumnTitle(selectedTarget ?? projectName), width: 360)]
        }
        let titles = model.levelsColumnTitles(target: selectedTarget)
        // B7-F14-SETTINGS item 2: the macOS widths (`BuildSettingsTable.levels*ColumnWidth`).
        let level = BuildSettingsTable.levelsLevelColumnWidth
        var cols = [SettingsColumn(id: "name", title: titles[0], width: BuildSettingsTable.levelsSettingColumnWidth),
                    SettingsColumn(id: "resolved", title: titles[1], width: BuildSettingsTable.levelsResolvedColumnWidth)]
        if let t = selectedTarget {
            cols.append(SettingsColumn(id: "target", title: t, width: level))
            if rows.contains(where: { $0.targetXCConfig != nil }) { cols.append(SettingsColumn(id: "targetXCConfig", title: "Target xcconfig", width: 100)) }
        }
        cols.append(SettingsColumn(id: "project", title: projectName, width: level))
        if rows.contains(where: { $0.projectXCConfig != nil }) { cols.append(SettingsColumn(id: "projectXCConfig", title: "Project xcconfig", width: 100)) }
        // The platform defaults ("macOS Default"), B7-F14-SETTINGS item 2.
        if BuildSettingsTable.showsPlatformDefaultColumn { cols.append(SettingsColumn(id: "defaults", title: titles.last ?? "Defaults", width: level)) }
        return cols
    }

    /// Levels view: the setting resolves differently per configuration.
    public func hasMultipleValues(_ name: String, in t: SettingsTable) -> Bool {
        settingsView == .levels && Set(t.configurations.map { t.perConfiguration[$0]?[name]?.resolved ?? "" }).count > 1
    }

    /// A setting's row is bold: defined at the shown level.
    public func settingIsBold(_ name: String, in t: SettingsTable) -> Bool {
        guard let r = t.rows[name] else { return false }
        return selectedTarget == nil ? (r.project != nil || r.projectXCConfig != nil) : (r.target != nil || r.targetXCConfig != nil)
    }

    /// Text of a cell.
    /// A section's header row repeats the other columns' titles (P-101).
    public func settingsCellText(_ line: SettingsLine, column id: String, in t: SettingsTable) -> String? {
        switch line {
        case .section(let title): return id == "name" ? title : t.columns.first { $0.id == id }?.title
        case .setting(let n):
            guard let s = t.rows[n] else { return nil }
            if id == "name" { return displayName(n) }
            if hasMultipleValues(n, in: t) && (id == "resolved" || settingsView == .combined) { return ProjectEditorModel.multipleValues }
            return levelText(s, id)
        case .configuration(let n, let c):
            if id == "name" { return c }
            return t.perConfiguration[c]?[n].flatMap { levelText($0, id) }
        }
    }

    /// A cell's value: title-cased (Yes, Swift 6, macOS) unless Show
    /// Definitions is on (P-101).
    func levelText(_ s: ProjectEditorModel.SettingRow, _ id: String) -> String? {
        if id == "resolved", showsDefinitions, let level = s.providingLevel { return levelText(s, level) }
        guard let raw = rawLevelText(s, id), !showsDefinitions else { return rawLevelText(s, id) }
        return BuildSettingValueDisplay.display(s.name, raw)
    }

    func rawLevelText(_ s: ProjectEditorModel.SettingRow, _ id: String) -> String? {
        switch id {
        case "resolved": s.resolved.isEmpty && s.providingLevel == nil ? platformDefault(s.name) : s.resolved
        case "target": s.target
        case "targetXCConfig": s.targetXCConfig
        case "project": s.project
        case "projectXCConfig": s.projectXCConfig
        default: model.platformDefault(s, target: selectedTarget, configuration: configuration)
        }
    }

    /// An unset setting's platform default (`BuildSettingDefaults`), shown
    /// as its resolved value, as macOS does.
    func platformDefault(_ name: String) -> String {
        let platform = model.settingsPlatform(target: selectedTarget, configuration: configuration)
        let type = selectedTarget.flatMap { model.target(named: $0)?.string("productType") }
        return BuildSettingDefaults.value(name, platform: platform, productType: type) ?? ""
    }

    /// Whether a cell edits (Combined's value, or the shown level's column).
    public func settingsCellIsEditable(_ line: SettingsLine, column id: String, in t: SettingsTable) -> Bool {
        let level = selectedTarget == nil ? "project" : "target"
        switch line {
        case .section: return false
        case .setting(let n):
            return !hasMultipleValues(n, in: t) && ((settingsView == .combined && id == "resolved") || id == level)
        case .configuration: return id == level
        }
    }

    /// Whether a cell is outlined: its level supplies the resolved value.
    public func settingsCellIsProviding(_ line: SettingsLine, column id: String, in t: SettingsTable) -> Bool {
        guard settingsView == .levels else { return false }
        switch line {
        case .section: return false
        // B7-F14-SETTINGS item 2: the level that assigns it, else the platform default.
        case .setting(let n):
            return !hasMultipleValues(n, in: t) && t.rows[n].map { model.winningLevel($0, target: selectedTarget, configuration: configuration) == id } == true
        case .configuration(let n, let c):
            return t.perConfiguration[c]?[n].map { model.winningLevel($0, target: selectedTarget, configuration: c) == id } == true
        }
    }

    /// A cell edited: the setting at the shown level, in every
    /// configuration (a per-configuration row: in its configuration). A
    /// typed display value maps back to the raw one, and an unchanged cell
    /// writes nothing (P-101, as macOS).
    public func editSettingsCell(_ line: SettingsLine, value: String) {
        let t = settingsTable
        func raw(_ name: String, _ current: String) -> String {
            showsDefinitions ? value : BuildSettingValueDisplay.value(name, forDisplay: value, current: current)
        }
        switch line {
        case .section: return
        case .setting(let n):
            // The shown value (a platform default when unset) typed back writes nothing.
            let current = t.rows[n].flatMap { rawLevelText($0, "resolved") } ?? ""
            let v = raw(n, current)
            guard v != current else { return }
            model.setSetting(n, v, target: selectedTarget)
        case .configuration(let n, let c):
            let current = t.perConfiguration[c]?[n]?.resolved ?? ""
            let v = raw(n, current)
            guard v != current else { return }
            model.setSetting(n, v, target: selectedTarget, configuration: c)
        }
        commit()
    }
}
