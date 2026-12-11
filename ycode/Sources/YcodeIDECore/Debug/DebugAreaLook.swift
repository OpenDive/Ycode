import Foundation

/// The debug area's and console's look on both IDEs (parity inventory
/// P-127, council rows B-M-053, B-M-055). Values the 2026-11-15 run
/// measured are marked; the others are Ycode's best evidence until the
/// beta 7 capture of the debug area lands (one constant each, so a spec
/// update changes one line).
public enum DebugAreaLook {
    /// The variables and console panes' fill in dark appearance (measured
    /// #262525), and their bottom bars' (the reference draws no darker
    /// band under them; Ycode had #171717 there).
    public static let paneFillDark = ThemeColor(hex: "#262525")!
    /// The light fill (best evidence: the text background, white).
    public static let paneFillLight = ThemeColor(hex: "#FFFFFF")!

    /// The command line (`workflows-observed.md` §8): while paused the
    /// prompt "(lldb) " sits on a band #305833 with text #E8F9E8; there is
    /// no placeholder after it. (Replaces the best-evidence green field.)
    public static let prompt = "(lldb) "
    public static let promptBandPaused = ThemeColor(hex: "#305833")!
    public static let promptTextPaused = ThemeColor(hex: "#E8F9E8")!
    public static let promptBandHeight = 20.0
    /// The light band and text were not observed: the light annotation's
    /// green and the light editor's text.
    public static let promptBandPausedLight = ThemeColor(hex: "#BCEABC")!
    public static let promptTextPausedLight = ThemeColor(hex: "#1F1F1F")!
    public static func promptBand(dark: Bool) -> ThemeColor { dark ? promptBandPaused : promptBandPausedLight }
    public static func promptText(dark: Bool) -> ThemeColor { dark ? promptTextPaused : promptTextPausedLight }
    /// No placeholder after "(lldb)".
    public static let promptPlaceholder = ""

    /// After a command, the command and its output are in a history area
    /// above the prompt, on #243825, with a 1-point divider #212121 (§8).
    /// The session's end line ("Debug session ended with code 9: killed")
    /// closes the history.
    public static let historyFill = ThemeColor(hex: "#243825")!
    public static let historyDivider = ThemeColor(hex: "#212121")!
    public static let historyDividerWidth = 1.0
    /// The light history fill and divider were not observed: the light
    /// program-counter band's green and the light separator grey.
    public static let historyFillLight = ThemeColor(hex: "#E5F8E5")!
    public static let historyDividerLight = ThemeColor(hex: "#D7D7D7")!
    public static func historyFill(dark: Bool) -> ThemeColor { dark ? historyFill : historyFillLight }
    public static func historyDivider(dark: Bool) -> ThemeColor { dark ? historyDivider : historyDividerLight }

    /// Which console rows are in the history area: a command (`.input`)
    /// and the debugger's output that follows it, up to the target's next
    /// output; and the session's end line.
    public static func historyRows(_ kinds: [ConsoleEntry.Kind], texts: [String]) -> Set<Int> {
        var out = Set<Int>()
        var inHistory = false
        for (i, k) in kinds.enumerated() {
            switch k {
            case .input: inHistory = true
            case .target: inHistory = false
            case .debugger: break
            }
            let ended = texts.indices.contains(i) && texts[i].hasPrefix(DebugPresentation.sessionEndedPrefix)
            if inHistory || ended { out.insert(i) }
        }
        return out
    }

    /// The program-counter line (§8): a band from the gutter's right edge
    /// to the annotation, 18 points tall, dark #263D28, light #E5F8E5.
    public static let pcBandDark = ThemeColor(hex: "#263D28")!
    public static let pcBandLight = ThemeColor(hex: "#E5F8E5")!
    public static let pcBandHeight = 18.0
    /// The annotation ("Thread 1: breakpoint 1.1 (1)", shown in full):
    /// dark #305833 with text #E8F9E8, light #BCEABC. The light text was
    /// not observed: near-black, as the light editor's text.
    public static let stopFillDark = ThemeColor(hex: "#305833")!
    public static let stopTextDark = ThemeColor(hex: "#E8F9E8")!
    public static let stopFillLight = ThemeColor(hex: "#BCEABC")!
    public static let stopTextLight = ThemeColor(hex: "#1F1F1F")!
    /// The green "≡" drag handle at the annotation's left (§8: 15 × 15).
    /// Its green is best evidence (the system green).
    public static let stopHandleSize = 15.0
    public static let stopHandleGreen = ThemeColor(hex: "#34C759")!
    /// The annotation's text inset at each side, past the handle.
    public static let stopTextInset = 5.0

    public static func pcBand(dark: Bool) -> ThemeColor { dark ? pcBandDark : pcBandLight }
    public static func stopFill(dark: Bool) -> ThemeColor { dark ? stopFillDark : stopFillLight }
    public static func stopText(dark: Bool) -> ThemeColor { dark ? stopTextDark : stopTextLight }

    /// The annotation's width for a text `textWidth` wide: handle, text,
    /// insets.
    public static func stopLabelWidth(textWidth: Double) -> Double { stopHandleSize + 2 * stopTextInset + textWidth }

    /// The debug bar (§8): 36 points, #252525 in dark (the light fill was
    /// not observed: the editor's bottom bar's).
    public static let debugBarHeight = 36.0
    public static let debugBarFillDark = ThemeColor(hex: "#252525")!
    /// The variables and console bottom bars' filter fields (§8: 182 × 24,
    /// placeholder "Filter").
    public static let barFilterSize = CGSize(width: 182, height: 24)
    /// The filters' height in Ycode's bars. The reference's bars are taller
    /// (its bar buttons are 30 × 36); Ycode's are `WorkspaceChrome.bottomBarHeight`
    /// (28), where a control keeps at least 3.5 points from the bottom edge
    /// (UISpacingTests). Best evidence: 20, 4 points above and below.
    public static let barFilterHeight = WorkspaceChrome.bottomBarHeight - 2 * 4
    public static let barFilterPlaceholder = "Filter"
    /// The bottom bars' items, left to right (§8), by name.
    public static let variablesBarItems = ["Auto", "Quick Look", "Print Description", "Filter"]
    public static let consoleBarItems = ["Quick Look", "Metadata Options", "Filter", "Clear Console", "Show or hide the variables view",
                                         "Show or hide the console"]

    /// The program counter's label ("Thread 1: breakpoint 1.1 (1)") is
    /// shown in full: it ends `stopLabelTrailing` before the text area's
    /// right end (left of the minimap) and moves left over the line's text
    /// when it is long, never further left than `stopLabelMinLeading` from
    /// the line's start.
    public static let stopLabelTrailing = 8.0
    public static let stopLabelMinLeading = 8.0

    /// Where the label starts.
    public static func stopLabelX(lineMinX: Double, lineMaxX: Double, rightEdge: Double?, width: Double) -> Double {
        let right = min(lineMaxX, rightEdge ?? lineMaxX)
        return max(right - width - stopLabelTrailing, lineMinX + stopLabelMinLeading)
    }

    /// The pane fill for an appearance and the theme's own console
    /// background (a theme that sets one keeps it).
    public static func paneFill(dark: Bool, themeConsoleBackground: String?) -> ThemeColor {
        if let c = ThemeColor(hex: themeConsoleBackground) { return c }
        return dark ? paneFillDark : paneFillLight
    }
}
