import Foundation
import YcodeIDECore
import YcodePlist
import YcodeProject

/// The project editor's tabs on Linux (P-107): the content each tab shows
/// and the edits behind its controls, as the macOS controller's tab views
/// (`ProjectEditorTabs.swift`, `ProjectEditorGeneral.swift`,
/// `ProjectEditorControls.swift`, `InfoTypeSections.swift`). Every edit goes
/// through the shared `ProjectEditorModel` and is reported with `commit()`.
extension ProjectEditorShellModel {
    // MARK: Sections

    /// Section key: the title without a trailing " (N…)" count.
    public static func sectionKey(_ title: String) -> String {
        if let r = title.range(of: " (", options: .backwards), title.hasSuffix(")") { return String(title[..<r.lowerBound]) }
        return title
    }

    /// Whether a section is collapsed; the Build Phases tab's phases start
    /// collapsed (P-104).
    public func isCollapsed(_ title: String) -> Bool {
        let k = Self.sectionKey(title)
        return tab == .buildPhases ? !openedSections.contains(k) : collapsedSections.contains(k)
    }

    /// Collapses or expands a section of the shown tab.
    public func toggleSection(_ title: String) {
        let k = Self.sectionKey(title)
        if tab == .buildPhases {
            if openedSections.contains(k) { openedSections.remove(k) } else { openedSections.insert(k) }
        } else if collapsedSections.contains(k) {
            collapsedSections.remove(k)
        } else {
            collapsedSections.insert(k)
        }
    }

    /// A small table's row clicked: selected for "−" (again: deselected).
    public func selectTableRow(_ table: String, _ id: String?) {
        tableSelection[table] = tableSelection[table] == id ? nil : id
    }

    /// The resolved value of a setting for the selection and configuration.
    public func resolved(_ name: String, target: String? = nil) -> String {
        model.resolve(target: target ?? selectedTarget, configuration: configuration)?.settings[name] ?? ""
    }

    /// Writes a setting at the selected level (target, or project) in every
    /// configuration, or in the Signing scope's configuration.
    public func setSetting(_ name: String, _ value: String) {
        if tab == .signing, signingScope != "All" {
            model.setSetting(name, value, target: selectedTarget, configuration: signingScope)
        } else {
            model.setSetting(name, value, target: selectedTarget)
        }
        commit()
    }

    /// Runs an edit that can fail; the failure shows in the banner.
    func attempt(_ body: () throws -> Void) {
        do {
            try body()
            problem = nil
        } catch {
            problem = "\(error)"
        }
        commit()
    }

    // MARK: General

    public var generalSections: [String] {
        guard let t = selectedTarget else { return [] }
        return model.generalSectionTitles(target: t, configuration: configuration)
    }

    /// A unit-test or UI-test bundle is selected.
    public var isTestTarget: Bool { selectedTarget.map { model.isTestTarget($0) } ?? false }

    /// A test bundle's Testing section: Host Application and "Allow testing
    /// Host Application APIs" (P-106); nil for other targets.
    public var testingSection: ProjectEditorModel.TestingSection? {
        selectedTarget.flatMap { model.testingSection(target: $0, configuration: configuration) }
    }

    /// The Host Application pop-up's choice ("None" removes the host).
    public func setHostApplication(_ choice: String) {
        guard let t = selectedTarget, let s = testingSection, s.choices.contains(choice),
              choice != (s.hostApplication ?? ProjectEditorModel.noHostApplication) else { return }
        model.setHostApplication(choice, target: t)
        commit()
    }

    /// "Allow testing Host Application APIs" (enabled once a host is set).
    public func setAllowsTestingHostAPIs(_ on: Bool) {
        guard let t = selectedTarget, let s = testingSection, s.hostApplication != nil, s.allowsTestingHostAPIs != on else { return }
        model.setAllowsTestingHostAPIs(on, target: t)
        commit()
    }

    public var destinations: [ProjectEditorModel.Destination] {
        selectedTarget.map { model.supportedDestinations(target: $0, configuration: configuration) } ?? []
    }

    public var addableDestinations: [String] {
        selectedTarget.map { model.addableDestinations(target: $0, configuration: configuration) } ?? []
    }

    public func addDestination(_ name: String) {
        guard let t = selectedTarget else { return }
        model.addDestination(name, target: t, configuration: configuration)
        commit()
    }

    public func removeDestination(_ name: String) {
        guard let t = selectedTarget else { return }
        model.removeDestination(name, target: t, configuration: configuration)
        tableSelection["Supported Destinations"] = nil
        commit()
    }

    public var minimumDeployments: [(sdk: String, setting: String, value: String)] {
        selectedTarget.map { model.minimumDeployments(target: $0, configuration: configuration) } ?? []
    }

    public var addableDeploymentSDKs: [String] {
        selectedTarget.map { model.addableDeploymentSDKs(target: $0, configuration: configuration) } ?? []
    }

    public func addDeploymentPlatform(_ sdk: String) {
        guard let t = selectedTarget else { return }
        model.addDeploymentPlatform(sdk, target: t, configuration: configuration)
        commit()
    }

    /// Whether an Identity row's key is in Info: "→" then, else "+".
    public func identityRowInInfo(_ row: ProjectEditorModel.IdentityRow) -> Bool {
        selectedTarget.map { model.identityRowInInfo(row, target: $0, configuration: configuration) } ?? false
    }

    /// "+" of an Identity row.
    public func addIdentityKeyToInfo(_ row: ProjectEditorModel.IdentityRow) {
        guard let t = selectedTarget else { return }
        attempt { try model.addIdentityKeyToInfo(row, target: t, configuration: configuration) }
    }

    /// "→": Build Settings, All, filtered to the setting, its row selected.
    public func revealSetting(_ name: String) {
        filter = .all
        search = name
        select(tab: .buildSettings)
        selectedSetting = name
    }

    /// The App Category pop-up's title for the current value.
    public var appCategoryTitle: String {
        let v = resolved("INFOPLIST_KEY_LSApplicationCategoryType")
        return ProjectEditorModel.appCategories.first { $0.value == v }?.title ?? (v.isEmpty ? "None" : v)
    }

    public func chooseAppCategory(_ title: String) {
        setSetting("INFOPLIST_KEY_LSApplicationCategoryType", ProjectEditorModel.appCategories.first { $0.title == title }?.value ?? "")
    }

    public var deploymentInfoDevices: [String] {
        selectedTarget.map { model.deploymentInfoDevices(target: $0, configuration: configuration) } ?? []
    }

    public func orientations(device: String) -> Set<String> {
        selectedTarget.map { model.orientations(device: device, target: $0, configuration: configuration) } ?? []
    }

    public func setOrientation(_ value: String, device: String, on: Bool) {
        guard let t = selectedTarget else { return }
        model.setOrientation(value, device: device, on: on, target: t, configuration: configuration)
        commit()
    }

    public var hasIOSDestination: Bool {
        selectedTarget.map { model.hasIOSDestination(target: $0, configuration: configuration) } ?? false
    }

    /// Frameworks, Libraries, and Embedded Content: (name, embed choice).
    public var frameworkRows: [(name: String, embed: String)] {
        guard let t = selectedTarget else { return [] }
        let link = model.phaseSections(target: t).first { $0.title == "Link Binary With Libraries" }
        let embedded = model.embeddedAndSigned(target: t)
        return (link?.items ?? []).map { ($0.name, embedded.contains($0.name) ? "Embed & Sign" : "Do Not Embed") }
    }

    public static let embedChoices = ["Do Not Embed", "Embed & Sign", "Embed Without Signing"]

    // MARK: Signing & Capabilities

    /// The configuration the Signing tab shows: the scope's, or the
    /// editor's for All.
    public var signingConfiguration: String { signingScope == "All" ? configuration : signingScope }

    public var signingScopes: [String] { ["All"] + (selectedTarget.map { model.configurations(of: $0).names } ?? []) }

    public func setSigningScope(_ scope: String) {
        guard scope == "All" || model.configurations(of: selectedTarget).names.contains(scope) else { return }
        signingScope = scope
        revision += 1
    }

    public func signingResolved(_ name: String) -> String {
        guard let t = selectedTarget else { return "" }
        return model.resolve(target: t, configuration: signingConfiguration)?.settings[name] ?? ""
    }

    public var isAutomaticSigning: Bool { signingResolved("CODE_SIGN_STYLE") != "Manual" }

    public func setAutomaticSigning(_ on: Bool) {
        guard let t = selectedTarget else { return }
        if signingScope != "All" {
            model.setAutomaticSigning(on, target: t, configuration: signingScope)
        } else {
            model.setAutomaticSigning(on, target: t)
        }
        commit()
    }

    /// The Team pop-up (P-097): None, then the project's teams.
    public var teamChoices: [String] { model.teamChoices() }

    public var selectedTeam: String {
        selectedTarget.map { model.selectedTeam(target: $0, configuration: signingConfiguration) } ?? ProjectEditorModel.noTeamTitle
    }

    /// A team chosen: every configuration for All, else the scope's.
    public func setTeam(_ choice: String) {
        guard let t = selectedTarget, choice != selectedTeam else { return }
        model.setTeam(choice, target: t, configuration: signingScope == "All" ? nil : signingScope)
        commit()
    }

    /// A box's Signing Certificate pop-up: the platform's kinds, plus the
    /// box's own certificate when it is none of them (P-097).
    public static func certificateTitles(_ box: ProjectEditorModel.SigningBox) -> [String] {
        let choices = ProjectEditorModel.certificateChoices(platform: box.platform).map(\.title)
        return choices.contains(box.certificate) ? choices : choices + [box.certificate]
    }

    /// The pop-up is enabled for Manual signing, or a Mac box.
    public func certificateIsEditable(_ box: ProjectEditorModel.SigningBox) -> Bool { !isAutomaticSigning || box.platform == "macOS" }

    public func setSigningCertificate(_ title: String, platform: String) {
        guard let t = selectedTarget, let box = signingBoxes.first(where: { $0.platform == platform }), certificateIsEditable(box),
              title != ProjectEditorModel.certificateSelection(box) else { return }
        model.setSigningCertificate(title, platform: platform, target: t, configuration: signingScope == "All" ? nil : signingScope)
        commit()
    }

    public var signingBoxes: [ProjectEditorModel.SigningBox] {
        selectedTarget.map { model.signingBoxes(target: $0, configuration: signingConfiguration, environment: SigningStatusSource.shared.environment) } ?? []
    }

    /// The catalog's capabilities on the target (P-099).
    public var capabilities: [CapabilityDefinition] {
        selectedTarget.map { model.presentCapabilities(target: $0, configuration: signingConfiguration) } ?? []
    }

    /// The App Sandbox options that are on (their checkboxes).
    public var sandboxOptions: Set<Capability> {
        Set(selectedTarget.map { model.capabilities(target: $0, configuration: signingConfiguration) } ?? [])
    }

    public func addCapability(_ d: CapabilityDefinition) throws {
        guard let t = selectedTarget else { return }
        try model.addCapability(d, target: t, configuration: signingConfiguration)
        commit()
    }

    public func removeCapability(_ d: CapabilityDefinition) {
        guard let t = selectedTarget else { return }
        attempt { try model.removeCapability(d, target: t, configuration: signingConfiguration) }
    }

    /// An App Sandbox option's checkbox.
    public func setSandboxOption(_ c: Capability, on: Bool) {
        guard let t = selectedTarget, CapabilityCatalog.appSandboxOptions.contains(c), sandboxOptions.contains(c) != on else { return }
        attempt {
            if on { try model.addCapability(c, target: t, configuration: signingConfiguration) } else {
                try model.removeCapability(c, target: t, configuration: signingConfiguration)
            }
        }
    }

    /// "+ Capability": the library (P-098: Escape, a click outside and
    /// Cancel close it without adding).
    @discardableResult
    public func showCapabilityLibrary() -> CapabilityLibraryShellModel {
        let t = selectedTarget
        let lib = CapabilityLibraryShellModel(present: Set(capabilities.map(\.name)),
                                              platforms: t.map { model.capabilityPlatforms(target: $0, configuration: signingConfiguration) } ?? [],
                                              error: t.flatMap { model.capabilityLibraryError(target: $0, configuration: signingConfiguration) },
                                              filter: capabilityLibraryFilter)
        lib.onFilter = { [weak self] f in self?.capabilityLibraryFilter = f }
        lib.onAdd = { [weak self] d in
            guard let self else { return nil }
            do {
                try self.addCapability(d)
                self.capabilityLibrary = nil
                return nil
            } catch { return "\(error)" }
        }
        capabilityLibrary = lib
        return lib
    }

    public func closeCapabilityLibrary() { capabilityLibrary = nil }

    // MARK: Resource Tags

    func matchesFilter(_ key: String, _ s: String) -> Bool {
        let q = tabFilters[key] ?? ""
        return q.isEmpty || s.localizedCaseInsensitiveContains(q)
    }

    public func setTabFilter(_ key: String, _ text: String) {
        tabFilters[key] = text
        revision += 1
    }

    public var resourceTags: [String] { model.resourceTags.filter { matchesFilter("resourceTags", $0) } }
    public var resourceTagUses: [String: Int] { model.resourceTagUses }
    public var hasResourceTags: Bool { !model.resourceTags.isEmpty }

    public var prefetchGroups: [(title: String, tags: [String])] {
        guard let t = selectedTarget else { return [] }
        return model.prefetchGroups(target: t, configuration: configuration).map { ($0.title, $0.tags.filter { matchesFilter("resourceTags", $0) }) }
    }

    public func setResourceTagScope(_ s: String) {
        guard ProjectEditorModel.resourceTagScopes.contains(s) else { return }
        resourceTagScope = s
        revision += 1
    }

    @discardableResult
    public func addResourceTag() -> String {
        let n = model.addResourceTag()
        commit()
        return n
    }

    public func removeResourceTag(_ tag: String) {
        model.removeResourceTag(tag)
        tableSelection["Resource Tags"] = nil
        commit()
    }

    public func renameResourceTag(_ old: String, to new: String) {
        model.renameResourceTag(old, to: new)
        commit()
    }

    // MARK: Info

    /// One shown row of the Info table: the item, its path of raw keys and
    /// its depth (containers expand in place, P5).
    public struct InfoLine: Equatable, Sendable {
        public var item: ProjectEditorModel.InfoItem
        public var path: String
        public var depth: Int
        public var isExpanded: Bool
    }

    public static let infoTypes = ["String", "Number", "Boolean", "Date", "Data", "Array", "Dictionary"]

    public var infoSectionTitle: String {
        selectedTarget.map { model.infoSectionTitle(target: $0, configuration: configuration) } ?? ""
    }

    public var infoLines: [InfoLine] {
        guard let t = selectedTarget else { return [] }
        var out: [InfoLine] = []
        func add(_ item: ProjectEditorModel.InfoItem, path: String, depth: Int) {
            let open = item.isContainer && expandedInfoKeys.contains(path)
            out.append(InfoLine(item: item, path: path, depth: depth, isExpanded: open))
            if open { for c in item.children { add(c, path: path + "/" + c.rawKey, depth: depth + 1) } }
        }
        for item in model.infoItems(target: t, configuration: configuration) { add(item, path: item.rawKey, depth: 0) }
        return out
    }

    /// Expands or collapses a container row of the Info table.
    public func toggleInfoKey(_ path: String) {
        if expandedInfoKeys.contains(path) { expandedInfoKeys.remove(path) } else { expandedInfoKeys.insert(path) }
        revision += 1
    }

    /// The type sections below the table: (title with count, plist key).
    public var infoTypeSections: [(title: String, key: String)] {
        guard let t = selectedTarget else { return [] }
        // A Mac target adds Services (P-106).
        return zip(model.infoTypeSections(target: t, configuration: configuration), model.infoTypeKeys(target: t, configuration: configuration))
            .map { ($0, $1.key) }
    }

    /// One shown row of a type section: an entry (its index) or one of an
    /// expanded entry's keys.
    public struct InfoTypeLine: Equatable, Sendable {
        public var key: String
        public var type: String
        public var value: String
        public var index: Int
        public var isEntry: Bool
        public var isExpanded: Bool
    }

    public func infoTypeLines(_ key: String) -> [InfoTypeLine] {
        guard let t = selectedTarget else { return [] }
        var out: [InfoTypeLine] = []
        for (i, e) in model.infoTypeEntries(key, target: t, configuration: configuration).enumerated() {
            let open = expandedInfoEntries.contains("\(key)#\(i)")
            out.append(InfoTypeLine(key: ProjectEditorModel.infoTypeEntryName(e, key: key), type: e.typeName, value: e.summary, index: i,
                                    isEntry: true, isExpanded: open))
            if open, case .dictionary(let d) = e {
                for c in d {
                    out.append(InfoTypeLine(key: ProjectEditorModel.readableKey(c.key), type: c.value.typeName, value: c.value.summary, index: i,
                                            isEntry: false, isExpanded: false))
                }
            }
        }
        return out
    }

    public func toggleInfoEntry(_ key: String, index: Int) {
        let id = "\(key)#\(index)"
        if expandedInfoEntries.contains(id) { expandedInfoEntries.remove(id) } else { expandedInfoEntries.insert(id) }
        revision += 1
    }

    public func addInfoTypeEntry(_ key: String) {
        guard let t = selectedTarget else { return }
        attempt { try model.addInfoTypeEntry(key, target: t, configuration: configuration) }
    }

    /// "−": removes an entry (the selected one, else the last).
    public func removeInfoTypeEntry(_ key: String, at index: Int? = nil) {
        guard let t = selectedTarget else { return }
        let n = model.infoTypeEntries(key, target: t, configuration: configuration).count
        guard let i = index ?? tableSelection[key].flatMap(Int.init) ?? (n > 0 ? n - 1 : nil) else { return }
        expandedInfoEntries = expandedInfoEntries.filter { !$0.hasPrefix(key + "#") }
        tableSelection[key] = nil
        attempt { try model.removeInfoTypeEntry(key, at: i, target: t, configuration: configuration) }
    }

    // MARK: Build Phases

    /// One phase's section (`ProjectEditorModel.buildPhaseRows`): its
    /// header with the count, its rows (synchronized files first, without
    /// an ID), the phase ID and whether it is removable.
    public struct PhaseView: Equatable, Sendable {
        public var title: String
        public var name: String
        public var phaseID: String?
        public var items: [PhaseItem]
        public var script: String?
        public var shell: String?
        public var isRemovable: Bool
        public var hasCompilerFlags: Bool
        /// The table's columns ("Name", then "Compiler Flags" or "Status").
        public var columns: [String] = ["Name"]
        /// The empty table's placeholder and the note beside + / − (§4).
        public var emptyText: String?
        public var barNote: String?
    }

    public struct PhaseItem: Equatable, Sendable {
        /// The build file's ID (empty for a file of a synchronized folder).
        public var id: String
        public var name: String
        /// The symbol drawn before the name (`ProjectEditorMetrics.fileGlyphSymbol`).
        public var symbol: String
        /// Compile Sources' Compiler Flags; nil in the other phases.
        public var compilerFlags: String?
        /// Link Binary With Libraries' Status ("Required" / "Optional").
        public var status: String?
    }

    /// The phases; the Filter field keeps matching files, and the counts
    /// follow it (as macOS).
    public var phases: [PhaseView] {
        guard let t = selectedTarget else { return [] }
        return model.buildPhaseRows(target: t, filter: tabFilters["buildPhases"] ?? "").map { r in
            PhaseView(title: r.header, name: r.title, phaseID: r.phaseID,
                      items: r.items.map { PhaseItem(id: $0.id ?? "", name: $0.name, symbol: ProjectEditorMetrics.fileGlyphSymbol($0.glyph),
                                                     compilerFlags: $0.compilerFlags, status: $0.status) },
                      script: r.script, shell: r.shell, isRemovable: r.isRemovable, hasCompilerFlags: r.columns.contains("Compiler Flags"),
                      columns: r.columns, emptyText: r.emptyText, barNote: r.barNote)
        }
    }

    /// A Compile Sources file's Compiler Flags edited (empty removes them).
    public func setCompilerFlags(_ flags: String, buildFile id: String) {
        guard !id.isEmpty else { return }
        let current = model.proj[id]?["settings"]?.dictionary?["COMPILER_FLAGS"]?.string ?? ""
        guard flags.trimmingCharacters(in: .whitespaces) != current else { return }
        model.setCompilerFlags(flags, buildFile: id)
        commit()
    }

    /// The "+" menu's phases (New Run Script Phase …).
    public var addPhaseMenu: [ProjectEditorModel.PhaseMenuItem] { selectedTarget.map { model.addPhaseMenu(target: $0) } ?? [] }

    @discardableResult
    public func addBuildPhase(isa: String) -> String? {
        guard let t = selectedTarget, model.addPhaseMenu(target: t).contains(where: { $0.isa == isa && $0.enabled }) else { return nil }
        let id = model.addBuildPhase(isa: isa, target: t)
        commit()
        return id
    }

    public func removeBuildPhase(_ id: String) {
        model.removeBuildPhase(id)
        commit()
    }

    /// The files a phase's "+" offers: the project's files not yet in it
    /// (paths relative to the project directory).
    public func addableFiles(toPhase phase: String) -> [String] {
        let dir = model.proj.projectDirectory(xcodeprojURL: model.xcodeprojURL).standardizedFileURL.path + "/"
        let inPhase = Set(model.proj[phase]?.references("files").compactMap { model.proj.fileReference(ofBuildFile: $0)?.string("path") } ?? [])
        let parents = model.proj.parentMap()
        let projectDir = model.proj.projectDirectory(xcodeprojURL: model.xcodeprojURL)
        var out: [String] = []
        for o in model.proj.objects.values where o.isa == "PBXFileReference" {
            guard let p = model.proj.resolvedPath(of: o.id, projectDirectory: projectDir, parents: parents) else { continue }
            let rel = p.hasPrefix(dir) ? String(p.dropFirst(dir.count)) : p
            if !inPhase.contains(o.string("path") ?? "") && !inPhase.contains(rel) && !rel.hasSuffix(".app") { out.append(rel) }
        }
        return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Adds a file (relative to the project directory) to a phase.
    @discardableResult
    public func addFile(_ path: String, toPhase phase: String) -> String {
        let id = model.addFile(path, toPhase: phase)
        commit()
        return id
    }

    public func removeBuildFile(_ id: String) {
        guard !id.isEmpty else { return }
        model.removeBuildFile(id)
        commit()
    }

    /// "−" of a phase's table: its selected build file.
    public func removeSelectedBuildFile(phase: String) {
        guard let id = tableSelection[phase], !id.isEmpty else { return }
        tableSelection[phase] = nil
        removeBuildFile(id)
    }

    // MARK: Build Rules

    /// The rule sections (`ProjectEditorModel.buildRuleEntries`): the
    /// target's own rules, then (All) the system rules (P-105).
    public var ruleEntries: [BuildRuleEntry] {
        guard let t = selectedTarget else { return [] }
        return model.buildRuleEntries(target: t, scope: buildRuleScope, filter: tabFilters["buildRules"] ?? "")
    }

    /// A custom rule's form (`workflows-observed.md` §3): Process
    /// "Source files with names matching:" and its patterns, Using "Custom
    /// script:" with "Run once per architecture", the script, "Use
    /// discovered dependency file:" and its path, then the Input Files,
    /// Input File Lists, Output Files (with Compiler Flags) and Output File
    /// Lists tables. Read from the rule's `PBXBuildRule`.
    public struct CustomRuleForm: Equatable, Sendable {
        public var usesPatterns: Bool
        public var patterns: String
        public var fileType: String
        public var usesScript: Bool
        public var tool: String
        public var runOncePerArchitecture: Bool
        public var script: String
        public var usesDependencyFile: Bool
        public var dependencyFile: String
        public var inputFiles: [String]
        public var inputFileLists: [String]
        public var outputFiles: [(path: String, flags: String)]
        public var outputFileLists: [String]

        public static func == (a: Self, b: Self) -> Bool {
            a.patterns == b.patterns && a.fileType == b.fileType && a.tool == b.tool && a.script == b.script
                && a.runOncePerArchitecture == b.runOncePerArchitecture && a.dependencyFile == b.dependencyFile
                && a.inputFiles == b.inputFiles && a.inputFileLists == b.inputFileLists && a.outputFileLists == b.outputFileLists
                && a.outputFiles.map(\.path) == b.outputFiles.map(\.path) && a.outputFiles.map(\.flags) == b.outputFiles.map(\.flags)
        }
    }

    /// The form's titles (§3).
    public static let rulePatternsTitle = "Source files with names matching:"
    public static let ruleScriptTitle = "Custom script:"
    public static let ruleRunOnceTitle = "Run once per architecture"
    public static let ruleDependencyFileTitle = "Use discovered dependency file:"
    public static let ruleTableTitles = ["Input Files", "Input File Lists", "Output Files", "Output File Lists"]
    /// A new rule's script text (§3), shown as the empty script's placeholder.
    public static let ruleScriptPlaceholder = ProjectEditorModel.newBuildRuleScript.trimmingCharacters(in: .newlines)

    public func customRuleForm(_ id: String) -> CustomRuleForm? {
        guard let r = model.proj[id], r.isa == "PBXBuildRule" else { return nil }
        func strings(_ key: String) -> [String] { r[key]?.array?.compactMap(\.string) ?? [] }
        let flags = r["outputFilesCompilerFlags"]?.array?.compactMap(\.string) ?? []
        let outputs = strings("outputFiles").enumerated().map { ($0.element, $0.offset < flags.count ? flags[$0.offset] : "") }
        let tool = r.string("compilerSpec") ?? "com.apple.compilers.proxy.script"
        let dep = r.string("dependencyFile") ?? ""
        return CustomRuleForm(usesPatterns: r.string("fileType") == "pattern.proxy", patterns: r.string("filePatterns") ?? "",
                              fileType: r.string("fileType") ?? "", usesScript: tool == "com.apple.compilers.proxy.script", tool: tool,
                              runOncePerArchitecture: r.string("runOncePerArchitecture") != "0", script: r.string("script") ?? "",
                              usesDependencyFile: !dep.isEmpty, dependencyFile: dep, inputFiles: strings("inputFiles"),
                              inputFileLists: strings("inputFileListPaths"), outputFiles: outputs, outputFileLists: strings("outputFileListPaths"))
    }

    /// Edits a custom rule's `PBXBuildRule` key (empty removes an optional
    /// key); written at once.
    func setRuleAttribute(_ id: String, _ key: String, _ value: String?) {
        guard var r = model.proj[id], r.isa == "PBXBuildRule", r.string(key) != value else { return }
        r[key] = value.map(PlistValue.string)
        model.proj[id] = r
        commit()
    }

    public func setRulePatterns(_ id: String, _ patterns: String) { setRuleAttribute(id, "filePatterns", patterns) }

    /// A custom rule's Process pop-up: the file type chosen by its name
    /// (B7-F14-SETTINGS item 5, as macOS).
    public func setRuleProcess(_ id: String, title: String) {
        guard let type = BuildRuleFileTypes.fileType(forTitle: title), model.buildRuleFileType(id) != type else { return }
        model.setBuildRuleFileType(id, fileType: type)
        commit()
    }

    /// The Process pop-up's title for a rule: the file type's name.
    public func ruleProcessTitle(_ r: BuildRuleEntry) -> String {
        (r.isSystem ? nil : model.buildRuleFileType(r.id)).map(BuildRuleFileTypes.name) ?? r.processTitle
    }
    public func setRuleScript(_ id: String, _ script: String) { setRuleAttribute(id, "script", script) }
    /// "Run once per architecture": on is the default (the key goes).
    public func setRuleRunsOncePerArchitecture(_ id: String, _ on: Bool) { setRuleAttribute(id, "runOncePerArchitecture", on ? nil : "0") }
    public func setRuleDependencyFile(_ id: String, _ path: String) {
        setRuleAttribute(id, "dependencyFile", path.trimmingCharacters(in: .whitespaces).isEmpty ? nil : path)
    }

    public func setBuildRuleScope(_ s: String) {
        guard ProjectEditorModel.buildRuleScopes.contains(s) else { return }
        buildRuleScope = s
        revision += 1
    }

    @discardableResult
    public func addBuildRule() -> String? {
        guard let t = selectedTarget else { return nil }
        let id = model.addBuildRule(target: t)
        commit()
        return id
    }

    public func removeBuildRule(_ id: String) {
        model.removeBuildRule(id)
        commit()
    }

    /// "Copy to Target": a custom rule is copied; a system rule becomes an
    /// editable custom rule.
    @discardableResult
    public func copyBuildRule(_ id: String) -> String? {
        guard let t = selectedTarget else { return nil }
        let copy = model.copyRuleEntry(id, toTarget: t)
        commit()
        return copy
    }

    // MARK: Project ▸ Info

    /// One row of the Configurations table: a configuration (with its
    /// summary) or, when expanded, one owner's base configuration file.
    public struct ConfigurationLine: Equatable, Sendable {
        public var name: String
        public var title: String
        public var detail: String
        public var isConfiguration: Bool
        public var isExpanded: Bool
    }

    public var projectInfo: ProjectEditorModel.ProjectInfo { model.projectInfo }

    public var configurationLines: [ConfigurationLine] {
        var out: [ConfigurationLine] = []
        for name in model.projectInfo.configurations {
            let open = expandedConfigurations.contains(name)
            let files = model.configurationFiles(name)
            let set = files.filter { $0.file != "None" }.count
            let summary = set == 0 ? ProjectEditorModel.noConfigurationsText : "\(set) Configuration\(set == 1 ? "" : "s") Set"
            out.append(ConfigurationLine(name: name, title: name, detail: summary, isConfiguration: true, isExpanded: open))
            if open { out += files.map { ConfigurationLine(name: name, title: $0.owner, detail: $0.file, isConfiguration: false, isExpanded: false) } }
        }
        return out
    }

    public func toggleConfiguration(_ name: String) {
        if expandedConfigurations.contains(name) { expandedConfigurations.remove(name) } else { expandedConfigurations.insert(name) }
        revision += 1
    }

    @discardableResult
    public func duplicateConfiguration(_ name: String) -> String? {
        let n = model.duplicateConfiguration(name)
        commit()
        select(target: selectedTarget, tab: tab)
        return n
    }

    public func removeConfiguration(_ name: String) {
        model.removeConfiguration(name)
        expandedConfigurations.remove(name)
        tableSelection["Configurations"] = nil
        commit()
        select(target: selectedTarget, tab: tab)
    }

    /// Parallelize's title and its grey suffix (§4), from the shared title.
    public static var parallelizeParts: (title: String, suffix: String) {
        let t = ProjectEditorModel.parallelizeTitle
        guard let r = t.range(of: " (") else { return (t, "") }
        return (String(t[..<r.lowerBound]), String(t[t.index(after: r.lowerBound)...]))
    }

    public func setCommandLineConfiguration(_ name: String) {
        model.setCommandLineConfiguration(name)
        commit()
    }

    public func setParallelizeCommandLine(_ on: Bool) {
        model.setParallelizeCommandLine(on)
        commit()
    }

    /// The Localizations table (`ProjectEditorModel.localizationTable`):
    /// Base first, ✓ in Default for the development region (P-106).
    public var localizationRows: [ProjectEditorModel.LocalizationRow] { model.localizationTable }

    /// The selected Localizations row.
    var selectedLocalization: ProjectEditorModel.LocalizationRow? {
        tableSelection["Localizations"].flatMap { code in model.localizationTable.first { $0.code == code } }
    }

    /// "−" is enabled for a row that can go (not the development region).
    public var canRemoveSelectedLocalization: Bool { selectedLocalization?.canRemove ?? false }
    /// Set Default is enabled for a row that can become the default.
    public var canSetSelectedLocalizationDefault: Bool { selectedLocalization?.canSetDefault ?? false }

    /// The Localizations "+" menu: (title, code) of the languages not present.
    public var addableLocalizations: [(title: String, code: String)] {
        let names = Locale(identifier: "en")
        let have = Set(model.localizationRows.map(\.code))
        return ProjectEditorModel.addableLocalizations.filter { !have.contains($0) }.map { ("\(names.localizedString(forIdentifier: $0) ?? $0) (\($0))", $0) }
    }

    public func addLocalization(_ code: String) {
        model.addLocalization(code)
        commit()
    }

    /// "−" on a row: Base turns Base Internationalization off; the
    /// development region stays (`removeLocalizationRow`).
    public func removeLocalization(_ code: String) {
        guard model.localizationTable.first(where: { $0.code == code })?.canRemove ?? true else { return }
        model.removeLocalizationRow(code)
        tableSelection["Localizations"] = nil
        commit()
    }

    public func setDevelopmentRegion(_ code: String) {
        guard model.localizationTable.first(where: { $0.code == code })?.canSetDefault ?? false else { return }
        model.setDevelopmentRegion(code)
        commit()
    }

    public func setUsesBaseInternationalization(_ on: Bool) {
        model.setUsesBaseInternationalization(on)
        commit()
    }

    // MARK: Package Dependencies

    public var packageRows: [PackageDependencyModel.Row] {
        PackageDependencyModel(proj: model.proj, xcodeprojURL: model.xcodeprojURL, checkoutsDirectory: URL(fileURLWithPath: "/")).rows
    }

    public func removePackage(_ id: String) {
        model.proj.removePackage(id)
        tableSelection["Packages"] = nil
        commit()
    }
}
