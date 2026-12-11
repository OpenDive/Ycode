import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell

/// Build Settings (`reference-ui-3.md` §1.8; the macOS `buildSettingsView`):
/// the bar (+, Basic / Customized / All, Combined / Levels, Names /
/// Titles, Definitions / Values, the search field), then the table: each
/// section's header row with its disclosure, bold settings defined at the
/// shown level, per-configuration rows under a setting with multiple
/// values, the providing level's cell outlined. A click selects a row; the
/// selected row's editable cell becomes a field (Return writes it).
struct ProjectEditorBuildSettings: View {
    var editor: ProjectEditorShellModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = ShellColors(scheme)
        let _ = editor.revision
        let table = editor.settingsTable
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                PEIconButton(symbol: "plus", help: "Add setting", enabled: false, target: "pe add setting") {}
                PESegmented(labels: ProjectEditorModel.Filter.allCases.map(\.rawValue), selection: editor.filter.rawValue, target: "pe settings filter") {
                    if let f = ProjectEditorModel.Filter(rawValue: $0) { editor.setFilter(f) }
                }
                PESegmented(labels: ["Combined", "Levels"], selection: editor.settingsView == .combined ? "Combined" : "Levels", target: "pe settings view") {
                    editor.setSettingsView($0 == "Levels" ? .levels : .combined)
                }
                Spacer(minLength: 8)
                PEFilterField(text: editor.search, width: 180, target: "pe settings search") { editor.setSearch($0) }
            }
            .padding(.horizontal, 12)
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 0) {
                    // No table header: each section's row repeats the column titles (P-101).
                    ForEach(Array(table.lines.enumerated()), id: \.element) { pair in
                        line(pair.element, table, c)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.automatic)
        }
        .padding(.top, 4)
        .shellTarget("pe build settings")
    }

    @ViewBuilder
    func line(_ l: ProjectEditorShellModel.SettingsLine, _ t: ProjectEditorShellModel.SettingsTable, _ c: ShellColors) -> some View {
        switch l {
        case .section(let title):
            let collapsed = editor.collapsedSettingSections.contains(title)
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(c.chevron)
                        .frame(width: 12)
                    Text(verbatim: title).font(.system(size: CGFloat(PEM.settingTextSize), weight: .bold)).foregroundStyle(c.label).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 2)
                .frame(width: CGFloat(t.columns.first?.width ?? 300), alignment: .leading)
                ForEach(Array(t.columns.dropFirst().enumerated()), id: \.offset) { pair in
                    Text(verbatim: pair.element.title).font(.system(size: CGFloat(PEM.settingTextSize), weight: .bold))
                        .foregroundStyle(c.secondaryLabel).lineLimit(1)
                        .padding(.horizontal, 6)
                        .frame(width: CGFloat(pair.element.width), alignment: .leading)
                }
            }
            .frame(height: CGFloat(PEM.settingRowHeight) + 5)
            .contentShape(Rectangle())
            .onTapGesture { editor.toggleSettingSection(title) }
            .shellTarget("pe setting section \(title)")
        case .setting(let name):
            row(l, name: name, t, c)
        case .configuration(let name, _):
            row(l, name: name, t, c)
        }
    }

    func row(_ l: ProjectEditorShellModel.SettingsLine, name: String, _ t: ProjectEditorShellModel.SettingsTable, _ c: ShellColors) -> some View {
        let isSetting: Bool = if case .setting = l { true } else { false }
        let selected = isSetting && editor.selectedSetting == name
        let bold = isSetting && editor.settingIsBold(name, in: t)
        let multiple = isSetting && editor.hasMultipleValues(name, in: t)
        return HStack(spacing: 0) {
            ForEach(Array(t.columns.enumerated()), id: \.offset) { pair in
                let id = pair.element.id
                let text = editor.settingsCellText(l, column: id, in: t) ?? ""
                cell(l, id: id, text: text, bold: bold && (id == "name" || id == "resolved"), multiple: multiple, selected: selected,
                     providing: editor.settingsCellIsProviding(l, column: id, in: t), editable: editor.settingsCellIsEditable(l, column: id, in: t), c)
                    .frame(width: CGFloat(pair.element.width), alignment: .leading)
                    .clipped()
            }
        }
        .frame(height: CGFloat(selected ? PEM.settingEditingRowHeight : PEM.settingRowHeight))
        .background { if selected { Rectangle().fill(c.accent.opacity(c.dark ? 0.35 : 0.2)) } }
        .contentShape(Rectangle())
        .onTapGesture { if isSetting { editor.selectedSetting = name } }
        .shellTarget(isSetting ? "pe setting \(name)" : "pe setting \(name) row")
    }

    @ViewBuilder
    func cell(_ l: ProjectEditorShellModel.SettingsLine, id: String, text: String, bold: Bool, multiple: Bool, selected: Bool, providing: Bool,
              editable: Bool, _ c: ShellColors) -> some View {
        let font = Font.system(size: CGFloat(PEM.settingTextSize), weight: bold ? .bold : .regular)
        if id == "name" {
            HStack(spacing: 2) {
                if multiple, case .setting(let n) = l {
                    Image(systemName: editor.expandedSettings.contains(n) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .semibold)).foregroundStyle(c.chevron).frame(width: 12)
                        .contentShape(Rectangle())
                        .onTapGesture { editor.toggleSettingExpansion(n) }
                } else {
                    Color.clear.frame(width: 12, height: 1)
                }
                Text(verbatim: text).font(font).foregroundStyle(c.label).lineLimit(1)
                    .padding(.leading, { if case .configuration = l { 14 } else { 0 } }())
            }
            .padding(.leading, 14)
        } else if editable && selected {
            InlineField(text: text, font: font) { editor.editSettingsCell(l, value: $0) }
                .padding(.horizontal, 2)
                .shellTarget("pe setting field \(id)")
        } else {
            Text(verbatim: text).font(font).foregroundStyle(c.label).lineLimit(1).truncationMode(.middle)
                .help(text)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay { if providing { RoundedRectangle(cornerRadius: 3).stroke(c.accent, lineWidth: 1).padding(.vertical, 0.5) } }
        }
    }
}

/// Build Phases (`reference-ui-3.md` §1.9, P-104; the macOS `phasesView`):
/// a plain "+" at the top left and Filter at the top right, then one
/// collapsible section per phase titled with its count, a trash button
/// on removable phases, an unboxed table (Compile Sources with a Compiler
/// Flags column) with + / −, a Run Script phase's shell and script.
struct ProjectEditorBuildPhases: View {
    var editor: ProjectEditorShellModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = ShellColors(scheme)
        let _ = editor.revision
        PEPage {
            HStack {
                Menu {
                    ForEach(Array(editor.addPhaseMenu.enumerated()), id: \.offset) { pair in
                        let m = pair.element
                        Button(m.title) { editor.addBuildPhase(isa: m.isa) }.disabled(!m.enabled)
                        if m.separatorAfter { Divider() }
                    }
                } label: {
                    Image(systemName: "plus").font(.system(size: 13)).foregroundStyle(c.toolbarIcon).frame(width: 22, height: 20)
                }
                .menuStyle(.borderlessButton)
                .hidingMenuIndicator()
                .fixedSize()
                .help("Add a new build phase")
                .shellTarget("pe add phase")
                Spacer()
                PEFilterField(text: editor.tabFilters["buildPhases"] ?? "", width: CGFloat(PEM.searchFieldWidth), help: "Show build phases with matching content",
                              target: "pe phases filter") { editor.setTabFilter("buildPhases", $0) }
            }
            ForEach(Array(editor.phases.enumerated()), id: \.offset) { pair in
                let p = pair.element
                PESection(p.title, editor: editor, accessories: p.isRemovable ? AnyView(
                    PEIconButton(symbol: "trash", help: "Delete phase", target: "pe remove phase \(p.name)") { if let id = p.phaseID { editor.removeBuildPhase(id) } }
                ) : nil) {
                    phaseBody(p, c)
                }
            }
        }
        .shellTarget("pe build phases")
    }

    @ViewBuilder
    func phaseBody(_ p: ProjectEditorShellModel.PhaseView, _ c: ShellColors) -> some View {
        if let shell = p.shell {
            VStack(alignment: .leading, spacing: 4) {
                PEFormRow("Shell") { Text(verbatim: shell).font(PEFonts.label).foregroundStyle(c.label) }
                Text(verbatim: p.script ?? "").font(.system(size: 11, design: .monospaced)).foregroundStyle(c.label)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(6)
                    .frame(width: CGFloat(PEM.tableWidth), alignment: .topLeading)
                    .background { RoundedRectangle(cornerRadius: 4).fill(c.fieldFill) }
            }
        } else {
            let key = p.phaseID ?? p.name
            // §4: Compile Sources Name 412 | Compiler Flags 122; Link Binary
            // With Libraries Name | Status; 28-pt header, 22-pt rows.
            // Name 412 and the second column (Compiler Flags or Status) 122.
            let columns: [(title: String, width: CGFloat?)] = p.columns.count > 1
                ? [(p.columns[0], CGFloat(PEM.phaseNameWidth)), (p.columns[1], CGFloat(PEM.phaseSecondWidth))] : [("Name", nil)]
            let rows = p.items.map { i in
                // A synchronized file's grey "…in <target>" suffix.
                let parts = i.name.components(separatedBy: " \u{2026}in ")
                let name = PECell(i.name, view: HStack(spacing: 4) {
                    Image(systemName: i.symbol).font(.system(size: 10)).foregroundStyle(c.secondaryLabel)
                    Text(verbatim: parts[0]).font(PEFonts.label).foregroundStyle(c.label).lineLimit(1)
                    if parts.count > 1 { Text(verbatim: "\u{2026}in " + parts[1]).font(PEFonts.label).foregroundStyle(c.secondaryLabel).lineLimit(1) }
                })
                // Compile Sources' Compiler Flags edit in place (a file of a
                // synchronized folder has no build file to hold them).
                let flags = i.compilerFlags.map { f in
                    i.id.isEmpty ? PECell(f) : PECell(f, view: InlineField(text: f) { editor.setCompilerFlags($0, buildFile: i.id) }
                        .shellTarget("pe compiler flags \(i.name)"))
                }
                let second = flags ?? i.status.map { PECell($0) }
                return PERow(id: i.id, cells: second.map { [name, $0] } ?? [name])
            }
            if let pid = p.phaseID {
                PETable(key: key, columns: columns, rows: rows, empty: p.emptyText ?? "Add items here", editor: editor,
                        width: CGFloat(PEM.phaseTableWidth), remove: { editor.removeSelectedBuildFile(phase: key) },
                        rowHeight: CGFloat(PEM.phaseRowHeight), headerHeight: CGFloat(PEM.phaseHeaderHeight),
                        barNote: p.barNote) {
                    Menu {
                        let files = editor.addableFiles(toPhase: pid)
                        if files.isEmpty { Button("No Other Files") {}.disabled(true) }
                        ForEach(files, id: \.self) { f in Button(f) { editor.addFile(f, toPhase: pid) } }
                    } label: {
                        Image(systemName: "plus").font(.system(size: 12)).frame(width: 20, height: 18)
                    }
                    .menuStyle(.borderlessButton)
                    .hidingMenuIndicator()
                    .fixedSize()
                    .help("Add items")
                    .shellTarget("pe phase add \(p.name)")
                }
            } else {
                PETable(key: key, columns: columns, rows: rows, empty: "Add items here", editor: editor, width: CGFloat(PEM.phaseTableWidth),
                        removeEnabled: false, remove: nil, rowHeight: CGFloat(PEM.phaseRowHeight), headerHeight: CGFloat(PEM.phaseHeaderHeight)) {
                    PEIconButton(symbol: "plus", help: "Add items", enabled: false, target: "pe phase add \(p.name)") {}
                }
            }
        }
    }
}

/// Build Rules (`reference-ui-3.md` §1.10; the macOS `buildRulesView`):
/// +, All / Custom, Filter; one section per rule with its Process and
/// Using lines, Copy to Target and a trash button.
struct ProjectEditorBuildRules: View {
    var editor: ProjectEditorShellModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = ShellColors(scheme)
        let _ = editor.revision
        PEPage {
            HStack(spacing: 10) {
                PEIconButton(symbol: "plus", help: "Add a custom build rule", target: "pe add rule") { editor.addBuildRule() }
                PESegmented(labels: ProjectEditorModel.buildRuleScopes, selection: editor.buildRuleScope, target: "pe rule scope") { editor.setBuildRuleScope($0) }
                Spacer()
                PEFilterField(text: editor.tabFilters["buildRules"] ?? "", width: CGFloat(PEM.searchFieldWidth), help: "Show build rules with matching content",
                              target: "pe rules filter") { editor.setTabFilter("buildRules", $0) }
            }
            ForEach(editor.ruleEntries, id: \.id) { r in
                PESection(r.title, editor: editor, accessories: r.isRemovable ? AnyView(
                    PEIconButton(symbol: "trash", help: "Delete build rule", target: "pe remove rule \(r.title)") { editor.removeBuildRule(r.id) }
                ) : nil) {
                    if let form = r.isSystem ? nil : editor.customRuleForm(r.id) {
                        ProjectEditorCustomRule(editor: editor, id: r.id, form: form)
                    } else {
                        // §3: Process and Using rows, Copy to Target at the right.
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: r.process).font(PEFonts.label).foregroundStyle(c.label)
                                Text(verbatim: r.using).font(PEFonts.label).foregroundStyle(c.secondaryLabel)
                            }
                            Spacer(minLength: 8)
                            Button { editor.copyBuildRule(r.id) } label: { Text(verbatim: BuildRuleEntry.copyTitle).font(PEFonts.label) }
                                .buttonStyle(.bordered)
                                .shellTarget("pe copy rule \(r.title)")
                        }
                        .frame(maxWidth: CGFloat(PEM.ruleGroupWidth), alignment: .leading)
                    }
                }
            }
        }
        .shellTarget("pe build rules")
    }
}

/// Resource Tags (`reference-ui-3.md` §1.6; the macOS `resourceTagsView`):
/// +, All / Prefetched, Filter; the empty text, the Tag | Resources table
/// (names edit in place), or the Prefetched groups.
struct ProjectEditorResourceTags: View {
    var editor: ProjectEditorShellModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = ShellColors(scheme)
        let _ = editor.revision
        PEPage {
            HStack(spacing: 10) {
                PEIconButton(symbol: "plus", help: "Add resource tag", target: "pe add tag") { editor.addResourceTag() }
                PESegmented(labels: ProjectEditorModel.resourceTagScopes, selection: editor.resourceTagScope, target: "pe tag scope") {
                    editor.setResourceTagScope($0)
                }
                Spacer()
                PEFilterField(text: editor.tabFilters["resourceTags"] ?? "", target: "pe tags filter") { editor.setTabFilter("resourceTags", $0) }
            }
            if !editor.hasResourceTags {
                Text(verbatim: ProjectEditorModel.resourceTagsEmptyText).font(PEFonts.label).foregroundStyle(c.secondaryLabel)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .shellTarget("pe tags empty")
            } else if editor.resourceTagScope == "All" {
                let uses = editor.resourceTagUses
                PETable(key: "Resource Tags", columns: [("Tag", 260), ("Resources", nil)],
                        rows: editor.resourceTags.map { tag in
                            PERow(id: tag, cells: [PECell(tag, view: InlineField(text: tag) { editor.renameResourceTag(tag, to: $0) }),
                                                   PECell(ProjectEditorModel.resourceCountText(uses[tag] ?? 0))])
                        },
                        empty: nil, editor: editor,
                        remove: { if let t = editor.tableSelection["Resource Tags"] { editor.removeResourceTag(t) } }) {
                    PEIconButton(symbol: "plus", help: "Add resource tag", target: "pe table add tag") { editor.addResourceTag() }
                }
            } else {
                ForEach(editor.prefetchGroups, id: \.title) { g in
                    PESection(g.title, editor: editor) {
                        PETable(key: g.title, columns: [("Tag", nil)], rows: g.tags.map { PERow(id: $0, cells: [PECell($0)]) }, empty: "No Tags", editor: editor)
                    }
                }
            }
        }
        .shellTarget("pe resource tags")
    }
}

/// A custom rule's form (`workflows-observed.md` §3): Process, Using with
/// "Run once per architecture", the script, the dependency file, then the
/// four file tables; Copy to Target at the right.
struct ProjectEditorCustomRule: View {
    var editor: ProjectEditorShellModel
    var id: String
    var form: ProjectEditorShellModel.CustomRuleForm
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = ShellColors(scheme)
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                PEFormRow("Process") {
                    PEPopUp(title: form.usesPatterns ? ProjectEditorShellModel.rulePatternsTitle : form.fileType, choices: [], target: "pe rule process \(id)") { _ in }
                    if form.usesPatterns {
                        PEField(text: form.patterns, placeholder: "", width: 160, target: "pe rule patterns \(id)") { editor.setRulePatterns(id, $0) }
                    }
                }
                PEFormRow("Using") {
                    PEPopUp(title: form.usesScript ? ProjectEditorShellModel.ruleScriptTitle : form.tool, choices: [], target: "pe rule using \(id)") { _ in }
                    Toggle(ProjectEditorShellModel.ruleRunOnceTitle, isOn: Binding(get: { form.runOncePerArchitecture },
                                                                                 set: { editor.setRuleRunsOncePerArchitecture(id, $0) }))
                        .toggleStyle(.checkbox).font(PEFonts.label)
                        .shellTarget("pe rule run once \(id)")
                }
                if form.usesScript {
                    InlineField(text: form.script, placeholder: ProjectEditorShellModel.ruleScriptPlaceholder,
                                font: .system(size: 11, design: .monospaced)) { editor.setRuleScript(id, $0) }
                        .frame(maxWidth: CGFloat(PEM.ruleGroupWidth) - 140, alignment: .leading)
                        .shellTarget("pe rule script \(id)")
                }
                HStack(spacing: 6) {
                    Toggle(ProjectEditorShellModel.ruleDependencyFileTitle, isOn: .constant(form.usesDependencyFile))
                        .toggleStyle(.checkbox).font(PEFonts.label).disabled(true)
                    PEField(text: form.dependencyFile, placeholder: "", width: 220, target: "pe rule dependency \(id)") { editor.setRuleDependencyFile(id, $0) }
                }
                table("Input Files", form.inputFiles.map { [$0] })
                table("Input File Lists", form.inputFileLists.map { [$0] })
                table("Output Files", form.outputFiles.map { [$0.path, $0.flags] }, flags: true)
                table("Output File Lists", form.outputFileLists.map { [$0] })
            }
            Spacer(minLength: 8)
            Button { editor.copyBuildRule(id) } label: { Text(verbatim: BuildRuleEntry.copyTitle).font(PEFonts.label) }
                .buttonStyle(.bordered)
                .shellTarget("pe copy rule \(id)")
        }
        .frame(maxWidth: CGFloat(PEM.ruleGroupWidth), alignment: .leading)
        .foregroundStyle(c.label)
    }

    func table(_ title: String, _ rows: [[String]], flags: Bool = false) -> some View {
        let cols: [(title: String, width: CGFloat?)] = flags ? [(title, nil), ("Compiler Flags", 150)] : [(title, nil)]
        return PETable(key: "\(id) \(title)", columns: cols,
                       rows: rows.enumerated().map { PERow(id: "\($0.offset)", cells: $0.element.map { PECell($0) }) },
                       empty: nil, editor: editor, width: CGFloat(PEM.ruleGroupWidth) - 140, removeEnabled: false, remove: nil) {
            PEIconButton(symbol: "plus", help: "Add", enabled: false, target: "pe rule add \(title) \(id)") {}
        }
    }
}
