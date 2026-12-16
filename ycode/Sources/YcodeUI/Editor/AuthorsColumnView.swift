import AppKit
import YcodeIDECore

/// Editor ▸ Authors on the right of the text (P-073, `AuthorsColumn`): a
/// view inside the text view, so it scrolls with the lines, ending at the
/// minimap; the text is not re-wrapped. Each block: the author with the
/// date at the right, then the message, wrapped over the block's rows
/// (B7-F14); "• Not Committed" for local
/// changes. The pointer over a block fills it; a click selects every block
/// of that commit and shows the commit. Each block is a "Show details"
/// button for assistive technologies.
@MainActor
final class AuthorsColumnView: NSView {
    weak var owner: SourceEditorController?
    var entries: [AuthorsColumn.Entry] = [] {
        didSet { if entries != oldValue { needsDisplay = true; elements = nil; selectedLines = selectedLines.filter { l in entries.contains { $0.firstLine == l } } } }
    }
    /// The first lines of the selected blocks (one commit's).
    private(set) var selectedLines: [Int] = [] { didSet { if selectedLines != oldValue { needsDisplay = true } } }
    private(set) var hoveredLine: Int? { didSet { if hoveredLine != oldValue { needsDisplay = true } } }
    private var elements: [NSAccessibilityElement]?

    override var isFlipped: Bool { true }

    /// The block's rectangle in this view (its lines' rows).
    func rect(of e: AuthorsColumn.Entry) -> NSRect? {
        guard let tv = owner?.textView, let r = tv.lineRect(e.firstLine) else { return nil }
        let last = tv.lineRect(e.firstLine + e.lineCount - 1) ?? r
        let inTV = NSRect(x: frame.minX, y: r.minY, width: bounds.width, height: max(r.height, last.maxY - r.minY))
        return convert(inTV, from: tv)
    }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private func color(_ dark: UInt32, light: NSColor) -> NSColor { isDark ? NSColor(editorHex: dark) : light }

    override func draw(_ dirtyRect: NSRect) {
        color(AuthorsColumn.background, light: NSColor.windowBackgroundColor).setFill()
        bounds.fill()
        let lh = Theme.lineHeight
        let titleColor = color(AuthorsColumn.titleColor, light: .labelColor)
        let dimColor = color(AuthorsColumn.messageColor, light: .secondaryLabelColor)
        let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: CGFloat(AuthorsColumn.titleFontSize)), .foregroundColor: titleColor]
        let date: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: CGFloat(AuthorsColumn.messageFontSize)), .foregroundColor: titleColor]
        let dim: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: CGFloat(AuthorsColumn.messageFontSize)), .foregroundColor: dimColor]
        let pad: CGFloat = 8
        for e in entries {
            guard let r = rect(of: e), r.intersects(dirtyRect) else { continue }
            if !e.isUncommitted, selectedLines.contains(e.firstLine) {
                color(AuthorsColumn.selectedFill, light: .selectedContentBackgroundColor.withAlphaComponent(0.3)).setFill()
                r.fill()
            } else if hoveredLine == e.firstLine {
                color(AuthorsColumn.hoverFill, light: .quaternaryLabelColor).setFill()
                r.fill()
            }
            color(AuthorsColumn.boundaryInColumn, light: .separatorColor).setFill()
            NSRect(x: 0, y: r.minY, width: bounds.width, height: 1).fill()
            let dateSize = (e.date as NSString).size(withAttributes: date)
            let titleWidth = bounds.width - 2 * pad - (e.date.isEmpty ? 0 : dateSize.width + 6)
            draw(e.title, in: NSRect(x: pad, y: r.minY, width: titleWidth, height: lh), attributes: e.isUncommitted ? dim : title)
            if !e.date.isEmpty { draw(e.date, in: NSRect(x: bounds.width - pad - dateSize.width, y: r.minY, width: dateSize.width, height: lh), attributes: date) }
            if let m = e.message {
                // B7-F14: the message wraps over the block's rows.
                let lines = AuthorsColumn.messageLineLimit(blockLines: e.lineCount)
                drawWrapped(m, in: NSRect(x: pad, y: r.minY + lh, width: bounds.width - 2 * pad, height: lh * CGFloat(lines)), lineHeight: lh, attributes: dim)
            }
        }
        color(AuthorsColumn.border, light: .separatorColor).setFill()
        NSRect(x: 0, y: dirtyRect.minY, width: 1, height: dirtyRect.height).fill()
    }

    /// `s` word-wrapped from the top of `r`, one line per `lineHeight`,
    /// the last line that fits ending in an ellipsis when cut.
    private func drawWrapped(_ s: String, in r: NSRect, lineHeight lh: CGFloat, attributes: [NSAttributedString.Key: Any]) {
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        para.minimumLineHeight = lh
        para.maximumLineHeight = lh
        var a = attributes
        a[.paragraphStyle] = para
        let font = (attributes[.font] as? NSFont) ?? .systemFont(ofSize: 11)
        a[.baselineOffset] = (lh - (font.ascender - font.descender)) / 2
        (s as NSString).draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: a)
    }

    /// The message's lines as drawn in a block (tests): word-wrapped to the
    /// column's width.
    func messageLines(_ e: AuthorsColumn.Entry) -> Int {
        guard let m = e.message else { return 0 }
        let font = NSFont.systemFont(ofSize: CGFloat(AuthorsColumn.messageFontSize))
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        para.minimumLineHeight = Theme.lineHeight
        para.maximumLineHeight = Theme.lineHeight
        let h = (m as NSString).boundingRect(with: NSSize(width: bounds.width - 16, height: 10_000), options: [.usesLineFragmentOrigin],
                                             attributes: [.font: font, .paragraphStyle: para]).height
        return min(AuthorsColumn.messageLineLimit(blockLines: e.lineCount), max(1, Int((h / Theme.lineHeight).rounded())))
    }

    private func draw(_ s: String, in r: NSRect, attributes: [NSAttributedString.Key: Any]) {
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        var a = attributes
        a[.paragraphStyle] = para
        let h = (s as NSString).size(withAttributes: a).height
        (s as NSString).draw(with: NSRect(x: r.minX, y: r.minY + (r.height - h) / 2, width: r.width, height: h),
                             options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: a)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { hoveredLine = entry(at: convert(event.locationInWindow, from: nil))?.firstLine }
    override func mouseExited(with event: NSEvent) { hoveredLine = nil }

    /// Hover (tests).
    func setHovered(line: Int?) { hoveredLine = line }

    /// The block under a point.
    func entry(at p: NSPoint) -> AuthorsColumn.Entry? {
        entries.first { rect(of: $0)?.contains(p) == true }
    }

    override func mouseDown(with event: NSEvent) {
        guard let e = entry(at: convert(event.locationInWindow, from: nil)) else { return }
        showDetails(e)
    }

    /// A click: every block of the commit selected, then its details.
    func showDetails(_ e: AuthorsColumn.Entry) {
        selectedLines = AuthorsColumn.selection(for: e, in: entries)
        owner?.gutter.onAuthorsClick?(e.firstLine)
    }

    // MARK: Accessibility: each block a "Show details" button

    override func isAccessibilityElement() -> Bool { false }

    override func accessibilityChildren() -> [Any]? {
        if let elements { return elements }
        let made: [NSAccessibilityElement] = entries.compactMap { e in
            guard let r = rect(of: e) else { return nil }
            let el = AuthorsBlockElement()
            el.entry = e
            el.column = self
            el.setAccessibilityRole(.button)
            el.setAccessibilityLabel(AuthorsColumn.showDetails)
            el.setAccessibilityValue([e.title, e.date, e.message ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
            el.setAccessibilityParent(self)
            el.setAccessibilityFrameInParentSpace(r)
            return el
        }
        elements = made
        return made
    }
}

/// One block's button for assistive technologies.
final class AuthorsBlockElement: NSAccessibilityElement {
    var entry: AuthorsColumn.Entry?
    weak var column: AuthorsColumnView?

    override func accessibilityPerformPress() -> Bool {
        guard let entry else { return false }
        nonisolated(unsafe) let column = column
        MainActor.assumeIsolated { column?.showDetails(entry) }
        return true
    }
}

extension SourceEditorController {
    /// The column's view, made on first use.
    var authorsColumn: AuthorsColumnView? {
        textView.subviews.compactMap { $0 as? AuthorsColumnView }.first
    }

    /// Shows, places or removes the column (P-073).
    func layoutAuthorsColumn() {
        guard showsAuthors else { authorsColumn?.removeFromSuperview(); return }
        let column = authorsColumn ?? {
            let v = AuthorsColumnView()
            v.owner = self
            textView.addSubview(v)
            return v
        }()
        let width = CGFloat(AuthorsColumn.width)
        let visibleEnd = textView.convert(NSPoint(x: scrollView.contentView.bounds.maxX, y: 0), from: scrollView.contentView).x
        // At the right of the visible text, ending at the minimap; the text
        // is not re-wrapped (`AuthorsColumn.reflowsText`).
        var x = visibleEnd - width
        if minimapWidthValue > 0, !minimap.isHidden {
            x = min(x, textView.convert(NSPoint(x: minimapLeftEdge, y: 0), from: view).x - width)
        }
        let f = NSRect(x: x, y: 0, width: width, height: textView.bounds.height)
        if column.frame != f { column.frame = f }
        column.entries = AuthorsColumn.entries(authorBlocks)
        column.needsDisplay = true
    }

    /// The room the column takes from the wrapped text.
    var authorsColumnRoom: CGFloat { CGFloat(AuthorsColumn.room(shown: showsAuthors)) }
}

extension SourceTextView {
    /// Editor ▸ Authors: a 1-point line over the text at each block's top
    /// (#484848 in dark, §11).
    func drawAuthorBoundaries(in rect: NSRect, dark: Bool) {
        guard let owner, owner.showsAuthors else { return }
        (dark ? NSColor(editorHex: AuthorsColumn.boundaryOverText) : NSColor.separatorColor).setFill()
        for b in owner.authorBlocks where b.firstLine > 1 {
            guard let r = lineRect(b.firstLine), r.minY >= rect.minY - 1, r.minY <= rect.maxY + 1 else { continue }
            NSRect(x: 0, y: r.minY, width: bounds.width, height: 1).fill()
        }
    }
}
