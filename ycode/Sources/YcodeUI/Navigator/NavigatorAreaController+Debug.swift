import AppKit
import YcodeDebug
import YcodeIDECore

/// The Debug and Breakpoint navigators' bottom-bar toggles, the process
/// row update and the breakpoint enabled marker
/// (specs/ide/reference-ui-4.md §5.3, §6).
extension NavigatorAreaController {
    /// Updates the process row and gauges without refetching threads.
    public func setDebugProcess(_ p: DebugProcessInfo?) {
        guard p != debugProcess else { return }
        debugProcess = p
        let s = lastDebugState
        setDebugState(threads: s.0, stoppedThread: s.1, frames: s.2)
    }

    /// Debug navigator ▸ filter options: View Process by Queue (tag 0),
    /// Show Gauges (tag 1).
    @objc func debugViewOptionChosen(_ item: NSMenuItem) {
        if item.tag == 0 { showThreadsByQueue.toggle() } else { showsGauges.toggle() }
        refreshDebugTree()
        rebuildFilterOptionsMenu()
    }

    /// The other threads' stacks for the Debug navigator (B7-F14), from
    /// the window's session (`threadStacksSource`).
    func debugThreadStacks() -> [Int: [StackFrame]] { threadStacksSource?() ?? [:] }

    /// Rebuilds the Debug navigator from the last state.
    func refreshDebugTree() {
        let s = lastDebugState
        setDebugState(threads: s.0, stoppedThread: s.1, frames: s.2)
    }

    /// The enabled marker at a breakpoint row's right end (a tag, filled
    /// when enabled).
    func addEnabledMarker(_ on: Bool, to cell: NSView) {
        let m = NSImageView(image: NSImage(systemSymbolName: on ? "tag.fill" : "tag", accessibilityDescription: on ? "Enabled" : "Disabled")!)
        m.contentTintColor = on ? Theme.breakpointColor : .tertiaryLabelColor
        m.toolTip = "Click to enable or disable the breakpoint"
        m.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(m)
        NSLayoutConstraint.activate([
            m.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            m.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
    }
}

extension NavigatorAreaController {
    /// The Energy Impact gauge's bar, left of the value (D3).
    func addLevelBar(_ level: Double, to cell: NSView) {
        let bar = NSLevelIndicator()
        bar.levelIndicatorStyle = .continuousCapacity
        bar.minValue = 0
        bar.maxValue = 1
        bar.doubleValue = level
        bar.toolTip = "Energy Impact"
        bar.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -70),
            bar.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            bar.widthAnchor.constraint(equalToConstant: 44),
            bar.heightAnchor.constraint(equalToConstant: 8),
        ])
    }

    /// The process row's buttons, right-aligned (D3).
    func addRowButtons(_ list: [(symbol: String, toolTip: String, action: String)], to cell: NSView) {
        let stack = NSStackView()
        stack.spacing = 2
        for b in list {
            let action = NSSelectorFromString(b.action)
            // The navigator's own controls (P-128) go to the navigator.
            let button = NSButton(image: NSImage(systemSymbolName: b.symbol, accessibilityDescription: b.toolTip)!,
                                  target: responds(to: action) ? self : nil, action: action)
            button.isBordered = false
            button.toolTip = b.toolTip
            button.setAccessibilityLabel(DebugNavigatorRows.processRowButtonNames[b.action] ?? b.toolTip)   // §8: the names
            button.contentTintColor = .secondaryLabelColor
            stack.addArrangedSubview(button)
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
    }

    /// The Debug navigator's thread (or queue) rows, without the process
    /// row and gauges.
    public var debugThreadRows: [OutlineItem] {
        let r = rows(6)
        guard debugProcess != nil, let root = r.first else { return r }
        return root.children.filter { $0.badge == nil }
    }

    /// The Breakpoint navigator's groups under the project root.
    public var breakpointGroups: [OutlineItem] { rows(7).first?.children ?? [] }
}

// MARK: B7-DEBUG-BKPT (P-125, P-128)

extension OutlineItem {
    /// The B7 debugger fields a filtered copy keeps.
    func copyDebugFields(from item: OutlineItem) {
        rowHeight = item.rowHeight
        sparkline = item.sparkline
        breakpointRef = item.breakpointRef
    }
}

extension NavigatorAreaController {
    /// The breakpoint context menu (P-125): for the clicked row, or for the
    /// selection when the clicked row is in it.
    func rebuildBreakpointRowMenu(_ menu: NSMenu) {
        let clicked = outline.clickedRow
        var rows = IndexSet()
        if clicked >= 0, !outline.selectedRowIndexes.contains(clicked) { rows = [clicked] } else { rows = outline.selectedRowIndexes }
        let refs = rows.compactMap { (outline.item(atRow: $0) as? OutlineItem)?.breakpointRef }
        guard !refs.isEmpty else { return }
        for item in breakpointRowMenu?(refs) ?? [] { menu.addItem(item) }
    }

    /// The breakpoint navigator's rows' references, in order (tests).
    public var breakpointRefs: [BreakpointRef] {
        func walk(_ items: [OutlineItem]) -> [BreakpointRef] { items.flatMap { ($0.breakpointRef.map { [$0] } ?? []) + walk($0.children) } }
        return walk(rows(7))
    }

    /// A gauge row's sparkline, left of its value (P-128). In a narrow
    /// navigator the title keeps its room: the sparkline gives way and hides
    /// once it would come nearer the title than
    /// `DebugNavigatorLayout.sparklineTitleGap` (it overlapped the titles).
    func addSparkline(_ values: [Double], to cell: NSView, after label: NSView) {
        let v = GaugeSparklineView(values: values)
        v.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(v)
        // Below the title's compression resistance: the title keeps its
        // width; the gap after it comes before the sparkline's width, which
        // narrows (and hides, `GaugeSparklineView`) when the row is short.
        let width = v.widthAnchor.constraint(equalToConstant: CGFloat(DebugNavigatorLayout.sparklineWidth))
        width.priority = .init(NSLayoutConstraint.Priority.defaultHigh.rawValue - 2)
        let gap = v.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: CGFloat(DebugNavigatorLayout.sparklineTitleGap))
        gap.priority = .init(NSLayoutConstraint.Priority.defaultHigh.rawValue - 1)
        label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        NSLayoutConstraint.activate([
            v.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -CGFloat(DebugNavigatorLayout.sparklineTrailing)),
            v.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            width,
            v.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(DebugNavigatorLayout.sparklineWidth)),
            v.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
            gap,
            v.heightAnchor.constraint(equalToConstant: CGFloat(DebugNavigatorLayout.sparklineHeight)),
        ])
    }

    /// The process row's gauge toggle (P-128).
    @objc func toggleDebugGauges(_ sender: Any?) {
        showsGauges.toggle()
        refreshDebugTree()
        rebuildFilterOptionsMenu()
    }

    /// The process row's View Process by Thread / Queue pop-up (P-128).
    @objc func showDebugProcessViewMenu(_ sender: NSButton) {
        guard sender.window?.isVisible == true else { return }
        debugProcessViewMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    /// The pop-up's menu: the two views, the current one checked.
    public func debugProcessViewMenu() -> NSMenu {
        let menu = NSMenu()
        for (i, v) in DebugNavigatorLayout.ProcessView.allCases.enumerated() {
            let item = NSMenuItem(title: v.rawValue, action: #selector(debugProcessViewChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.state = (v == .byQueue) == showThreadsByQueue ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc func debugProcessViewChosen(_ item: NSMenuItem) {
        showThreadsByQueue = item.tag == 1
        refreshDebugTree()
        rebuildFilterOptionsMenu()
    }

    /// The Debug navigator's top frame row (P-128: selected at a stop).
    public var topFrameRow: Int? {
        guard isViewLoaded, selectedIndex == 6 else { return nil }
        for r in 0..<outline.numberOfRows where (outline.item(atRow: r) as? OutlineItem)?.frameID != nil { return r }
        return nil
    }

    /// Selects the top frame's row (once per stop, by the window).
    public func selectTopFrame() {
        guard let r = topFrameRow else { return }
        outline.selectRowIndexes([r], byExtendingSelection: false)
        outline.scrollRowToVisible(r)
    }

    /// The selected row's frame id (tests).
    public var selectedFrameID: Int? {
        guard isViewLoaded, outline.selectedRow >= 0 else { return nil }
        return (outline.item(atRow: outline.selectedRow) as? OutlineItem)?.frameID
    }
}

/// A gauge's last samples as a line (P-128), Ycode's drawing.
final class GaugeSparklineView: NSView {
    let values: [Double]
    init(values: [Double]) {
        self.values = values
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Squeezed below its width by the title (a narrow navigator): hidden.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        isHidden = newSize.width < CGFloat(DebugNavigatorLayout.sparklineWidth) - 0.5
    }

    override func draw(_ dirtyRect: NSRect) {
        guard values.count > 1 else { return }
        let n = CGFloat(max(1, DebugNavigatorLayout.sparklineSamples - 1))
        let p = NSBezierPath()
        for (i, v) in values.enumerated() {
            let x = bounds.width - CGFloat(values.count - 1 - i) * bounds.width / n
            let pt = NSPoint(x: x, y: 1 + CGFloat(v) * (bounds.height - 2))
            if i == 0 { p.move(to: pt) } else { p.line(to: pt) }
        }
        p.lineWidth = 1
        NSColor.secondaryLabelColor.setStroke()
        p.stroke()
    }
}
