import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore
@testable import YcodeUI

private let worktree = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()

/// P-122 on macOS (`parity-inventory.md` P-122): the build log opens on
/// Recent with a filter field; a "Prepare build" section, then the target;
/// human titles with a status glyph each; a transcript opens inline in a
/// bordered box in the same pass; the footer stays above the bottom bar; a
/// failed build has an error badge. Every window stays off the displays
/// (the offscreen guard); pictures go to `.build-ide/b7-shots/`.
@MainActor
@Suite(.serialized) struct B7BuildLogUITests {
    static func report(ok: Bool) -> BuildReport {
        var log = [
            "ComputeTargetDependencyGraph",
            "note: Target dependency graph (1 target)",
            "    Target 'App' in project 'App' (no dependencies)",
            "CreateBuildDescription",
            "ExecuteExternalTool /usr/bin/clang -v -E -dM -x c /dev/null",
            "ExecuteExternalTool /usr/bin/swiftc --version",
            "MkDir /b/App.app (in target 'App' from project 'App')",
            "    cd /p",
            "    /bin/mkdir -p /b/App.app",
            "WriteAuxiliaryFile /b/App.LinkFileList (in target 'App' from project 'App')",
            "SwiftCompile normal arm64 Compiling\\ main.swift /p/main.swift (in target 'App' from project 'App')",
            "    cd /p",
            "    swiftc -c /p/main.swift -o /b/main.o",
        ]
        if ok {
            log += ["Ld /b/App.app/Contents/MacOS/App normal (in target 'App' from project 'App')",
                    "CodeSign /b/App.app (in target 'App' from project 'App')"]
        } else {
            log += ["/p/main.swift:2:5: error: cannot find 'count' in scope", "** BUILD FAILED **"]
        }
        var r = BuildReport(title: "Build App", date: Date(), succeeded: ok, log: log, errorCount: ok ? 0 : 1, warningCount: 0)
        r.context.scheme = "App"
        r.context.containerName = "App"
        r.context.destination = "My Mac"
        r.context.duration = 2.4
        return r
    }

    func window(dark: Bool) throws -> (WorkspaceWindowController, URL) {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7-log-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sources/App"), withIntermediateDirectories: true)
        try "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"App\", targets: [.executableTarget(name: \"App\")])\n"
            .write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try "print(1)\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        _ = NSApplication.shared
        let wc = WorkspaceWindowController(session: WorkspaceSession(model: try WorkspaceModel(url: dir)), loadDestinations: false,
                                           startLanguageService: false, openFirstFile: false, userStateURL: nil)
        wc.window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        wc.window?.setContentSize(NSSize(width: 1400, height: 880))
        wc.showWindow(nil)
        wc.applyDefaultLayout()
        pump()
        return (wc, dir)
    }

    func pump(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    /// Sends a button's action as a click does. `performClick` is not used
    /// here: after it, a later test's window made the test process's main
    /// run loop return, and the process quit early with status 0.
    func click(_ b: NSButton) { b.sendAction(b.action, to: b.target) }

    func show(_ r: BuildReport, in wc: WorkspaceWindowController) -> BuildLogView {
        let v = BuildLogView(report: r)
        wc.editor.showAuxiliary(v, path: BuildLogView.jumpPath(r), title: BuildLogChrome.editorTitle(r))
        wc.window?.contentView?.layoutSubtreeIfNeeded()
        pump()
        return v
    }

    func shot(_ v: NSView, _ name: String) {
        let dir = worktree.appendingPathComponent(".build-ide/b7-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("mac-b7-log-\(name).png"))
    }

    /// The colour `c` resolves to in the view's appearance, as sRGB hex.
    func hex(_ c: NSColor, in v: NSView) -> UInt32 {
        var out: UInt32 = 0
        v.effectiveAppearance.performAsCurrentDrawingAppearance {
            let s = c.usingColorSpace(.sRGB) ?? c
            out = UInt32((s.redComponent * 255).rounded()) << 16 | UInt32((s.greenComponent * 255).rounded()) << 8 | UInt32((s.blueComponent * 255).rounded())
        }
        return out
    }

    @Test(arguments: [true, false]) func succeededBuildLog(dark: Bool) throws {
        let (wc, dir) = try window(dark: dark)
        defer { wc.close(); try? FileManager.default.removeItem(at: dir) }
        let v = show(Self.report(ok: true), in: wc)
        wc.window?.contentView?.layoutSubtreeIfNeeded()
        // The scope bar (workflows-observed.md §7): 27 pt; Recent and All
        // Issues selected; Export… and a 177 × 24 filter at the right.
        #expect(v.bar.frame.height == 27)
        #expect(v.scope.selectedSegment == BuildLogPage.Scope.recent.rawValue && v.scope.label(forSegment: 1) == "Recent")
        #expect(v.kind.selectedSegment == BuildLogModel.Messages.issues.rawValue && v.kind.label(forSegment: 1) == "All Issues")
        #expect(v.scope.buttons.map { $0.toolTip ?? "" } == ["Show results for all builds", "Show results for the last build"])
        #expect(v.kind.buttons.map { $0.toolTip ?? "" } == ["Show all build messages, including issues and errors",
                                                           "Show all build issues, including errors", "Show only build errors"])
        #expect((v.scope.buttons + v.kind.buttons).allSatisfy { $0.frame.height == 19 })
        #expect(v.filter.frame.size == NSSize(width: 177, height: 24) && v.filter.placeholderString == "Filter")
        #expect(v.export.frame.size == NSSize(width: 66, height: 22) && v.export.title == "Export\u{2026}")
        #expect(v.export.frame.maxX < v.filter.frame.minX && v.filter.frame.maxX > v.bar.frame.width - 20)
        #expect(hex(v.table.backgroundColor, in: v) == (dark ? 0x262626 : 0xFFFFFF) && !v.table.usesAlternatingRowBackgroundColors)
        // A clean build under the default scope: one 42-pt summary row.
        #expect(v.rows.map(\.kind) == [.summary])
        #expect(v.table.rect(ofRow: 0).height == 42 && v.rows[0].detail == "No issues")
        #expect(v.rows[0].title.hasPrefix("Build succeeded   ") && v.rows[0].title.hasSuffix("   2.4 seconds"))
        let summary = try #require(v.summaryView as? BuildLogRowView)
        #expect(summary.glyph?.frame.size == NSSize(width: 23, height: 23) && summary.title.font?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        // It stays above the bottom (debug) bar.
        let sf = summary.convert(summary.bounds, to: nil)
        let bar = wc.debugArea.debugBar.convert(wc.debugArea.debugBar.bounds, to: nil)
        #expect(sf.minY >= bar.maxY - 0.5, "summary \(sf) under the bar \(bar)")
        shot(wc.window!.contentView!, "succeeded-\(dark ? "dark" : "light")")
        // All Messages: Prepare build, then the target; human titles, a green glyph each.
        click(v.kind.buttons[0])
        #expect(v.kind.selectedSegment == 0)
        let titles = v.rows.filter { $0.kind != .transcript }.map(\.title)
        #expect(Array(titles.prefix(5)) == ["Prepare build", "Compute target dependency graph", "Create build description",
                                            "Gather tool versions", "Build target App"])
        #expect(titles.contains("Create directory App.app") && titles.contains("Write auxiliary file App.LinkFileList")
                && titles.contains("Compiling main.swift") && titles.contains("Linking App") && titles.contains("Signing App.app"))
        #expect(!titles.contains { $0.hasPrefix("MkDir") || $0.hasPrefix("WriteAuxiliaryFile") })
        let mkdir = try #require(v.rows.first { $0.title == "Create directory App.app" })
        let row = try #require(v.rowView(mkdir.id) as? BuildLogRowView)
        #expect((row.glyph as? BuildLogGlyphView)?.status == .succeeded)
        let target = try #require(v.rows.firstIndex { $0.isTarget })
        #expect(v.table.rect(ofRow: target).height == 35 && v.table.rect(ofRow: target + 1).height == 18)
        shot(wc.window!.contentView!, "messages-\(dark ? "dark" : "light")")
        // The transcript button (33 × 13): the bordered box under the step,
        // in the same pass (no run loop turn in between).
        let button = try #require(row.transcriptButton)
        #expect(button.frame.size == NSSize(width: 33, height: 13))
        let before = v.table.numberOfRows
        let rowFrames = (0..<before).map { v.table.rect(ofRow: $0).height }
        click(button)
        #expect(v.table.numberOfRows == before + 1)
        let i = try #require(v.rows.firstIndex { $0.id == mkdir.id })
        #expect(v.rows[i + 1].kind == .transcript)
        let box = try #require(v.table.view(atColumn: 0, row: i + 1, makeIfNecessary: true) as? BuildLogTranscriptBox)
        #expect(abs(v.table.rect(ofRow: i + 1).height - CGFloat(BuildLogMetrics.transcriptRowHeight(lines: 3))) < 0.5)
        #expect(box.text.stringValue == "MkDir /b/App.app (in target 'App' from project 'App')\n    cd /p\n    /bin/mkdir -p /b/App.app")
        // The other rows keep their heights (no grey placeholder rows).
        #expect((0..<before).map { v.table.rect(ofRow: $0 <= i ? $0 : $0 + 1).height } == rowFrames)
        wc.window?.contentView?.layoutSubtreeIfNeeded()
        #expect(box.boxRect.width > 200 && !box.isHidden && box.text.frame.height > 0)
        shot(wc.window!.contentView!, "transcript-\(dark ? "dark" : "light")")
        // The filter field narrows the rows.
        v.filter.stringValue = "auxiliary"
        v.filter.sendAction(v.filter.action, to: v.filter.target)
        #expect(v.rows.filter { $0.kind == .step }.map(\.title) == ["Write auxiliary file App.LinkFileList"])
        // Errors Only hides the clean build's steps.
        v.filter.stringValue = ""
        click(v.kind.buttons[2])
        #expect(v.rows.map(\.kind) == [.summary])
    }

    @Test(arguments: [true, false]) func failedBuildLog(dark: Bool) throws {
        let (wc, dir) = try window(dark: dark)
        defer { wc.close(); try? FileManager.default.removeItem(at: dir) }
        let v = show(Self.report(ok: false), in: wc)
        // The tree under Recent and All Issues: target, step, task, message, footer.
        #expect(v.rows.map(\.kind) == [.section, .step, .step, .issue, .summary])
        let target = try #require(v.rowView(v.rows[0].id) as? BuildLogRowView)
        #expect(v.rows[0].title == "Build target App" && target.glyph is BuildLogTargetGlyphView && target.badge != nil)
        #expect(target.detail?.stringValue.hasPrefix("Project App | Configuration Debug | Destination My Mac") == true)
        #expect(v.table.rect(ofRow: 0).height == 35 && (1...3).allSatisfy { v.table.rect(ofRow: $0).height == 18 })
        let compile = try #require(v.rows.first { $0.title == "Compiling main.swift" })
        #expect(compile.status == .error && compile.errors == 1)
        let row = try #require(v.rowView(compile.id) as? BuildLogRowView)
        #expect((row.glyph as? BuildLogGlyphView)?.status == .error && row.counters != nil && row.transcriptButton != nil)
        #expect(v.rows[2].title == "Compile main.swift")
        // Titles are not cut short: the label is as wide as its text.
        #expect(row.title.frame.width >= ceil(row.title.attributedStringValue.size().width))
        let issue = try #require(v.rowView(v.rows[3].id) as? BuildLogRowView)
        #expect(v.rows[3].title.localizedCaseInsensitiveContains("cannot find 'count' in scope"))
        #expect((issue.glyph as? BuildLogMessageIcon)?.isError == true && issue.glyph?.frame.size == NSSize(width: 10, height: 10))
        let footer = try #require(v.summaryView as? BuildLogRowView)
        #expect(v.rows[4].title.hasPrefix("Build failed   ") && v.rows[4].detail == "1 error, 0 warnings")
        #expect(footer.glyph?.frame.size == NSSize(width: 24, height: 24) && v.table.rect(ofRow: 4).height == 42)
        shot(wc.window!.contentView!, "failed-\(dark ? "dark" : "light")")
    }

    /// The Report navigator's build rows, the editor's title and jump bar
    /// through the window's own route (`workflows-observed.md` §7).
    @Test func navigatorTitleAndJumpBar() throws {
        let (wc, dir) = try window(dark: true)
        defer { wc.close(); try? FileManager.default.removeItem(at: dir) }
        wc.session.recordReport(Self.report(ok: true))
        wc.session.recordReport(Self.report(ok: false))
        wc.navigator.setReports(wc.session.reports)
        let rows = try #require(wc.navigator.rows(8).first).children
        #expect(rows.map(\.title) == ["Build", "Build"] && rows.allSatisfy { $0.symbol == "hammer" && $0.badge == nil })
        #expect(rows.map(\.trailingSymbol) == ["xmark.octagon.fill", nil] && rows[0].detail?.hasPrefix("Today, ") == true)
        wc.navigator.select(8)
        #expect(wc.navigator.filter.placeholderString == "Show reports with matching name" && wc.navigator.leftButtonToolTip == .some(nil))
        wc.openReportPage(0, "Log")
        pump()
        #expect(wc.editor.auxiliary is BuildLogView)
        #expect(wc.editor.pathComponents.map(\.0) == ["App", "Build", "No Selection"])
        #expect(wc.editor.auxiliaryTitle == "Build App - Log" && wc.windowDocumentName == "Build App - Log")
        wc.navigator.select(8)
        pump()
        shot(wc.window!.contentView!, "navigator-dark")
        // The failed build's row selected: the accent band, the error image white.
        let o = wc.navigator.outline
        let ri = o.row(forItem: rows[0])
        if ri >= 0 {
            o.selectRowIndexes([ri], byExtendingSelection: false)
            wc.window?.makeFirstResponder(o)
        }
        wc.window?.appearance = NSAppearance(named: .aqua)
        pump()
        shot(wc.window!.contentView!, "navigator-light")
    }
}
