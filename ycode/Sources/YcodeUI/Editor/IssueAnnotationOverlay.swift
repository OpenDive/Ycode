import AppKit

/// The issue annotations' boxes (tile and message), drawn above the text
/// (B7-F15-EDITOR, item 1). The text view draws its own background under
/// its text, so a box drawn there let the code of a long or wrapped line
/// show through it. This view covers the text view, takes no clicks and
/// draws only the boxes; the row tint and the underline stay under the
/// text (`SourceTextView.drawIssueAnnotations`).
final class IssueAnnotationOverlay: NSView {
    weak var textView: SourceTextView?

    init(textView: SourceTextView) {
        self.textView = textView
        super.init(frame: textView.bounds)
        autoresizingMask = [.width, .height]
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        textView?.drawIssueAnnotations(in: dirtyRect, boxes: true)
    }
}

extension SourceTextView {
    /// Adds the overlay once the text view has issues to show.
    func installAnnotationOverlay() {
        guard annotationOverlay == nil else { return }
        let o = IssueAnnotationOverlay(textView: self)
        o.frame = bounds
        addSubview(o)
        annotationOverlay = o
    }
}
