import AppKit
import ObjectiveC
import YcodeIDECore
import YcodeSimControl

/// Device Hub's fleet operations on macOS (docs/beta7/b7-pool.md §6), as on
/// Linux: a Ycode simulator's Pause or Resume, Save State…, Restore State ▸,
/// Resource Limits… and Return to Pool (in its context menu, after Open in
/// New Window), and a Pools section at the foot of the sidebar with each
/// pool's devices and Take Device. The items, rows and texts are
/// `FleetHubText`'s; the work is `FleetHub`'s, off the main thread, on the
/// simulator host `ycrun` uses. Ycode-only UI: HIG with Liquid Glass (the
/// pool cards are glass on macOS 26 and later).
@MainActor
public final class HubFleet {
    /// The host's last read.
    public internal(set) var snapshot = FleetHubSnapshot()
    /// The last action's outcome (shown under the pools).
    public internal(set) var status: String?
    public internal(set) var busy = false
    /// The host's fleet work (nil: none; the hub sets ycrun's host when it
    /// has a simulator host). Tests give a fake host.
    public var makeHub: (@Sendable () -> FleetHub?)?
    /// The read or action in flight (tests await it).
    public internal(set) var task: Task<Void, Never>?
    /// Asks for a state name (default: an alert with a text field); nil: cancelled.
    public var askStateName: (String, String) -> String? = { device, suggested in
        let a = NSAlert()
        a.messageText = "Save State of \(device)"
        a.informativeText = "The device's data and its last saved run are kept under this name. Restore State puts them back into a shut-down device of the same type and OS."
        let field = NSTextField(string: suggested)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        a.accessoryView = field
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        return a.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
    /// Asks for limits (default: an alert with Memory and CPUs); nil: cancelled.
    public var askLimits: (String, String, FleetLimits.DeviceLimits) -> FleetLimits.DeviceLimits? = { device, summary, current in
        let a = NSAlert()
        a.messageText = "Resource Limits of \(device)"
        a.informativeText = summary + "\nLimits apply from the device's next start."
        let memory = NSPopUpButton(), cpus = NSPopUpButton()
        memory.addItems(withTitles: FleetHubText.memoryChoices.map(FleetHubText.memoryTitle))
        cpus.addItems(withTitles: FleetHubText.cpuChoices.map(FleetHubText.cpuTitle))
        memory.selectItem(at: FleetHubText.memoryChoices.firstIndex(of: current.memory) ?? 0)
        cpus.selectItem(at: FleetHubText.cpuChoices.firstIndex(of: current.cpus) ?? 0)
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Memory:"), memory], [NSTextField(labelWithString: "CPUs:"), cpus]])
        grid.frame = NSRect(x: 0, y: 0, width: 260, height: 60)
        a.accessoryView = grid
        a.addButton(withTitle: "Apply")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        return .init(memory: FleetHubText.memoryChoices[memory.indexOfSelectedItem], cpus: FleetHubText.cpuChoices[cpus.indexOfSelectedItem])
    }
    var onChange: () -> Void = {}
    var polledAt: Date?
    var hub: FleetHub?

    public init() {}

    /// Reads the host now (or after `interval` seconds since the last read).
    @discardableResult
    public func refresh(interval: TimeInterval = 0) -> Task<Void, Never>? {
        guard let make = makeHub else { return nil }
        if let polledAt, Date().timeIntervalSince(polledAt) < interval { return nil }
        if task != nil, interval > 0 { return nil }
        polledAt = Date()
        let t = Task { [weak self] in
            let (hub, s) = await Task.detached { () -> (FleetHub?, FleetHubSnapshot?) in
                let h = make()
                return (h, h?.snapshot())
            }.value
            guard let self else { return }
            self.hub = hub
            if let s, s != self.snapshot {
                self.snapshot = s
                self.onChange()
            }
            self.task = nil
        }
        task = t
        return t
    }

    func device(_ r: DeviceRow) -> SimDevice? {
        guard let dir = r.deviceDirectory, var d = hub?.host.ctx.devices.first(where: { $0.directory == dir }) else { return nil }
        d.state = r.state == "Booted" ? .booted : .shutdown
        return d
    }

    public func items(for r: DeviceRow) -> [FleetHubText.Item] {
        guard r.isYcodeRemote, let d = device(r) else { return [] }
        return FleetHubText.items(for: d, running: r.state == "Booted", snapshot: snapshot)
    }

    /// Runs an item's action (Save State and Resource Limits ask first).
    @discardableResult
    public func perform(_ a: FleetHubText.Item.Action, on r: DeviceRow) -> Task<Void, Never>? {
        guard let hub, let d = device(r) else { return nil }
        switch a {
        case .saveState:
            guard let name = askStateName(r.name, FleetHub.defaultStateName(d)), !name.isEmpty else { return nil }
            return run { hub.perform(.saveState, on: d, stateName: name) }
        case .limits:
            guard let l = askLimits(r.name, FleetHubText.limitsSummary(d, snapshot), snapshot.limits(d.directory)) else { return nil }
            return run { hub.setLimits(l, for: d) }
        default:
            return run { hub.perform(a, on: d) }
        }
    }

    @discardableResult
    public func take(_ pool: String) -> Task<Void, Never>? {
        guard let hub else { return nil }
        return run { hub.take(pool) }
    }

    private func run(_ work: @escaping @Sendable () -> (Bool, String)) -> Task<Void, Never> {
        busy = true
        onChange()
        let t = Task { [weak self] in
            let (_, text) = await Task.detached { work() }.value
            guard let self else { return }
            self.busy = false
            if !text.isEmpty { self.status = text }
            self.polledAt = nil
            self.task = nil
            await self.refresh()?.value
            self.onChange()
        }
        task = t
        return t
    }
}

/// The sidebar's Pools section: a glass card per pool.
@MainActor
final class HubPoolsView: NSView {
    let stack = NSStackView()
    var onTake: (String) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 10, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        setAccessibilityLabel(FleetHubText.poolsSection)
        identifier = .init("hub-pools")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(_ fleet: HubFleet) {
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        let title = NSTextField(labelWithString: FleetHubText.poolsSection)
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .secondaryLabelColor
        stack.addArrangedSubview(title)
        let rows = FleetHubText.rows(fleet.snapshot)
        if rows.isEmpty {
            let none = NSTextField(wrappingLabelWithString: FleetHubText.noPools)
            none.font = .systemFont(ofSize: 11)
            none.textColor = .secondaryLabelColor
            stack.addArrangedSubview(none)
        }
        for r in rows {
            let card = card(r, busy: fleet.busy)
            stack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
        }
        if let s = fleet.status {
            let note = NSTextField(wrappingLabelWithString: s)
            note.font = .systemFont(ofSize: 11)
            note.textColor = .secondaryLabelColor
            note.identifier = .init("hub-pools-status")
            stack.addArrangedSubview(note)
        }
    }

    func card(_ r: FleetHubText.PoolRow, busy: Bool) -> NSView {
        let name = NSTextField(labelWithString: r.name)
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        let take = NSButton(title: FleetHubText.takeFromPool, target: self, action: #selector(takeChosen(_:)))
        // A text button in the accent colour, as on Linux (the card itself is the glass).
        take.isBordered = false
        take.isEnabled = r.canTake && !busy
        take.attributedTitle = NSAttributedString(string: FleetHubText.takeFromPool, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: take.isEnabled ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor,
        ])
        take.identifier = .init(r.name)
        let head = NSStackView(views: [name, NSView(), take])
        head.distribution = .fill
        let sub = NSTextField(labelWithString: r.subtitle)
        sub.font = .systemFont(ofSize: 11)
        sub.textColor = .secondaryLabelColor
        let dots = NSStackView(views: r.dots.map { d in
            let v = NSView(frame: NSRect(x: 0, y: 0, width: 8, height: 8))
            v.wantsLayer = true
            v.layer?.cornerRadius = 4
            v.layer?.backgroundColor = Self.color(d.kind).cgColor
            v.toolTip = d.help
            v.setAccessibilityElement(true)
            v.setAccessibilityLabel(d.help)
            v.widthAnchor.constraint(equalToConstant: 8).isActive = true
            v.heightAnchor.constraint(equalToConstant: 8).isActive = true
            return v
        })
        dots.spacing = 4
        let mem = NSTextField(labelWithString: r.memory)
        mem.font = .systemFont(ofSize: 10)
        mem.textColor = .secondaryLabelColor
        let dotRow = NSStackView(views: [dots, NSView(), mem])
        let summary = NSTextField(labelWithString: r.summary)
        summary.font = .systemFont(ofSize: 11)
        summary.textColor = .secondaryLabelColor
        let inner = NSStackView(views: [head, sub, dotRow, summary])
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 5
        inner.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        for v in [head, dotRow] { v.widthAnchor.constraint(equalTo: inner.widthAnchor, constant: -20).isActive = true }
        let box: NSView
        if #available(macOS 26, *) {
            let g = NSGlassEffectView()
            g.cornerRadius = 12
            g.contentView = inner
            box = g
        } else {
            let e = NSVisualEffectView()
            e.material = .popover
            e.wantsLayer = true
            e.layer?.cornerRadius = 12
            inner.translatesAutoresizingMaskIntoConstraints = false
            e.addSubview(inner)
            NSLayoutConstraint.activate([inner.topAnchor.constraint(equalTo: e.topAnchor), inner.bottomAnchor.constraint(equalTo: e.bottomAnchor),
                                         inner.leadingAnchor.constraint(equalTo: e.leadingAnchor), inner.trailingAnchor.constraint(equalTo: e.trailingAnchor)])
            box = e
        }
        box.identifier = .init("hub-pool-\(r.name)")
        box.setAccessibilityElement(true)
        box.setAccessibilityRole(.group)
        box.setAccessibilityLabel("Pool \(r.name): \(r.summary)")
        return box
    }

    static func color(_ k: FleetHubText.DotKind) -> NSColor {
        switch k {
        case .ready: .systemGreen
        case .leased: .systemBlue
        case .busy: .systemOrange
        case .paused: .systemGray
        case .failed: .systemRed
        }
    }

    @objc func takeChosen(_ sender: NSButton) { onTake(sender.identifier?.rawValue ?? "") }
}

extension DevicesController {
    // The fleet and the Pools view belong to this hub and go with it. They
    // were kept in tables keyed by `ObjectIdentifier(self)`, which outlived
    // the hub: a new hub allocated at a freed hub's address took over the
    // old fleet, whose `onChange` pointed at the freed hub, so the new
    // hub's Pools section never refreshed after an action (B7-CI-FLAKES).
    nonisolated(unsafe) private static var fleetKey: UInt8 = 0
    nonisolated(unsafe) private static var poolsViewKey: UInt8 = 0

    /// The hub's fleet state (one per window).
    public var fleet: HubFleet {
        let f = (objc_getAssociatedObject(self, &Self.fleetKey) as? HubFleet) ?? {
            let f = HubFleet()
            f.onChange = { [weak self] in self?.fleetChanged() }
            objc_setAssociatedObject(self, &Self.fleetKey, f, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return f
        }()
        // The host ycrun uses, once the workspace has given the hub its simulator host.
        if f.makeHub == nil, ycrunHost != nil { f.makeHub = { FleetHub.make() } }
        return f
    }

    /// The Pools section's view (after `installPoolsSection`).
    var poolsView: HubPoolsView? { objc_getAssociatedObject(self, &Self.poolsViewKey) as? HubPoolsView }

    /// The fleet items of a row's context menu.
    func fleetMenuItems(for r: DeviceRow) -> [NSMenuItem] {
        fleet.refresh(interval: 5)
        var out: [NSMenuItem] = []
        for i in fleet.items(for: r) {
            if i.separated { out.append(.separator()) }
            out.append(menuItem(i, r))
        }
        return out
    }

    private func menuItem(_ i: FleetHubText.Item, _ r: DeviceRow) -> NSMenuItem {
        let m = NSMenuItem(title: i.title, action: i.action == nil ? nil : #selector(fleetItemChosen(_:)), keyEquivalent: "")
        m.target = self
        m.representedObject = FleetChoice(action: i.action, row: r)
        m.isEnabled = i.enabled && !fleet.busy
        if !i.children.isEmpty {
            let sub = NSMenu(title: i.title)
            sub.autoenablesItems = false
            for c in i.children { sub.addItem(menuItem(c, r)) }
            m.submenu = sub
        }
        return m
    }

    @objc func fleetItemChosen(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? FleetChoice, let a = c.action else { return }
        fleet.perform(a, on: c.row)
    }

    /// Adds the Pools section at the foot of the sidebar, over the table's last rows (the table scrolls above it).
    func installPoolsSection(in root: NSView, scroll: NSScrollView) {
        let v = HubPoolsView()
        v.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: root.leadingAnchor), v.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            v.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        v.onTake = { [weak self] pool in self?.fleet.take(pool) }
        objc_setAssociatedObject(self, &Self.poolsViewKey, v, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        scroll.automaticallyAdjustsContentInsets = false
        v.update(fleet)
        fleetChanged()
        fleet.refresh()
        // Every 5 seconds while the hub shows.
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] timer in
            guard self != nil else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                guard let self, self.table.window?.isVisible == true else { return }
                self.fleet.refresh(interval: 4.5)
            }
        }
    }

    func fleetChanged() {
        guard let v = poolsView else { return }
        v.update(fleet)
        v.layoutSubtreeIfNeeded()
        if let scroll = table.enclosingScrollView { scroll.contentInsets.bottom = v.fittingSize.height }
    }
}

/// A fleet menu item's choice.
final class FleetChoice: NSObject {
    let action: FleetHubText.Item.Action?
    let row: DeviceRow
    init(action: FleetHubText.Item.Action?, row: DeviceRow) {
        self.action = action
        self.row = row
    }
}
