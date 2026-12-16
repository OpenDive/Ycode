import AppKit
import YcodeSimFeatures

/// The Network inspector's Requests pane: the request table on top
/// (`NetColumn` columns, a click on a header sorts, the Status column
/// coloured by class, a context menu) and the selected request's detail
/// below (Headers, Request, Response, Timing), split vertically.
@MainActor
public final class NetRequestsPane: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    weak var inspector: NetInspectorWindowController?
    public let table = NSTableView()
    public let split = NSSplitView()
    public let detail = NetDetailView()
    public let emptyState = NetEmptyStateView()
    let tableScroll = NSScrollView()
    /// The rows shown (the core's filtered, sorted records).
    public private(set) var rows: [NetRecord] = []
    private var updating = false
    private var placed = false

    public init() {
        super.init(frame: NSRect(x: 0, y: 0, width: NetInspectorLayout.windowWidth, height: 600))
        for c in NetColumn.allCases {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(c.rawValue))
            col.title = c.title
            col.width = CGFloat(c.width)
            col.minWidth = 40
            if [.size, .duration].contains(c) { col.headerCell.alignment = .right }
            table.addTableColumn(col)
        }
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.rowHeight = CGFloat(NetInspectorLayout.rowHeight)
        table.headerView?.frame.size.height = CGFloat(NetInspectorLayout.headerHeight)
        table.usesAlternatingRowBackgroundColors = true
        table.style = .fullWidth
        table.allowsColumnSelection = false
        table.allowsMultipleSelection = false
        table.intercellSpacing = NSSize(width: 6, height: 0)
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(NetInspectorTexts.requests)
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.autohidesScrollers = true

        let top = NSView()
        for v in [tableScroll, emptyState] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            top.addSubview(v)
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: top.topAnchor), v.leadingAnchor.constraint(equalTo: top.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: top.trailingAnchor), v.bottomAnchor.constraint(equalTo: top.bottomAnchor),
            ])
        }
        emptyState.set(NetInspectorTexts.noRequests, NetInspectorTexts.noRequestsDetail)
        split.isVertical = false
        split.dividerStyle = .thin
        split.addArrangedSubview(top)
        split.addArrangedSubview(detail)
        split.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        split.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        split.translatesAutoresizingMaskIntoConstraints = false
        addSubview(split)
        NSLayoutConstraint.activate([
            split.topAnchor.constraint(equalTo: topAnchor), split.leadingAnchor.constraint(equalTo: leadingAnchor),
            split.trailingAnchor.constraint(equalTo: trailingAnchor), split.bottomAnchor.constraint(equalTo: bottomAnchor),
            top.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
            detail.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Puts the divider at `tableFraction` of the height, once (the window
    /// calls it when it first shows; a drag moves it after).
    func placeDivider() {
        guard !placed else { return }
        layoutSubtreeIfNeeded()
        guard split.bounds.height > 200 else { return }
        placed = true
        split.setPosition((split.bounds.height * CGFloat(NetInspectorLayout.tableFraction)).rounded(), ofDividerAt: 0)
        layoutSubtreeIfNeeded()
    }

    // MARK: Updating

    func update(_ core: NetInspectorCore) {
        let new = core.rows
        if new != rows || new.contains(where: { $0.state == .pending }) {
            rows = new
            updating = true
            table.reloadData()
            updating = false
        }
        let want = core.selectedID.flatMap { id in rows.firstIndex { $0.id == id } }
        if table.selectedRow != (want ?? -1) {
            updating = true
            if let want {
                table.selectRowIndexes([want], byExtendingSelection: false)
                table.scrollRowToVisible(want)
            } else {
                table.deselectAll(nil)
            }
            updating = false
        }
        for c in table.tableColumns {
            let on = c.identifier.rawValue == core.sortColumn.rawValue
            table.setIndicatorImage(on ? NSImage(named: core.ascending ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator") : nil, in: c)
            if on { table.highlightedTableColumn = c }
        }
        emptyState.isHidden = !rows.isEmpty
        tableScroll.isHidden = rows.isEmpty
        detail.update(core)
    }

    // MARK: Table

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, let column = NetColumn(rawValue: id), row < rows.count else { return nil }
        let reuse = NSUserInterfaceItemIdentifier("net." + id)
        let cell = (tableView.makeView(withIdentifier: reuse, owner: self) as? NSTableCellView) ?? {
            let c = NSTableCellView()
            c.identifier = reuse
            let f = NSTextField(labelWithString: "")
            f.translatesAutoresizingMaskIntoConstraints = false
            f.lineBreakMode = column == .path ? .byTruncatingMiddle : .byTruncatingTail
            f.font = [.start, .size, .duration].contains(column) ? .monospacedDigitSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 12)
            f.alignment = [.size, .duration].contains(column) ? .right : .left
            c.addSubview(f)
            c.textField = f
            NSLayoutConstraint.activate([f.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2),
                                         f.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -2),
                                         f.centerYAnchor.constraint(equalTo: c.centerYAnchor)])
            return c
        }()
        let r = rows[row]
        cell.textField?.stringValue = NetPresentation.cell(r, column)
        cell.textField?.toolTip = column == .path ? r.url : nil
        cell.textField?.textColor = column == .status ? NetInspectorColors.status(r.statusClass)
            : (column == .start || column == .size || column == .duration ? .secondaryLabelColor : .labelColor)
        return cell
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updating, let core = inspector?.core else { return }
        let r = table.selectedRow
        core.select(r >= 0 && r < rows.count ? rows[r].id : nil)
    }

    public func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        guard let c = NetColumn(rawValue: tableColumn.identifier.rawValue) else { return }
        inspector?.core?.sort(by: c)
    }

    /// The text a cell shows (tests).
    public func cellText(row: Int, column: NetColumn) -> String? {
        (table.view(atColumn: NetColumn.allCases.firstIndex(of: column) ?? 0, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue
    }

    /// The colour a cell's text has (tests).
    public func cellColor(row: Int, column: NetColumn) -> NSColor? {
        (table.view(atColumn: NetColumn.allCases.firstIndex(of: column) ?? 0, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.textColor
    }

    // MARK: Context menu

    /// Mock This Request…, Copy URL, Copy as cURL for a row.
    public func menuItems(forRow row: Int) -> [NSMenuItem] {
        guard row >= 0, row < rows.count else { return [] }
        let r = rows[row]
        let items = [(NetInspectorTexts.mockThis, #selector(mockThis(_:))), (NetInspectorTexts.copyURL, #selector(copyURL(_:))),
                     (NetInspectorTexts.copyCurl, #selector(copyCurl(_:)))].map { title, action -> NSMenuItem in
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = r.id
            item.isEnabled = r.kind == .http || action == #selector(copyURL(_:))
            return item
        }
        return [items[0], .separator(), items[1], items[2]]
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        for item in menuItems(forRow: table.clickedRow) { menu.addItem(item) }
    }

    @objc func mockThis(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        inspector?.mockThis(id)
    }

    @objc func copyURL(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        inspector?.copyURL(id)
    }

    @objc func copyCurl(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        inspector?.copyCurl(id)
    }
}

/// The selected request's detail: a tab bar (`NetInspectorTexts.tabs`) and
/// the Headers lists, the request and response bodies (pretty JSON, text,
/// or an image preview) and the timing waterfall.
@MainActor
public final class NetDetailView: NSView {
    weak var inspector: NetInspectorWindowController?
    public let tabControl = NSSegmentedControl(labels: NetInspectorTexts.tabs, trackingMode: .selectOne, target: nil, action: nil)
    public let headers = NetHeadersView()
    public let requestText: NSTextView
    public let responseText: NSTextView
    public let imageView = NSImageView()
    public let imageCaption = NSTextField(labelWithString: "")
    public let timing = NetTimingView()
    public let emptyState = NetEmptyStateView()
    let tabBar = NSView()
    private(set) var headersScroll = NSScrollView()
    let requestScroll: NSScrollView
    let responseScroll: NSScrollView
    let imageBox = NSView()
    private(set) var timingScroll = NSScrollView()
    var imageWidth: NSLayoutConstraint?
    var imageHeight: NSLayoutConstraint?
    private var shown: (record: NetRecord, tab: NetInspectorCore.DetailTab)?

    public init() {
        let req = netBodyTextView(), res = netBodyTextView()
        requestScroll = req.0
        requestText = req.1
        responseScroll = res.0
        responseText = res.1
        super.init(frame: .zero)
        headersScroll = netVerticalScroll(headers)
        timingScroll = netVerticalScroll(timing, inset: 0)
        tabControl.target = self
        tabControl.action = #selector(tabChosen(_:))
        tabControl.segmentStyle = .automatic
        tabControl.controlSize = .regular
        tabControl.translatesAutoresizingMaskIntoConstraints = false
        tabControl.setAccessibilityLabel("Detail")
        tabBar.addSubview(tabControl)
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        tabBar.addSubview(line)

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageFrameStyle = .none
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 4
        imageCaption.font = .systemFont(ofSize: 11)
        imageCaption.textColor = .secondaryLabelColor
        for v in [imageView, imageCaption] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            imageBox.addSubview(v)
        }
        let iw = imageView.widthAnchor.constraint(equalToConstant: 100), ih = imageView.heightAnchor.constraint(equalToConstant: 100)
        imageWidth = iw
        imageHeight = ih
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: imageBox.topAnchor, constant: 16),
            imageView.leadingAnchor.constraint(equalTo: imageBox.leadingAnchor, constant: 16), iw, ih,
            imageCaption.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 8),
            imageCaption.leadingAnchor.constraint(equalTo: imageView.leadingAnchor),
        ])

        let views: [NSView] = [tabBar, headersScroll, requestScroll, responseScroll, imageBox, timingScroll, emptyState]
        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: topAnchor), tabBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: CGFloat(NetInspectorLayout.tabBarHeight)),
            tabControl.centerXAnchor.constraint(equalTo: tabBar.centerXAnchor),
            tabControl.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor),
            line.leadingAnchor.constraint(equalTo: tabBar.leadingAnchor), line.trailingAnchor.constraint(equalTo: tabBar.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: tabBar.bottomAnchor),
        ])
        for v in views.dropFirst() {
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: tabBar.bottomAnchor), v.leadingAnchor.constraint(equalTo: leadingAnchor),
                v.trailingAnchor.constraint(equalTo: trailingAnchor), v.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        timing.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        show(nil, tab: .headers)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc func tabChosen(_ c: NSSegmentedControl) {
        guard let t = NetInspectorCore.DetailTab(rawValue: c.selectedSegment) else { return }
        inspector?.core?.show(t)
    }

    func update(_ core: NetInspectorCore) {
        let r = core.selected
        if let r, let s = shown, s.record == r, s.tab == core.tab { return }
        if r == nil, shown == nil, !emptyState.isHidden { return }
        show(r, tab: core.tab, core: core)
    }

    /// Which body view the Response tab uses.
    public var showsImage: Bool { !imageBox.isHidden }

    func show(_ r: NetRecord?, tab: NetInspectorCore.DetailTab, core: NetInspectorCore? = nil) {
        tabControl.selectedSegment = tab.rawValue
        let content: [NSView] = [headersScroll, requestScroll, responseScroll, imageBox, timingScroll]
        guard let r, let core else {
            shown = nil
            for v in content { v.isHidden = true }
            tabControl.isEnabled = false
            emptyState.set(NetInspectorTexts.noSelection, NetInspectorTexts.noSelectionDetail)
            emptyState.isHidden = false
            return
        }
        shown = (r, tab)
        tabControl.isEnabled = true
        emptyState.isHidden = true
        for v in content { v.isHidden = true }
        switch tab {
        case .headers:
            headers.show(core.headerSections(r))
            headersScroll.isHidden = false
            headersScroll.contentView.scroll(to: .zero)
        case .request:
            body(requestText, requestScroll, core.requestBodyText(r))
        case .response:
            if let data = core.responseImage(r), let image = NSImage(data: data) {
                let px = image.representations.first.map { NSSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? image.size
                let side = CGFloat(NetInspectorLayout.imagePreviewMax)
                let scale = min(1, side / max(1, max(px.width, px.height)))
                imageView.image = image
                imageWidth?.constant = (px.width * scale).rounded()
                imageHeight?.constant = (px.height * scale).rounded()
                imageCaption.stringValue = "\(r.typeLabel), \(Int(px.width)) × \(Int(px.height)) pixels, \(NetPresentation.bytes(r.responseBodySize))"
                imageBox.isHidden = false
            } else {
                body(responseText, responseScroll, core.responseBodyText(r))
            }
        case .timing:
            timing.show(r.kind == .http ? r : nil)
            timingScroll.isHidden = false
        }
    }

    private func body(_ tv: NSTextView, _ scroll: NSScrollView, _ text: String?) {
        if let text {
            tv.string = text
            tv.textColor = .labelColor
            tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            tv.scrollToBeginningOfDocument(nil)
            scroll.isHidden = false
        } else {
            emptyState.set(NetInspectorTexts.noBody)
            emptyState.isHidden = false
        }
    }
}
