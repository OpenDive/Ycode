import Foundation
import YcodeSimFeatures

/// The Accessibility Inspector window's state (`specs/ide/accessibility-inspector.md`),
/// shared by the macOS `AccessibilityInspectorWindowController` and the
/// Linux `AccessibilityInspectorWindowView`: the target and process, the
/// screen's snapshot and picture, the selected and hovered elements, the
/// inspection pointer, VoiceOver-order navigation, the notifications, the
/// audit results per target, the target's settings and the contrast
/// calculator. Views read the derived values; every change calls `onChange`.
@MainActor
public final class AXInspectorModel {
    public enum Pane: Int, CaseIterable, Sendable {
        case inspection, audit, settings
        public var title: String { AXInspectorConstants.paneTitles[rawValue] }
        /// Ycode's own icons for the switcher (§1: magnifier, warning triangle, sliders).
        public var symbol: String { ["magnifyingglass", "exclamationmark.triangle", "slider.horizontal.3"][rawValue] }
    }

    /// Group by Audit (default) or Group by Screen (§4.3).
    public enum Grouping: Sendable { case audit, screen }

    /// What a highlight on the screen stands for.
    public enum HighlightKind: Sendable { case selection, hover, issue }

    public struct Highlight: Equatable, Sendable {
        public var frame: AXRect
        public var kind: HighlightKind
    }

    /// One row of the hierarchy tree.
    public struct TreeRow: Equatable, Sendable, Identifiable {
        public var element: AXInspectorElement
        public var depth: Int
        public var id: String { element.id }
    }

    /// A group of results: one audit, or every audit of one screen.
    public struct ResultGroup: Sendable, Identifiable {
        public var title: String
        public var summary: String
        public var issues: [AXAuditIssue]
        public var run: AXAuditRun
        public var id: String { title }
    }

    public let source: AXInspectorSource
    public private(set) var targets: [AXInspectorTarget] = []
    public private(set) var target: AXInspectorTarget?
    /// The process menu's choice (§1): All processes follows the front app.
    public var process = AXInspectorConstants.allProcesses { didSet { changed() } }
    public private(set) var snapshot: AXInspectorSnapshot?
    public private(set) var pixels: AXPixels?
    /// Why the target can't be inspected (§8), shown in the sections.
    public private(set) var unavailable: String?
    /// "Target application changed." for a few seconds after a change (§2).
    public private(set) var note: String?
    public var pane: Pane = .inspection { didSet { changed() } }
    public private(set) var selectedID: String?
    public private(set) var hoverID: String?
    /// Target an element (⌥Space, §1): the pointer over the screen picks
    /// the element under it; a click selects it and ends the mode.
    public var isInspecting = false {
        didSet {
            if !isInspecting { hoverID = nil }
            changed()
        }
    }
    /// The groups the person closed; by default all but Basic (§3.1).
    public var collapsedSections = Set(AXInspectorConstants.sectionTitles).subtracting(AXInspectorConstants.defaultOpenSections) {
        didSet { changed() }
    }
    /// The element preview at the top of Inspection (§3.1, hideable).
    public var isPreviewShown = true { didSet { changed() } }
    /// Next and previous descend into containers (§3.3, default on).
    public var autoInteract = true { didSet { changed() } }
    public private(set) var isAutoNavigating = false
    private var autoNavigation: Task<Void, Never>?
    /// Speak: says the text (macOS: the system's speech; tests record it).
    public var onSpeak: ((String) -> Void)?
    public private(set) var notifications: [AXNotificationRecord] = []
    /// Results per target id (§2: kept per target).
    public private(set) var results: [String: [AXAuditRun]] = [:]
    public private(set) var isAuditing = false
    /// The checks the next audit runs (the Options menu, all on by default).
    public var auditKinds: Set<AXAuditKind> = Set(AXAuditKind.allCases) { didSet { changed() } }
    public var grouping = Grouping.audit { didSet { changed() } }
    public var showsIgnored = false { didSet { changed() } }
    /// The clear control's "Clear results?" question is up.
    public var isConfirmingClear = false { didSet { changed() } }
    /// The issue clicked (its element highlighted).
    public private(set) var selectedIssueID: String?
    /// Issues whose detailed description, fix suggestions or capture is open.
    public var expandedIssues: Set<String> = [] { didSet { changed() } }
    public var fixShownIssues: Set<String> = [] { didSet { changed() } }
    public var captureShownIssues: Set<String> = [] { didSet { changed() } }
    public private(set) var settings = AXTargetSettings()
    /// The Color Contrast Calculator (§6) and whether it is shown.
    public var calculator = AXContrastCalculator() { didSet { changed() } }
    public var isCalculatorShown = false { didSet { changed() } }
    /// The last thing that happened ("Activate: Button “Start Hike”").
    public private(set) var status = ""
    public private(set) var isLoading = false
    public var onChange: (() -> Void)?

    public init(source: AXInspectorSource) {
        self.source = source
    }

    private func changed() { onChange?() }

    // MARK: Target (§2)

    /// Lists the targets and, when the current one is gone or there is
    /// none, takes the first.
    public func refreshTargets() async {
        isLoading = true
        changed()
        targets = await source.targets()
        let keep = target.flatMap { t in targets.first { $0.id == t.id } }
        if let next = keep ?? targets.first {
            await choose(next)
        } else {
            target = nil
            snapshot = nil
            pixels = nil
            selectedID = nil
            status = targets.isEmpty ? AXInspectorConstants.noTargets : ""
        }
        isLoading = false
        changed()
    }

    /// The process menu's items: All processes, then the front app.
    public var processes: [String] { [AXInspectorConstants.allProcesses] + (target?.appName.map { [$0] } ?? []) }

    public func choose(_ t: AXInspectorTarget) async {
        let changedTarget = target != nil && target?.id != t.id
        if target?.id != t.id {
            selectedIssueID = nil
            selectedID = nil
            notifications = []
            process = AXInspectorConstants.allProcesses
        }
        target = t
        if changedTarget { showNote(AXInspectorConstants.targetChanged) }
        await reload()
        settings = await source.settings(of: t)
        changed()
    }

    private func showNote(_ s: String) {
        note = s
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(AXInspectorConstants.noteSeconds * 1e9))
            guard let self, self.note == s else { return }
            self.note = nil
            self.changed()
        }
    }

    /// Takes the screen again (after an action, a setting, Refresh).
    public func reload() async {
        guard let t = target else { return }
        do {
            let s = try await source.snapshot(of: t)
            snapshot = s
            unavailable = nil
            if let id = selectedID, s.element(id) == nil { selectedID = nil }
            if selectedID == nil { selectedID = s.navigationOrder.first?.id }
            // Show the hierarchy now: a simulator's picture can take seconds.
            changed()
            pixels = await source.screenshot(of: t)
        } catch {
            snapshot = nil
            pixels = nil
            selectedID = nil
            unavailable = "\(error)"
        }
        if let n = await source.notifications(of: t) { notifications = Array((n + notifications).prefix(200)) }
        changed()
    }

    public var targetTitle: String { target?.title ?? AXInspectorConstants.noTarget }

    // MARK: Selection and the pointer

    public var selected: AXInspectorElement? { selectedID.flatMap { snapshot?.element($0) } }

    public func select(_ id: String?) {
        selectedID = id
        changed()
    }

    /// The pointer over the screen at a point (in screen points).
    public func hover(x: Double, y: Double) {
        guard isInspecting else { return }
        let id = snapshot?.hitTest(x: x, y: y)?.id
        guard id != hoverID else { return }
        hoverID = id
        changed()
    }

    public func endHover() {
        guard hoverID != nil else { return }
        hoverID = nil
        changed()
    }

    /// A click on the screen while inspecting: selects the element under it,
    /// ends the mode (§1, "Inspect on next action only") and shows it in
    /// Inspection.
    @discardableResult
    public func click(x: Double, y: Double) -> AXInspectorElement? {
        guard isInspecting, let e = snapshot?.hitTest(x: x, y: y) else { return nil }
        selectedID = e.id
        hoverID = nil
        isInspecting = false
        pane = .inspection
        changed()
        return e
    }

    // MARK: Navigation (§3.3)

    /// The elements next and previous move through: VoiceOver's order, or
    /// with Auto-Interact off the selection's siblings.
    public var navigationList: [AXInspectorElement] {
        guard let s = snapshot else { return [] }
        guard !autoInteract, let id = selectedID else { return s.navigationOrder }
        let path = s.path(to: id)
        guard path.count >= 2 else { return s.navigationOrder }
        return path[path.count - 2].children
    }

    public func selectNext() { step(1) }
    public func selectPrevious() { step(-1) }
    public func selectFirst() { jump(first: true) }
    public func selectLast() { jump(first: false) }

    private func step(_ d: Int) {
        let order = navigationList
        guard !order.isEmpty else { return }
        let i = selectedID.flatMap { id in order.firstIndex { $0.id == id } }
        let next = i.map { min(order.count - 1, max(0, $0 + d)) } ?? (d > 0 ? 0 : order.count - 1)
        selectedID = order[next].id
        changed()
    }

    private func jump(first: Bool) {
        guard let e = first ? navigationList.first : navigationList.last else { return }
        selectedID = e.id
        changed()
    }

    public var canSelectPrevious: Bool {
        let order = navigationList
        guard let id = selectedID, !order.isEmpty else { return false }
        return order.firstIndex { $0.id == id }.map { $0 > 0 } ?? true
    }

    public var canSelectNext: Bool {
        let order = navigationList
        guard !order.isEmpty else { return false }
        guard let id = selectedID else { return true }
        return order.firstIndex { $0.id == id }.map { $0 < order.count - 1 } ?? true
    }

    /// Auto-navigate (play/stop): from the selection to the end of the
    /// screen, speaking each element.
    public func toggleAutoNavigate(interval: Double = AXInspectorConstants.autoNavigateInterval) {
        if isAutoNavigating {
            autoNavigation?.cancel()
            autoNavigation = nil
            isAutoNavigating = false
            changed()
            return
        }
        isAutoNavigating = true
        changed()
        autoNavigation = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.speak()
                guard self.canSelectNext else { break }
                try? await Task.sleep(nanoseconds: UInt64(interval * 1e9))
                if Task.isCancelled { break }
                self.selectNext()
            }
            self?.isAutoNavigating = false
            self?.autoNavigation = nil
            self?.changed()
        }
    }

    /// Speak: the selected element as VoiceOver would say it.
    public func speak() {
        guard let e = selected else { return }
        status = e.spokenDescription
        onSpeak?(e.spokenDescription)
        changed()
    }

    /// What the screen draws over the picture: the selected element (green),
    /// the one under the pointer, the clicked issue's element (blue).
    public var highlights: [Highlight] {
        var out: [Highlight] = []
        if let issue = selectedIssue, pane == .audit { out.append(Highlight(frame: issue.frame, kind: .issue)) }
        if let s = selected, pane != .audit { out.append(Highlight(frame: s.frame, kind: .selection)) }
        if let h = hoverID.flatMap({ snapshot?.element($0) }), h.id != selectedID { out.append(Highlight(frame: h.frame, kind: .hover)) }
        return out
    }

    /// The preview's picture: the selected element's part of the screen.
    public var previewPixels: AXPixels? { selected.flatMap { pixels?.cropped(to: $0.frame) } }

    // MARK: Inspection groups (§3.1)

    static func text(_ s: String?) -> String {
        guard let s else { return AXInspectorConstants.emptyString }
        return s.isEmpty ? AXInspectorConstants.emptyString : s
    }

    static func bool(_ b: Bool) -> String { b ? AXInspectorConstants.trueText : AXInspectorConstants.falseText }

    /// Basic: Label, Value, Traits, Identifier, Hint, User Input Labels.
    public var basicRows: [(title: String, value: String)] {
        guard let e = selected else { return [] }
        let t = AXInspectorConstants.basicRows
        let labels = e.userInputLabels.isEmpty ? AXInspectorConstants.emptyArray : e.userInputLabels.joined(separator: ", ")
        return [(t[0], Self.text(e.label)), (t[1], Self.text(e.value)), (t[2], e.traitsText), (t[3], Self.text(e.identifier)),
                (t[4], Self.text(e.hint)), (t[5], labels)]
    }

    /// Element: frame, activation point, language, enabled, focused,
    /// selected, is-accessibility-element.
    public var elementRows: [(title: String, value: String)] {
        guard let e = selected else { return [] }
        let t = AXInspectorConstants.elementRows
        return [(t[0], e.frame.text), (t[1], "x=\(AXRect.num(e.frame.midX)) y=\(AXRect.num(e.frame.midY))"), (t[2], Self.text(e.language)),
                (t[3], Self.bool(e.isEnabled)), (t[4], Self.bool(e.isFocused)), (t[5], Self.bool(e.has(.selected))),
                (t[6], Self.bool(e.isAccessibilityElement))]
    }

    /// Actions: one row per action, Activate (the default action) first.
    public var actions: [AXInspectorAction] {
        guard let e = selected else { return [] }
        var a = e.actions
        if !a.contains(.activate) { a.insert(.activate, at: 0) }
        return a
    }

    /// Hierarchy: the path from the application to the selection.
    public var breadcrumb: [AXInspectorElement] { selectedID.flatMap { snapshot?.path(to: $0) } ?? [] }

    /// The whole tree, depth first.
    public var treeRows: [TreeRow] {
        guard let root = snapshot?.root else { return [] }
        var out: [TreeRow] = []
        func walk(_ e: AXInspectorElement, _ d: Int) {
            out.append(TreeRow(element: e, depth: d))
            e.children.forEach { walk($0, d + 1) }
        }
        walk(root, 0)
        return out
    }

    /// Notifications: needs one app (§3.1), so not with All processes and
    /// no app in front.
    public var notificationsNeedApp: Bool { target?.appName == nil }

    public func toggleSection(_ title: String) {
        if collapsedSections.contains(title) { collapsedSections.remove(title) } else { collapsedSections.insert(title) }
    }

    public func isOpen(_ title: String) -> Bool { !collapsedSections.contains(title) }

    /// Performs an action on the selection and takes the screen again.
    public func perform(_ action: AXInspectorAction) async {
        guard let t = target, let e = selected else { return }
        do {
            status = try await source.perform(action, on: e, target: t)
        } catch {
            status = "\(error)"
        }
        await reload()
    }

    // MARK: Audit (§4)

    /// The current target's results, newest first.
    public var runs: [AXAuditRun] { target.map { results[$0.id] ?? [] } ?? [] }

    /// Runs the chosen checks over the current screen: "Audit <n>",
    /// numbered from 1 per target, first in the list.
    @discardableResult
    public func runAudit() async -> AXAuditRun? {
        guard let t = target, !isAuditing else { return nil }
        isAuditing = true
        changed()
        defer {
            isAuditing = false
            changed()
        }
        await reload()
        guard let s = snapshot else { return nil }
        let kinds = AXAuditKind.allCases.filter { auditKinds.contains($0) }
        let issues = AXAuditEngine.run(s, pixels: pixels, kinds: Set(kinds))
        let screen = s.allElements.map { "\($0.role):\($0.identifier ?? $0.label ?? "")" }.joined(separator: "|")
        var list = results[t.id] ?? []
        let run = AXAuditRun(number: (list.map(\.number).max() ?? 0) + 1, date: Date(), appName: s.info.appName, issues: issues, kinds: kinds,
                             screen: screen, pixels: pixels)
        list.insert(run, at: 0)
        results[t.id] = list
        selectedIssueID = nil
        status = "\(run.name): \(run.summary)"
        return run
    }

    /// The results as listed: one group per audit, or per screen ("Screen
    /// <n>", numbered in the order the screens were first audited).
    public var resultGroups: [ResultGroup] {
        let list = runs
        switch grouping {
        case .audit:
            return list.map { r in
                let issues = r.visibleIssues(showIgnored: showsIgnored)
                return ResultGroup(title: r.name, summary: summary(issues), issues: issues, run: r)
            }
        case .screen:
            var order: [String] = []
            for r in list.reversed() where !order.contains(r.screen) { order.append(r.screen) }
            return order.enumerated().reversed().compactMap { n, screen in
                let rs = list.filter { $0.screen == screen }
                guard let latest = rs.first else { return nil }
                let issues = latest.visibleIssues(showIgnored: showsIgnored)
                return ResultGroup(title: "\(AXInspectorConstants.screenPrefix) \(n + 1)", summary: summary(issues), issues: issues, run: latest)
            }
        }
    }

    func summary(_ issues: [AXAuditIssue]) -> String {
        AXAuditRun(number: 0, date: Date(), appName: "", issues: issues, kinds: []).summary
    }

    public var selectedIssue: AXAuditIssue? {
        selectedIssueID.flatMap { id in runs.lazy.flatMap(\.issues).first { $0.id == id } }
    }

    /// A click on an issue: its element is highlighted on the target.
    public func highlight(_ issue: AXAuditIssue) {
        selectedIssueID = issue.id
        changed()
    }

    /// A double click (and Show Element): the element in Inspection.
    public func showElement(_ issue: AXAuditIssue) {
        selectedIssueID = issue.id
        if snapshot?.element(issue.elementID) != nil { selectedID = issue.elementID }
        pane = .inspection
        changed()
    }

    public func toggleExplanation(_ issue: AXAuditIssue) { expandedIssues.formSymmetricDifference([issue.id]) }
    public func toggleFix(_ issue: AXAuditIssue) { fixShownIssues.formSymmetricDifference([issue.id]) }
    public func toggleCapture(_ issue: AXAuditIssue) { captureShownIssues.formSymmetricDifference([issue.id]) }
    public func toggleAuditKind(_ k: AXAuditKind) { auditKinds.formSymmetricDifference([k]) }

    /// Capture: the audited screen with the element outlined in blue.
    public func capture(_ issue: AXAuditIssue) -> AXPixels? {
        guard let run = runs.first(where: { $0.issues.contains { $0.id == issue.id } }), let p = run.pixels else { return nil }
        return AXAuditReport.capture(p, issue: issue)
    }

    /// The clear control: asks "Clear results?" first.
    public func requestClear() { isConfirmingClear = !runs.isEmpty }

    public func clearAudits() {
        if let t = target { results[t.id] = nil }
        selectedIssueID = nil
        isConfirmingClear = false
        changed()
    }

    /// Save Audit Report As… (§4.4): the HTML of every result of the target.
    public func reportHTML() -> String {
        AXAuditReport.html(runs, target: targetTitle, showIgnored: showsIgnored)
    }

    public func saveReport(to url: URL) throws {
        try Data(reportHTML().utf8).write(to: url)
        status = "Saved \(url.lastPathComponent)"
        changed()
    }

    // MARK: Settings (§5)

    /// Whether a switch can be changed now (§8: a simulator setting Ycode knows).
    public func isAvailable(_ s: AXInspectorSetting) -> Bool { target != nil && s.isSupportedOnSimulator }

    /// The tooltip of a switch that can't be changed.
    public func unavailableHelp(_ s: AXInspectorSetting) -> String? {
        s.isSupportedOnSimulator ? nil : AXInspectorConstants.unknownGuestSetting
    }

    public func set(_ s: AXInspectorSetting, on: Bool) async {
        guard let t = target, isAvailable(s), let words = s.commandWords(on: on) else { return }
        await send(words, to: t, label: "\(s.title) \(on ? "on" : "off")")
    }

    public func setContentSize(_ size: ContentSize) async {
        guard let t = target else { return }
        await send(AXTargetSettings.contentSizeWords(size), to: t, label: "\(AXInspectorConstants.dynamicTypeTitle): \(size.title)")
    }

    private func send(_ words: [String], to t: AXInspectorTarget, label: String) async {
        do {
            _ = try await source.send(words, to: t)
            status = label
        } catch {
            status = "\(error)"
        }
        settings = await source.settings(of: t)
        await reload()
    }
}
