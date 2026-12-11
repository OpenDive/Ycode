import AppKit
import YcodeSimFeatures

/// The Network inspector window, "Network — <device>"
/// (docs/beta7/b7-netinspect.md §UI), over the `NetInspectorCore` the
/// Linux window shares (`ShellNetInspectorModel`): a toolbar (Pause or
/// Resume Capture, Clear, Requests | Mocks, the app pop-up, Other Traffic,
/// Export HAR…, the filter), the Requests or Mocks pane, and a status bar.
/// It reads the device's capture every `refreshInterval` seconds while it
/// is open. Xcode has no network inspector: this is Ycode-only UI, laid out
/// by the HIG in the OS 26 Liquid Glass language (a unified toolbar, whose
/// items the system puts on glass).
@MainActor
public final class NetInspectorWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSSearchFieldDelegate {
    /// The one Network window (as on Linux, `ShellNetInspectorModel.shared`).
    static var shared: NetInspectorWindowController?

    public private(set) var core: NetInspectorCore?
    /// Why the window has nothing to show (no Ycode simulator).
    public private(set) var placeholder: String? = NetInspectorTexts.notYcode
    /// A message under the Mocks form (a refused value, a failed write).
    public private(set) var formMessage: String?
    /// Where Copy URL and Copy as cURL write (tests use a private pasteboard).
    public var pasteboard = NSPasteboard.general

    public let pauseButton = NSButton()
    public let clearButton = NSButton()
    public let paneControl = NSSegmentedControl(labels: [NetInspectorTexts.requests, NetInspectorTexts.mocks], trackingMode: .selectOne,
                                                target: nil, action: nil)
    public let appButton = NSPopUpButton(frame: .zero, pullsDown: false)
    public let socketsButton = NSButton()
    public let exportButton = NSButton()
    public let filterField = NSSearchField()
    public let requests = NetRequestsPane()
    public let mocks = NetMocksPane()
    public let statusLabel = NSTextField(labelWithString: "")
    public let placeholderView = NetEmptyStateView()
    let statusBar = NSView()
    private var poller: Timer?
    private var reading = false
    private var shownApps: [String] = []

    public init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: NetInspectorLayout.windowWidth, height: NetInspectorLayout.windowHeight),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = NetInspectorTexts.windowTitle
        window.minSize = NSSize(width: NetInspectorLayout.minWidth, height: NetInspectorLayout.minHeight)
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .automatic
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.delegate = self
        requests.inspector = self
        requests.detail.inspector = self
        mocks.inspector = self
        build()
        reloadUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Opening

    /// Opens (or reuses) the Network window for a device's store.
    @discardableResult
    public static func open(store: NetDeviceStore, device: String) -> NetInspectorWindowController {
        let w = shared ?? NetInspectorWindowController()
        shared = w
        w.show(store: store, device: device)
        w.present()
        return w
    }

    /// Opens the Network window with nothing to inspect (the run is not on a Ycode simulator).
    @discardableResult
    public static func openPlaceholder(_ text: String = NetInspectorTexts.notYcode) -> NetInspectorWindowController {
        let w = shared ?? NetInspectorWindowController()
        shared = w
        w.showPlaceholder(text)
        w.present()
        return w
    }

    /// Shows a device's capture and starts reading it.
    public func show(store: NetDeviceStore, device: String) {
        let c = NetInspectorCore(store: store, deviceName: device)
        c.changed = { [weak self] in self?.reloadUI() }
        core = c
        placeholder = nil
        formMessage = nil
        filterField.stringValue = ""
        window?.title = NetInspectorTexts.title(device: device)
        reloadUI()
        startPolling()
    }

    public func showPlaceholder(_ text: String) {
        stopPolling()
        core = nil
        placeholder = text
        window?.title = NetInspectorTexts.windowTitle
        reloadUI()
    }

    public func present() {
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        window?.layoutIfNeeded()
        requests.placeDivider()
        if core != nil, poller == nil { startPolling() }
    }

    public func windowWillClose(_ notification: Notification) { stopPolling() }

    // MARK: Reading

    /// Reads the capture now (off the main actor) and applies it, after a
    /// read already under way (two reads from one offset would count its
    /// bytes twice).
    public func refresh() async {
        while reading { try? await Task.sleep(for: .milliseconds(10)) }
        await refreshIfIdle()
    }

    /// The timer's read: skipped while one is under way.
    func refreshIfIdle() async {
        guard let c = core, !reading else { return }
        reading = true
        defer { reading = false }
        await c.refresh()
    }

    /// Whether the window reads the capture on a timer.
    public var isPolling: Bool { poller != nil }

    func startPolling() {
        poller?.invalidate()
        poller = Timer.scheduledTimer(withTimeInterval: NetInspectorLayout.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.refreshIfIdle() }
            }
        }
        Task { await refreshIfIdle() }
    }

    func stopPolling() {
        poller?.invalidate()
        poller = nil
    }

    // MARK: Layout

    private func build() {
        guard let window, let content = window.contentView else { return }
        let toolbar = NSToolbar(identifier: "YcodeNetworkInspectorToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar

        func toolButton(_ b: NSButton, _ symbol: String, _ text: String, _ action: Selector) {
            b.bezelStyle = .toolbar
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
            b.imagePosition = .imageOnly
            b.toolTip = text
            b.setAccessibilityLabel(text)
            b.target = self
            b.action = action
        }
        toolButton(pauseButton, NetInspectorTexts.pauseSymbol, NetInspectorTexts.pause, #selector(pauseClicked(_:)))
        toolButton(clearButton, NetInspectorTexts.clearSymbol, NetInspectorTexts.clear, #selector(clearClicked(_:)))
        toolButton(exportButton, NetInspectorTexts.exportSymbol, NetInspectorTexts.exportHAR, #selector(exportClicked(_:)))
        paneControl.target = self
        paneControl.action = #selector(paneChosen(_:))
        paneControl.selectedSegment = 0
        paneControl.setAccessibilityLabel("Pane")
        appButton.target = self
        appButton.action = #selector(appChosen(_:))
        appButton.toolTip = NetInspectorTexts.app
        appButton.widthAnchor.constraint(equalToConstant: CGFloat(NetInspectorLayout.appMenuWidth)).isActive = true
        socketsButton.title = NetInspectorTexts.showSockets
        socketsButton.bezelStyle = .toolbar
        socketsButton.setButtonType(.pushOnPushOff)
        socketsButton.toolTip = NetInspectorTexts.showSocketsHelp
        socketsButton.target = self
        socketsButton.action = #selector(socketsClicked(_:))
        filterField.placeholderString = NetInspectorTexts.filterPlaceholder
        filterField.delegate = self
        filterField.sendsSearchStringImmediately = true
        filterField.target = self
        filterField.action = #selector(filterChanged(_:))
        filterField.widthAnchor.constraint(equalToConstant: CGFloat(NetInspectorLayout.filterWidth)).isActive = true

        // The status bar.
        let line = NSBox()
        line.boxType = .separator
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        for v in [line, statusLabel] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            statusBar.addSubview(v)
        }
        let views: [NSView] = [requests, mocks, placeholderView, statusBar]
        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        let top = content.safeAreaLayoutGuide.topAnchor
        NSLayoutConstraint.activate([
            statusBar.leadingAnchor.constraint(equalTo: content.leadingAnchor), statusBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: CGFloat(NetInspectorLayout.statusBarHeight)),
            line.topAnchor.constraint(equalTo: statusBar.topAnchor), line.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusBar.trailingAnchor, constant: -10),
            statusLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
        ])
        for v in [requests, mocks, placeholderView] as [NSView] {
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: top), v.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: content.trailingAnchor), v.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            ])
        }
    }

    // MARK: Toolbar

    static let pauseItem = NSToolbarItem.Identifier("net.pause")
    static let clearItem = NSToolbarItem.Identifier("net.clear")
    static let paneItem = NSToolbarItem.Identifier("net.pane")
    static let appItem = NSToolbarItem.Identifier("net.app")
    static let socketsItem = NSToolbarItem.Identifier("net.sockets")
    static let exportItem = NSToolbarItem.Identifier("net.export")
    static let filterItem = NSToolbarItem.Identifier("net.filter")

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.pauseItem, Self.clearItem, Self.paneItem, .flexibleSpace, Self.appItem, Self.socketsItem, Self.exportItem, Self.filterItem]
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let table: [NSToolbarItem.Identifier: (NSView, String)] = [
            Self.pauseItem: (pauseButton, NetInspectorTexts.pause), Self.clearItem: (clearButton, NetInspectorTexts.clear),
            Self.paneItem: (paneControl, "Pane"), Self.appItem: (appButton, NetInspectorTexts.app),
            Self.socketsItem: (socketsButton, NetInspectorTexts.showSockets), Self.exportItem: (exportButton, NetInspectorTexts.exportHAR),
            Self.filterItem: (filterField, NetInspectorTexts.filterPlaceholder),
        ]
        guard let (view, label) = table[id] else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.view = view
        item.label = label
        return item
    }

    // MARK: Showing

    func reloadUI() {
        let c = core
        placeholderView.set(placeholder ?? "", "")
        placeholderView.isHidden = c != nil
        for b in [pauseButton, clearButton, exportButton, socketsButton] { b.isEnabled = c != nil }
        paneControl.isEnabled = c != nil
        appButton.isEnabled = c != nil
        filterField.isEnabled = c != nil
        guard let c else {
            requests.isHidden = true
            mocks.isHidden = true
            statusLabel.stringValue = ""
            return
        }
        let text = c.paused ? NetInspectorTexts.resume : NetInspectorTexts.pause
        pauseButton.image = NSImage(systemSymbolName: c.paused ? NetInspectorTexts.resumeSymbol : NetInspectorTexts.pauseSymbol, accessibilityDescription: text)
        pauseButton.toolTip = text
        pauseButton.setAccessibilityLabel(text)
        window?.toolbar?.items.first { $0.itemIdentifier == Self.pauseItem }?.label = text
        paneControl.selectedSegment = c.pane == .requests ? 0 : 1
        let apps = c.apps
        if apps != shownApps || appButton.numberOfItems == 0 {
            shownApps = apps
            appButton.removeAllItems()
            appButton.addItem(withTitle: NetInspectorTexts.allApps)
            for a in apps {
                appButton.addItem(withTitle: a)
                appButton.lastItem?.representedObject = a
            }
        }
        if let a = c.app, let i = apps.firstIndex(of: a) { appButton.selectItem(at: i + 1) } else { appButton.selectItem(at: 0) }
        socketsButton.state = c.showSockets ? .on : .off
        if filterField.stringValue != c.filter, filterField.currentEditor() == nil { filterField.stringValue = c.filter }
        requests.isHidden = c.pane != .requests
        mocks.isHidden = c.pane != .mocks
        if c.pane == .requests { requests.update(c) } else { mocks.update(c, message: formMessage) }
        statusLabel.stringValue = c.error.map { NetInspectorTexts.unreachable + ": " + $0 } ?? c.statusText
        statusLabel.textColor = c.error == nil ? .secondaryLabelColor : .systemRed
    }

    // MARK: Actions

    /// Runs a store action, then reads again.
    func perform(_ work: @MainActor (NetInspectorCore) async throws -> Void) async {
        guard let c = core else { return }
        do {
            try await work(c)
            formMessage = nil
        } catch {
            formMessage = "\(error)"
        }
        await refresh()
        reloadUI()
    }

    public func togglePause() async { await perform { try await $0.setPaused(!$0.paused) } }
    public func clear() async { await perform { try await $0.clear() } }

    public func setPane(_ p: NetInspectorCore.Pane) { core?.show(p) }
    public func setTab(_ t: NetInspectorCore.DetailTab) { core?.show(t) }
    public func select(_ id: String?) { core?.select(id) }

    public func setApp(_ app: String?) {
        core?.app = app
        reloadUI()
    }

    public func setShowSockets(_ on: Bool) {
        core?.showSockets = on
        reloadUI()
    }

    public func setFilter(_ text: String) {
        core?.filter = text
        reloadUI()
    }

    /// Writes the HAR of the shown requests to `url`.
    @discardableResult
    public func exportHAR(to url: URL) -> Bool {
        guard let c = core else { return false }
        return (try? c.har().write(to: url, options: .atomic)) != nil
    }

    public func mockThis(_ id: String) {
        guard let c = core, let r = c.capture.records.first(where: { $0.id == id }), r.kind == .http else { return }
        formMessage = nil
        c.newRule(from: r)
    }

    public func copyURL(_ id: String) {
        guard let r = core?.capture.records.first(where: { $0.id == id }) else { return }
        pasteboard.clearContents()
        pasteboard.setString(r.url, forType: .string)
    }

    public func copyCurl(_ id: String) {
        guard let r = core?.capture.records.first(where: { $0.id == id }) else { return }
        pasteboard.clearContents()
        pasteboard.setString(NetInspectorCore.curl(r), forType: .string)
    }

    public func addRule() {
        formMessage = nil
        core?.newRule()
    }

    public func selectRule(_ id: String?) {
        formMessage = nil
        core?.selectRule(id)
    }

    /// Saves the form's rule; a refused value shows under the form.
    public func applyDraft() async {
        guard let c = core else { return }
        mocks.readForm()
        do { formMessage = try await c.applyDraft() } catch { formMessage = "\(error)" }
        reloadUI()
    }

    public func revertDraft() {
        guard let c = core else { return }
        formMessage = nil
        if c.draft?.isNew == true { c.selectRule(nil) } else { c.selectRule(c.selectedRuleID) }
    }

    /// The − button: removes the selected rule (an unsaved one is dropped).
    public func removeSelectedRule() async {
        guard let c = core, let id = c.selectedRuleID else { return }
        if c.draft?.isNew == true, c.draft?.rule.id == id {
            formMessage = nil
            c.selectRule(nil)
            return
        }
        await perform { try await $0.removeRule(id) }
    }

    public func setRule(_ id: String, enabled: Bool) async {
        await perform { try await $0.setRule(id, enabled: enabled) }
    }

    // MARK: Control actions

    @objc func pauseClicked(_ sender: Any?) { Task { await togglePause() } }
    @objc func clearClicked(_ sender: Any?) { Task { await clear() } }
    @objc func paneChosen(_ c: NSSegmentedControl) { setPane(c.selectedSegment == 0 ? .requests : .mocks) }
    @objc func appChosen(_ p: NSPopUpButton) { setApp(p.selectedItem?.representedObject as? String) }
    @objc func socketsClicked(_ b: NSButton) { setShowSockets(b.state == .on) }
    @objc func filterChanged(_ f: NSSearchField) { setFilter(f.stringValue) }
    public func controlTextDidChange(_ obj: Notification) { setFilter(filterField.stringValue) }

    /// Export HAR…: a save panel on the window, only when a person clicks.
    @objc func exportClicked(_ sender: Any?) {
        guard let window, core != nil, window.isVisible else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (core?.deviceName ?? "Network").replacingOccurrences(of: "/", with: "-") + ".har"
        panel.allowedContentTypes = [.init(filenameExtension: "har") ?? .json]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { _ = self?.exportHAR(to: url) }
        }
    }

    // MARK: Snapshot

    /// Writes a PNG of the window's contents (toolbar and content) without
    /// putting it on a display.
    @discardableResult
    public func writeSnapshot(to url: URL) -> Bool {
        guard let window, let view = window.contentView?.superview ?? window.contentView else { return false }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: url)) != nil
    }
}
