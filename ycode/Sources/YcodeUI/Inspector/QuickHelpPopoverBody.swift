import AppKit
import YcodeIDECore

/// Quick Help's popover body, opaque (B7-F15-EDITOR, item 1): the system
/// popover's material is translucent on current macOS, so the code under
/// a Quick Help popover in the editor showed through it. The body fills
/// with Quick Help's own body colour (`PopoverMaterial.quickHelpBody`, the
/// data tip's too) for the current appearance.
final class QuickHelpPopoverBody: NSView {
    /// The body colour, following the appearance it is drawn in.
    static let fill = NSColor(name: nil) { a in
        NSColor(editorHex: PopoverMaterial.quickHelpBody(dark: a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua))
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Self.fill.setFill()
        dirtyRect.fill()
    }
}
