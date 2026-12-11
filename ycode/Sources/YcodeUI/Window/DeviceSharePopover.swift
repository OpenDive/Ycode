import AppKit
import Observation
import YcodeIDECore
import YcodeSimControl
import YcodeSimShare

/// Share… (Device Hub's More Actions and a running device's row menu): the
/// popover that makes a link to the device's live screen (View Only or Full
/// Control, how long it lasts, this computer or the network), copies it,
/// lists the active links (Revoke) and who is connected, and stops sharing.
/// Ycode-only UI (no counterpart in Xcode): the HIG's popover in the OS 26
/// look; the same layout and wording as the Linux IDE's
/// (`SharePopoverSpec`, docs/beta7/b7-share.md).
@MainActor
public final class DeviceShareViewController: NSViewController {
    public let model: SharePanelModel
    private let stack = NSStackView()
    let segments = NSSegmentedControl(labels: ShareMode.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    let expiry = NSPopUpButton()
    let network = NSButton(checkboxWithTitle: SharePopoverSpec.networkLabel, target: nil, action: nil)
    let create = NSButton(title: SharePopoverSpec.createTitle, target: nil, action: nil)
    private(set) var copyButton: NSButton?
    private(set) var linkField: NSTextField?
    private(set) var revokeButtons: [NSButton] = []
    private var timer: Timer?

    public init(model: SharePanelModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    public override func loadView() {
        let root = NSVisualEffectView()
        root.material = .popover
        root.blendingMode = .behindWindow
        root.state = .followsWindowActiveState
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = SharePopoverSpec.sectionSpacing
        stack.edgeInsets = NSEdgeInsets(top: SharePopoverSpec.padding, left: SharePopoverSpec.padding, bottom: SharePopoverSpec.padding, right: SharePopoverSpec.padding)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor), stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor), stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: SharePopoverSpec.width),
        ])
        segments.target = self
        segments.action = #selector(modeChanged(_:))
        segments.setAccessibilityLabel(SharePopoverSpec.accessLabel)
        expiry.target = self
        expiry.action = #selector(expiryChanged(_:))
        for s in ShareDuration.choices { expiry.addItem(withTitle: SharePanelModel.expiryTitle(s)) }
        network.target = self
        network.action = #selector(networkChanged(_:))
        create.target = self
        create.action = #selector(createClicked(_:))
        create.keyEquivalent = "\r"
        create.controlSize = .large
        // The popover's one prominent action (HIG): the accent colour, as a default button is.
        create.bezelColor = .controlAccentColor
        create.contentTintColor = .white
        fullWidth(create)
        view = root
        render()
        observe()
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        Task { await model.refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; Task { await self.model.refresh() } }
        }
    }

    public override func viewDidDisappear() {
        super.viewDidDisappear()
        timer?.invalidate()
        timer = nil
    }

    private func observe() {
        withObservationTracking {
            _ = (model.listing, model.lastLink, model.busy, model.failure, model.copied, model.target, model.mode, model.onNetwork, model.expiry)
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.render(); self?.observe() }
        }
    }

    // MARK: Building

    static func label(_ s: String, size: CGFloat = 11, weight: NSFont.Weight = .regular, secondary: Bool = false, wraps: Bool = false) -> NSTextField {
        let l = wraps ? NSTextField(wrappingLabelWithString: s) : NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = secondary ? .secondaryLabelColor : .labelColor
        if wraps { l.preferredMaxLayoutWidth = SharePopoverSpec.width - 2 * SharePopoverSpec.padding }
        l.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        return l
    }

    /// A row's symbol: 12-point, secondary, in a 16-point column.
    static func sizeGlyph(_ g: NSImageView) {
        g.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        g.contentTintColor = .secondaryLabelColor
        g.translatesAutoresizingMaskIntoConstraints = false
        g.widthAnchor.constraint(equalToConstant: 16).isActive = true
    }

    private func row(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let r = NSStackView(views: views)
        r.orientation = .horizontal
        r.spacing = spacing
        r.alignment = .centerY
        return r
    }

    private func fullWidth(_ v: NSView) {
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: SharePopoverSpec.width - 2 * SharePopoverSpec.padding).isActive = true
    }

    private func header(_ s: String) -> NSTextField { Self.label(s, size: 11, weight: .semibold, secondary: true) }

    func render() {
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        revokeButtons = []
        copyButton = nil
        linkField = nil
        let name = model.target?.name ?? "Device"
        let title = Self.label(SharePopoverSpec.title(name), size: 13, weight: .semibold)
        let subtitle = Self.label(model.isShared ? model.summary : SharePopoverSpec.intro, secondary: true, wraps: true)
        let head = NSStackView(views: [title, subtitle])
        head.orientation = .vertical
        head.alignment = .leading
        head.spacing = 3
        stack.addArrangedSubview(head)

        guard model.target != nil else {
            stack.addArrangedSubview(Self.label(SharePopoverSpec.notRunning, secondary: true))
            return
        }

        // The new link's settings.
        segments.selectedSegment = ShareMode.allCases.firstIndex(of: model.mode) ?? 0
        expiry.selectItem(at: ShareDuration.choices.firstIndex(of: model.expiry) ?? 1)
        network.state = model.onNetwork ? .on : .off
        let labelWidth: CGFloat = 86
        let access = Self.label(SharePopoverSpec.accessLabel)
        let expires = Self.label(SharePopoverSpec.expiryLabel)
        for l in [access, expires] {
            l.alignment = .right
            l.translatesAutoresizingMaskIntoConstraints = false
            l.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        }
        let settings = NSStackView(views: [row([access, segments]), row([expires, expiry])])
        settings.orientation = .vertical
        settings.alignment = .leading
        settings.spacing = SharePopoverSpec.rowSpacing
        stack.addArrangedSubview(settings)
        let note = Self.label(model.onNetwork ? SharePopoverSpec.networkNote : SharePopoverSpec.localNote, secondary: true, wraps: true)
        let net = NSStackView(views: [network, note])
        net.orientation = .vertical
        net.alignment = .leading
        net.spacing = 3
        stack.addArrangedSubview(net)

        // The link just made, with Copy.
        if let link = model.lastLink, let url = link.url {
            let field = NSTextField(string: url)
            field.isEditable = false
            field.isSelectable = true
            field.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            field.lineBreakMode = .byTruncatingMiddle
            field.cell?.usesSingleLineMode = true
            field.bezelStyle = .roundedBezel
            let copy = NSButton(title: model.copied ? SharePopoverSpec.copiedTitle : SharePopoverSpec.copyTitle, target: self, action: #selector(copyClicked(_:)))
            copy.bezelStyle = .push
            let r = row([field, copy])
            fullWidth(r)
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            stack.addArrangedSubview(r)
            linkField = field
            copyButton = copy
        }
        create.title = SharePopoverSpec.createTitle
        create.isEnabled = !model.busy
        stack.addArrangedSubview(create)
        create.keyEquivalent = "\r"
        if let f = model.failure {
            let l = Self.label(f, secondary: false, wraps: true)
            l.textColor = .systemRed
            stack.addArrangedSubview(l)
        }

        // Links, viewers, the certificate, Stop Sharing.
        guard model.isShared else { return }
        let box = NSBox()
        box.boxType = .separator
        fullWidth(box)
        stack.addArrangedSubview(box)
        stack.addArrangedSubview(header(SharePopoverSpec.linksHeader))
        for l in model.activeLinks {
            let glyph = NSImageView(image: NSImage(systemSymbolName: SharePopoverSpec.modeSymbol(l.mode),
                                                   accessibilityDescription: l.mode.title) ?? NSImage())
            Self.sizeGlyph(glyph)
            let text = Self.label(SharePopoverSpec.linkLine(l))
            text.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let revoke = NSButton(title: SharePopoverSpec.revokeTitle, target: self, action: #selector(revokeClicked(_:)))
            revoke.bezelStyle = .push
            revoke.controlSize = .small
            revoke.identifier = NSUserInterfaceItemIdentifier(l.id)
            revokeButtons.append(revoke)
            let r = row([glyph, text, revoke], spacing: 6)
            fullWidth(r)
            stack.addArrangedSubview(r)
        }
        stack.addArrangedSubview(header(SharePopoverSpec.viewersHeader))
        if model.viewers.isEmpty { stack.addArrangedSubview(Self.label(SharePopoverSpec.nobody, secondary: true)) }
        for v in model.viewers {
            let glyph = NSImageView(image: NSImage(systemSymbolName: SharePopoverSpec.viewerSymbol, accessibilityDescription: "Viewer") ?? NSImage())
            Self.sizeGlyph(glyph)
            stack.addArrangedSubview(row([glyph, Self.label(SharePopoverSpec.viewerLine(v))], spacing: 6))
        }
        if let f = model.fingerprint {
            let fp = Self.label(SharePopoverSpec.fingerprintLines(f).joined(separator: "\n"), size: 10, secondary: true)
            fp.font = .monospacedSystemFont(ofSize: 9.5, weight: .regular)
            fp.isSelectable = true
            fp.maximumNumberOfLines = 2
            let g = NSStackView(views: [header(SharePopoverSpec.fingerprintLabel), fp])
            g.orientation = .vertical
            g.alignment = .leading
            g.spacing = 3
            stack.addArrangedSubview(g)
        }
        let stop = NSButton(title: SharePopoverSpec.stopTitle, target: self, action: #selector(stopClicked(_:)))
        stop.bezelStyle = .push
        stop.contentTintColor = .systemRed
        stack.addArrangedSubview(stop)
    }

    // MARK: Actions

    @objc func modeChanged(_ sender: NSSegmentedControl) { model.mode = ShareMode.allCases[max(0, sender.selectedSegment)] }
    @objc func expiryChanged(_ sender: NSPopUpButton) { model.expiry = ShareDuration.choices[max(0, sender.indexOfSelectedItem)] }
    @objc func networkChanged(_ sender: NSButton) { model.onNetwork = sender.state == .on }
    @objc func createClicked(_ sender: Any?) { Task { await model.createLink() } }
    @objc func copyClicked(_ sender: Any?) { if let u = model.lastLink?.url { model.copy(u) } }
    @objc func revokeClicked(_ sender: NSButton) { if let id = sender.identifier?.rawValue { Task { await model.revoke(id) } } }
    @objc func stopClicked(_ sender: Any?) { Task { await model.stopSharing() } }
}

/// Where Device Hub keeps its share popover (one at a time).
@MainActor
enum DeviceSharePresenter {
    static let model: SharePanelModel = {
        let m = SharePanelModel()
        m.copyToPasteboard = { s in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(s, forType: .string)
        }
        return m
    }()
    static var popover: NSPopover?
}

extension DevicesController {
    /// The device to share for a row: a running Ycode simulator on the
    /// simulator host, whose display socket the share server reaches by ssh.
    func shareTarget(for r: DeviceRow) -> SharePanelModel.Target? {
        guard r.isYcodeRemote, r.state == "Booted" else { return nil }
        let settings = RemoteSimulatorSettings.load(defaults)
        guard settings.isConfigured,
              let remote = RemoteSimulator.hub(settings).first(where: { "\(settings.destination):\($0.remoteDevicePath)" == r.identifier }) else { return nil }
        return SharePanelModel.Target(udid: SimDevice.udid(path: remote.remoteDevicePath), name: r.name,
                                      upstream: .ssh(destination: settings.destination, socket: remote.displaySocketPath))
    }

    /// Share… for More Actions and the row's menu.
    func shareMenuItems(for r: DeviceRow, separated: Bool = true) -> [NSMenuItem] {
        guard r.isYcodeRemote else { return [] }
        let i = NSMenuItem(title: SharePopoverSpec.menuTitle, action: #selector(shareChosen(_:)), keyEquivalent: "")
        i.target = self
        i.representedObject = r.identifier
        i.isEnabled = r.state == "Booted"
        return separated ? [.separator(), i] : [i]
    }

    @objc func shareChosen(_ sender: Any?) {
        let id = (sender as? NSMenuItem)?.representedObject as? String
        guard let r = id.flatMap({ i in allRows.first { $0.identifier == i } }) ?? selected else { return }
        showSharePopover(for: r)
    }

    /// Shows the popover under More Actions (or over the canvas).
    func showSharePopover(for r: DeviceRow) {
        let model = DeviceSharePresenter.model
        model.show(shareTarget(for: r))
        DeviceSharePresenter.popover?.close()
        let p = NSPopover()
        p.behavior = .transient
        p.contentViewController = DeviceShareViewController(model: model)
        DeviceSharePresenter.popover = p
        if let item = canvas.window?.toolbar?.items.first(where: { $0.itemIdentifier == DeviceHubToolbar.more }) {
            p.show(relativeTo: item)
        } else {
            p.show(relativeTo: NSRect(x: canvas.bounds.midX - 1, y: canvas.bounds.maxY - 2, width: 2, height: 2), of: canvas, preferredEdge: .minY)
        }
    }
}
