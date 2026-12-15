import AppKit
import YcodeIDECore

/// The change bar's commands (P-135, `ChangeBarMenu`): a click on a bar in
/// the gutter opens Show Change, Stage Change and Discard Change for that
/// bar's region in a popover anchored to the bar, and the changed range
/// gets an outline while it is open (B7-F14, `ChangeBarPopover`).
extension WorkspaceWindowController {
    /// Tests build the commands without showing the popover.
    public nonisolated(unsafe) static var suppressesChangeBarPopUp = false

    /// The commands for the bar on `line` of `e` (as menu items: the
    /// titles, states and actions), shown in the popover at the bar with
    /// the range outlined. The outline and the popover's content are
    /// built even off screen (tests read them from `changeBarPresentation`).
    @discardableResult
    public func popUpChangeBarMenu(line: Int, in e: SourceEditorController) -> NSMenu? {
        guard let region = e.gutter.changeRegion(atLine: line) else { return nil }
        let menu = NSMenu(title: "Change")
        menu.autoenablesItems = false
        for item in ChangeBarPopover.items(for: region) {
            let m = NSMenuItem(title: item.title, action: #selector(changeBarMenuItem(_:)), keyEquivalent: "")
            m.isEnabled = item.isEnabled
            m.target = self
            m.representedObject = ChangeBarChoice(action: item.action, line: line, editor: e)
            menu.addItem(m)
        }
        guard !Self.suppressesChangeBarPopUp else { return menu }
        changeBarPresentation.show(region: region, line: line, items: menu.items, editor: e)
        return menu
    }

    /// The change bar's popover and outline (one per window).
    public var changeBarPresentation: ChangeBarPresentation {
        if let p = objc_getAssociatedObject(self, &ChangeBarPresentation.key) as? ChangeBarPresentation { return p }
        let p = ChangeBarPresentation()
        objc_setAssociatedObject(self, &ChangeBarPresentation.key, p, .OBJC_ASSOCIATION_RETAIN)
        return p
    }

    @objc func changeBarMenuItem(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? ChangeBarChoice, let e = c.editor else { return }
        performChangeBarAction(c.action, line: c.line, in: e)
    }

    /// One of the menu's actions on the region at `line`.
    public func performChangeBarAction(_ action: ChangeBarMenu.Action, line: Int, in e: SourceEditorController) {
        switch action {
        case .show:
            showChangeInCodeReview(line: line, in: e)
        case .stage:
            _ = stageChange(line: line, in: e)
        case .discard:
            discardChange(line: line, in: e)
        }
    }

    /// Stage Change: only the region's lines go into the index (in the
    /// background); the bars and the navigator follow.
    @discardableResult
    public func stageChange(line: Int, in e: SourceEditorController) -> Task<Void, Never>? {
        guard let repo = repository, let url = e.fileURL else { NSSound.beep(); return nil }
        let text = e.text
        return Task { [weak self, weak e] in
            let ok = await Task.detached { (try? repo.stageChange(of: url.path, line: line, workingText: text)) ?? false }.value
            if !ok { NSSound.beep() }
            e?.refreshSourceChanges()
            self?.sourceControl.scheduleRefresh()
        }
    }

    /// Discard Change: the region's lines return to the index version, as
    /// one edit the user can undo; the file is not saved.
    public func discardChange(line: Int, in e: SourceEditorController) {
        guard let base = e.changeBaselineCache?.base, e.changeBaselineCache?.url == e.fileURL else { NSSound.beep(); return }
        let baseText = base.index ?? base.head ?? ""
        guard let hunk = ChangeHunk.at(line: line, text: e.text, base: baseText) else { NSSound.beep(); return }
        e.replaceText(with: hunk.reverted(e.text, to: baseText), actionName: ChangeBarMenu.discardTitle)
        e.recomputeSourceChanges()
    }
}

/// What a change-bar menu item acts on.
final class ChangeBarChoice: NSObject {
    let action: ChangeBarMenu.Action
    let line: Int
    weak var editor: SourceEditorController?

    init(action: ChangeBarMenu.Action, line: Int, editor: SourceEditorController) {
        self.action = action
        self.line = line
        self.editor = editor
    }
}

/// The change bar's popover (B7-F14): the commands as rows in a popover
/// whose arrow points at the bar, and an outline around the changed lines
/// while it is open.
@MainActor
public final class ChangeBarPresentation {
    nonisolated(unsafe) static var key = 0
    /// The rows (the popover's content).
    public private(set) var content: ChangeBarPopoverController?
    /// The outline around the range, in the text view.
    public private(set) var outline: ChangeRangeOutlineView?
    /// The popover, when the window is on screen.
    public private(set) var popover: NSPopover?
    /// The bar the popover points at, in gutter coordinates.
    public private(set) var anchor: NSRect = .zero

    public var isOpen: Bool { content != nil }

    func show(region: SourceChangeRegion, line: Int, items: [NSMenuItem], editor e: SourceEditorController) {
        close()
        let c = ChangeBarPopoverController(items: items)
        c.onChoose = { [weak self] in self?.popover?.performClose(nil); self?.close() }
        _ = c.view
        content = c
        // The outline over the range's lines in the text view.
        let tv = e.textView
        let lines = ChangeBarPopover.lines(of: region)
        if let first = tv.lineRect(lines.lowerBound) ?? tv.lineRect(max(1, lines.lowerBound - 1)) {
            let last = tv.lineRect(lines.upperBound) ?? first
            let top = region.kind == .deleted && tv.lineRect(lines.lowerBound) == nil ? first.maxY : first.minY
            let r = ChangeBarPopover.outline(region: region, firstTop: Double(top), lastBottom: Double(last.maxY), textWidth: Double(tv.bounds.width))
            let o = ChangeRangeOutlineView(frame: NSRect(x: r.x, y: r.y, width: r.width, height: r.height))
            tv.addSubview(o)
            outline = o
        }
        // The anchor: the bar.
        let g = e.gutter
        let bar = g.changeBarRects(g.visibleLines()).first { $0.0 == region }?.1
            ?? NSRect(x: 0, y: 0, width: 5, height: 14)
        let a = ChangeBarPopover.anchor(bar: .init(x: Double(bar.minX), y: Double(bar.minY), width: Double(bar.width), height: Double(bar.height)))
        anchor = NSRect(x: a.x, y: a.y, width: a.width, height: a.height)
        guard g.window?.isVisible == true else { return }
        let p = NSPopover()
        p.animates = false
        p.behavior = .transient
        p.contentViewController = c
        p.contentSize = c.preferredContentSize
        let d = AnchoredPopover.Delegate { [weak self] in self?.close() }
        p.delegate = d
        objc_setAssociatedObject(p, &AnchoredPopover.Delegate.key, d, .OBJC_ASSOCIATION_RETAIN)
        p.show(relativeTo: anchor, of: g, preferredEdge: .maxX)
        popover = p
    }

    /// Closes the popover and removes the outline.
    public func close() {
        outline?.removeFromSuperview()
        outline = nil
        content = nil
        let p = popover
        popover = nil
        if p?.isShown == true { p?.performClose(nil) }
    }
}

/// The changed range's outline while the change bar's popover is open.
@MainActor
public final class ChangeRangeOutlineView: NSView {
    public override var isFlipped: Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func draw(_ dirtyRect: NSRect) {
        let m = ChangeBarPopover.self
        let w = CGFloat(m.outlineWidth)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: w / 2, dy: w / 2), xRadius: CGFloat(m.outlineCorner), yRadius: CGFloat(m.outlineCorner))
        path.lineWidth = w
        let v = m.outlineColor
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1).setStroke()
        path.stroke()
    }
}

/// The popover's rows: one per command, highlighted under the pointer,
/// a click runs it (the menu item's target and action).
@MainActor
public final class ChangeBarPopoverController: NSViewController {
    public let items: [NSMenuItem]
    var onChoose: (() -> Void)?

    init(items: [NSMenuItem]) {
        self.items = items
        super.init(nibName: nil, bundle: nil)
        let s = ChangeBarPopover.bodySize(count: items.count)
        preferredContentSize = NSSize(width: s.width, height: s.height)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public override func loadView() {
        let s = ChangeBarPopover.bodySize(count: items.count)
        let v = NSView(frame: NSRect(x: 0, y: 0, width: s.width, height: s.height))
        for (i, item) in items.enumerated() {
            let b = NSButton(title: item.title, target: self, action: #selector(choose(_:)))
            b.tag = i
            b.isBordered = false
            b.alignment = .left
            b.font = .systemFont(ofSize: CGFloat(ChangeBarPopover.fontSize))
            b.isEnabled = item.isEnabled
            b.setAccessibilityRole(.menuItem)
            let y = s.height - ChangeBarPopover.verticalPadding - Double(i + 1) * ChangeBarPopover.rowHeight
            b.frame = NSRect(x: ChangeBarPopover.titleInset, y: y, width: s.width - ChangeBarPopover.titleInset * 2, height: ChangeBarPopover.rowHeight)
            v.addSubview(b)
        }
        view = v
    }

    /// The row buttons, top to bottom (tests).
    public var buttons: [NSButton] { view.subviews.compactMap { $0 as? NSButton } }

    @objc func choose(_ sender: NSButton) {
        let item = items[sender.tag]
        guard item.isEnabled, let action = item.action else { return }
        onChoose?()
        NSApp.sendAction(action, to: item.target, from: item)
    }
}
