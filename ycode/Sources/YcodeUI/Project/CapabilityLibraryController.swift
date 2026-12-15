import AppKit
import YcodeIDECore

/// The "+ Capability" library (P-099, `workflows-observed.md` §5): a
/// 681 × 504 panel inside the workspace window (owner decision 2026-12-15;
/// `CapabilityLibraryPanel`). The top bar has a
/// filter glyph, a borderless "Capabilities" search (557 × 36, caret on
/// open, its text kept between openings) and the "Switch to Icon View" and
/// "Hide Details" toggles. The 272-pt list has 48-pt rows and a rounded
/// selection inset 10 pt; the first row is selected on open. The 370-pt
/// detail pane has a centred image and bold centred title over the
/// left-aligned description (and Ycode's note on service-backed or
/// not-yet-supported capabilities). "No Matches" stands in the list when
/// the filter matches nothing. With no team, a
/// banner under the list says so. Return or a double-click adds the
/// selection and closes the window; Escape closes it. The entries come
/// from `CapabilityCatalog` (its `listing` switch decides option (a) or (b)).
@MainActor
public final class CapabilityLibraryController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    public enum Layout: Int { case list, grid }

    /// The filter text, kept between openings (§5).
    static var lastFilter = ""

    public private(set) var items: [CapabilityDefinition] = []
    public private(set) var selected: CapabilityDefinition?
    public private(set) var layout: Layout = .list
    public var filter = CapabilityLibraryController.lastFilter {
        didSet {
            if CapabilityCatalog.keepsFilterText { Self.lastFilter = filter }
            reload()
        }
    }
    /// The detail pane is hidden ("Hide Details").
    public private(set) var detailsHidden = false
    /// Capabilities already on the target (shown, but not addable), by name.
    public let present: Set<String>
    /// The target's platforms (empty: every capability).
    public let platforms: Set<String>
    /// Footer lines (a heading, then its text) or nil.
    public let error: [String]?
    /// Adds the capability; returns an error message or nil.
    public var onAdd: ((CapabilityDefinition) -> String?)?

    let searchField = NSSearchField()
    /// "Switch to Icon View" and "Hide Details" (18 × 18 each).
    let iconViewToggle = NSButton()
    let hideDetailsToggle = NSButton()
    let table = NSTableView()
    let grid = NSStackView()
    private let listScroll = NSScrollView()
    private let gridScroll = NSScrollView()
    let detailIcon = NSImageView()
    /// The selected capability's badge over the detail image's place.
    var detailBadge: CapabilityBadgeView?
    let detailName = NSTextField(labelWithString: "")
    let detailText = NSTextField(wrappingLabelWithString: "")
    let detailNote = NSTextField(wrappingLabelWithString: "")
    let footer = NSTextField(wrappingLabelWithString: "")
    let footerHeading = NSTextField(labelWithString: "")
    let footerBar = NSStackView()
    /// "No Matches", in the list's place while the filter matches nothing.
    let noMatches = NSTextField(labelWithString: CapabilityCatalog.noMatchesText)
    private let detail = NSStackView()

    public init(present: Set<String>, platforms: Set<String> = [], error: [String]?) {
        self.present = present
        self.platforms = platforms
        self.error = error
        super.init(nibName: nil, bundle: nil)
        title = ProjectEditorModel.capabilityLibraryTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func loadView() {
        let size = CapabilityCatalog.panelSize
        let root = NSView(frame: NSRect(x: 0, y: 0, width: size.width, height: size.height))
        // A borderless search field with the window's title as a large
        // grey placeholder.
        searchField.placeholderString = CapabilityCatalog.searchPlaceholder
        searchField.stringValue = filter
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 20)
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        // The filter glyph stands left of the field; the field has none.
        (searchField.cell as? NSSearchFieldCell)?.searchButtonCell = nil
        for (b, symbol, label) in [(iconViewToggle, "square.grid.2x2", CapabilityCatalog.barToggleTitles[0]),
                                   (hideDetailsToggle, "sidebar.right", CapabilityCatalog.barToggleTitles[1])] {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            b.setButtonType(.pushOnPushOff)
            b.isBordered = false
            b.toolTip = label
            b.setAccessibilityLabel(label)
            b.identifier = .init(label)
            b.target = self
            b.translatesAutoresizingMaskIntoConstraints = false
            b.widthAnchor.constraint(equalToConstant: 18).isActive = true
            b.heightAnchor.constraint(equalToConstant: 18).isActive = true
        }
        iconViewToggle.action = #selector(iconViewToggled)
        hideDetailsToggle.action = #selector(hideDetailsToggled)
        let col = NSTableColumn(identifier: .init("cap"))
        col.width = CapabilityCatalog.listWidth - 2 * CapabilityCatalog.selectionInset
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = CapabilityCatalog.rowHeight
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(rowDoubleClicked)
        listScroll.documentView = table
        listScroll.hasVerticalScroller = true
        listScroll.drawsBackground = false
        grid.orientation = .vertical
        grid.alignment = .leading
        gridScroll.documentView = grid
        gridScroll.hasVerticalScroller = true
        gridScroll.drawsBackground = false
        gridScroll.isHidden = true
        grid.translatesAutoresizingMaskIntoConstraints = false
        // The detail pane is centred.
        detailIcon.symbolConfiguration = .init(pointSize: 48, weight: .regular)
        detailIcon.widthAnchor.constraint(equalToConstant: CapabilityCatalog.detailImageSize.width).isActive = true
        detailIcon.heightAnchor.constraint(equalToConstant: CapabilityCatalog.detailImageSize.height).isActive = true
        detailName.font = .boldSystemFont(ofSize: CapabilityCatalog.detailTitleSize)
        detailName.alignment = .center
        // The description and the note are left-aligned under the centred
        // title (§5), across the pane's width.
        for t in [detailText, detailNote] {
            t.alignment = .left
            t.textColor = .secondaryLabelColor
            t.preferredMaxLayoutWidth = CapabilityCatalog.detailWidth - 2 * CapabilityCatalog.detailPadding
            t.translatesAutoresizingMaskIntoConstraints = false
            t.widthAnchor.constraint(equalToConstant: t.preferredMaxLayoutWidth).isActive = true
        }
        detailText.font = .systemFont(ofSize: 12)
        detailText.identifier = .init("capabilityDescription")
        detailName.identifier = .init("capabilityTitle")
        noMatches.font = .systemFont(ofSize: CapabilityCatalog.noMatchesFontSize)
        noMatches.textColor = .secondaryLabelColor
        noMatches.alignment = .center
        noMatches.identifier = .init("capabilityNoMatches")
        noMatches.isHidden = true
        noMatches.translatesAutoresizingMaskIntoConstraints = false
        detailNote.font = .systemFont(ofSize: 11)
        detailNote.identifier = .init("capabilityServiceNote")
        detail.setViews([detailIcon, detailName, detailText, detailNote], in: .top)
        detail.orientation = .vertical
        detail.alignment = .centerX
        detail.spacing = 8
        detail.edgeInsets = NSEdgeInsets(top: 20, left: 0, bottom: 0, right: 0)
        // The banner: ⚠ (34 × 34) with a bold heading, then its text.
        let warn = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Warning")!)
        warn.contentTintColor = .systemYellow
        warn.symbolConfiguration = .init(pointSize: 24, weight: .regular)
        warn.widthAnchor.constraint(equalToConstant: 34).isActive = true
        warn.heightAnchor.constraint(equalToConstant: 34).isActive = true
        footerHeading.stringValue = error?.first ?? ""
        footerHeading.font = CapabilityCatalog.footerHeadingIsBold ? .boldSystemFont(ofSize: 12) : .systemFont(ofSize: 12)
        footer.stringValue = error.map { $0.dropFirst().joined(separator: "\n") } ?? ""
        footer.textColor = .secondaryLabelColor
        footer.font = .systemFont(ofSize: 11)
        let footerText = NSStackView(views: [footerHeading, footer])
        footerText.orientation = .vertical
        footerText.alignment = .leading
        footerText.spacing = 2
        footerBar.setViews([warn, footerText], in: .leading)
        footerBar.alignment = .top
        footerBar.isHidden = error == nil
        footer.isHidden = error == nil
        let glyph = NSImageView(image: NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: "Filter")!)
        glyph.symbolConfiguration = .init(pointSize: 20, weight: .regular)
        glyph.contentTintColor = .secondaryLabelColor
        glyph.widthAnchor.constraint(equalToConstant: 34).isActive = true
        glyph.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let top = NSStackView(views: [glyph, searchField, iconViewToggle, hideDetailsToggle])
        top.spacing = 8
        top.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 14)
        let rule = NSBox()
        rule.boxType = .separator
        let listDivider = NSBox()
        listDivider.boxType = .separator
        let middle = NSStackView(views: [listScroll, gridScroll, listDivider, detail])
        middle.alignment = .centerY
        middle.distribution = .fill
        middle.spacing = 0
        let bannerRule = NSBox()
        bannerRule.boxType = .separator
        bannerRule.isHidden = error == nil
        footerBar.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 10, right: 14)
        let stack = NSStackView(views: [top, rule, middle, bannerRule, footerBar])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        // The list and detail panes take the height the bars leave.
        stack.distribution = .fill
        for v in [rule, bannerRule] { v.setContentHuggingPriority(.required, for: .vertical) }
        // Stack views hug through their own priority.
        for v in [top, footerBar] { v.setHuggingPriority(.required, for: .vertical) }
        middle.setHuggingPriority(.init(1), for: .vertical)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor), stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor), stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            // A fixed-size dialog (681 x 504): the panes fill what the bars leave.
            root.widthAnchor.constraint(equalToConstant: size.width), root.heightAnchor.constraint(equalToConstant: size.height),
            top.widthAnchor.constraint(equalTo: stack.widthAnchor),
            searchField.widthAnchor.constraint(equalToConstant: CapabilityCatalog.searchFieldSize.width),
            searchField.heightAnchor.constraint(equalToConstant: CapabilityCatalog.searchFieldSize.height),
            rule.widthAnchor.constraint(equalTo: stack.widthAnchor),
            middle.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bannerRule.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footerBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            listScroll.widthAnchor.constraint(equalToConstant: CapabilityCatalog.listWidth),
            gridScroll.widthAnchor.constraint(equalToConstant: CapabilityCatalog.listWidth),
            listScroll.heightAnchor.constraint(equalTo: middle.heightAnchor),
            gridScroll.heightAnchor.constraint(equalTo: middle.heightAnchor),
            listDivider.heightAnchor.constraint(equalTo: middle.heightAnchor),
            detail.widthAnchor.constraint(equalToConstant: CapabilityCatalog.detailWidth),
            // The detail starts at the pane's top (20 pt in), as on Linux.
            detail.heightAnchor.constraint(equalTo: middle.heightAnchor),
            grid.widthAnchor.constraint(equalTo: gridScroll.contentView.widthAnchor),
        ])
        // "No Matches" centred over the list.
        root.addSubview(noMatches)
        NSLayoutConstraint.activate([noMatches.centerXAnchor.constraint(equalTo: listScroll.centerXAnchor),
                                     noMatches.centerYAnchor.constraint(equalTo: listScroll.centerYAnchor)])
        view = root
        reload()
    }

    /// The image of a catalog entry's glyph.
    static func image(_ d: CapabilityDefinition) -> NSImage {
        NSImage(systemSymbolName: d.symbol, accessibilityDescription: d.name)
            ?? NSImage(systemSymbolName: "checkmark.seal", accessibilityDescription: d.name)!
    }

    func reload() {
        guard isViewLoaded else { return }
        items = CapabilityCatalog.library(platforms: platforms, filter: filter)
        table.reloadData()
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for row in stride(from: 0, to: items.count, by: 3) {
            let buttons = items[row..<min(row + 3, items.count)].map { d -> NSButton in
                let b = NSButton(title: d.name, image: Self.image(d), target: self, action: #selector(gridClicked(_:)))
                b.imagePosition = .imageAbove
                b.isBordered = false
                b.font = .systemFont(ofSize: 11)
                b.identifier = .init(d.name)
                b.widthAnchor.constraint(equalToConstant: 84).isActive = true
                return b
            }
            grid.addArrangedSubview(NSStackView(views: buttons))
        }
        noMatches.isHidden = !items.isEmpty
        select(selected.flatMap { s in items.first { $0.name == s.name } } ?? items.first)
    }

    public func select(_ d: CapabilityDefinition?) {
        selected = d
        if let d, let i = items.firstIndex(where: { $0.name == d.name }) { table.selectRowIndexes([i], byExtendingSelection: false) }
        else { table.deselectAll(nil) }
        detailBadge?.removeFromSuperview()
        detailBadge = nil
        if let d {
            // The capability's own badge and description (B7-F14-SETTINGS item 6).
            let b = CapabilityBadgeView(d, side: CapabilityBadge.detailSide)
            detailIcon.addSubview(b)
            NSLayoutConstraint.activate([b.centerXAnchor.constraint(equalTo: detailIcon.centerXAnchor),
                                         b.centerYAnchor.constraint(equalTo: detailIcon.centerYAnchor)])
            detailBadge = b
        }
        detailIcon.image = nil
        detailName.stringValue = d?.name ?? ""
        detailText.stringValue = d.map { present.contains($0.name) ? CapabilityCatalog.detailText($0) + "\n\nAlready added." : CapabilityCatalog.detailText($0) } ?? ""
        detailNote.stringValue = d?.serviceNote ?? ""
        detailNote.isHidden = d?.serviceNote == nil
    }

    /// Selects an entry by name.
    public func select(named name: String) { select(items.first { $0.name == name }) }

    public func setLayout(_ l: Layout) {
        _ = view
        layout = l
        iconViewToggle.state = l == .grid ? .on : .off
        listScroll.isHidden = l == .grid
        gridScroll.isHidden = l == .list
    }

    /// Hides or shows the detail pane ("Hide Details").
    public func setDetailsHidden(_ hidden: Bool) {
        _ = view
        detailsHidden = hidden
        hideDetailsToggle.state = hidden ? .on : .off
        detail.isHidden = hidden
    }

    /// Adds the selection (any row, the first included); closes the
    /// library on success. A listed name whose payload Ycode does not know
    /// cannot be added (`CapabilityCatalog.payloadUnknown`).
    @discardableResult
    public func addSelectedCapability() -> Bool {
        guard let d = selected else { return false }
        return add(d)
    }

    /// Adds `d` and closes the library; false (the library stays) when it
    /// is on the target already, can't be added, or the edit failed.
    @discardableResult
    public func add(_ d: CapabilityDefinition) -> Bool {
        guard d.canAdd, !present.contains(d.name) else { return false }
        if onAdd?(d) != nil { return false }
        dismissLibrary()
        return true
    }

    /// Closes the panel without adding (Escape, ⌘., a click outside;
    /// P-098).
    public func dismissLibrary() {
        guard isViewLoaded, let w = view.window else { return }
        if let p = w.sheetParent { p.endSheet(w) } else { w.close() }
    }

    /// Escape and ⌘. close the library without adding (P-098).
    public override func cancelOperation(_ sender: Any?) { dismissLibrary() }

    @objc private func iconViewToggled() { setLayout(iconViewToggle.state == .on ? .grid : .list) }
    @objc private func hideDetailsToggled() { setDetailsHidden(hideDetailsToggle.state == .on) }

    /// A row double-click adds that row's capability.
    @objc private func rowDoubleClicked() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard row >= 0, row < items.count else { return }
        select(items[row])
        add(items[row])
    }
    @objc private func searchChanged() { filter = searchField.stringValue }
    @objc private func gridClicked(_ b: NSButton) { select(named: b.identifier?.rawValue ?? "") }

    public func controlTextDidChange(_ obj: Notification) { filter = searchField.stringValue }

    /// Escape in the search closes the library (the field would otherwise
    /// only clear its text); Return adds the selection; the arrows move it.
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.cancelOperation(_:)):
            dismissLibrary()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            addSelectedCapability()
            return true
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard let s = selected, let i = items.firstIndex(where: { $0.name == s.name }) else { return false }
            let j = sel == #selector(NSResponder.moveDown(_:)) ? min(i + 1, items.count - 1) : max(i - 1, 0)
            select(items[j])
            table.scrollRowToVisible(j)
            return true
        default:
            return false
        }
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    public func tableView(_ tableView: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        let d = items[row]
        // A multicolour badge, as the Signing cards show (item 6).
        let icon = NSView()
        let badge = CapabilityBadgeView(d, side: CapabilityBadge.rowSide)
        icon.addSubview(badge)
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: CapabilityCatalog.rowIconWidth),
                                     icon.heightAnchor.constraint(equalToConstant: CapabilityCatalog.rowGlyphSize + 4),
                                     badge.centerXAnchor.constraint(equalTo: icon.centerXAnchor), badge.centerYAnchor.constraint(equalTo: icon.centerYAnchor)])
        let name = NSTextField(labelWithString: d.name)
        name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingTail
        // The text keeps its colour on the selection fill (§5).
        name.textColor = present.contains(d.name) || !d.canAdd ? .secondaryLabelColor : .labelColor
        let row = NSStackView(views: [icon, name])
        row.spacing = 8
        let inset = CapabilityCatalog.selectionInset + 4
        row.edgeInsets = NSEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        return row
    }

    /// The rounded selection fill, inset 10 pt from the list's edges (§5).
    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { CapabilityRowView() }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        if table.selectedRow >= 0, table.selectedRow < items.count, items[table.selectedRow].name != selected?.name { select(items[table.selectedRow]) }
    }
}

/// A list row whose selection is a rounded fill inset from both list
/// edges (`CapabilityCatalog.selectionInset`, `selectionFill`), never the
/// system's blue highlight: the text and the glyph keep their colours.
final class CapabilityRowView: NSTableRowView {
    /// The fill for the row's appearance (dark: #2E4661, §5).
    var selectionFill: NSColor {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let v = CapabilityCatalog.selectionFill(dark: dark)
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let inset = CGFloat(CapabilityCatalog.selectionInset)
        let r = bounds.insetBy(dx: inset, dy: 2)
        selectionFill.setFill()
        let radius = CGFloat(CapabilityCatalog.selectionCornerRadius)
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
    }

    /// The row's contents draw as on an unselected row (no white text,
    /// no tint).
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

/// The capability library's window (P-098, P-099): a separate window over
/// the workspace window, not a sheet, about centred over it
/// (`workflows-observed.md` §5). It appears and goes in one step. Escape and ⌘. close it without adding, and so does a click
/// outside it (the panel stops being key).
@MainActor
public final class CapabilityLibraryPanel: NSPanel {
    /// Shows `library` centred over `parent`'s content and makes it key.
    @discardableResult
    public static func show(_ library: CapabilityLibraryController, over parent: NSWindow) -> CapabilityLibraryPanel {
        let size = library.view.frame.size
        let panel = CapabilityLibraryPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .fullSizeContentView],
                                           backing: .buffered, defer: false)
        panel.title = ProjectEditorModel.capabilityLibraryTitle
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.isExcludedFromWindowsMenu = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.animationBehavior = CapabilityCatalog.animates ? .default : .none
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.cornerRadius = 18
            glass.contentView = library.view
            panel.contentView = glass
        } else {
            let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            effect.material = .popover
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 12
            effect.layer?.masksToBounds = true
            library.view.frame = effect.bounds
            library.view.autoresizingMask = [.width, .height]
            effect.addSubview(library.view)
            panel.contentView = effect
        }
        let p = parent.frame
        panel.setFrameOrigin(NSPoint(x: (p.midX - size.width / 2).rounded(), y: (p.midY - size.height / 2).rounded()))
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(library.searchField)
        return panel
    }

    public override var canBecomeKey: Bool { true }
    /// Never main: the workspace window keeps its active look.
    public override var canBecomeMain: Bool { false }

    /// Escape (and ⌘.) close the panel without adding.
    public override func cancelOperation(_ sender: Any?) { close() }

    /// A click outside: another window took the keyboard.
    public override func resignKey() {
        super.resignKey()
        if isVisible { close() }
    }

    public override func close() {
        parent?.removeChildWindow(self)
        super.close()
    }
}
