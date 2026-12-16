import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell

/// What the editor draws for Code Review (P-067, P-135), read once per
/// body: the line tints and each change's removed lines in the rows left
/// empty above its new ones (`EditorWrapState.reserved`), with the
/// no line numbers and no label; Code Review swaps in at once at about
/// +180 ms (`CodeReviewInline.openingProgress`), with no slide or fade.
@MainActor
struct CodeReviewPaint {
    var marks: [Int: LineDiff.Row.Kind]
    var blocks: [CodeReviewInline.Block]
    var openedAt: Date?
    let review: ShellCodeReview

    static func of(_ model: WorkspaceShellModel, path: String) -> CodeReviewPaint? {
        let r = model.codeReview
        guard r.path == path else { return nil }
        return CodeReviewPaint(marks: r.marks, blocks: r.blocks, openedAt: r.openedAt, review: r)
    }

    var opening: Double {
        guard let t = openedAt else { return 1 }
        return CodeReviewInline.openingProgress(elapsed: Date().timeIntervalSince(t))
    }

    func reservedRows() -> [Int: Int] { review.reservedRows(opening: opening) }
}

extension SourceEditorPainter {
    /// Inline Code Review: inserted and changed lines on the inserted band,
    /// the removed lines above them on the deleted band (full width), with
    /// no label.
    func drawCodeReview(_ ctx: inout GraphicsContext, lines: [Int], width: CGFloat) {
        guard let review else { return }
        let c = controller
        let lh = c.lineHeight
        let p = review.opening
        let dark = colors.dark
        let inserted = hex(CodeReviewInline.insertedBand(dark: dark)), deleted = hex(CodeReviewInline.deletedBand(dark: dark))
        func top(_ n: Int) -> CGFloat { c.lineTop(n) - c.top }
        for n in lines {
            guard let kind = review.marks[n + 1], kind != .removed else { continue }
            ctx.fill(Path(CGRect(x: 0, y: top(n), width: width, height: lh)), with: .color(inserted))
        }
        guard let first = lines.first, let last = lines.last else { return }
        let f = font(c)
        let textX = c.textOrigin - c.left
        let reserved = review.reservedRows()
        for b in review.blocks {
            let n = b.beforeLine - 1
            guard n >= first, n <= last + 1 else { continue }
            let rows = reserved[n] ?? 0
            guard rows > 0 else { continue }
            let h = CGFloat(rows) * lh
            let y = top(n) - h
            ctx.fill(Path(CGRect(x: 0, y: y, width: width, height: h)), with: .color(deleted))
            for (i, text) in b.lines.prefix(rows).enumerated() {
                let t = ctx.resolve(Text(verbatim: text).font(f).foregroundStyle(colors.secondaryLabel))
                ctx.draw(t, at: CGPoint(x: textX, y: y + CGFloat(i) * lh + lh / 2), anchor: .leading)
            }
        }
        // The opening draws its steps.
        if p < 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak c] in c?.invalidate() }
        }
    }

    /// The same bands across the gutter (§11: they span the full width).
    func drawCodeReviewGutter(_ ctx: inout GraphicsContext, lines: [Int]) {
        guard let review, let first = lines.first, let last = lines.last else { return }
        let c = controller
        let lh = c.lineHeight
        let w = c.gutterWidth
        func top(_ n: Int) -> CGFloat { c.lineTop(n) - c.top }
        let inserted = hex(CodeReviewInline.insertedBand(dark: colors.dark)), deleted = hex(CodeReviewInline.deletedBand(dark: colors.dark))
        for n in lines {
            guard let kind = review.marks[n + 1], kind != .removed else { continue }
            ctx.fill(Path(CGRect(x: 0, y: top(n), width: w, height: lh)), with: .color(inserted))
        }
        let reserved = review.reservedRows()
        for b in review.blocks {
            let n = b.beforeLine - 1
            guard n >= first, n <= last + 1, let rows = reserved[n], rows > 0 else { continue }
            ctx.fill(Path(CGRect(x: 0, y: top(n) - CGFloat(rows) * lh, width: w, height: CGFloat(rows) * lh)), with: .color(deleted))
        }
    }
}
