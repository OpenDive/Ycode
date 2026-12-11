import Foundation
import Testing
import YcodeBuild
import YcodeIDECore
@testable import YcodeIDEShell

/// P-122 on Linux (L-160): the Log page's model draws the macOS build log's
/// rows: opens on Recent, a "Prepare build" section, glyph and human-title
/// rows, inline transcripts, the filter field and a failed build's badge.
@MainActor
struct BuildLogShellTests {
    func report(ok: Bool) -> BuildReport {
        var log = [
            "CreateBuildDescription",
            "ExecuteExternalTool /usr/bin/swiftc --version",
            "WriteAuxiliaryFile /b/App.LinkFileList (in target 'App' from project 'App')",
            "SwiftCompile normal x86_64 Compiling\\ main.swift /p/main.swift (in target 'App' from project 'App')",
            "    cd /p",
            "    swiftc -c /p/main.swift",
        ]
        if !ok { log += ["/p/main.swift:2:5: error: cannot find 'x' in scope", "** BUILD FAILED **"] }
        var r = BuildReport(title: "Build App", date: Date(), succeeded: ok, log: log, errorCount: ok ? 0 : 1, warningCount: 0)
        r.context.scheme = "App"
        r.context.containerName = "App"
        return r
    }

    @Test func logPageMatchesTheMacOSRows() throws {
        let m = BuildLogShellModel(report: report(ok: true))
        #expect(m.scope == .recent && m.messages == .issues)
        #expect(ReportNavigatorModel.defaultPage(m.report) == "Log")
        // Recent and All Issues: a clean build is its summary row.
        #expect(m.rows.map(\.kind) == [.summary] && m.rows[0].detail == "No issues")
        #expect(m.rows[0].title.hasPrefix("Build succeeded   "))
        // All Messages shows every step, Prepare build first.
        m.messages = .all
        #expect(m.rowText.dropLast() == [
            "Prepare build",
            "  (succeeded) Create build description  ≡",
            "  (succeeded) Gather tool versions  ≡",
            "Build target App",
            "  (succeeded) Write auxiliary file App.LinkFileList  ≡",
            "  (succeeded) Compiling main.swift  ≡",
        ])
        #expect(m.errorBadge == nil)
        // The transcript button opens the lines under the step.
        let id = try #require(m.rows.first { $0.title == "Compiling main.swift" }?.id)
        m.toggleTranscript(id)
        let rows = m.rows
        let i = try #require(rows.firstIndex { $0.id == id })
        #expect(rows[i + 1].kind == .transcript && rows[i + 1].lines.last == "    swiftc -c /p/main.swift")
        // The filter field.
        m.filterText = "auxiliary"
        #expect(m.rows.filter { $0.kind != .summary }.map(\.title) == ["Build target App", "Write auxiliary file App.LinkFileList"])
        // Export… copies the report.
        m.copyReport()
        #expect(ShellPasteboard.lastCopied?.contains("Write auxiliary file App.LinkFileList") == true)
    }

    @Test func failedBuildHasBadgesAndAnErrorGlyph() throws {
        let m = BuildLogShellModel(report: report(ok: false))
        #expect(m.errorBadge == BuildLogPage.Badge(count: 1, isError: true))
        let compile = try #require(m.rows.first { $0.title == "Compiling main.swift" })
        #expect(compile.status == .error && compile.errors == 1 && compile.isOpen == true)
        // The group opens on its issue: the task, then the issue under it.
        #expect(m.rows.contains { $0.kind == .issue && $0.title == "Cannot find 'x' in scope" && $0.depth == 3 })
        #expect(m.rowText.contains("      error: Cannot find 'x' in scope"))
        #expect(m.rows.first { $0.title == "Build target App" }?.badge?.isError == true)
        // The tree: target, step, task, message, then the summary (§7).
        #expect(m.rows.map(\.kind) == [.section, .step, .step, .issue, .summary])
        #expect(m.rows.last?.title.hasPrefix("Build failed   ") == true && m.rows.last?.detail == "1 error, 0 warnings")
    }

    /// The Report navigator's build rows and bar, the window title and jump
    /// bar (`workflows-observed.md` §7).
    @Test func navigatorRowsAndEditorTitle() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7-log-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sources/App"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"App\", targets: [.executableTarget(name: \"App\")])\n"
            .write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try "print(1)\n".write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        let m = try WorkspaceShellModel(url: dir, engine: ScriptedEngine(lines: [], issues: []))
        m.session.recordReport(report(ok: true))
        m.session.recordReport(report(ok: false))
        m.testing.noteFinished()
        let rows = m.testing.reportRows.filter { $0.id.hasPrefix("report:") }
        #expect(rows.map(\.title) == ["Build", "Build"] && rows.allSatisfy { $0.symbol == "hammer" && $0.trailing == nil })
        #expect(rows.map(\.trailingSymbol) == [ReportNavigatorModel.errorImageSymbol, nil])
        #expect(NavigatorBars.placeholder(ShellNavigator.reports.selectorIndex) == "Show reports with matching name")
        m.testing.selectReport(rows[0].id)
        #expect(m.windowTitle.hasSuffix(" — Build App - Log"))
        #expect(BuildLogChrome.jumpBar(try #require(m.testing.report)) == ["App", "Build", "No Selection"])
    }
}
