import AppKit
import YcodeDebug
import YcodeIDECore

// Data tips on macOS (P-124; the shared model is `DataTipModel.swift`):
// while the debugger is paused, the pointer resting on a variable in the
// source editor shows its value in beta 5's anchored popover
// (`AnchoredPopover`, `specs/ide/popovers.md` §11.1), anchored to the
// word's line box below it, the arrow pointing up, with the word in a grey
// dashed outline; it fades in from +540 to +752 ms ("ease")
// (`specs/ide/workflows-observed.md` §8). A scalar's row reads
// "name = value"; a struct's root row has a disclosure triangle, the name,
// and Quick Look (eye) and Print Description ("i"). The Linux IDE draws the
// same model in `ycode-ide/DataTipView.swift`.

/// One editor's data tips: tracks the pointer over its text view, runs the
/// controller's timing on a frame timer, shows and fades the popover, and
/// closes it on typing, a scroll, Escape, a click outside and the program
/// resuming (the controller watches the session).
@MainActor
public final class DataTipPresenter: NSResponder {
    public let controller: DataTipController
    weak var editor: SourceEditorController?
    public private(set) var popover: NSPopover?
    public private(set) var content: DataTipContentController?
    /// The edge the shown popover is on.
    public private(set) var edge = DataTipLayout.edge
    private var timer: Timer?
    /// The hovered word's dashed outline, over the text while the tip shows.
    public private(set) var outline: DataTipWordOutlineView?
    private var observers: [NSObjectProtocol] = []

    init(editor: SourceEditorController, controller: DataTipController) {
        self.editor = editor
        self.controller = controller
        super.init()
        controller.onChange = { [weak self] in self?.apply() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Starts tracking the pointer over the editor's text, and closing on
    /// typing and scrolling.
    func install() {
        guard let tv = editor?.textView else { return }
        tv.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                          owner: self, userInfo: nil))
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSText.didChangeNotification, object: tv, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.controller.close(.typing) }
        })
        if let clip = tv.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.controller.close(.scroll) }
            })
        }
    }

    // MARK: The pointer

    public override func mouseMoved(with event: NSEvent) {
        guard let tv = editor?.textView else { return }
        hover(at: tv.convert(event.locationInWindow, from: nil))
    }

    public override func mouseExited(with event: NSEvent) { hover(at: nil) }

    /// The pointer at `p` in the text view's coordinates (nil: it left).
    public func hover(at p: NSPoint?) {
        guard let editor else { return }
        let tv = editor.textView
        let file = editor.fileURL?.standardizedFileURL.path
        guard let p, let file, let hit = expression(at: p, in: tv) else {
            let over = p.map { controller.phase == .shown && DataTipLayout.keepRect(word: controller.wordRect, edge: edge).contains($0) } ?? false
            controller.pointer(over: nil, file: file, overTip: over)
            scheduleFrames()
            return
        }
        let over = controller.phase == .shown && DataTipLayout.keepRect(word: controller.wordRect, edge: edge).contains(p)
        let language = editor.language
        controller.pointer(over: hit.0, wordRect: hit.1, file: file, overTip: over,
                           validate: { [weak tv] e in tv.map { e.isCode(in: $0.string, language: language) } ?? false })
        scheduleFrames()
    }

    /// The expression whose word is under `p`, and the word's rectangle.
    func expression(at p: NSPoint, in tv: SourceTextView) -> (DataTipExpression, CGRect)? {
        let n = (tv.string as NSString).length
        guard n > 0 else { return nil }
        let i = tv.characterIndexForInsertion(at: p)
        guard i != NSNotFound else { return nil }
        for c in [i, i - 1] where c >= 0 && c < n {
            guard let r = tv.segmentRects(NSRange(location: c, length: 1)).first, r.insetBy(dx: -0.5, dy: 0).contains(p),
                  let e = DataTipExpression.candidate(at: c, in: tv.string),
                  let word = tv.segmentRects(e.word).first else { continue }
            return (e, word)
        }
        return nil
    }

    // MARK: Frames

    func scheduleFrames() {
        guard timer == nil, controller.needsFrames else { return }
        let t = Timer(timeInterval: DataTipTiming.frame, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// One frame: the controller's timing, then the popover.
    public func step() {
        let more = controller.frame()
        apply()
        if !more {
            timer?.invalidate()
            timer = nil
        }
    }

    /// Shows, updates, fades or removes the popover for the controller's state.
    func apply() {
        let rows = controller.rows
        guard controller.isPresented, !rows.isEmpty, let tv = editor?.textView else {
            dismiss()
            return
        }
        if content == nil {
            present(rows, in: tv)
        } else if content?.rows != rows {
            content?.update(rows)
            popover?.contentSize = content?.preferredContentSize ?? .zero
        }
        setOpacity(controller.opacity)
    }

    private func present(_ rows: [DataTipRow], in tv: SourceTextView) {
        let c = DataTipContentController(rows: rows)
        c.onToggle = { [weak self] id, on in
            guard let self else { return }
            Task { await self.controller.setExpanded(id, on) }
        }
        c.onPointer = { [weak self] over in
            self?.controller.pointerOverTip(over)
            self?.scheduleFrames()
        }
        c.onPrintDescription = { [weak self] in
            guard let self else { return }
            Task { await self.controller.printDescription() }
        }
        c.quickLookText = { [weak self] in self?.controller.quickLookText }
        _ = c.view
        content = c
        let symbol = controller.wordRect
        // Below the word, the arrow pointing up; above only when the editor
        // has no room below (`DataTipLayout.placement`).
        edge = DataTipLayout.placement(symbol: symbol, visible: QuickHelpPopover.visibleTextArea(of: tv), height: Double(c.preferredContentSize.height))
        // The anchor: the word with the 3-point gap above and below it.
        let anchor = symbol.insetBy(dx: 0, dy: -CGFloat(PopoverMetrics.textAnchorGap))
        let o = DataTipWordOutlineView(frame: DataTipLayout.wordOutline(symbol))
        tv.addSubview(o)
        outline = o
        popover = AnchoredPopover.show(c, anchor: anchor, of: tv, edge: edge) { [weak self] in self?.popoverClosed() }
    }

    /// The tip's opacity: the popover's window (with its glass), or the
    /// content alone when no window shows it (tests).
    private func setOpacity(_ a: Double) {
        if let w = popover?.contentViewController?.view.window {
            w.alphaValue = CGFloat(a)
            content?.view.alphaValue = 1
        } else {
            content?.view.alphaValue = CGFloat(a)
        }
    }

    /// The opacity the tip is drawn at (tests).
    public var shownOpacity: CGFloat {
        guard let content else { return 0 }
        return popover?.contentViewController?.view.window?.alphaValue ?? content.view.alphaValue
    }

    /// The shown rows' text (tests).
    public var rowTexts: [String] { content?.rows.map(\.text) ?? [] }

    private func dismiss() {
        guard content != nil else { return }
        let p = popover
        popover = nil
        content = nil
        outline?.removeFromSuperview()
        outline = nil
        p?.performClose(nil)
    }

    /// The system closed the popover (a click outside).
    private func popoverClosed() {
        guard popover != nil else { return }
        popover = nil
        content = nil
        outline?.removeFromSuperview()
        outline = nil
        controller.close(.click)
    }

    /// Escape: closes a shown tip; true when one was shown.
    public func escape() -> Bool { controller.close(.escape) }
}

/// The tip's content: the rows in the variables view's style
/// (`DataTipLayout`), a disclosure triangle toggling an aggregate.
@MainActor
public final class DataTipContentController: NSViewController {
    public private(set) var rows: [DataTipRow]
    var onToggle: ((String, Bool) -> Void)?
    var onPointer: ((Bool) -> Void)?
    var onPrintDescription: (() -> Void)?
    var quickLookText: (() -> String?)?
    let rowsView = DataTipRowsView()
    /// The body: the rows, scrolling past `DataTipLayout.maxVisibleRows`
    /// with an overlay scroller (B7-FIX-DEBUG; they were cut).
    let scrollView = NSScrollView()

    init(rows: [DataTipRow]) {
        self.rows = rows
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func loadView() {
        rowsView.onToggle = { [weak self] id, on in self?.onToggle?(id, on) }
        rowsView.onPointer = { [weak self] over in self?.onPointer?(over) }
        rowsView.onPrintDescription = { [weak self] in self?.onPrintDescription?() }
        rowsView.onQuickLook = { [weak self] rect in self?.showQuickLook(from: rect) }
        scrollView.contentView = DataTipClipView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.documentView = rowsView
        view = scrollView
        update(rows)
    }

    /// Whether the rows scroll (more than `DataTipLayout.maxVisibleRows`).
    public var scrolls: Bool { DataTipLayout.scrolls(rowCount: rows.count) }

    func update(_ rows: [DataTipRow]) {
        self.rows = rows
        rowsView.rows = rows
        let size = DataTipLayout.bodySize(rows: rows, textWidth: Double(rows.map { DataTipRowsView.text($0).size().width }.max() ?? 0))
        let s = NSSize(width: size.width, height: size.height)
        preferredContentSize = s
        scrollView.setFrameSize(s)
        rowsView.setFrameSize(NSSize(width: s.width, height: DataTipLayout.contentHeight(rowCount: rows.count)))
        rowsView.needsDisplay = true
    }

    /// The eye: the value in a popover under the button (on screen only).
    func showQuickLook(from rect: NSRect) {
        guard let text = quickLookText?(), rowsView.window?.isVisible == true else { return }
        let p = NSPopover()
        p.behavior = .semitransient
        let vc = NSViewController()
        let f = NSTextField(wrappingLabelWithString: text)
        f.font = .monospacedSystemFont(ofSize: CGFloat(DataTipLayout.fontSize), weight: .regular)
        f.isSelectable = true
        f.preferredMaxLayoutWidth = 360
        let box = NSStackView(views: [f])
        box.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        vc.view = box
        p.contentViewController = vc
        p.show(relativeTo: rect, of: rowsView, preferredEdge: .maxY)
    }
}

/// The body's clip view: flipped, so the rows start at the top.
final class DataTipClipView: NSClipView {
    override var isFlipped: Bool { true }
}

/// The hovered word's outline: grey #808080, dashed (`DataTipLayout`).
@MainActor
public final class DataTipWordOutlineView: NSView {
    public override var isFlipped: Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func draw(_ dirtyRect: NSRect) {
        let m = DataTipLayout.self
        let w = CGFloat(m.wordOutlineWidth)
        let path = NSBezierPath(rect: bounds.insetBy(dx: w / 2, dy: w / 2))
        path.lineWidth = w
        let dash = m.wordOutlineDash.map { CGFloat($0) }
        path.setLineDash(dash, count: dash.count, phase: 0)
        let v = m.wordOutlineColor
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1).setStroke()
        path.stroke()
    }
}

/// The rows, drawn: per row the triangle (aggregates), the name, " = " and
/// the value (a struct's root row: its name, Quick Look and Print Description).
@MainActor
public final class DataTipRowsView: NSView {
    var rows: [DataTipRow] = [] { didSet { setAccessibilityValue(rows.map(\.text).joined(separator: "\n")) } }
    var onToggle: ((String, Bool) -> Void)?
    var onPointer: ((Bool) -> Void)?
    var onPrintDescription: (() -> Void)?
    var onQuickLook: ((NSRect) -> Void)?

    public override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Data Tip")
        setAccessibilityIdentifier("datatip.popover")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func text(_ r: DataTipRow) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: CGFloat(DataTipLayout.fontSize))
        let s = NSMutableAttributedString(string: r.name, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        let secondary: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        if !r.typePart.isEmpty { s.append(NSAttributedString(string: r.typePart, attributes: secondary)) }
        if !r.isExpandable {
            s.append(NSAttributedString(string: " = ", attributes: secondary))
            s.append(NSAttributedString(string: r.value, attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        }
        return s
    }

    /// Row `i`'s rectangle.
    func rowRect(_ i: Int) -> NSRect {
        let m = DataTipLayout.self
        return NSRect(x: 0, y: m.verticalPadding + Double(i) * m.rowHeight, width: Double(bounds.width), height: m.rowHeight)
    }

    /// The disclosure triangle's rectangle in row `i`.
    func triangleRect(_ i: Int) -> NSRect {
        let m = DataTipLayout.self
        let r = rowRect(i)
        return NSRect(x: m.horizontalPadding + Double(rows[i].level) * m.indent, y: Double(r.minY), width: m.disclosureWidth, height: m.rowHeight)
    }

    /// Quick Look's (0) and Print Description's (1) rectangles at the end
    /// of row `i` (a struct's root row).
    func buttonRect(_ i: Int, _ k: Int) -> NSRect {
        let m = DataTipLayout.self
        let r = rowRect(i)
        let x = Double(bounds.width) - m.horizontalPadding - Double(2 - k) * m.buttonSize - Double(1 - k) * m.buttonGap
        return NSRect(x: x, y: Double(r.midY) - m.buttonSize / 2, width: m.buttonSize, height: m.buttonSize)
    }

    static func symbolImage(_ name: String, description: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .regular))
    }

    /// `img` tinted with `color`, centred in `r`.
    func drawTinted(_ img: NSImage, in r: NSRect, color: NSColor) {
        let tinted = NSImage(size: img.size, flipped: false) { rect in
            img.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: NSRect(x: r.midX - img.size.width / 2, y: r.midY - img.size.height / 2, width: img.size.width, height: img.size.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let m = DataTipLayout.self
        for (i, row) in rows.enumerated() {
            let r = rowRect(i)
            guard r.intersects(dirtyRect) else { continue }
            if row.isExpandable {
                let t = triangleRect(i)
                let config = NSImage.SymbolConfiguration(pointSize: 8, weight: .semibold)
                if let img = NSImage(systemSymbolName: row.isExpanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)?
                    .withSymbolConfiguration(config) {
                    let tinted = NSImage(size: img.size, flipped: false) { rect in
                        img.draw(in: rect)
                        NSColor.secondaryLabelColor.set()
                        rect.fill(using: .sourceAtop)
                        return true
                    }
                    tinted.draw(in: NSRect(x: t.midX - img.size.width / 2, y: t.midY - img.size.height / 2, width: img.size.width, height: img.size.height),
                                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
            let buttons = m.showsValueButtons(row)
            if buttons {
                for (k, (name, label)) in [("eye", "Quick Look"), ("info.circle", "Print Description")].enumerated() {
                    if let img = Self.symbolImage(name, description: label) { drawTinted(img, in: buttonRect(i, k), color: .secondaryLabelColor) }
                }
            }
            let a = Self.text(row)
            let h = a.size().height
            let x = m.textX(level: row.level, in: rows)
            let end = Double(bounds.width) - m.horizontalPadding - (buttons ? m.buttonsWidth : 0)
            a.draw(with: NSRect(x: x, y: Double(r.midY - h / 2), width: end - x, height: Double(h)),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        for i in rows.indices where DataTipLayout.showsValueButtons(rows[i]) {
            if buttonRect(i, 0).contains(p) { onQuickLook?(buttonRect(i, 0)); return }
            if buttonRect(i, 1).contains(p) { onPrintDescription?(); return }
        }
        for i in rows.indices where rows[i].isExpandable && rowRect(i).contains(p) {
            // The triangle, or anywhere on an aggregate's row.
            onToggle?(rows[i].id, !rows[i].isExpanded)
            return
        }
    }

    /// Clicks reach the rows though the popover's window is not key.
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas where a.owner === self { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    public override func mouseEntered(with event: NSEvent) { onPointer?(true) }
    public override func mouseExited(with event: NSEvent) { onPointer?(false) }
}

extension WorkspaceWindowController {
    /// Gives an editor its data tips over this window's session (called
    /// from `wire(_:)` for every editor, tab and split).
    func wireDataTips(_ e: SourceEditorController) {
        guard e.dataTips == nil else { return }
        let p = DataTipPresenter(editor: e, controller: DataTipController(session: session))
        e.dataTips = p
        p.install()
    }
}
