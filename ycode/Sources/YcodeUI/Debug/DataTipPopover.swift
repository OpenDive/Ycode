import AppKit
import YcodeDebug
import YcodeIDECore

// Data tips on macOS (P-124; the shared model is `DataTipModel.swift`):
// while the debugger is paused, the pointer resting on a variable in the
// source editor shows its value in an opaque tip anchored at the word,
// just below it (B7-F14, `DataTipLayout.tipFrame`), with the word in a grey
// dashed outline; it fades in from +540 to +752 ms ("ease")
// (`specs/ide/workflows-observed.md` §8). A row reads "name: Type = value";
// an aggregate's root row has a disclosure triangle, and Quick Look (eye)
// and Print Description ("i"). The Linux IDE draws the same model in
// `ycode-ide/DataTipView.swift`.

/// One editor's data tips: tracks the pointer over its text view, runs the
/// controller's timing on a frame timer, shows and fades the popover, and
/// closes it on typing, a scroll, Escape, a click outside and the program
/// resuming (the controller watches the session).
@MainActor
public final class DataTipPresenter: NSResponder {
    public let controller: DataTipController
    weak var editor: SourceEditorController?
    /// The tip: an opaque body in the text view, over the text (B7-F14).
    public private(set) var tip: DataTipBodyView?
    /// Kept for callers that looked for a popover: the tip is no longer one.
    public var popover: NSPopover? { nil }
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
        // A click in the text (it moves the selection) closes the tip, as a
        // click outside the popover did. On the next turn, so that typing
        // (which moves the selection first) is reported as typing.
        observers.append(nc.addObserver(forName: NSTextView.didChangeSelectionNotification, object: tv, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.controller.phase == .shown { _ = self?.controller.close(.click) } } }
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
        // Over the tip itself: it stays (its rows track the pointer).
        if let p, let tip, tip.frame.contains(p) {
            controller.pointerOverTip(true)
            scheduleFrames()
            return
        }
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
            place(in: tv)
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
        let o = DataTipWordOutlineView(frame: DataTipLayout.wordOutline(controller.wordRect))
        tv.addSubview(o)
        outline = o
        let body = DataTipBodyView(content: c.view)
        tv.addSubview(body)
        tip = body
        place(in: tv)
    }

    /// The tip's frame: just below the word, its first row's text under
    /// the word (`DataTipLayout.tipFrame`); above when there is no room.
    private func place(in tv: SourceTextView) {
        guard let tip, let c = content else { return }
        let rows = c.rows
        let (e, f) = DataTipLayout.tipFrame(word: controller.wordRect, body: c.preferredContentSize, rows: rows,
                                            visible: QuickHelpPopover.visibleTextArea(of: tv))
        edge = e
        tip.frame = f
        tip.layoutContent()
    }

    /// The tip's opacity (the fade).
    private func setOpacity(_ a: Double) {
        tip?.alphaValue = CGFloat(a)
        content?.view.alphaValue = 1
    }

    /// The opacity the tip is drawn at (tests).
    public var shownOpacity: CGFloat {
        guard content != nil else { return 0 }
        return tip?.alphaValue ?? 0
    }

    /// The shown rows' text (tests).
    public var rowTexts: [String] { content?.rows.map(\.text) ?? [] }

    private func dismiss() {
        guard content != nil else { return }
        content = nil
        tip?.removeFromSuperview()
        tip = nil
        outline?.removeFromSuperview()
        outline = nil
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
        // The value, or an aggregate's summary (B7-F15, `DataTipRow.valueText`).
        if let v = r.valueText {
            s.append(NSAttributedString(string: " = ", attributes: secondary))
            s.append(NSAttributedString(string: v, attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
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

/// The tip's body (B7-F14): opaque, rounded, a 1-point edge and a soft
/// shadow, the rows inside; it sits in the text view over the text.
@MainActor
public final class DataTipBodyView: NSView {
    let content: NSView
    public override var isFlipped: Bool { true }

    init(content: NSView) {
        self.content = content
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = CGFloat(DataTipLayout.cornerRadius)
        layer?.borderWidth = 1
        layer?.masksToBounds = false
        shadow = NSShadow()
        layer?.shadowOpacity = 0.25
        layer?.shadowRadius = 6
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        addSubview(content)
        setAccessibilityRole(.popover)
        setAccessibilityLabel("Data tip")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func layoutContent() {
        content.frame = bounds
        needsDisplay = true
    }

    public override func layout() {
        super.layout()
        content.frame = bounds
    }

    public override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = NSColor(editorHex: DataTipLayout.bodyFill(dark: dark)).cgColor
        layer?.borderColor = NSColor(editorHex: DataTipLayout.bodyEdge(dark: dark)).cgColor
    }

    public override var wantsUpdateLayer: Bool { true }

    public override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}
