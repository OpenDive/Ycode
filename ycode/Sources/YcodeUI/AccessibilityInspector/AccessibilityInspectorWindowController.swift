import AppKit
import YcodeIDECore
import YcodeSimFeatures
import YcodeSimControl

/// Ycode ▸ Open Developer Tool ▸ Accessibility Inspector (macOS;
/// `specs/ide/accessibility-inspector.md`): the toolbar (target and
/// process menus, Target an element, refresh, the contrast calculator, the
/// Inspection / Audit / Settings switcher), the target's screen at the left
/// with the highlights (Ycode's addition), and the section at the right. A
/// window inside the IDE, not a separate app (see b7-axinspect.md). One to one
/// with the Linux `AccessibilityInspectorWindowView`; both read
/// `AXInspectorModel` and `AXInspectorLayout`.
@MainActor
public final class AccessibilityInspectorWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    public let model: AXInspectorModel
    public let screenView: AXInspectorScreenView
    public let targetMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    public let processMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    public let pointerButton = NSButton()
    public let refreshButton = NSButton()
    public let calculatorButton = NSButton()
    public let paneControl = NSSegmentedControl(images: AXInspectorModel.Pane.allCases.map {
        NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.title) ?? NSImage()
    }, trackingMode: .selectOne, target: nil, action: nil)
    public let statusLabel = NSTextField(labelWithString: "")
    /// "Target application changed." under the toolbar (§2).
    public let noteLabel = NSTextField(labelWithString: "")
    /// The pane's rows (rebuilt when what they show changes).
    public let paneStack = NSStackView()
    let paneScroll = NSScrollView()
    private var paneKey = ""
    private var keyMonitor: Any?

    /// The one window (Open Developer Tool brings it forward).
    public private(set) static var shared: AccessibilityInspectorWindowController?
    /// The data source for a new window (tests and the fixture replace it).
    public static var makeSource: () -> AXInspectorSource = {
        AXInspectorLiveSource.register()
        return AXInspectorSources.standard()
    }

    public init(source: AXInspectorSource) {
        model = AXInspectorModel(source: source)
        screenView = AXInspectorScreenView(model: model)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: AXInspectorLayout.windowWidth, height: AXInspectorLayout.windowHeight),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = AXInspectorConstants.windowTitle
        window.minSize = NSSize(width: AXInspectorLayout.minWidth, height: AXInspectorLayout.minHeight)
        window.toolbarStyle = .unified
        // The toolbar needs the title's room (as the Linux bar, which has none).
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("YcodeAccessibilityInspector")
        super.init(window: window)
        window.delegate = self
        build()
        model.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Opens the window (or brings it forward) and lists the targets.
    @discardableResult
    public static func show() -> AccessibilityInspectorWindowController {
        let w = shared ?? AccessibilityInspectorWindowController(source: makeSource())
        shared = w
        w.showWindow(nil)
        Task { await w.model.refreshTargets() }
        return w
    }

    public func windowWillClose(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if Self.shared === self { Self.shared = nil }
    }

    // MARK: Layout

    private func build() {
        guard let window, let content = window.contentView else { return }
        let toolbar = NSToolbar(identifier: "YcodeAccessibilityInspectorToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar

        targetMenu.target = self
        targetMenu.action = #selector(chooseTarget(_:))
        targetMenu.setAccessibilityLabel("Target")
        processMenu.target = self
        processMenu.action = #selector(chooseProcess(_:))
        processMenu.setAccessibilityLabel("Process")
        configure(pointerButton, AXInspectorLayout.pointerSymbol, AXInspectorConstants.pointerHelp, #selector(togglePointer(_:)))
        pointerButton.setButtonType(.pushOnPushOff)
        configure(refreshButton, AXInspectorLayout.refreshSymbol, AXInspectorConstants.refreshHelp, #selector(refreshTarget(_:)))
        configure(calculatorButton, AXInspectorLayout.calculatorSymbol, "\(AXInspectorConstants.calculatorMenu) (\(AXInspectorConstants.calculatorKey))",
                  #selector(toggleCalculator(_:)))
        calculatorButton.setButtonType(.pushOnPushOff)
        paneControl.target = self
        paneControl.action = #selector(choosePane(_:))
        paneControl.selectedSegment = 0
        for p in AXInspectorModel.Pane.allCases { paneControl.setToolTip(p.title, forSegment: p.rawValue) }
        paneControl.setAccessibilityLabel("Section")
        noteLabel.font = .systemFont(ofSize: AXInspectorLayout.captionFontSize, weight: .medium)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.alignment = .center
        noteLabel.wantsLayer = true
        noteLabel.drawsBackground = true
        noteLabel.backgroundColor = .controlBackgroundColor
        noteLabel.isHidden = true
        noteLabel.setAccessibilityIdentifier("axinspect note")

        // The screen column.
        let screenColumn = NSView()
        let background = NSVisualEffectView()
        background.material = .sidebar
        background.blendingMode = .behindWindow
        statusLabel.font = .systemFont(ofSize: AXInspectorLayout.captionFontSize)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setAccessibilityIdentifier("axinspect status")
        for v in [background, screenView, statusLabel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            screenColumn.addSubview(v)
        }
        // The pane.
        paneStack.orientation = .vertical
        paneStack.alignment = .leading
        paneStack.spacing = 0
        paneStack.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 16, right: 0)
        let document = AXFlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        paneStack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(paneStack)
        paneScroll.documentView = document
        paneScroll.hasVerticalScroller = true
        paneScroll.drawsBackground = false
        let divider = NSBox()
        divider.boxType = .separator
        for v in [screenColumn, divider, paneScroll, noteLabel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        let top = window.contentLayoutGuide as? NSLayoutGuide
        let topAnchor = top?.topAnchor ?? content.topAnchor
        let status = AXInspectorLayout.statusHeight
        NSLayoutConstraint.activate([
            screenColumn.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            screenColumn.topAnchor.constraint(equalTo: topAnchor),
            screenColumn.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            screenColumn.widthAnchor.constraint(equalToConstant: AXInspectorLayout.screenColumnWidth),
            background.leadingAnchor.constraint(equalTo: screenColumn.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: screenColumn.trailingAnchor),
            background.topAnchor.constraint(equalTo: screenColumn.topAnchor),
            background.bottomAnchor.constraint(equalTo: screenColumn.bottomAnchor),
            screenView.leadingAnchor.constraint(equalTo: screenColumn.leadingAnchor),
            screenView.trailingAnchor.constraint(equalTo: screenColumn.trailingAnchor),
            screenView.topAnchor.constraint(equalTo: screenColumn.topAnchor),
            screenView.bottomAnchor.constraint(equalTo: statusLabel.topAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: screenColumn.leadingAnchor, constant: AXInspectorLayout.screenPadding),
            statusLabel.trailingAnchor.constraint(equalTo: screenColumn.trailingAnchor, constant: -AXInspectorLayout.screenPadding),
            statusLabel.bottomAnchor.constraint(equalTo: screenColumn.bottomAnchor, constant: -6),
            statusLabel.heightAnchor.constraint(equalToConstant: status - 8),
            divider.leadingAnchor.constraint(equalTo: screenColumn.trailingAnchor),
            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            paneScroll.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            paneScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            paneScroll.topAnchor.constraint(equalTo: topAnchor),
            paneScroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            document.widthAnchor.constraint(equalTo: paneScroll.contentView.widthAnchor),
            paneStack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            paneStack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            paneStack.topAnchor.constraint(equalTo: document.topAnchor),
            paneStack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            noteLabel.leadingAnchor.constraint(equalTo: paneScroll.leadingAnchor),
            noteLabel.trailingAnchor.constraint(equalTo: paneScroll.trailingAnchor),
            noteLabel.topAnchor.constraint(equalTo: topAnchor),
            noteLabel.heightAnchor.constraint(equalToConstant: AXInspectorLayout.statusHeight),
        ])
        // ⌥Space toggles Target an element; ⌃⌘← / ⌃⌘→ move; ⌥⌘C the calculator.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            return self.handleKey(e) ? nil : e
        }
    }

    /// The window's keys; true when handled.
    @discardableResult
    public func handleKey(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        if mods == .option, e.charactersIgnoringModifiers == " " {
            model.isInspecting.toggle()
            return true
        }
        if mods == [.option, .command], e.keyCode == 8 {   // C
            model.isCalculatorShown.toggle()
            return true
        }
        if mods == [.control, .command] {
            switch e.keyCode {
            case 123: model.selectPrevious(); return true
            case 124: model.selectNext(); return true
            default: break
            }
        }
        return false
    }

    private func configure(_ b: NSButton, _ symbol: String, _ help: String, _ action: Selector) {
        b.bezelStyle = .texturedRounded
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
        b.toolTip = help
        b.target = self
        b.action = action
        b.setAccessibilityLabel(help)
    }

    // MARK: Toolbar

    static let itemIDs: [NSToolbarItem.Identifier] = [
        .init("target"), .init("process"), .init("pointer"), .init("refresh"), .flexibleSpace, .init("calculator"), .init("panes"),
    ]

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.itemIDs }
    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.itemIDs }

    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id.rawValue {
        case "target":
            targetMenu.widthAnchor.constraint(equalToConstant: AXInspectorLayout.targetMenuWidth).isActive = true
            item.view = targetMenu
            item.label = "Target"
        case "process":
            processMenu.widthAnchor.constraint(equalToConstant: AXInspectorLayout.processMenuWidth).isActive = true
            item.view = processMenu
            item.label = "Process"
        case "pointer": item.view = pointerButton; item.label = "Target an element"
        case "refresh": item.view = refreshButton; item.label = "Refresh"
        case "calculator": item.view = calculatorButton; item.label = AXInspectorConstants.calculatorTitle
        case "panes": item.view = paneControl; item.label = "Section"
        default: return nil
        }
        return item
    }

    // MARK: Actions

    @objc func chooseTarget(_ sender: NSPopUpButton) {
        let i = sender.indexOfSelectedItem
        guard model.targets.indices.contains(i) else { return }
        let t = model.targets[i]
        Task { await model.choose(t) }
    }

    @objc func chooseProcess(_ sender: NSPopUpButton) {
        if let t = sender.titleOfSelectedItem { model.process = t }
    }

    @objc func togglePointer(_ sender: Any?) { model.isInspecting.toggle() }
    @objc func toggleCalculator(_ sender: Any?) { model.isCalculatorShown.toggle() }
    @objc func refreshTarget(_ sender: Any?) { Task { await model.refreshTargets() } }
    @objc func choosePane(_ sender: NSSegmentedControl) {
        model.pane = AXInspectorModel.Pane(rawValue: sender.selectedSegment) ?? .inspection
    }

    // MARK: Refresh

    /// What the pane shows; the rows are built again only when it changes
    /// (hovering redraws the screen alone).
    var currentPaneKey: String {
        var k = "\(model.pane.rawValue)|\(model.selectedID ?? "")|\(model.collapsedSections.sorted())|\(model.runs.map(\.number))|"
        k += "\(model.expandedIssues.sorted())|\(model.fixShownIssues.sorted())|\(model.captureShownIssues.sorted())|\(model.selectedIssueID ?? "")|"
        k += "\(model.settings)|\(model.auditKinds.map(\.rawValue).sorted())|\(model.target?.id ?? "")|\(model.isLoading)|\(model.isAuditing)|"
        k += "\(model.grouping)|\(model.showsIgnored)|\(model.isConfirmingClear)|\(model.isPreviewShown)|\(model.autoInteract)|"
        k += "\(model.isAutoNavigating)|\(model.notifications.count)|\(model.isCalculatorShown)|\(model.calculator)|\(model.unavailable ?? "")"
        if let s = model.snapshot { k += "|\(s.allElements.map { "\($0.id)=\($0.value ?? "")\($0.traits.count)" }.joined())" }
        return k
    }

    func refresh() {
        // Target menu.
        let titles = model.targets.isEmpty ? [AXInspectorConstants.noTarget] : model.targets.map(\.title)
        if targetMenu.itemTitles != titles {
            targetMenu.removeAllItems()
            targetMenu.addItems(withTitles: titles)
        }
        if let t = model.target, let i = model.targets.firstIndex(of: t) { targetMenu.selectItem(at: i) }
        targetMenu.isEnabled = !model.targets.isEmpty
        if processMenu.itemTitles != model.processes {
            processMenu.removeAllItems()
            processMenu.addItems(withTitles: model.processes)
        }
        processMenu.selectItem(withTitle: model.process)
        processMenu.isEnabled = model.target != nil
        pointerButton.state = model.isInspecting ? .on : .off
        pointerButton.contentTintColor = model.isInspecting ? .controlAccentColor : nil
        pointerButton.isEnabled = model.snapshot != nil
        calculatorButton.state = model.isCalculatorShown ? .on : .off
        paneControl.selectedSegment = model.pane.rawValue
        statusLabel.stringValue = model.status
        noteLabel.stringValue = model.note ?? ""
        noteLabel.isHidden = model.note == nil
        screenView.needsDisplay = true
        window?.invalidateCursorRects(for: screenView)
        let key = currentPaneKey
        guard key != paneKey else { return }
        paneKey = key
        rebuildPane()
    }

    func rebuildPane() {
        paneStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        AXInspectorPaneViews.targets.removeAll()
        var rows: [NSView] = model.isCalculatorShown ? AXInspectorPaneViews.calculator(model) : []
        switch model.pane {
        case .inspection: rows += AXInspectorPaneViews.inspection(model)
        case .audit: rows += AXInspectorPaneViews.audit(model)
        case .settings: rows += AXInspectorPaneViews.settings(model)
        }
        for r in rows {
            paneStack.addArrangedSubview(r)
            r.leadingAnchor.constraint(equalTo: paneStack.leadingAnchor).isActive = true
            r.trailingAnchor.constraint(equalTo: paneStack.trailingAnchor).isActive = true
        }
    }
}

/// A flipped container (the pane's rows start at the top).
final class AXFlippedView: NSView {
    override var isFlipped: Bool { true }
}
