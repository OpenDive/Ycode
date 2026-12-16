import Foundation
import YcodeBuild

// P-122: the build log's chrome as measured (`specs/ide/workflows-observed.md`
// §7): the editor's title and jump bar, the scope bar's toggles with their
// help texts, sizes and colours, the log's background, the summary row and
// the transcript button. One table each, read by the macOS `BuildLogView`
// and the Linux `BuildLogView` alike. Colours are sRGB hex.

/// The build log page's measured chrome (both IDEs).
public enum BuildLogChrome {
    // MARK: Editor

    /// The editor group's title: "Build <scheme> - Log".
    public static func editorTitle(_ r: BuildReport, page: String = "Log") -> String {
        "\(r.kind.rawValue) \(r.schemeName) - \(page)"
    }

    /// The jump bar's last component.
    public static let noSelection = "No Selection"

    /// The jump bar: "<project>" › "Build" › "No Selection".
    public static func jumpBar(_ r: BuildReport) -> [String] {
        [r.context.containerName.isEmpty ? r.schemeName : r.context.containerName, r.kind.rawValue, noSelection]
    }

    // MARK: Scope bar

    /// A scope-bar toggle: its title and help text.
    public struct Toggle: Equatable, Sendable {
        public var title: String
        public var help: String
        public init(_ title: String, _ help: String) {
            self.title = title
            self.help = help
        }
    }

    /// "All" | "Recent" (`BuildLogPage.Scope` order).
    public static let scopeToggles = [
        Toggle("All", "Show results for all builds"),
        Toggle("Recent", "Show results for the last build"),
    ]
    /// "All Messages" | "All Issues" | "Errors Only" (`BuildLogModel.Messages` order).
    public static let messageToggles = [
        Toggle("All Messages", "Show all build messages, including issues and errors"),
        Toggle("All Issues", "Show all build issues, including errors"),
        Toggle("Errors Only", "Show only build errors"),
    ]
    public static let exportTitle = "Export\u{2026}"
    public static let exportHelp = "Save this report to a file Copy this report to the clipboard (hold Option)"
    public static let exportSize = (width: 66.0, height: 22.0)
    public static let filterPlaceholder = "Filter"
    public static let filterSize = (width: 177.0, height: 24.0)

    /// The bar's height and its bottom separator.
    public static let barHeight = 27.0
    /// The bar's own fill: the log's background (open best-evidence value;
    /// §7 measures only the separator).
    public static func barBackground(dark: Bool) -> UInt32 { logBackground(dark: dark) }
    public static func barSeparator(dark: Bool) -> UInt32 { dark ? 0x3D3C3D : lightBarSeparator }
    /// Open best-evidence value (only the dark separator was sampled).
    static let lightBarSeparator: UInt32 = 0xE0E0E0
    /// A toggle's height; the selected toggle's pill and its text.
    public static let toggleHeight = 19.0
    public static func selectedPill(dark: Bool) -> UInt32 { dark ? 0x335273 : 0xD1E7FF }
    /// The selected toggle's text: blue on the light pill (open
    /// best-evidence shade), white on the dark one.
    public static func selectedText(dark: Bool) -> UInt32 { dark ? 0xFFFFFF : 0x0064D8 }
    /// Open best-evidence values: the toggle's text size, its side padding,
    /// the gap between toggles, the pill's corner radius, and the gaps
    /// round the group separator (a 1 × 15 line in the bar's separator colour).
    public static let toggleFontSize = 11.0
    public static let togglePadding = 7.0
    public static let toggleSpacing = 2.0
    public static let pillRadius = 5.0
    public static let groupSeparatorHeight = 15.0
    public static let groupSeparatorGap = 8.0
    /// The bar's leading and trailing insets (open best-evidence values).
    public static let barInset = 8.0

    // MARK: Log

    /// The log's background (no stripes).
    public static func logBackground(dark: Bool) -> UInt32 { dark ? 0x262626 : 0xFFFFFF }

    /// The summary row: a successful build's green check circle (23 × 23)
    /// or a failed build's red octagon with a white × (24 × 24).
    public static let successColor: UInt32 = 0x30D158
    public static let successIconSize = 23.0
    public static let failureIconSize = 24.0
    /// "No issues" (a build without errors or warnings).
    public static let noIssues = "No issues"
    /// Three spaces between the summary line's fields.
    public static let summarySeparator = "   "

    /// Message rows' warning and error icons.
    public static let messageIconSize = 10.0

    /// The transcript button: 33 × 13, a "≡" on a rounded fill.
    public static let transcriptButtonSize = (width: 33.0, height: 13.0)
    public static let transcriptButtonGlyph = "\u{2261}"
    /// #323232 in dark; the light fill is an open best-evidence value.
    public static func transcriptButtonFill(dark: Bool) -> UInt32 { dark ? 0x323232 : 0xE4E4E4 }
    /// Open best-evidence values: the button's corner radius and the
    /// glyph's size.
    public static let transcriptButtonRadius = 3.5
    public static let transcriptButtonGlyphSize = 11.0

    /// A target row's glyph (16 × 16, Ycode's own: a rounded square in the
    /// accent colour) and its red badge (open best-evidence size, at the
    /// glyph's lower right).
    public static let targetGlyphSize = 16.0
    public static let targetBadgeSize = 8.0

    /// The counters at a step's right end: "⚠ 1  ✖ 1" (warnings, then errors).
    public static func counters(errors: Int, warnings: Int) -> [(isError: Bool, count: Int)] {
        (warnings > 0 ? [(false, warnings)] : []) + (errors > 0 ? [(true, errors)] : [])
    }
}
