import AppKit
import YcodeBuild
import YcodeIDECore

/// The build log (P-122, as measured in `workflows-observed.md` §7): a
/// 27-point scope bar ("All" | "Recent", "All Messages" | "All Issues" |
/// "Errors Only" as toggles with pills, then "Export…" and the filter at
/// the right) over the log on #262626 (light #FFFFFF): for a clean build
/// under the default scope only the 42-point summary row; for a failed one
/// the target row, its steps, tasks and messages, then the summary. The
/// rows are `BuildLogPage`'s, as on Linux.
@MainActor
public final class BuildLogView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    public let report: BuildReport
    public let scope = BuildLogToggleGroup(BuildLogChrome.scopeToggles)
    public let kind = BuildLogToggleGroup(BuildLogChrome.messageToggles)
    public let export = BuildLogExportButton()
    /// The filter field (177 × 24).
    public let filter = NSSearchField()
    /// The scope bar and its bottom separator.
    public let bar: NSView = BuildLogFillView(BuildLogChrome.barBackground)
    let barSeparator = BuildLogFillView(BuildLogChrome.barSeparator)
    let groupSeparator = BuildLogFillView(BuildLogChrome.barSeparator)
    public let table = NSTableView()
    let scroll = NSScrollView()
    /// Open rows and shown transcripts (scope, messages and the filter's
    /// text come from the controls).
    var state = BuildLogPage()
    /// The rows drawn.
    public private(set) var rows: [BuildLogPage.Row] = []

    public init(report: BuildReport) {
        self.report = report
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        scope.selectedSegment = BuildLogPage.defaultScope.rawValue
        kind.selectedSegment = BuildLogPage.defaultMessages.rawValue
        for g in [scope, kind] { g.onChange = { [weak self] in self?.refresh() } }
        filter.placeholderString = BuildLogChrome.filterPlaceholder
        filter.controlSize = .small
        filter.sendsSearchStringImmediately = true
        filter.target = self
        filter.action = #selector(refresh)
        filter.setAccessibilityLabel(BuildLogChrome.filterPlaceholder)
        export.target = self
        export.action = #selector(exportLog)
        let col = NSTableColumn(identifier: .init("step"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.headerView = nil
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.selectionHighlightStyle = .regular
        table.style = .plain
        table.usesAlternatingRowBackgroundColors = false
        table.gridStyleMask = []
        table.backgroundColor = BuildLogFillView.color(BuildLogChrome.logBackground)
        table.dataSource = self
        table.delegate = self
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = table.backgroundColor
        scroll.automaticallyAdjustsContentInsets = false
        for v in [scope, groupSeparator, kind, export, filter, barSeparator] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(v)
        }
        for v in [bar, scroll] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let inset = CGFloat(BuildLogChrome.barInset), gap = CGFloat(BuildLogChrome.groupSeparatorGap)
        // The editor runs under the translucent bottom bar: the rows end at
        // the safe area, above the bar (P-122 phase 2).
        let safe = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: topAnchor), bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor), bar.heightAnchor.constraint(equalToConstant: CGFloat(BuildLogChrome.barHeight)),
            scope.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: inset), scope.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            groupSeparator.leadingAnchor.constraint(equalTo: scope.trailingAnchor, constant: gap),
            groupSeparator.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            groupSeparator.widthAnchor.constraint(equalToConstant: 1),
            groupSeparator.heightAnchor.constraint(equalToConstant: CGFloat(BuildLogChrome.groupSeparatorHeight)),
            kind.leadingAnchor.constraint(equalTo: groupSeparator.trailingAnchor, constant: gap), kind.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            filter.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -inset), filter.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            filter.widthAnchor.constraint(equalToConstant: CGFloat(BuildLogChrome.filterSize.width)),
            filter.heightAnchor.constraint(equalToConstant: CGFloat(BuildLogChrome.filterSize.height)),
            export.trailingAnchor.constraint(equalTo: filter.leadingAnchor, constant: -inset), export.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            export.leadingAnchor.constraint(greaterThanOrEqualTo: kind.trailingAnchor, constant: inset),
            barSeparator.leadingAnchor.constraint(equalTo: bar.leadingAnchor), barSeparator.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            barSeparator.bottomAnchor.constraint(equalTo: bar.bottomAnchor), barSeparator.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor), scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor), scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        table.backgroundColor = BuildLogFillView.color(BuildLogChrome.logBackground)
        scroll.backgroundColor = table.backgroundColor
    }

    /// The jump bar: "<project>" › "Build" › "No Selection" (P-122).
    public static func jumpPath(_ r: BuildReport) -> [(String, String)] {
        let parts = BuildLogChrome.jumpBar(r)
        return [(parts[0], r.context.containerKind == "Package" ? "shippingbox" : "folder.badge.gearshape"), (parts[1], "hammer"), (parts[2], "")]
    }

    /// The page with the controls' scope, messages and filter text.
    public var page: BuildLogPage {
        var p = state
        p.scope = BuildLogPage.Scope(rawValue: scope.selectedSegment) ?? BuildLogPage.defaultScope
        p.messages = BuildLogModel.Messages(rawValue: kind.selectedSegment) ?? BuildLogPage.defaultMessages
        p.filterText = filter.stringValue
        return p
    }

    /// The first target section's title and every section's subtitle (§5.2).
    public var sectionTitle: String {
        BuildLogModel.sections(report).first { !$0.isPrepare }?.title ?? "Build target \(report.schemeName)"
    }
    public var sectionSubtitle: String { BuildLogModel.subtitle(report.context) }
    /// The summary row's two lines (§7).
    public var footerLines: (String, String) { BuildLogModel.footer(report) }

    /// Sections the bar's settings show: Recent is this build's steps; All
    /// adds the steps carried over from earlier builds.
    public var shownSections: [BuildLogSection] { page.sections(report) }
    /// The shown outline as indented text (Export).
    public var shownLines: [String] { BuildLogModel.outline(shownSections) }
    /// The drawn rows as text (tests).
    public var rowText: [String] { BuildLogPage.text(rows) }

    /// Row views replaced by the last reload, kept until the run loop turns:
    /// a click on a row's own button (the transcript, a disclosure) reloads
    /// the table from inside that button's action, which must not free it.
    private var retired: [NSView] = []

    @objc func refresh() {
        rows = page.rows(report)
        table.enumerateAvailableRowViews { rv, _ in retired.append(rv) }
        if !retired.isEmpty { DispatchQueue.main.async { [weak self] in self?.retired.removeAll() } }
        // One frame: no row animation when a transcript opens or closes.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            ctx.allowsImplicitAnimation = false
            table.reloadData()
        }
    }

    /// Opens or closes a section or group step (its disclosure).
    public func toggleRow(_ id: String) {
        state.toggle(id)
        refresh()
    }

    /// Shows or hides a step's transcript under its row (its button).
    public func toggleTranscript(_ id: String) {
        state.toggleTranscript(id)
        refresh()
    }

    /// The drawn view of row `id`, if it is on screen.
    public func rowView(_ id: String) -> NSView? {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return nil }
        return table.view(atColumn: 0, row: i, makeIfNecessary: true)
    }

    /// The summary row's view (the last row).
    public var summaryView: NSView? { rowView("summary") }

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        CGFloat(BuildLogMetrics.rowHeight(rows[row]))
    }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].kind != .transcript }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let r = rows[row]
        if r.kind == .transcript { return BuildLogTranscriptBox(row: r) }
        let v = BuildLogRowView(row: r)
        v.onDisclosure = { [weak self] in self?.toggleRow(r.id) }
        v.onTranscript = { [weak self] in self?.toggleTranscript(r.id) }
        return v
    }

    @objc func exportLog() {
        let text = (report.log + [""] + shownLines).joined(separator: "\n")
        // Option-click copies the report (the button's help text).
        if NSEvent.modifierFlags.contains(.option) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return
        }
        guard let w = window, w.isVisible else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = "\(report.title).txt"
        p.beginSheetModal(for: w) { r in
            if r == .OK, let u = p.url { try? text.write(to: u, atomically: true, encoding: .utf8) }
        }
    }
}

/// A test run's report pages (reference-ui-2.md §6): Summary (Insights),
/// Tests, Coverage.
@MainActor
/// A test report page's document: flipped, so short pages start at the top.
final class ReportDocumentView: NSView {
    override var isFlipped: Bool { true }
}

public final class TestReportView: NSView {
    public enum Page: String { case summary = "Insights", tests = "Tests", coverage = "Coverage" }
    public let report: BuildReport
    public let page: Page
    let stack = NSStackView()
    /// Tests page: the Failed Tests filter, and the text filter (both pages).
    public var failedOnly = false { didSet { rebuild() } }
    /// Tests page: the other filter pop-ups (reference-ui-5.md §11.3, P12).
    public var filters = TestReportFilters() { didSet { rebuild() } }
    /// Tests page: the filter pop-ups, in order (tests).
    public private(set) var filterPopUps: [NSPopUpButton] = []
    /// Coverage page: targets shown expanded to their files.
    public var expandedCoverage: Set<String> = [] { didSet { rebuild() } }
    public let filter = NSSearchField()
    /// Coverage page: Show Test Bundles.
    public let showTestBundles = NSButton(checkboxWithTitle: "Show Test Bundles", target: nil, action: nil)

    public var passed: Int { TestReportModel.summary(report).passed }
    public var failed: Int { TestReportModel.summary(report).failed }
    public var planTitle: String { TestReportModel.title(report) }

    public init(report: BuildReport, page: Page) {
        self.report = report
        self.page = page
        // P-119: a run with failures opens on Failed Tests.
        failedOnly = report.context.tests.contains { $0.status == .failed }
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        filter.placeholderString = "Filter"
        filter.controlSize = .small
        filter.target = self
        filter.action = #selector(filterChanged)
        showTestBundles.target = self
        showTestBundles.action = #selector(filterChanged)
        let scroll = NSScrollView()
        // P-119: a flipped document at least as tall as the clip view keeps
        // the header at the top (no empty area above it).
        let document = ReportDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        let fill = document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor), stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            document.bottomAnchor.constraint(greaterThanOrEqualTo: stack.bottomAnchor), fill,
        ])
        rebuild()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Lines of text the page shows (tests).
    public private(set) var lines: [String] = []

    @objc func filterChanged() { rebuild() }

    func rebuild() {
        lines = []
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch page {
        case .summary: summary(into: stack)
        case .tests: tests(into: stack)
        case .coverage: coverage(into: stack)
        }
    }

    private func label(_ s: String, bold: Bool = false, size: CGFloat = 12, secondary: Bool = false, mono: Bool = false) -> NSTextField {
        lines.append(s)
        let l = NSTextField(labelWithString: s)
        l.font = mono ? .monospacedSystemFont(ofSize: size - 1, weight: .regular) : (bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size))
        if secondary { l.textColor = .secondaryLabelColor }
        return l
    }

    private func spaced(_ a: NSView, _ b: NSView) -> NSStackView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let s = NSStackView(views: [a, spacer, b])
        return s
    }

    /// Insights: the plan and "Built with …" on the left, "Ran for …" on
    /// the right; the results in one card (B7-F14): the Tests ring (72
    /// points) with its legend, then Devices & Configurations with each
    /// run destination once; then the failures.
    private func summary(into s: NSStackView) {
        let m = TestReportModel.summary(report)
        let head = NSStackView(views: [label(m.title, bold: true, size: 16), label(m.builtWith, secondary: true)])
        head.orientation = .vertical
        head.alignment = .leading
        let top = spaced(head, label(m.ranFor, secondary: true))
        s.addArrangedSubview(top)
        top.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -40).isActive = true
        lines.append(m.total)
        let legend = NSStackView(views: [label("Passed  \(m.passed)"), label("Failure  \(m.failed)")])
        legend.orientation = .vertical
        legend.alignment = .leading
        let ring = RingView(passed: m.passed, failed: m.failed)
        ringView = ring
        let tests = NSStackView(views: [ring, legend])
        tests.spacing = 16
        var rows: [[NSView]] = [[label("Devices & Configurations", bold: true), label("Passed", bold: true), label("Failure", bold: true)]]
        for r in m.configurations {
            rows.append([label((r.isDevice ? "" : "    ") + r.name),
                         ShareBar(share: r.passedShare, text: "\(r.passed)", color: .systemGreen),
                         ShareBar(share: r.failedShare, text: "\(r.failed)", color: Theme.errorColor)])
            lines += ["\(r.passed)", "\(r.failed)"]
        }
        let grid = NSGridView(views: rows)
        grid.columnSpacing = 24
        let content = NSStackView(views: [label("Tests", bold: true), tests, grid])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = CGFloat(TestReportModel.Card.spacing)
        let card = ReportCardView(content: content)
        resultsCard = card
        s.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -40).isActive = true
        s.addArrangedSubview(label(m.failuresHeader, bold: true))
        for f in m.failures { s.addArrangedSubview(label(f)) }
    }

    /// Insights: the card holding the results, and its ring (tests).
    public private(set) weak var resultsCard: NSView?
    public private(set) weak var ringView: NSView?

    private func tests(into s: NSStackView) {
        s.addArrangedSubview(label(TestReportModel.testsTitle(report), bold: true, size: CGFloat(TestReportModel.testsTitleSize)))
        s.addArrangedSubview(label(TestReportModel.testsHeader(report), secondary: true))
        filterPopUps = TestReportFilters.menus(report).enumerated().map { i, m -> NSPopUpButton in
            let p = NSPopUpButton(frame: .zero, pullsDown: true)
            p.controlSize = .small
            p.addItem(withTitle: m.title)
            for (j, title) in m.items.enumerated() {
                let item = NSMenuItem(title: title, action: #selector(filterItemPicked(_:)), keyEquivalent: "")
                item.target = self
                item.tag = i * 100 + j
                item.state = selectedFilterItem(i) == j ? .on : .off
                p.menu?.addItem(item)
            }
            return p
        }
        s.addArrangedSubview(NSStackView(views: filterPopUps + [filter]))
        var rows: [[NSView]] = [[label("Test", bold: true), label("Duration", bold: true)]]
        for r in filters.rows(report, failedOnly: failedOnly, text: filter.stringValue) {
            let indent = String(repeating: "    ", count: r.depth)
            let title = label(indent + r.title, bold: r.kind == .target, secondary: r.kind == .expansion, mono: r.kind == .expansion)
            if r.kind == .failure { title.textColor = Theme.errorColor }
            var mark = NSView()
            if r.kind == .test, let st = r.status {
                let dia = NSImageView(image: NSImage(systemSymbolName: "diamond.fill", accessibilityDescription: st.rawValue)!)
                dia.contentTintColor = st == .passed ? .systemGreen : (st == .failed ? Theme.errorColor : .secondaryLabelColor)
                mark = NSStackView(views: [dia, title])
            }
            rows.append([r.kind == .test ? mark : title, r.duration.map { label($0, secondary: true) } ?? NSView()])
        }
        let grid = NSGridView(views: rows)
        grid.columnSpacing = 24
        s.addArrangedSubview(grid)
    }

    @objc func failedFilterPicked(_ sender: NSMenuItem) { failedOnly = sender.tag == 1 }

    /// The checked item of filter pop-up `i`.
    func selectedFilterItem(_ i: Int) -> Int {
        switch i {
        case 0: failedOnly ? 1 : 0
        case 1: filters.failedRunsOnly ? 1 : 0
        case 2: filters.device == nil ? 0 : 1
        case 3: filters.configuration == nil ? 0 : 1
        default: filters.tag == nil ? 0 : 1
        }
    }

    /// Picks item `item` of filter pop-up `menu` (as a click would).
    public func pickFilter(menu: Int, item: Int) {
        let menus = TestReportFilters.menus(report)
        guard menus.indices.contains(menu), menus[menu].items.indices.contains(item) else { return }
        let on = item == 1
        switch menu {
        case 0: failedOnly = on
        case 1: filters.failedRunsOnly = on
        case 2: filters.device = on ? menus[menu].items[1] : nil
        case 3: filters.configuration = on ? menus[menu].items[1] : nil
        default: filters.tag = on ? menus[menu].items[1] : nil
        }
    }

    @objc func filterItemPicked(_ sender: NSMenuItem) { pickFilter(menu: sender.tag / 100, item: sender.tag % 100) }

    /// Expands or collapses a target row of the Coverage page.
    public func toggleCoverage(_ target: String) {
        if expandedCoverage.contains(target) { expandedCoverage.remove(target) } else { expandedCoverage.insert(target) }
    }

    @objc func coverageDisclosureClicked(_ b: NSButton) { if let t = b.identifier?.rawValue { toggleCoverage(t) } }

    private func coverage(into s: NSStackView) {
        lines.append("Show Test Bundles")
        s.addArrangedSubview(NSStackView(views: [showTestBundles, filter]))
        var rows: [[NSView]] = [[label("Name", bold: true), label("Coverage", bold: true), label("Executable Lines", bold: true)]]
        let items = CoverageModel.rows(report.context.coverage, showTestBundles: showTestBundles.state == .on, filter: filter.stringValue)
        // Target rows expand to their files (a filter shows matches open).
        for t in items {
            let open = expandedCoverage.contains(t.name) || (!filter.stringValue.isEmpty && !t.name.localizedCaseInsensitiveContains(filter.stringValue))
            for (item, depth) in [(t, 0)] + (open ? t.files.map { ($0, 1) } : []) {
                let name: NSView
                if depth == 0 {
                    let d = NSButton(title: open ? "\u{25BE}" : "\u{25B8}", target: self, action: #selector(coverageDisclosureClicked(_:)))
                    d.isBordered = false
                    d.identifier = .init(t.name)
                    d.isEnabled = !t.files.isEmpty
                    d.setAccessibilityLabel(open ? "Collapse \(t.name)" : "Expand \(t.name)")
                    name = NSStackView(views: [d, label(item.name, bold: true)])
                } else {
                    name = label("        " + item.name)
                }
                rows.append([name, ShareBar(share: item.fraction, text: CoverageModel.percent(item.fraction), color: .systemBlue),
                             label("\(item.executableLines)", secondary: true)])
                lines.append(CoverageModel.percent(item.fraction))
            }
        }
        let grid = NSGridView(views: rows)
        grid.columnSpacing = 40
        s.addArrangedSubview(grid)
        if report.context.coverage.isEmpty {
            s.addArrangedSubview(label("No coverage data: enable code coverage in the scheme's test action.", secondary: true))
        }
    }
}

/// A proportional bar with its value (summary table, coverage column).
final class ShareBar: NSView {
    let share: Double, color: NSColor
    init(share: Double, text: String, color: NSColor) {
        self.share = share
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: 120, height: 16))
        widthAnchor.constraint(equalToConstant: 120).isActive = true
        heightAnchor.constraint(equalToConstant: 16).isActive = true
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: 10, weight: .medium)
        l.frame = NSRect(x: 4, y: 0, width: 112, height: 15)
        addSubview(l)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).fill()
        color.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: bounds.width * CGFloat(max(0, min(1, share))), height: bounds.height), xRadius: 3, yRadius: 3).fill()
    }
}

/// The Insights page's results card: grouped content on a rounded,
/// quietly filled background (`TestReportModel.Card`).
final class ReportCardView: NSView {
    init(content: NSView) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        let pad = CGFloat(TestReportModel.Card.padding)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -pad),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
        ])
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let r = CGFloat(TestReportModel.Card.cornerRadius)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: r, yRadius: r)
        NSColor.quaternarySystemFill.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}

/// The Tests card's ring: passed and failed shares around the total,
/// `TestReportModel.Card.ringDiameter` (72) points across.
final class RingView: NSView {
    let passed: Int, failed: Int
    init(passed: Int, failed: Int) {
        self.passed = passed
        self.failed = failed
        let d = CGFloat(TestReportModel.Card.ringDiameter)
        super.init(frame: NSRect(x: 0, y: 0, width: d, height: d))
        widthAnchor.constraint(equalToConstant: d).isActive = true
        heightAnchor.constraint(equalToConstant: d).isActive = true
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let total = max(1, passed + failed)
        let c = NSPoint(x: bounds.midX, y: bounds.midY)
        var start: CGFloat = 90
        for (n, color) in [(passed, NSColor.systemGreen), (failed, Theme.errorColor)] where n > 0 {
            let sweep = 360 * CGFloat(n) / CGFloat(total)
            let p = NSBezierPath()
            let w = CGFloat(TestReportModel.Card.ringLineWidth)
            p.appendArc(withCenter: c, radius: bounds.width / 2 - w / 2, startAngle: start, endAngle: start - sweep, clockwise: true)
            p.lineWidth = w
            color.setStroke()
            p.stroke()
            start -= sweep
        }
        let t = NSAttributedString(string: "\(passed + failed) Tests", attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.labelColor])
        t.draw(at: NSPoint(x: c.x - t.size().width / 2, y: c.y - t.size().height / 2))
    }
}
