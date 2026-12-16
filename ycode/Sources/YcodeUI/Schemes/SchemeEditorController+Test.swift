import AppKit
import YcodeIDECore
import YcodeWorkspace

/// Colours of the scheme editor (P-114): the darker action column and the
/// coloured action glyphs (`SchemeEditorLayout`, `SchemeEditorSpec`).
@MainActor
enum SchemeEditorColors {
    static func listFill(dark: Bool) -> NSColor {
        let c = dark ? SchemeEditorLayout.listFillDark : SchemeEditorLayout.listFillLight
        return NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
    }

    static func tint(_ action: Int) -> NSColor {
        switch SchemeEditorSpec.actions[action].tint {
        case "systemGreen": .systemGreen
        case "systemBlue": .systemBlue
        case "systemPurple": .systemPurple
        case "systemTeal": .systemTeal
        case "systemBrown": .systemBrown
        default: .systemGray
        }
    }
}

/// A view that fills itself for the current appearance.
@MainActor
final class FilledView: NSView {
    var fill: ((Bool) -> NSColor)? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        fill?(dark).setFill()
        bounds.fill()
    }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}

// The Test action's tabs and the Profile and Metal rows (P-115;
// `specs/ide/schemes.md` §Test action, §Profile action).
extension SchemeEditorController {
    // MARK: Test ▸ Info

    /// The test targets and their tests with Included, the parallel mode,
    /// +/− and the filter; Convert to use Test Plans… and Test Preview.
    func testablesRows() {
        let rows = SchemeTestTable.rows(scheme, tests: discoveredTests, targetOf: testTargetOf ?? { _ in "" },
                                        expanded: testsExpanded, filter: testsFilter)
        let cells = rows.map { r -> [NSView] in
            var title: [NSView] = []
            if r.isExpandable {
                let d = NSButton(title: "", target: self, action: #selector(testRowDisclosure(_:)))
                d.bezelStyle = .disclosure
                d.setButtonType(.pushOnPushOff)
                d.state = r.isExpanded ? .on : .off
                d.identifier = .init(r.id)
                title.append(d)
            }
            let name = NSTextField(labelWithString: r.title)
            name.font = r.kind == .target ? .boldSystemFont(ofSize: CGFloat(SchemeEditorLayout.fontSize))
                : .systemFont(ofSize: CGFloat(SchemeEditorLayout.fontSize))
            if !r.enabled { name.textColor = .tertiaryLabelColor }
            // A test bundle: its parallel mode as a subtitle, and Options...
            // at the right (workflows-observed.md §1, Test ▸ Info).
            if let p = r.parallelization {
                let sub = NSTextField(labelWithString: SchemeEditorSpec.parallelSubtitle(p))
                sub.font = .systemFont(ofSize: CGFloat(SchemeEditorLayout.fontSize) - 1)
                sub.textColor = .secondaryLabelColor
                let lines = NSStackView(views: [name, sub])
                lines.orientation = .vertical
                lines.alignment = .leading
                lines.spacing = 1
                title.append(lines)
                let spacer = NSView()
                spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
                title.append(spacer)
                title.append(parallelOptionsButton(r, current: p))
            } else {
                title.append(name)
            }
            let titleStack = NSStackView(views: title)
            titleStack.edgeInsets = NSEdgeInsets(top: 0, left: CGFloat(r.depth) * 16 + (r.isExpandable ? 0 : 18), bottom: 0, right: 8)
            let included = SchemeOptionButton.checkbox("", on: r.included) { [weak self] on in
                guard let self else { return }
                SchemeTestTable.setIncluded(on, row: r, in: &self.scheme)
                self.reloadPane()
            }
            included.isEnabled = r.enabled
            included.setAccessibilityIdentifier("TestAction.included.\(r.id)")
            return [included, titleStack]
        }
        let t = SchemeTable(columns: SchemeEditorSpec.testColumns, rows: cells, ids: rows.map(\.id), filter: testsFilter, empty: "No Test Targets")
        t.table.tableColumns[0].width = 78
        t.table.rowHeight = 32   // a title and a subtitle line (17 + 16 pt observed in the action list)
        t.onPlus = { [weak self] b in self?.testTargetsPlus(b) }
        t.onMinus = { [weak self] id in
            guard let self, id.hasPrefix("target:") else { return }
            self.scheme.removeTestable(blueprintIdentifier: String(id.dropFirst(7)))
            self.reloadPane()
        }
        t.onFilter = { [weak self] f in self?.testsFilter = f; self?.reloadPane() }
        t.plusButton.isEnabled = !SchemeTestTable.addableTargets(scheme, available: availableTargets).isEmpty
        testablesTable = t
        pane.addArrangedSubview(t)
        t.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -32).isActive = true
        let convert = NSButton(title: SchemeEditorSpec.convertToTestPlans, target: self, action: #selector(convertClicked))
        convert.setAccessibilityIdentifier("TestAction.convertToTestPlans")
        convert.isEnabled = !scheme.testableEntries.isEmpty && containerDirectory != nil
        pane.addArrangedSubview(fixedEnabled("", convert))
    }

    /// A test bundle's Options... pull-down: its parallel modes.
    func parallelOptionsButton(_ r: SchemeTestRow, current p: Scheme.TestParallelization) -> NSPopUpButton {
        let b = NSPopUpButton(frame: .zero, pullsDown: true)
        b.controlSize = .small
        b.addItem(withTitle: SchemeEditorSpec.testOptionsButton)
        for (i, c) in SchemeEditorSpec.parallelChoices.enumerated() {
            let item = NSMenuItem(title: c.title, action: #selector(parallelChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.representedObject = r.blueprint
            item.state = c.value == p ? .on : .off
            b.menu?.addItem(item)
        }
        b.setAccessibilityIdentifier("TestAction.parallel.\(r.blueprint)")
        return b
    }

    @objc func parallelChosen(_ i: NSMenuItem) {
        guard let blueprint = i.representedObject as? String, SchemeEditorSpec.parallelChoices.indices.contains(i.tag) else { return }
        setParallelization(SchemeEditorSpec.parallelChoices[i.tag].value, blueprint: blueprint)
    }

    /// Sets a test bundle's parallel mode (Options...).
    public func setParallelization(_ p: Scheme.TestParallelization, blueprint: String) {
        scheme.setTestableParallelization(p, blueprintIdentifier: blueprint)
        reloadPane()
    }

    @objc func testRowDisclosure(_ b: NSButton) {
        guard let id = b.identifier?.rawValue else { return }
        setTestRowExpanded(b.state == .on, id: id)
    }

    /// Opens or closes a target or suite row of Test ▸ Info.
    public func setTestRowExpanded(_ on: Bool, id: String) {
        if on { testsExpanded.insert(id) } else { testsExpanded.remove(id) }
        reloadPane()
    }

    func testTargetsPlus(_ b: NSButton) {
        guard view.window?.isVisible == true else { return }
        let menu = NSMenu()
        for t in SchemeTestTable.addableTargets(scheme, available: availableTargets) {
            let item = NSMenuItem(title: t.blueprintName, action: #selector(testTargetChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = t.blueprintIdentifier
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b)
    }

    @objc func testTargetChosen(_ i: NSMenuItem) {
        guard let id = i.representedObject as? String, let t = availableTargets.first(where: { $0.blueprintIdentifier == id }) else { return }
        scheme.addTestable(t)
        reloadPane()
    }

    @objc func convertClicked() { convertToTestPlans() }

    /// Convert to use Test Plans…: writes the plan next to the container
    /// and shows the Test Plans table.
    @discardableResult
    public func convertToTestPlans() -> URL? {
        guard let dir = containerDirectory else { NSSound.beep(); return nil }
        let container = scheme.testableEntries.first?.reference.referencedContainer.replacingOccurrences(of: "container:", with: "") ?? ""
        let url = try? SchemeTestTable.convertToTestPlan(&scheme, containerDirectory: dir, containerName: container)
        reloadPane()
        return url
    }

    // MARK: Test / Profile ▸ Arguments

    /// "Use the Run action's arguments and environment variables", the two
    /// lists (dimmed while the Run action's are used) and Expand Variables
    /// Based On.
    func actionArgumentsPane(_ element: String) {
        argumentsElement = element
        let uses = scheme.usesLaunchArguments(element)
        let use = SchemeOptionButton.checkbox(SchemeEditorSpec.usesRunArguments, on: uses) { [weak self] on in
            self?.scheme.setUsesLaunchArguments(on, action: element)
            self?.reloadPane()
        }
        use.setAccessibilityIdentifier("\(element).shouldUseLaunchSchemeArgsEnv")
        pane.addArrangedSubview(fixedEnabled("", use))
        arguments.rows = (uses ? scheme.launchArguments : scheme.arguments(of: element)).map { .init(enabled: $0.isEnabled, fields: [$0.value]) }
        environment.rows = (uses ? scheme.launchEnvironment : scheme.environment(of: element))
            .map { .init(enabled: $0.isEnabled, fields: [$0.key, $0.value]) }
        for v in [arguments, environment] {
            v.alphaValue = uses ? 0.5 : 1
            v.table.isEnabled = !uses
            for b in v.subviews.flatMap(\.subviews).compactMap({ $0 as? NSButton }) { b.isEnabled = !uses }
            pane.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: pane.widthAnchor, constant: -32).isActive = true
        }
        var refs: [Scheme.BuildableReference] = []
        for r in scheme.buildEntries.map(\.reference) + availableTargets where !refs.contains(where: { $0.blueprintIdentifier == r.blueprintIdentifier }) {
            refs.append(r)
        }
        let current = scheme.macroExpansion(element).flatMap { t in refs.firstIndex { $0.blueprintIdentifier == t.blueprintIdentifier }.map { $0 + 1 } } ?? 0
        let expand = SchemeOptionPopUp(["None"] + refs.map(\.blueprintName), selected: current) { [weak self] i in
            self?.scheme.setMacroExpansionOrdered(i == 0 ? nil : refs[i - 1], action: element)
        }
        expand.setAccessibilityIdentifier("\(element).MacroExpansion")
        pane.addArrangedSubview(fixedEnabled("Expand Variables Based On", expand))
    }

    // MARK: Test ▸ Options

    func testOptionsPane() {
        let e = "TestAction"
        for label in ["App Language", "App Region"] {
            if let b = SchemeOptionBinding.popUps[label] { pane.addArrangedSubview(fixedEnabled(label, boundPopUp(b, element: e))) }
        }
        // UI Testing: Automatically capture with its format, then Delete if
        // test succeeds; Attachments: Delete if test succeeds (§1, Test).
        let ui = SchemeEditorSpec.uiTesting
        let captures = SchemeEditorSpec.capturesAutomatically(scheme)
        let capture = SchemeOptionButton.checkbox(ui.capture, on: captures) { [weak self] on in
            guard let self else { return }
            SchemeEditorSpec.setCapturesAutomatically(on, in: &self.scheme)
            self.reloadPane()
        }
        capture.setAccessibilityIdentifier("TestAction.automaticallyCapture")
        let format = SchemeOptionPopUp(ui.choices, selected: scheme.capturesScreenshots ? 1 : 0) { [weak self] i in
            self?.scheme.setCapturesScreenshots(i == 1)
        }
        format.isEnabled = captures
        format.setAccessibilityIdentifier("TestAction.preferredScreenCaptureFormat")
        pane.addArrangedSubview(fixedEnabled(ui.label, NSStackView(views: [capture, format])))
        let deleteCaptures = SchemeOptionButton.checkbox(ui.delete, on: SchemeEditorSpec.deletesCaptures(scheme)) { [weak self] on in
            guard let self else { return }
            SchemeEditorSpec.setDeletesCaptures(on, in: &self.scheme)
        }
        deleteCaptures.isEnabled = captures
        deleteCaptures.setAccessibilityIdentifier("TestAction.systemAttachmentLifetime")
        let indented = NSStackView(views: [deleteCaptures])
        indented.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 0)
        pane.addArrangedSubview(fixedEnabled("", indented))
        let at = SchemeEditorSpec.attachments
        let deleteAttachments = SchemeOptionButton.checkbox(at.title, on: SchemeEditorSpec.deletesAttachments(scheme)) { [weak self] on in
            guard let self else { return }
            SchemeEditorSpec.setDeletesAttachments(on, in: &self.scheme)
        }
        deleteAttachments.setAccessibilityIdentifier("TestAction.userAttachmentLifetime")
        pane.addArrangedSubview(fixedEnabled(at.label, deleteAttachments))
        // Code Coverage: the checkbox, all or some targets, the note and
        // the list.
        let cv = SchemeEditorSpec.coverage
        let gather = SchemeOptionButton.checkbox(cv.check, on: scheme.gathersCoverage) { [weak self] on in
            self?.scheme.setGathersCoverage(on)
            self?.reloadPane()
        }
        gather.setAccessibilityIdentifier("TestAction.codeCoverageEnabled")
        let which = SchemeOptionPopUp(cv.choices, selected: scheme.coverageOnlySpecifiedTargets ? 1 : 0) { [weak self] i in
            self?.scheme.setCoverageOnlySpecifiedTargets(i == 1)
            self?.reloadPane()
        }
        which.isEnabled = scheme.gathersCoverage
        which.setAccessibilityIdentifier("TestAction.onlyGenerateCoverageForSpecifiedTargets")
        pane.addArrangedSubview(fixedEnabled(cv.label, NSStackView(views: [gather, which])))
        let note = NSTextField(labelWithString: cv.note)
        note.font = .systemFont(ofSize: 10)
        note.textColor = .secondaryLabelColor
        pane.addArrangedSubview(fixedEnabled("", note))
        if scheme.gathersCoverage && scheme.coverageOnlySpecifiedTargets {
            let targets = scheme.coverageTargets
            let t = SchemeTable(columns: ["Targets"], rows: targets.map { [NSTextField(labelWithString: $0.blueprintName)] },
                                ids: targets.map(\.blueprintIdentifier), filter: "", empty: "No Targets")
            t.onPlus = { [weak self] b in self?.coveragePlus(b) }
            t.onMinus = { [weak self] id in
                guard let self else { return }
                self.scheme.setCoverageTargets(self.scheme.coverageTargets.filter { $0.blueprintIdentifier != id })
                self.reloadPane()
            }
            coverageTargetsTable = t
            pane.addArrangedSubview(fixed("", t))
            t.widthAnchor.constraint(equalToConstant: 380).isActive = true
        }
    }

    func coveragePlus(_ b: NSButton) {
        guard view.window?.isVisible == true else { return }
        let have = Set(scheme.coverageTargets.map(\.blueprintIdentifier))
        let menu = NSMenu()
        for t in availableTargets where !have.contains(t.blueprintIdentifier) {
            let item = NSMenuItem(title: t.blueprintName, action: #selector(coverageTargetChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = t.blueprintIdentifier
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b)
    }

    @objc func coverageTargetChosen(_ i: NSMenuItem) {
        guard let id = i.representedObject as? String, let t = availableTargets.first(where: { $0.blueprintIdentifier == id }) else { return }
        addCoverageTarget(t)
    }

    public func addCoverageTarget(_ t: Scheme.BuildableReference) {
        scheme.setCoverageTargets(scheme.coverageTargets + [t])
        reloadPane()
    }

    // MARK: Test ▸ Diagnostics

    func testDiagnosticsPane() { diagnosticsRows(element: "TestAction") }

    // MARK: Metal (Run / Test ▸ Diagnostics)

    /// The Metal "Validation" radio group, disabled, with Set Breakpoint
    /// (disabled) and the help link (workflows-observed.md §1, Run).
    func metalValidationGroup(element: String) -> NSView {
        var buttons: [NSButton] = []
        for (i, title) in SchemeEditorSpec.metalValidation.enumerated() {
            let r = SchemeOptionButton.radio(title, on: i == 0) {}
            r.isEnabled = false
            r.setAccessibilityIdentifier("\(element).metalValidation.\(i)")
            buttons.append(r)
        }
        let group = NSStackView(views: buttons)
        group.orientation = .vertical
        group.alignment = .leading
        let brk = NSButton(title: SchemeEditorSpec.setBreakpoint, target: nil, action: nil)
        brk.isEnabled = false
        brk.toolTip = SchemeEditorSpec.setBreakpointHelp
        brk.setAccessibilityIdentifier("\(element).metalSetBreakpoint")
        let help = NSButton(title: "", target: nil, action: nil)
        help.bezelStyle = .helpButton
        help.toolTip = SchemeEditorSpec.metalHelp
        help.setAccessibilityIdentifier("\(element).metalHelp")
        let row = NSStackView(views: [group, brk, help])
        row.alignment = .top
        row.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 0)
        return fixedEnabled("", row)
    }

    // MARK: Profile

    func profileInfoPane() {
        let e = "ProfileAction"
        pane.addArrangedSubview(configurationRow(e))
        let refs = SchemeEditorSpec.executableTargets(scheme, available: availableTargets)
        let titles = ["None"] + refs.map(\.buildableName) + ["Ask on Launch"]
        let asks = scheme.attribute("askForAppToLaunch", of: e).map { $0 == "YES" || $0 == "Yes" } == true
        let current = asks ? titles.count - 1
            : scheme.profileTarget.flatMap { t in refs.firstIndex { $0.blueprintIdentifier == t.blueprintIdentifier }.map { $0 + 1 } } ?? 0
        let exe = SchemeOptionPopUp(titles, selected: current) { [weak self] i in
            guard let self else { return }
            if i == titles.count - 1 {
                self.scheme.setAttribute("askForAppToLaunch", "YES", of: e)
            } else {
                self.scheme.setAttribute("askForAppToLaunch", nil, of: e)
                self.scheme.setRunnable(i == 0 ? nil : refs[i - 1], action: e)
            }
        }
        exe.setAccessibilityIdentifier("ProfileAction.executable")
        pane.addArrangedSubview(fixedEnabled("Executable", exe))
        // `savedToolIdentifier` empty: Ask on Launch (the only instrument
        // Ycode lists).
        pane.addArrangedSubview(fixedEnabled("Instrument", SchemeOptionPopUp(["Ask on Launch"], selected: 0) { _ in }))
    }

    func profileOptionsPane() {
        let e = "ProfileAction"
        for o in SchemeEditorSpec.profileOptions {
            let b = SchemeOptionBinding(o.attribute, .flag(on: o.on, off: o.off, defaultOn: o.defaultOn))
            pane.addArrangedSubview(fixedEnabled(o.label, boundCheck(o.title, b, element: e)))
        }
        let (c, f) = workingDirectoryControls()
        pane.addArrangedSubview(fixedEnabled("Working Directory", NSStackView(views: [c, f])))
    }
}
