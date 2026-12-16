import Foundation

/// The Accessibility Inspector window's sizes, symbols and colours, shared
/// by the macOS window (AppKit) and the Linux window (OpenViews) so both
/// look the same (the owner's design rule: one to one). Ycode's own layout
/// in the system's style; values taken from the reference live in
/// `AXInspectorConstants`.
public enum AXInspectorLayout {
    /// The inspector column (spec §1: default 340 wide, minimum 300) plus,
    /// at its left, Ycode's screen column (the target's screen, where the
    /// pointer inspects; Ycode decision, see b7-axinspect.md).
    public static let inspectorWidth = 380.0
    public static let windowWidth = screenColumnWidth + inspectorWidth
    public static let windowHeight = 640.0
    public static let minWidth = screenColumnWidth + 300
    public static let minHeight = 480.0
    /// The bar under the title: target menu, pointer, previous, next, refresh, panes.
    public static let toolbarHeight = 52.0
    public static let targetMenuWidth = 190.0
    public static let processMenuWidth = 130.0
    /// The navigation bar under the preview (§3.3) and the preview (§3.1).
    public static let navigationBarHeight = 34.0
    public static let previewHeight = 110.0
    /// The screen column at the left and its padding.
    public static let screenColumnWidth = 300.0
    public static let screenPadding = 16.0
    public static let statusHeight = 24.0
    /// The panes at the right.
    public static let sectionHeaderHeight = 28.0
    public static let rowHeight = 22.0
    public static let labelColumnWidth = 150.0
    public static let contentPadding = 16.0
    public static let treeIndent = 14.0
    public static let issueRowHeight = 40.0
    public static let settingRowHeight = 30.0
    /// Text sizes: rows, row titles, section headers, captions.
    public static let bodyFontSize = 13.0
    public static let headerFontSize = 13.0
    public static let captionFontSize = 11.0
    /// The highlight's stroke and fill opacity.
    public static let highlightStroke = 2.0
    public static let highlightFillOpacity = 0.18
    /// The screen picture's corner radius (a device screen's look).
    public static let screenCornerRadius = 18.0

    /// Symbols (system symbols on macOS, OpenViews' own artwork on Linux;
    /// none depicts a product).
    public static let pointerSymbol = "scope"
    public static let previousSymbol = "chevron.left"
    public static let nextSymbol = "chevron.right"
    public static let refreshSymbol = "arrow.clockwise"
    public static let issueSymbol = "exclamationmark.triangle.fill"
    public static let showElementSymbol = "eye"
    public static let fixSymbol = "hammer"
    public static let captureSymbol = "camera.viewfinder"
    public static let firstSymbol = "arrow.up.to.line"
    public static let lastSymbol = "arrow.down.to.line"
    public static let playSymbol = "play.fill"
    public static let stopSymbol = "stop.fill"
    public static let speakSymbol = "speaker.wave.2"
    public static let calculatorSymbol = "paintpalette"
    public static let clearSymbol = "trash"
    public static let saveSymbol = "square.and.arrow.down"
    public static let disclosureClosed = "chevron.right"
    public static let disclosureOpen = "chevron.down"
    public static let passedSymbol = "checkmark.circle.fill"

    public static let dynamicTypeTitle = AXInspectorConstants.dynamicTypeTitle
    /// The calculator card's width.
    public static let calculatorWidth = 320.0

    /// The screen picture's size in the column, keeping the aspect ratio.
    public static func screenFit(width: Double, height: Double, in box: (width: Double, height: Double)) -> (width: Double, height: Double) {
        guard width > 0, height > 0 else { return (0, 0) }
        let s = min(box.width / width, box.height / height)
        return (width * s, height * s)
    }
}
