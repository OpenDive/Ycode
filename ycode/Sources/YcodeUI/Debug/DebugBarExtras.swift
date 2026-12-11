import AppKit
import YcodeDebug
import YcodeIDECore
import YcodeSimFeatures

/// The paused debug bar's extra buttons, path and branch; the variables
/// view's badges and spinner (specs/ide/reference-ui-4.md §1.2, §5.4–5.6;
/// `workflows-observed.md` §8).
extension DebugAreaController {
    /// After Step Out: Backtrace in Editor, View Hierarchy, Memory Graph,
    /// Environment Overrides, Simulate Location.
    public static let extraBarButtons: [(String, String, String)] = DebugBarExtrasTable.buttons.map { ($0.symbol, $0.title, $0.action) }

    /// The branch button: a branch glyph and the branch name; it opens a
    /// menu of the local branches (reference-ui-5.md §6.2).
    func makeBranchView() -> NSStackView {
        let glyph = NSImageView(image: NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Branch")!)
        glyph.contentTintColor = .secondaryLabelColor
        branchLabel.font = .systemFont(ofSize: 11)
        branchLabel.textColor = .secondaryLabelColor
        let button = branchButton
        button.isBordered = false
        button.image = nil
        button.title = ""
        button.toolTip = Self.branchButtonToolTip
        button.setAccessibilityLabel("Branch")
        button.target = self
        button.action = #selector(branchClicked(_:))
        button.translatesAutoresizingMaskIntoConstraints = false
        let v = NSStackView(views: [glyph, branchLabel])
        v.spacing = 3
        v.isHidden = true
        v.toolTip = Self.branchButtonToolTip
        // The button covers the glyph and the name, so a click anywhere opens the menu.
        v.addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: v.leadingAnchor), button.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            button.topAnchor.constraint(equalTo: v.topAnchor), button.bottomAnchor.constraint(equalTo: v.bottomAnchor),
        ])
        return v
    }

    public static let branchButtonToolTip = DebugBarBranches.toolTip

    /// The branch menu: the local branches, the current one checked.
    public func branchMenu() -> NSMenu {
        let menu = NSMenu(title: "Branches")
        for (name, current) in branchesProvider?() ?? [] {
            let item = NSMenuItem(title: name, action: #selector(branchChosen(_:)), keyEquivalent: "")
            item.target = self
            item.state = current ? .on : .off
            menu.addItem(item)
        }
        if menu.items.isEmpty { menu.addItem(NSMenuItem(title: DebugBarBranches.noBranches, action: nil, keyEquivalent: "")) }
        return menu
    }

    @objc func branchClicked(_ sender: NSButton) {
        let menu = branchMenu()
        guard sender.window?.isVisible == true else { return }
        menu.popUp(positioning: menu.items.first { $0.state == .on }, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc func branchChosen(_ item: NSMenuItem) { onSwitchBranch?(item.title) }

    /// Shows (or with nil removes) the Code Review controls in the bar.
    public func setReviewControls(_ v: NSView?) {
        _ = view
        for old in reviewSlot.arrangedSubviews where old !== v { old.removeFromSuperview() }
        if let v, v.superview !== reviewSlot { v.removeFromSuperview(); reviewSlot.addArrangedSubview(v) }
    }

    /// The current git branch at the bar's right end (hidden when none).
    public func setBranch(_ name: String?) {
        _ = view
        branchLabel.stringValue = name ?? ""
        branchView.isHidden = name == nil
    }

    /// "<process> › Thread <n> › <index> <function>" while paused.
    public func setPath(_ path: String) {
        guard !path.isEmpty else { return }
        setFrame(path)
    }

    public var shownPath: String { _ = view; return pathView.menus?.text ?? frameLabel.stringValue }

    /// The path's three pop-up menus while paused (P-129); the plain frame
    /// label otherwise.
    public func setPathMenus(_ m: DebugBarPathMenus?) {
        _ = view
        pathView.apply(m)
        frameLabel.isHidden = m != nil
    }

    /// What choosing a thread or a frame in the path does (set by the window).
    public var onSelectPathThread: ((Int) -> Void)? {
        get { pathView.onSelectThread }
        set { pathView.onSelectThread = newValue }
    }
    public var onSelectPathFrame: ((Int) -> Void)? {
        get { pathView.onSelectFrame }
        set { pathView.onSelectFrame = newValue }
    }
    /// A frame chosen in a thread's submenu (P-129): (thread, frame).
    public var onSelectPathThreadFrame: ((Int, Int) -> Void)? {
        get { pathView.onSelectThreadFrame }
        set { pathView.onSelectThreadFrame = newValue }
    }
    /// A thread row's submenu titles, and choosing a frame there (tests).
    public func pathThreadSubmenuTitles(_ thread: String) -> [String]? {
        _ = view
        return pathView.threadButton.itemArray.dropFirst().first { $0.title == thread }?.submenu?.items.map(\.title)
    }
    public func choosePathFrame(_ frame: String, inThread thread: String) {
        _ = view
        pathView.choose(frame: frame, inThread: thread)
    }
    /// The thread pop-up's menu (tests: its row height).
    public var pathThreadMenu: NSMenu? { _ = view; return pathView.threadButton.menu }

    /// The path's segments' titles, and choosing an item in one (tests).
    public var pathSegmentTitles: [String] {
        _ = view
        return [pathView.processButton, pathView.threadButton, pathView.frameButton].filter { !$0.isHidden }.map { $0.itemArray.first?.title ?? "" }
    }
    public func pathMenuTitles(segment: Int) -> [String] {
        _ = view
        let b = [pathView.processButton, pathView.threadButton, pathView.frameButton][segment]
        return b.itemArray.dropFirst().map(\.title)
    }
    public func choosePathItem(_ title: String, segment: Int) {
        _ = view
        pathView.choose(title, in: segment == 1 ? pathView.threadButton : pathView.frameButton)
    }

    public func setVariableBadges(_ b: [String: String]) {
        guard b != variableBadges else { return }
        variableBadges = b
        applyVariablesFilter()
    }

    func addVariablesSpinner(over scroll: NSView) {
        variablesSpinner.style = .spinning
        variablesSpinner.controlSize = .small
        variablesSpinner.isDisplayedWhenStopped = false
        variablesSpinner.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(variablesSpinner)
        NSLayoutConstraint.activate([
            variablesSpinner.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            variablesSpinner.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
    }

    public var isLoadingVariables: Bool { _ = view; return loadingFlag }
    private var loadingFlag: Bool { ToolTipPresenter.text(of: variablesSpinner) == "Loading" }

    public func setLoadingVariables(_ on: Bool) {
        _ = view
        variablesSpinner.toolTip = on ? "Loading" : nil
        if on { variablesSpinner.startAnimation(nil) } else { variablesSpinner.stopAnimation(nil) }
    }

    /// "A name: Type = value" with the letter in a small badge.
    func badgedRow(_ badge: String, _ v: Variable) -> NSView {
        let tint: NSColor = badge == "A" ? .systemPurple : .systemBlue
        let s = NSMutableAttributedString(string: " \(badge) ", attributes: [.font: NSFont.boldSystemFont(ofSize: 10), .foregroundColor: NSColor.white,
                                                                             .backgroundColor: tint])
        s.append(NSAttributedString(string: " " + v.name, attributes: [.font: Theme.boldFont]))
        let type = v.type.flatMap { $0.isEmpty || $0 == "<no-type>" ? nil : $0 }
        if let type { s.append(NSAttributedString(string: ": \(type)", attributes: [.font: Theme.font, .foregroundColor: NSColor.secondaryLabelColor])) }
        s.append(NSAttributedString(string: " = \(v.value)", attributes: [.font: Theme.font]))
        let f = NSTextField(labelWithAttributedString: s)
        f.lineBreakMode = .byTruncatingTail
        return f
    }

    /// The row text of a top-level variable (tests).
    public func variableRowText(_ name: String) -> String? {
        guard let n = roots.first(where: { $0.variable.name == name }) else { return nil }
        return variableBadges[name].map { DebugPresentation.variableRow(badge: $0, n.variable) }
    }

    // "Debug session ended with code 9: killed" closes the history area,
    // on its fill (§8; +Look.swift's `markConsoleHistory`).

    // MARK: Extra buttons

    @objc func toggleBacktraceInEditor(_ sender: NSButton) {
        backtraceInEditor.toggle()
        sender.contentTintColor = backtraceInEditor ? .controlAccentColor : .secondaryLabelColor
    }

    /// No bar button is a disabled placeholder (§8: Debug View Hierarchy
    /// and Debug Memory Graph are enabled).
    public static let placeholderBarActions = DebugBarExtrasTable.placeholderActions

    /// Debug View Hierarchy and Debug Memory Graph (§8, enabled): a short
    /// note that the capture needs a run on the Ycode simulator, as
    /// Environment Overrides says without one.
    @objc func debugViewHierarchy(_ sender: NSButton) { showCaptureNote("debugViewHierarchy:", from: sender) }
    @objc func debugMemoryGraph(_ sender: NSButton) { showCaptureNote("debugMemoryGraph:", from: sender) }

    /// The note a capture button shows now (tests).
    public func captureNote(_ action: String) -> String? {
        syncWithRun()
        return DebugBarExtrasTable.captureNote(action, simulatorRun: overridesRunKey != nil)
    }

    func showCaptureNote(_ action: String, from sender: NSButton) {
        guard let note = captureNote(action) else { return }
        lastCaptureNote = note
        showPopover(text: note, from: sender)
    }

    @objc func showEnvironmentOverrides(_ sender: NSButton) {
        syncWithRun()
        guard applyEnvironmentOverrides != nil, overridesRunKey != nil else {
            showPopover(text: DebugBarExtrasTable.overridesNeedSimulator, from: sender)
            return
        }
        guard view.window?.isVisible == true else { return }
        let p = NSPopover()
        p.behavior = .transient
        p.contentViewController = EnvironmentOverridesController(debugArea: self)
        p.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    /// Simulate Location (`simulator-features.md` §7.1's places, the trips,
    /// Apple; the debugged app's device): a menu; without a run that takes it,
    /// "Don't Simulate Location" and a note.
    public func simulateLocationMenu() -> NSMenu {
        syncWithRun()
        let menu = NSMenu()
        menu.autoenablesItems = false
        let on = simulateLocationHandler != nil && overridesRunKey != nil
        func add(_ title: String, _ words: [String]?) {
            let item = NSMenuItem(title: title, action: words == nil ? nil : #selector(simulatedLocationChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = words
            item.isEnabled = on && words != nil
            item.state = (simulatedLocation ?? "Don't Simulate Location") == title ? .on : .off
            menu.addItem(item)
        }
        add("Don't Simulate Location", ["clear"])
        menu.addItem(.separator())
        guard on else {
            let note = NSMenuItem(title: DebugBarExtrasTable.locationNeedsSimulator, action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
            return menu
        }
        for p in SimLocation.presets { add(p.name, ["set", p.coordinate.description]) }
        menu.addItem(.separator())
        for s in SimLocation.builtInScenarios { add(s, ["run", s]) }
        return menu
    }

    /// A new run (or none) starts with no overrides and no simulated location.
    func syncWithRun() {
        let key = simulatorRunKey?()
        if key != overridesRunKey {
            overridesRunKey = key
            environmentOverrides = EnvironmentOverrides()
            simulatedLocation = nil
        }
    }

    @objc func simulateLocation(_ sender: NSButton) {
        let menu = simulateLocationMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc func simulatedLocationChosen(_ item: NSMenuItem) {
        guard let words = item.representedObject as? [String], let handler = simulateLocationHandler else { return }
        simulatedLocation = item.title == "Don't Simulate Location" ? nil : item.title
        Task { _ = await handler(words) }
    }
}
