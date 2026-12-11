import AppKit

/// The text view's own layout, watched (docs/beta7/b7-fix-runner.md).
///
/// TextKit can scroll while it lays out its viewport (it brings the
/// selection into view at the end of the pass), and so can a re-wrap. The
/// scroll posts the clip view's bounds change at once, and its observers
/// (the sticky structure header) asked TextKit for a character index from
/// in there: that started a second viewport layout inside the first, and
/// the inner one sent a message to a text range the outer one had already
/// released (SIGSEGV in `objc_msgSend` under
/// `characterIndexForInsertion(at:)`). Code reached from such a
/// notification checks `isLayingOutText` and does its TextKit work once the
/// layout has returned.
extension SourceTextView {
    /// Whether the text view is inside its own layout: TextKit laying out
    /// its viewport, or a re-wrap (`keepingTopLine`, `settleAfterMotion`).
    var isLayingOutText: Bool { rowsState.isRewrapping || rowsState.viewportLayouts > 0 }

    override func textViewportLayoutControllerWillLayout(_ controller: NSTextViewportLayoutController) {
        if rowsState.viewportLayouts > 0 { rowsState.nestedViewportLayouts += 1 }
        rowsState.viewportLayouts += 1
        super.textViewportLayoutControllerWillLayout(controller)
    }

    override func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        // The scroll to the selection happens inside `super`: still inside.
        defer { rowsState.viewportLayouts = max(0, rowsState.viewportLayouts - 1) }
        super.textViewportLayoutControllerDidLayout(controller)
    }
}
