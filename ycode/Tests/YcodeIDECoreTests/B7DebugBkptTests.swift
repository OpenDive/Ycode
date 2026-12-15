import Foundation
import Testing
@testable import YcodeDebug
@testable import YcodeIDECore

/// The breakpoint context menu (P-125), the edit popover's model (P-126)
/// and the Debug navigator's frames and gauges (P-128), shared by both IDEs.
@MainActor
@Suite struct B7DebugBkptTests {
    func store() -> BreakpointStore {
        var s = BreakpointStore()
        s.click(file: "/p/a.swift", line: 3)
        s.click(file: "/p/a.swift", line: 9)
        s.click(file: "/p/b.swift", line: 4)
        s.exceptionFilters = ["swift_throw"]
        s.symbolic = [.init(name: "report", condition: "", isEnabled: true)]
        return s
    }

    // MARK: P-125 the context menu

    @Test func theMenuIsTheReferenceListInOrder() {
        let s = store()
        let items = BreakpointMenu.entries(for: [.line(file: "/p/a.swift", line: 3)], store: s, container: "Demo")
        // §8: singular titles with one breakpoint; "Breakpoints Navigator Help".
        #expect(items.map(\.title) == ["Edit Breakpoint…", "Disable Breakpoint", "Disable Other Breakpoints", "Disable Breakpoint Location",
                                       "Delete Breakpoint", "Delete Disabled Breakpoints", "Share Breakpoint", "Move Breakpoint To",
                                       "Breakpoints Navigator Help"])
        #expect(items.map(\.command) == BreakpointMenu.rowCommands)
        #expect(items.filter(\.separatorBefore).map(\.command) == [.delete, .share, .help])
        let enabled = Dictionary(uniqueKeysWithValues: items.map { ($0.command, $0.isEnabled) })
        #expect(enabled[.edit] == true && enabled[.disable] == true && enabled[.disableOthers] == true && enabled[.delete] == true)
        #expect(enabled[.toggleLocation] == false && enabled[.deleteDisabled] == false && enabled[.help] == true)
        #expect(enabled[.share] == true)
        // Move Breakpoint To ›: "User" (user glyph), then the project (project glyph).
        let move = items.first { $0.command == .moveTo }!
        #expect(move.submenu == [BreakpointMoveTarget(title: "User", glyph: .user, isChecked: false, isEnabled: false),
                                 BreakpointMoveTarget(title: "Demo", glyph: .project, isChecked: false, isEnabled: true)])
        // Every title comes from the one table.
        for c in BreakpointMenuCommand.allCases { #expect(BreakpointMenu.titles[c] != nil) }
        // Several breakpoints: the plural forms.
        let two = BreakpointMenu.entries(for: [.line(file: "/p/a.swift", line: 3), .line(file: "/p/a.swift", line: 9)], store: s, container: "Demo")
        #expect(two.map(\.title).contains("Delete Breakpoints") && two.map(\.title).contains("Move Breakpoints To"))
        #expect(two.first { $0.command == .disable }?.title == "Disable Breakpoints")
    }

    @Test func theGutterMenuIsItsOwnShorterList() {
        let s = store()
        let items = BreakpointMenu.gutterEntries(for: [.line(file: "/p/a.swift", line: 3)], store: s)
        #expect(items.map(\.title) == ["Edit Breakpoint…", "Disable Breakpoint", "Disable Other Breakpoints", "Delete Breakpoint",
                                       "Reveal in Breakpoints Navigator"])
        #expect(items.filter(\.separatorBefore).map(\.command) == [.reveal])
        #expect(items.allSatisfy { $0.isEnabled })
        #expect(!items.map(\.title).contains { $0.contains("AutoFill") })
        var t = BreakpointStore()
        t.click(file: "/p/a.swift", line: 3)
        let solo = BreakpointMenu.gutterEntries(for: [.line(file: "/p/a.swift", line: 3)], store: t)
        #expect(solo.first { $0.command == .disableOthers }?.isEnabled == false)
        #expect(BreakpointMenu.perform(.reveal, refs: [.line(file: "/p/a.swift", line: 3)], store: &t) == false)
    }

    @Test func titlesFlipForADisabledOrSharedSelection() {
        var s = store()
        let a3 = BreakpointRef.line(file: "/p/a.swift", line: 3)
        BreakpointMenu.perform(.disable, refs: [a3], store: &s)
        #expect(s.isEnabled(a3) == false)
        var items = BreakpointMenu.entries(for: [a3], store: s, container: "Demo")
        #expect(items[1].title == "Enable Breakpoint")
        #expect(items.first { $0.command == .deleteDisabled }?.isEnabled == true)
        BreakpointMenu.perform(.share, refs: [a3], store: &s)
        #expect(s.breakpoint(file: "/p/a.swift", line: 3)?.isShared == true)
        items = BreakpointMenu.entries(for: [a3], store: s, container: "Demo")
        #expect(items.first { $0.command == .share }?.title == "Unshare Breakpoint")
        BreakpointMenu.perform(.share, refs: [a3], store: &s)
        #expect(s.breakpoint(file: "/p/a.swift", line: 3)?.isShared == false)
        // Edit needs exactly one breakpoint; Share needs a line breakpoint.
        items = BreakpointMenu.entries(for: [a3, .line(file: "/p/b.swift", line: 4)], store: s, container: "Demo")
        #expect(items[0].isEnabled == false)
        items = BreakpointMenu.entries(for: [.exception(filter: "swift_throw")], store: s, container: "Demo")
        #expect(items.first { $0.command == .share }?.isEnabled == false)
    }

    @Test func disableOthersDeleteAndDeleteDisabled() {
        var s = store()
        let a3 = BreakpointRef.line(file: "/p/a.swift", line: 3)
        BreakpointMenu.perform(.disableOthers, refs: [a3], store: &s)
        #expect(s.isEnabled(a3) == true)
        #expect(s.allRefs.filter { $0 != a3 }.allSatisfy { s.isEnabled($0) == false })
        // The exception breakpoint is off, so its filter is not sent.
        #expect(s.effectiveExceptionFilters.isEmpty && s.exceptionFilters == ["swift_throw"])
        #expect(BreakpointMenu.entries(for: [a3], store: s, container: "Demo")[2].isEnabled == false)
        BreakpointMenu.perform(.deleteDisabled, refs: [a3], store: &s)
        #expect(s.allRefs == [a3])
        BreakpointMenu.perform(.delete, refs: [a3], store: &s)
        #expect(s.allRefs.isEmpty)
        // Symbolic indices refer to the list before the deletion.
        var t = BreakpointStore()
        t.symbolic = [.init(name: "a", condition: "", isEnabled: true), .init(name: "b", condition: "", isEnabled: true),
                      .init(name: "c", condition: "", isEnabled: true)]
        t.delete([.symbolic(index: 0), .symbolic(index: 2)])
        #expect(t.symbolic.map(\.name) == ["b"])
    }

    @Test func theAddMenuHasSixKinds() {
        #expect(BreakpointAddKind.allCases.map(\.title) == ["Swift Error Breakpoint", "Exception Breakpoint…", "Symbolic Breakpoint…",
                                                            "Runtime Issue Breakpoint…", "Constraint Error Breakpoint", "Test Failure Breakpoint"])
        // §8: every kind enabled on both IDEs; the menu opens upward.
        #expect(BreakpointAddKind.allCases.allSatisfy { $0.isAvailable })
        #expect(BreakpointAddKind.menuOpensUpward)
        #expect(BreakpointAddKind.runtimeIssue.hookSymbols?.isEmpty == false)
        #expect(BreakpointAddKind.constraintError.hookSymbols == ["UIViewAlertForUnsatisfiableConstraints"])
        #expect(BreakpointAddKind.testFailure.hookSymbols == ["XCTFail"])
        #expect(BreakpointAddKind.swiftError.hookSymbols == nil)
    }

    @Test func rowTitlesAreTheSameOnBothIDEs() {
        var b = BreakpointStore.Breakpoint(file: "/p/a.swift", line: 12, isEnabled: true)
        #expect(BreakpointRowText.title(b, symbol: ("area()", true)) == "area()  12")
        #expect(BreakpointRowText.title(b, symbol: nil) == "line 12")
        b.condition = "x > 1"
        b.column = 9
        #expect(BreakpointRowText.title(b, symbol: ("main()", false)) == "main()  12:9 [x > 1]")
        #expect(BreakpointRowText.letter(symbol: ("area()", true)) == "M" && BreakpointRowText.letter(symbol: nil) == nil)
        // A one-line function above top-level code does not name its rows.
        let lines = "func area(_ w: Int) -> Int { w * w }\nvar total = 0\nfor i in 0..<5 {\n    total += area(i)\n}\n"
            .split(separator: "\n", omittingEmptySubsequences: false)
        #expect(SourceSymbolLocator.symbol(in: lines, line: 3) == nil)
        #expect(SourceSymbolLocator.symbol(in: lines, line: 1)?.name == "area(_:)")
    }

    // MARK: P-126 the edit popover

    @Test func namesFollowLLDBsRule() {
        #expect(BreakpointName.isValid("") && BreakpointName.isValid("loop_end") && BreakpointName.isValid("_x2"))
        #expect(!BreakpointName.isValid("2nd") && !BreakpointName.isValid("a.b") && !BreakpointName.isValid("a-b") && !BreakpointName.isValid("a b"))
        var s = store()
        let good = s.setName("loop_end", file: "/p/a.swift", line: 3)
        let spaced = s.setName("loop end", file: "/p/a.swift", line: 3)
        let missing = s.setName("x", file: "/p/a.swift", line: 99)
        #expect(good && !spaced && !missing)
        #expect(s.breakpoint(file: "/p/a.swift", line: 3)?.name == "loop_end")
    }

    @Test func tabCyclesFromConditionThroughIgnoreActionName() {
        // §8: focus opens in Condition; Tab: Condition → Ignore (selected) → Action → Name → Condition.
        var f = BreakpointEditorLayout.initialFocus
        var seen: [BreakpointEditorLayout.Field] = []
        for _ in 0..<5 {
            seen.append(f)
            f = BreakpointEditorLayout.next(after: f)
        }
        #expect(seen == [.condition, .ignore, .action, .name, .condition])
        #expect(BreakpointEditorLayout.next(after: .ignore, reverse: true) == .condition)
        #expect(BreakpointEditorLayout.selectsTextOnTabIn == [.ignore] && BreakpointEditorLayout.closesOnEscape)
        #expect(BreakpointEditorLayout.headerTitle(file: "/p/Sources/main.swift", line: 12) == "Enable Breakpoint in main.swift:12")
        #expect(BreakpointEditorLayout.rowLabels == ["Name", "Condition", "Ignore", "Action", "Options"])
        #expect(BreakpointEditorLayout.edge == .below && BreakpointEditorLayout.closesInOneFrame)
        let a = BreakpointEditorLayout.anchor(markerMidX: 40, lineTop: 100, lineHeight: 16)
        #expect(a.midX == 40 && a.minY == 100 && a.height == 16)
    }

    @Test func thePopoverMeasuresAsTheSpec() {
        // §8: 476 × 220; "times before stopping"; Add Action 92 × 22; fields #525252.
        #expect(BreakpointEditorLayout.popoverWidth == 476 && BreakpointEditorLayout.popoverHeight == 220)
        #expect(BreakpointEditorLayout.bodyWidth == 476)
        #expect(BreakpointEditorLayout.nameHint == "A breakpoint name cannot start with numbers or contain any white space.")
        #expect(BreakpointEditorLayout.ignoreSuffix == "times before stopping")
        #expect(BreakpointEditorLayout.addActionSize.width == 92 && BreakpointEditorLayout.addActionSize.height == 22)
        #expect(BreakpointEditorLayout.fieldFillDark == ThemeColor(hex: "#525252"))
    }

    @Test func nameSharingAndDisabledExceptionsRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7bkpt-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sources/Demo"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"Demo\")\n"
            .write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        let main = dir.appendingPathComponent("Sources/Demo/main.swift").path
        try "let a = 1\nlet b = 2\nlet c = 3\nprint(a, b, c)\n".write(toFile: main, atomically: true, encoding: .utf8)
        let p = BreakpointPersistence(container: dir, isPackage: true, user: "tester")
        var s = BreakpointStore()
        s.click(file: main, line: 2)
        s.click(file: main, line: 3)
        let named = s.setName("second", file: main, line: 2) && s.setName("shared_one", file: main, line: 3)
        #expect(named)
        s.setShared([.line(file: main, line: 3)], true)
        s.exceptionFilters = ["swift_throw", "cpp_throw"]
        s.setEnabled([.exception(filter: "cpp_throw")], false)
        #expect(p.save(s))
        #expect(FileManager.default.fileExists(atPath: p.sharedFileURL.path))
        #expect(p.sharedFileURL.path.hasSuffix("xcshareddata/xcdebugger/Breakpoints_v2.xcbkptlist"))
        let shared = try String(contentsOf: p.sharedFileURL, encoding: .utf8)
        #expect(shared.contains("startingLineNumber = \"3\"") && !shared.contains("startingLineNumber = \"2\""))
        let mine = try String(contentsOf: p.fileURL, encoding: .utf8)
        #expect(mine.contains("startingLineNumber = \"2\"") && !mine.contains("startingLineNumber = \"3\""))
        // A fresh reader sees the same breakpoints.
        let again = BreakpointPersistence(container: dir, isPackage: true, user: "tester").load()
        #expect(again.breakpoint(file: main, line: 2)?.name == "second" && again.breakpoint(file: main, line: 2)?.isShared == false)
        #expect(again.breakpoint(file: main, line: 3)?.name == "shared_one" && again.breakpoint(file: main, line: 3)?.isShared == true)
        #expect(again.disabledExceptionFilters == ["cpp_throw"] && again.effectiveExceptionFilters == ["swift_throw"])
        #expect(again == s)
    }

    // MARK: P-128 the Debug navigator

    func frame(_ id: Int, _ file: String?) -> StackFrame {
        var j: [String: JSON] = ["id": .number(Double(id)), "name": .string("f\(id)"), "line": 1]
        if let file { j["source"] = ["path": .string(file)] }
        return StackFrame(.object(j))
    }

    @Test func compressedFramesKeepUserFramesAndTheOutermost() {
        // The measurement's stack: frames 0, 1 and 5 have debug symbols, 247 is the last.
        let frames = (0...247).map { frame($0, [0, 1, 5].contains($0) ? "/u/f\($0).swift" : nil) }
        let rows = DebugPresentation.compressedFrames(frames)
        let indices = rows.compactMap { r -> Int? in
            if case .frame(let i, _, _) = r { return i }
            return nil
        }
        #expect(indices == [0, 1, 5, 247])
        // §8: a 2-pt dotted separator row between compressed runs.
        #expect(rows.filter { $0 == .separator }.count == 2)
        #expect(rows[2] == .separator && rows[4] == .separator)
        // Without a user frame every frame is listed.
        #expect(DebugPresentation.compressedFrames([frame(0, nil), frame(1, nil), frame(2, nil)]).count == 3)
        #expect(DebugNavigatorLayout.selectsTopFrameOnStop && DebugNavigatorLayout.stackTraceLevels >= 247)
    }

    @Test func gaugeHistoryFeedsTheSparklines() {
        var h = GaugeHistory()
        for i in 0..<40 {
            var g = ProcessGauges()
            g.cpuPercent = Double(i)
            g.memoryBytes = UInt64(i * 1000)
            h.append(g)
        }
        #expect(h.samples.count == DebugNavigatorLayout.sparklineSamples)
        let cpu = h.series("CPU")
        #expect(cpu.first == 0.1 && cpu.last == 0.39)
        #expect(h.series("Memory").last == 1)
        #expect(h.series("Disk").allSatisfy { $0 == 0 })
        #expect(DebugNavigatorLayout.gaugeRowHeight == 33)
        #expect(DebugNavigatorLayout.frameRowHeight == 22 && DebugNavigatorLayout.separatorRowHeight == 22)   // B7-F14: a "…" row
        #expect(DebugNavigatorLayout.processViewHelp == "View process in different ways")
        #expect(DebugNavigatorLayout.gaugeToggleTitle(shown: true) == "Hide Debug Gauges")
        #expect(DebugNavigatorLayout.gaugeToggleTitle(shown: false) == "Show Debug Gauges")
        // The last frame is dimmed, as are frames without debug symbols.
        #expect(DebugNavigatorLayout.isDimmed(index: 3, count: 4, user: true))
        #expect(!DebugNavigatorLayout.isDimmed(index: 0, count: 4, user: true))
        #expect(DebugNavigatorLayout.isDimmed(index: 1, count: 4, user: false))
        #expect(DebugNavigatorLayout.ProcessView.allCases.map(\.rawValue) == ["View Process by Thread", "View Process by Queue"])
    }
}
