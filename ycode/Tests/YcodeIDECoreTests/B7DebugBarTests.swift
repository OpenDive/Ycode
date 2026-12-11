import Testing
import YcodeDebug
@testable import YcodeIDECore

/// P-127 and P-129 on both IDEs: the debug area's look, the bar's path as
/// three pop-up menus and the buttons after Step Out.
@Suite struct B7DebugBarTests {
    @Test func pathMenus() throws {
        #expect(DebugBarPathMenus.make(process: "Demo", threads: [], stoppedThread: nil, frames: [], selectedFrameID: nil) == nil)
        let threads = [DebugThread(id: 11, name: "Thread 1"), DebugThread(id: 12, name: "Thread 2")]
        let frames = [(id: 100, name: "compute(_:)"), (id: 101, name: "main")]
        let m = try #require(DebugBarPathMenus.make(process: "Demo", threads: threads, stoppedThread: 11,
                                                     frames: frames, selectedFrameID: 101))
        #expect(m.process == "Demo")
        #expect(m.thread == "Thread 1")
        #expect(m.frame == "1 main")
        #expect(m.text == "Demo › Thread 1 › 1 main")
        #expect(m.threads.map(\.id) == [11, 12])
        #expect(m.threads.map(\.checked) == [true, false])
        #expect(m.frames.map(\.title) == ["0 compute(_:)", "1 main"])
        #expect(m.frames.map(\.checked) == [false, true])
        // A thread without frames: no frame segment; an unlisted thread
        // still has its own item.
        let bare = try #require(DebugBarPathMenus.make(process: "Demo", threads: [], stoppedThread: 5, frames: [], selectedFrameID: nil))
        #expect(bare.text == "Demo › Thread 5")
        #expect(bare.threads == [.init(title: "Thread 5", id: 5, checked: true, hasSubmenu: true)])
    }

    @Test func extrasAfterStepOut() {
        #expect(DebugBarExtrasTable.buttons.map(\.title) == ["Enable Backtrace in Editor", "Debug View Hierarchy", "Debug Memory Graph",
                                                             "Environment Overrides", "Simulate Location"])
        // §8: every extra is enabled while paused, View Hierarchy and Memory Graph too.
        #expect(DebugBarExtrasTable.placeholderActions.isEmpty)
        for b in DebugBarExtrasTable.buttons { #expect(DebugBarExtrasTable.isEnabled(b.action, debugging: true, paused: true)) }
        #expect(DebugBarExtrasTable.buttons.map(\.name) == ["thread gallery", "Debug View Hierarchy", "Debug Memory Graph",
                                                            "Environment Overrides", "Simulate Location"])
        // The capture buttons show a note: the capture needs a run on the Ycode simulator.
        #expect(DebugBarExtrasTable.captureNote("debugViewHierarchy:", simulatorRun: false) == DebugBarExtrasTable.viewHierarchyNeedsSimulator)
        #expect(DebugBarExtrasTable.captureNote("debugMemoryGraph:", simulatorRun: false) == DebugBarExtrasTable.memoryGraphNeedsSimulator)
        #expect(DebugBarExtrasTable.captureNote("debugMemoryGraph:", simulatorRun: true) == DebugBarExtrasTable.memoryGraphNotYet)
        #expect(DebugBarExtrasTable.captureNote("simulateLocation:", simulatorRun: false) == nil)
        #expect(DebugBarExtrasTable.isEnabled("toggleBacktraceInEditor:", debugging: true, paused: false))
        #expect(!DebugBarExtrasTable.isEnabled("simulateLocation:", debugging: false, paused: false))
    }

    @Test func barOrderNamesAndHelp() {
        // §8: Breakpoints, continue, step over, step in, step out, then the extras.
        #expect(DebugBarTable.items.map(\.name) == ["Breakpoints", "continue", "step over", "step in", "step out", "thread gallery",
                                                    "Debug View Hierarchy", "Debug Memory Graph", "Environment Overrides", "Simulate Location"])
        #expect(DebugBarTable.items.map(\.help).prefix(5) == ["Deactivate Breakpoints", "Continue program execution",
            "Step Over / Step Over Instruction (Hold Control) / Step Over Thread (Hold Control-Shift)",
            "Step Into / Step Into Instruction (Hold Control) / Step Into Thread (Hold Control-Shift)", "Step Out"])
        #expect(DebugBarTable.breakpointsHelp(active: false) == "Activate Breakpoints")
        #expect(DebugBarTable.pathHelp == "Choose stack frame (hold Command to show full backtrace)")
        #expect(DebugBarTable.threadMenuRowHeight == 22)
        // After the session stops, only the Breakpoints button stays of the buttons.
        #expect(DebugBarTable.items.filter { DebugBarTable.shows($0.action, debugging: false) }.map(\.name) == ["Breakpoints"])
        #expect(DebugBarTable.items.allSatisfy { DebugBarTable.shows($0.action, debugging: true) })
        #expect(DebugBarTable.StoppedItem.allCases == [.breakpoints, .position, .branch, .areaToggle])
    }

    @Test func pcLineAnnotationAndConsoleLook() {
        // §8: PC band, annotation, prompt band, history area, bars.
        #expect(DebugAreaLook.pcBand(dark: true) == ThemeColor(hex: "#263D28") && DebugAreaLook.pcBand(dark: false) == ThemeColor(hex: "#E5F8E5"))
        #expect(DebugAreaLook.pcBandHeight == 18)
        #expect(DebugAreaLook.stopFill(dark: true) == ThemeColor(hex: "#305833") && DebugAreaLook.stopText(dark: true) == ThemeColor(hex: "#E8F9E8"))
        #expect(DebugAreaLook.stopFill(dark: false) == ThemeColor(hex: "#BCEABC"))
        #expect(DebugAreaLook.stopHandleSize == 15)
        #expect(DebugAreaLook.stopLabelWidth(textWidth: 100) == 100 + 15 + 2 * DebugAreaLook.stopTextInset)
        #expect(DebugAreaLook.prompt == "(lldb) ")
        #expect(DebugAreaLook.promptBand(dark: true) == ThemeColor(hex: "#305833") && DebugAreaLook.promptText(dark: true) == ThemeColor(hex: "#E8F9E8"))
        #expect(DebugAreaLook.historyFill(dark: true) == ThemeColor(hex: "#243825"))
        #expect(DebugAreaLook.historyDivider(dark: true) == ThemeColor(hex: "#212121") && DebugAreaLook.historyDividerWidth == 1)
        #expect(DebugAreaLook.debugBarHeight == 36 && DebugAreaLook.debugBarFillDark == ThemeColor(hex: "#252525"))
        #expect(DebugAreaLook.barFilterSize.width == 182 && DebugAreaLook.barFilterSize.height == 24 && DebugAreaLook.barFilterPlaceholder == "Filter")
        #expect(DebugAreaLook.barFilterHeight == 20)
        #expect(DebugAreaLook.variablesBarItems == ["Auto", "Quick Look", "Print Description", "Filter"])
        #expect(DebugAreaLook.consoleBarItems.prefix(4) == ["Quick Look", "Metadata Options", "Filter", "Clear Console"])
        #expect(DebugAreaLook.consoleBarItems.count == 6)
    }

    @Test func historyRowsRunFromACommandToTheTargetsOutput() {
        let kinds: [ConsoleEntry.Kind] = [.target, .input, .debugger, .target, .input, .debugger, .debugger]
        let texts = ["hi", "p x", "(Int) 1", "more", "kill", "Process 1 killed", DebugPresentation.sessionEndedLine(code: 9, reason: "killed")]
        #expect(DebugAreaLook.historyRows(kinds, texts: texts) == [1, 2, 4, 5, 6])
        // The session's end line is always in the history.
        #expect(DebugAreaLook.historyRows([.target], texts: [DebugPresentation.sessionEndedLine(code: 9, reason: "killed")]) == [0])
        #expect(DebugPresentation.sessionEndedLine(code: 9, reason: "killed") == "Debug session ended with code 9: killed")
    }

    @Test func debugAreaLook() {
        // The label ends 8 before the text area's end, and moves left over
        // a long line, never past 8 from the line's start.
        #expect(DebugAreaLook.stopLabelX(lineMinX: 0, lineMaxX: 1000, rightEdge: 800, width: 200) == 592)
        #expect(DebugAreaLook.stopLabelX(lineMinX: 0, lineMaxX: 300, rightEdge: nil, width: 400) == 8)
        #expect(DebugAreaLook.paneFill(dark: true, themeConsoleBackground: nil) == DebugAreaLook.paneFillDark)
        #expect(DebugAreaLook.paneFill(dark: false, themeConsoleBackground: nil) == DebugAreaLook.paneFillLight)
        #expect(DebugAreaLook.paneFill(dark: true, themeConsoleBackground: "#102030") == ThemeColor(hex: "#102030"))
        #expect(DebugAreaLook.promptPlaceholder.isEmpty)
        #expect(DebugBarBranches.toolTip.isEmpty == false)
    }
}
