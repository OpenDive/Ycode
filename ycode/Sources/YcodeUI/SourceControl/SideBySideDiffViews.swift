import AppKit
import YcodeIDECore

/// A commit card's diff side by side (B7-F14, `SideBySideDiff`): the old
/// text on the left, the new on the right, each with its line numbers in
/// the editor's syntax colours, the changed lines tinted, and a band
/// joining each change's lines across the middle column. The Linux IDE
/// draws the same model (`ycode-ide/SideBySideDiffView.swift`).
@MainActor
enum SideBySideDiffText {
    /// One side's text: a fixed-height row per line (number, code).
    static func render(_ side: [SideBySideDiff.Line], removed: Bool, lines: [UnifiedDiffLines.Line], fileName: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let font = NSFont.monospacedSystemFont(ofSize: CGFloat(CommitMode.cardFontSize), weight: .regular)
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = CGFloat(SideBySideDiff.rowHeight)
        para.maximumLineHeight = CGFloat(SideBySideDiff.rowHeight)
        para.lineBreakMode = .byClipping
        let sides = DiffSyntaxSides(lines)
        let newThemed = MergeCanvasView.themed(sides.newLines, fileName: fileName)
        let oldThemed = MergeCanvasView.themed(sides.oldLines, fileName: fileName)
        for l in side {
            let row = NSMutableAttributedString(string: (l.number.map(String.init) ?? "").leftPadded(5) + "  ",
                                                attributes: [.foregroundColor: NSColor.tertiaryLabelColor])
            let code: NSAttributedString
            if let i = l.source, let p = sides.places[i], (p.isNew ? newThemed : oldThemed).indices.contains(p.index) {
                code = (p.isNew ? newThemed : oldThemed)[p.index]
            } else {
                code = NSAttributedString(string: MergeSheetLayout.expandTabs(l.text), attributes: [.foregroundColor: NSColor.textColor])
            }
            row.append(code)
            row.append(NSAttributedString(string: "\n"))
            let all = NSRange(location: 0, length: row.length)
            row.addAttribute(.font, value: font, range: all)
            row.addAttribute(.paragraphStyle, value: para, range: all)
            out.append(row)
        }
        return out
    }

    /// A text view for one side: not editable, no wrapping (rows stay one
    /// line tall, so the bands meet their rows).
    static func sideView() -> SideBySideTextView {
        let t = SideBySideTextView()
        t.isEditable = false
        t.drawsBackground = false
        t.textContainerInset = NSSize(width: 0, height: 4)
        t.textContainer?.widthTracksTextView = false
        t.textContainer?.containerSize = NSSize(width: 100_000, height: CGFloat.greatestFiniteMagnitude)
        t.textContainer?.lineFragmentPadding = 0
        return t
    }
}

/// One side's text view: the changed rows tinted (and the gap rows
/// shaded) across the side's whole width, not only behind the text.
@MainActor
public final class SideBySideTextView: NSTextView {
    /// The rows drawn, and whether they are the old side's.
    var rows: [SideBySideDiff.Line] = [] { didSet { needsDisplay = true } }
    var removed = false

    public override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        let h = CGFloat(SideBySideDiff.rowHeight), top = textContainerInset.height
        let tint = DiffCardView.row(removed ? CommitMode.deletedRow : CommitMode.insertedRow)
        let gap = NSColor.quaternaryLabelColor.withAlphaComponent(0.12)
        for (i, l) in rows.enumerated() where l.isChanged || l.isGap {
            (l.isChanged ? tint : gap).setFill()
            NSRect(x: 0, y: top + CGFloat(i) * h, width: bounds.width, height: h).intersection(rect).fill()
        }
    }

    /// The tinted rows' frames (for tests).
    var tintedRows: [Int] { rows.indices.filter { rows[$0].isChanged } }
}

/// The bands between the two sides.
@MainActor
public final class SideBySideBandsView: NSView {
    public var bands: [SideBySideDiff.Band] = [] { didSet { needsDisplay = true } }
    /// The rows' top (the text views' inset).
    var top: CGFloat = 4
    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        let colour = NSColor(editorHex: CommitMode.barFill)
        for b in bands {
            let path = Self.ribbon(b, width: bounds.width, top: top)
            colour.withAlphaComponent(CGFloat(SideBySideDiff.bandFillOpacity)).setFill()
            path.fill()
            colour.withAlphaComponent(CGFloat(SideBySideDiff.bandEdgeOpacity)).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }

    static func ribbon(_ b: SideBySideDiff.Band, width w: CGFloat, top: CGFloat) -> NSBezierPath {
        let e = SideBySideDiff.bandEdges(b)
        let lt = top + CGFloat(e.leftTop), lb = top + CGFloat(e.leftBottom), rt = top + CGFloat(e.rightTop), rb = top + CGFloat(e.rightBottom)
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 0, y: lt))
        p.curve(to: NSPoint(x: w, y: rt), controlPoint1: NSPoint(x: w / 2, y: lt), controlPoint2: NSPoint(x: w / 2, y: rt))
        p.line(to: NSPoint(x: w, y: rb))
        p.curve(to: NSPoint(x: 0, y: lb), controlPoint1: NSPoint(x: w / 2, y: rb), controlPoint2: NSPoint(x: w / 2, y: lb))
        p.close()
        return p
    }
}
