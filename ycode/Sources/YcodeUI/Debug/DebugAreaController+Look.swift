import AppKit
import YcodeIDECore

/// P-127: the debug area's panes and bottom bars on one fill (#262525 in
/// dark, `DebugAreaLook`); the `(lldb) ` prompt on a #305833 band while
/// paused; commands and their output in a history area on #243825 above a
/// 1-point #212121 divider (`workflows-observed.md` §8). The Linux IDE
/// draws the same (`ycode-ide/DebugArea.swift`).
extension DebugAreaController {
    /// The panes' fill: the theme's console background when it sets one,
    /// else `DebugAreaLook`'s, following the appearance.
    static var paneFillColor: NSColor {
        NSColor(name: "YcodeDebugPaneFill") { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = DebugAreaLook.paneFill(dark: dark, themeConsoleBackground: Theme.current.consoleBackground)
            return NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
        }
    }

    func applyPaneLook() {
        let fill = Self.paneFillColor
        consoleView.backgroundColor = fill
        varsOutline.backgroundColor = fill
        paneRoot?.needsDisplay = true
        if let row = promptRow { stylePromptField(row) }
        applyDebugBarFill()
    }

    func stylePromptField(_ row: NSStackView) {
        row.wantsLayer = true
        var band = NSColor.clear.cgColor
        var text = NSColor.secondaryLabelColor
        if promptPaused {
            row.effectiveAppearance.performAsCurrentDrawingAppearance {
                let dark = row.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                band = Self.nsColor(DebugAreaLook.promptBand(dark: dark)).cgColor
                text = Self.nsColor(DebugAreaLook.promptText(dark: dark))
            }
        }
        row.layer?.backgroundColor = band
        row.layer?.cornerRadius = 0
        promptLabel?.textColor = text
        consoleField.textColor = promptPaused ? text : Theme.consoleTextColor
    }

    /// The debug bar during a session (§8): #252525 in dark. The light
    /// fill was not observed, so the bar keeps the editor's bottom bar.
    func applyDebugBarFill() {
        let dark = debugBar.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let solid = isDebugBarSolid && dark
        debugBar.wantsLayer = true
        debugBar.layer?.backgroundColor = solid ? Self.nsColor(DebugAreaLook.debugBarFillDark).cgColor : nil
        bottomBarBackdrop?.isHidden = solid
    }

    /// The debug bar's fill as drawn (tests).
    public var debugBarFill: NSColor? { debugBar.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) } }

    /// The prompt's band follows the pause (§8).
    func setPromptPaused(_ paused: Bool) {
        guard paused != promptPaused else { return }
        promptPaused = paused
        if let row = promptRow { stylePromptField(row) }
    }

    /// The history area: a command's rows and the debugger's output after
    /// it, and the session's end line (`DebugAreaLook.historyRows`). With
    /// the bar's text filter on, the rows shown are a subset, so none is
    /// marked.
    func markConsoleHistory(filtered: Bool) {
        guard !filtered, let rows = consoleRowsProvider?() else { consoleView.historyRanges = []; return }
        let lines = DebugAreaLook.historyRows(rows.map(\.entry.kind), texts: rows.map(\.text))
        let ns = consoleView.string as NSString
        var ranges: [NSRange] = []
        var loc = 0
        var n = 0
        while loc <= ns.length {
            let r = ns.range(of: "\n", range: NSRange(location: loc, length: ns.length - loc))
            let end = r.location == NSNotFound ? ns.length : r.location
            if lines.contains(n) { ranges.append(NSRange(location: loc, length: max(0, end - loc))) }
            guard r.location != NSNotFound else { break }
            loc = NSMaxRange(r)
            n += 1
        }
        consoleView.historyRanges = ranges
    }

    /// The history's lines (tests).
    public var consoleHistoryLines: [String] {
        _ = view
        let ns = consoleView.string as NSString
        return consoleView.historyRanges.map { ns.substring(with: $0) }
    }

    static func nsColor(_ c: ThemeColor) -> NSColor {
        NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
    }

    /// The prompt row's band as drawn (tests).
    public var promptBandColor: NSColor? {
        _ = view
        return promptRow?.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }
    }

    /// The pane fill as drawn (tests).
    public var paneFillForTesting: NSColor? { _ = view; return consoleView.backgroundColor }
}

/// The debug area's root: the panes' fill behind the columns and their
/// bottom bars, redrawn when the appearance changes.
final class DebugPaneFillView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = DebugAreaController.paneFillColor.cgColor
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// The console's text view: the history area's rows on their fill, full
/// width (§8).
final class ConsoleTextView: NSTextView {
    var historyRanges: [NSRange] = [] { didSet { if historyRanges != oldValue { needsDisplay = true } } }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard !historyRanges.isEmpty, let lm = layoutManager, let tc = textContainer else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        DebugAreaController.nsColor(DebugAreaLook.historyFill(dark: dark)).setFill()
        for r in historyRanges {
            let glyphs = lm.glyphRange(forCharacterRange: r.length == 0 ? NSRange(location: r.location, length: 0) : r, actualCharacterRange: nil)
            var box = lm.boundingRect(forGlyphRange: glyphs, in: tc)
            if r.length == 0 { box.size.height = max(box.height, lm.defaultLineHeight(for: font ?? .systemFont(ofSize: 11))) }
            box.origin.x = 0
            box.size.width = bounds.width
            box.origin.y += textContainerOrigin.y
            if box.intersects(rect) { box.fill() }
        }
    }
}

/// The 1-point divider between the history and the prompt (§8: #212121).
final class ConsoleDividerView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = DebugAreaController.nsColor(DebugAreaLook.historyDivider(dark: dark)).cgColor
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
