import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore

/// P-122: the build log's human titles, the "Prepare build" section, step
/// statuses, transcripts, Recent | All, the filter and the error badge
/// (`parity-inventory.md` P-122, `reference-ui-2.md` §5).
struct BuildLogPageTests {
    func report(_ log: [String], ok: Bool = true, errors: Int = 0, kind: String = "Project") -> BuildReport {
        var r = BuildReport(title: "Build App", date: Date(), succeeded: ok, log: log, errorCount: errors, warningCount: 0)
        r.context.scheme = "App"
        r.context.containerKind = kind
        r.context.containerName = "App"
        return r
    }

    static let xcodebuildLog = [
        "ComputeTargetDependencyGraph",
        "note: Target dependency graph (1 target)",
        "    Target 'App' in project 'App' (no dependencies)",
        "",
        "CreateBuildDescription",
        "",
        "ExecuteExternalTool /usr/bin/clang -v -E -dM -x c /dev/null",
        "ExecuteExternalTool /usr/bin/swiftc --version",
        "",
        "MkDir /b/App.app (in target 'App' from project 'App')",
        "    cd /p",
        "    /bin/mkdir -p /b/App.app",
        "",
        "WriteAuxiliaryFile /b/App.LinkFileList (in target 'App' from project 'App')",
        "CompileC /b/main.o /p/main.c normal arm64 c com.apple.compilers.llvm.clang.1_0.compiler (in target 'App' from project 'App')",
        "    cd /p",
        "    clang -c /p/main.c",
        "Ld /b/App.app/Contents/MacOS/App normal (in target 'App' from project 'App')",
    ]

    @Test func titlesTable() {
        #expect(BuildLogTitles.humanized("WriteAuxiliaryFile") == "Write auxiliary file")
        #expect(BuildLogTitles.humanized("ProcessPCH") == "Process PCH")
        func titles(_ raw: String, _ object: String) -> String {
            let t = BuildLogTitles.titles(raw: raw, object: object, target: "App")
            return "\(t.group ?? "-") | \(t.task) | \(t.prepare)"
        }
        #expect(titles("MkDir", "App.app") == "- | Create directory App.app | false")
        #expect(titles("CompileC", "main.c") == "Compiling main.c | Compile main.c | false")
        #expect(titles("SwiftEmitModule", "x") == "Emitting module App | Emit module App | false")
        #expect(titles("CreateBuildDescription", "") == "- | Create build description | true")
        // A rule the table lacks: its words, never the CamelCase name.
        #expect(titles("FrobnicateBundle", "App.app") == "- | Frobnicate bundle App.app | false")
        // The spec's wording is marked; the rest are open best-evidence values.
        #expect(BuildLogTitles.rules["CompileSwift"]?.fromSpec == true && BuildLogTitles.rules["MkDir"]?.fromSpec == false)
    }

    @Test func prepareSectionThenTargetsWithHumanTitles() throws {
        let s = BuildLogModel.sections(report(Self.xcodebuildLog))
        #expect(s.map(\.title) == ["Prepare build", "Build target App"])
        #expect(s[0].isPrepare && s[0].steps.map(\.title) == ["Compute target dependency graph", "Create build description", "Gather tool versions"])
        // Repeated tool probes are one step; the graph's notes are its transcript.
        #expect(s[0].steps[2].transcript.count == 2)
        #expect(s[0].steps[0].transcript.contains("note: Target dependency graph (1 target)"))
        #expect(s[1].steps.map(\.title) == ["Create directory App.app", "Write auxiliary file App.LinkFileList", "Compiling main.c", "Linking App"])
        #expect(s[1].steps[2].children.map(\.title) == ["Compile main.c"])
        #expect(s[1].steps[0].transcript == ["MkDir /b/App.app (in target 'App' from project 'App')", "    cd /p", "    /bin/mkdir -p /b/App.app"])
        #expect(s.flatMap(\.steps).allSatisfy { $0.status == .succeeded })
        // The Prepare build section is not carried over into a later build's All.
        var next = report(["Ld /b/App.app/Contents/MacOS/App normal (in target 'App' from project 'App')"])
        next.context.carriedOver = BuildLogModel.carriedOver(from: report(Self.xcodebuildLog), into: next)
        #expect(!next.context.carriedOver.contains { $0.isPrepare })
    }

    @Test func swiftPMPrepareSteps() {
        let s = BuildLogModel.sections(report(["Planning build", "[1/4] Write sources", "[2/4] Write swift-version-1A2B.txt",
                                               "[3/4] Compiling Demo main.swift", "Build complete!"], kind: "Package"))
        #expect(s.map(\.title) == ["Prepare build", "Build target Demo"])
        #expect(s[0].steps.map(\.title) == ["Plan build", "Write source list", "Gather tool versions"])
        // SwiftPM 6.4 (swift-build): the planning lines, then progress lines.
        let b = BuildLogModel.sections(report(["Building for debugging...", "[Planning deferred tasks]", "[19 / 22] App-product",
                                               "[23 / 23] App-product", "Build complete! (2.51 secs)"], kind: "Package"))
        #expect(b.map(\.title) == ["Prepare build", "Build target App-product"])
        #expect(b[0].steps.map(\.title) == ["Plan build"] && b[0].steps[0].transcript.count == 2)
        #expect(b[1].steps.map(\.title) == ["Linking App"])
    }

    @Test func failedTasksAndErrorsGetTheErrorStatus() {
        let r = report([
            "CompileC /b/main.o /p/main.c normal arm64 c com.apple.compilers.llvm.clang.1_0.compiler (in target 'App' from project 'App')",
            "/p/main.c:1:1: error: boom",
            "Ld /b/App normal (in target 'App' from project 'App')",
            "MkDir /b/Other (in target 'App' from project 'App')",
            "** BUILD FAILED **",
            "",
            "The following build commands failed:",
            "\tLd /b/App normal (in target 'App' from project 'App')",
            "(1 failure)",
        ], ok: false, errors: 1)
        let s = BuildLogModel.sections(r)
        #expect(s.map(\.title) == ["Build target App"])
        // The failure summary's lines are not new steps.
        #expect(s[0].steps.map(\.title) == ["Compiling main.c", "Linking App", "Create directory Other"])
        #expect(s[0].steps.map(\.status) == [.error, .error, .succeeded])
        #expect(s[0].steps[1].failed && s[0].steps[0].errorCount == 1)
        let rows = BuildLogPage().rows(r)
        #expect(rows[0].badge == BuildLogPage.Badge(count: 2, isError: true))
        #expect(BuildLogPage.errorBadge(r) == BuildLogPage.Badge(count: 1, isError: true))
        #expect(BuildLogPage.errorBadge(report(Self.xcodebuildLog)) == nil)
    }

    @Test func swiftBuildFailedTasksAreSteps() {
        let esc = "\u{1B}"
        let s = BuildLogModel.sections(report([
            "Building for debugging...", "[Planning deferred tasks]",
            "error: SwiftCompile normal x86_64 failed with a nonzero exit code. Command line:     cd /s",
            "/s/App/Sources/App/main.swift:3:19: \(esc)[1;31merror: \(esc)[1;39mcannot find 'missingName' in scope\(esc)[0;0m",
            "\(esc)[0;36m3 |\(esc)[0;0m let broken: Int = missingName",
            "error: SwiftCompile normal x86_64 /s/App/Sources/App/main.swift failed with a nonzero exit code. Command line:     cd /s",
            "/s/App/Sources/App/main.swift:3:19: error: cannot find 'missingName' in scope",
            "error: Build failed",
        ], ok: false, errors: 1, kind: "Package"))
        #expect(s.map(\.title) == ["Prepare build", "Build target App"])
        #expect(s[1].steps.map(\.title) == ["Emitting module App", "Compiling main.swift"])
        #expect(s[1].steps.allSatisfy { $0.status == .error && $0.errorCount == 1 })
        // No colour codes in the transcript.
        #expect(s[1].steps[0].shownTranscript.contains("3 | let broken: Int = missingName"))
        #expect(!s.flatMap(\.steps).contains { $0.title == "Issues" })
    }

    @Test func aStoppedBuildCancelsItsLastStep() {
        let s = BuildLogModel.sections(report(["[1/3] Compiling Demo a.swift", "[2/3] Compiling Demo b.swift"], ok: false, kind: "Package"))
        #expect(s[0].steps.map(\.status) == [.succeeded, .cancelled])
    }

    @Test func pageOpensOnRecentWithGlyphRowsAndInlineTranscripts() throws {
        var page = BuildLogPage()
        #expect(page.scope == .recent && BuildLogPage.defaultScope == .recent)
        page.messages = .all
        let r = report(Self.xcodebuildLog)
        var rows = page.rows(r)
        #expect(rows.map(\.title).prefix(5) == ["Prepare build", "Compute target dependency graph", "Create build description",
                                                "Gather tool versions", "Build target App"])
        #expect(rows[4].detail?.hasPrefix("Project App | Configuration Debug") == true && rows[0].detail == nil)
        #expect(rows.filter { $0.kind == .step }.allSatisfy { $0.status == .succeeded })
        // A group step is closed: its task row is not drawn until opened.
        let compiling = try #require(rows.first { $0.title == "Compiling main.c" })
        #expect(compiling.isOpen == false && !rows.contains { $0.title == "Compile main.c" })
        #expect(compiling.hasTranscript)
        page.toggle(compiling.id)
        #expect(page.rows(r).contains { $0.title == "Compile main.c" && !$0.hasTranscript })
        // The transcript opens under its step, in the same pass.
        let mkdir = try #require(rows.first { $0.title == "Create directory App.app" })
        page.toggleTranscript(mkdir.id)
        rows = page.rows(r)
        let i = try #require(rows.firstIndex { $0.id == mkdir.id })
        #expect(rows[i].transcriptShown && rows[i + 1].kind == .transcript && rows[i + 1].lines.count == 3)
        #expect(BuildLogMetrics.transcriptRowHeight(lines: 3) == 3 * 14 + 16 + 8)
        page.toggleTranscript(mkdir.id)
        #expect(!page.rows(r).contains { $0.kind == .transcript })
    }

    @Test func filterAndScopes() {
        var page = BuildLogPage()
        page.messages = .all
        let r = report(Self.xcodebuildLog)
        page.filterText = "LinkFileList"
        #expect(page.rows(r).filter { $0.kind != .summary }.map(\.title) == ["Build target App", "Write auxiliary file App.LinkFileList"])
        // Transcript text matches too.
        page.filterText = "mkdir -p"
        #expect(page.rows(r).filter { $0.kind != .summary }.map(\.title) == ["Build target App", "Create directory App.app"])
        page.filterText = ""
        // Recent: this build; All adds the carried-over steps.
        var second = report(["Ld /b/App.app/Contents/MacOS/App normal (in target 'App' from project 'App')"])
        second.context.carriedOver = BuildLogModel.carriedOver(from: report(Self.xcodebuildLog), into: second)
        #expect(page.rows(second).filter { $0.kind == .step }.map(\.title) == ["Linking App"])
        page.scope = .all
        #expect(page.rows(second).filter { $0.kind == .step }.count == 4)
        // Errors Only keeps the steps with errors.
        page.messages = .errors
        #expect(!page.rows(second).contains { $0.kind == .step })
    }

    @Test func glyphTable() {
        let green = BuildLogGlyph.color(.succeeded)
        #expect(green.0 == 52 && green.1 == 199 && green.2 == 89)
        #expect(BuildLogGlyph.mark(.error).count == 2 && BuildLogGlyph.mark(.succeeded).first?.count == 3)
        var all = BuildLogPage()
        all.messages = .all
        #expect(BuildLogPage.text(all.rows(report(Self.xcodebuildLog)))[1] == "  (succeeded) Compute target dependency graph  ≡")
    }

    // MARK: workflows-observed.md §7

    @Test func defaultScopeIsRecentAndAllIssues() {
        #expect(BuildLogPage.defaultScope == .recent && BuildLogPage.defaultMessages == .issues)
        #expect(BuildLogPage.scopeTitles == ["All", "Recent"] && BuildLogPage.messageTitles == ["All Messages", "All Issues", "Errors Only"])
        #expect(BuildLogChrome.scopeToggles.map(\.help) == ["Show results for all builds", "Show results for the last build"])
        #expect(BuildLogChrome.messageToggles.map(\.help) == ["Show all build messages, including issues and errors",
                                                              "Show all build issues, including errors", "Show only build errors"])
        #expect(BuildLogChrome.exportTitle == "Export\u{2026}" && BuildLogChrome.exportSize == (66, 22))
        #expect(BuildLogChrome.exportHelp == "Save this report to a file Copy this report to the clipboard (hold Option)")
        #expect(BuildLogChrome.filterPlaceholder == "Filter" && BuildLogChrome.filterSize == (177, 24))
        #expect(BuildLogChrome.barHeight == 27 && BuildLogChrome.toggleHeight == 19 && BuildLogChrome.barSeparator(dark: true) == 0x3D3C3D)
        #expect(BuildLogChrome.selectedPill(dark: true) == 0x335273 && BuildLogChrome.selectedPill(dark: false) == 0xD1E7FF)
        #expect(BuildLogChrome.logBackground(dark: true) == 0x262626 && BuildLogChrome.logBackground(dark: false) == 0xFFFFFF)
        #expect(BuildLogChrome.transcriptButtonSize == (33, 13) && BuildLogChrome.transcriptButtonFill(dark: true) == 0x323232)
        #expect(BuildLogChrome.successColor == 0x30D158 && BuildLogChrome.successIconSize == 23 && BuildLogChrome.failureIconSize == 24)
    }

    @Test func aCleanBuildIsOneSummaryRow() throws {
        var r = report(Self.xcodebuildLog)
        r.context.duration = 2.4
        let rows = BuildLogPage().rows(r)
        // No "Prepare build" and no steps under Recent and All Issues.
        #expect(rows.map(\.kind) == [.summary])
        let s = try #require(rows.first)
        #expect(s.title.hasPrefix("Build succeeded   ") && s.title.hasSuffix("   2.4 seconds") && s.detail == "No issues")
        #expect(s.status == .succeeded && BuildLogMetrics.rowHeight(s) == 42)
        // All Messages keeps the Prepare build section.
        var all = BuildLogPage()
        all.messages = .all
        #expect(all.rows(r).first?.title == "Prepare build" && all.rows(r).last?.kind == .summary)
    }

    @Test func aFailedBuildIsTheTree() throws {
        var r = report([
            "SwiftCompile normal arm64 Compiling\\ main.swift /p/main.swift (in target 'App' from project 'App')",
            "    swiftc -c /p/main.swift",
            "/p/main.swift:1:1: warning: unused",
            "/p/main.swift:2:5: error: cannot find 'count' in scope",
            "** BUILD FAILED **",
        ], ok: false, errors: 1)
        r.warningCount = 1
        r.context.destination = "My Mac"
        r.context.sdk = "macOS 27.0"
        let rows = BuildLogPage().rows(r)
        #expect(rows.map(\.kind) == [.section, .step, .step, .issue, .issue, .summary])
        let target = rows[0]
        #expect(target.isTarget && target.title == "Build target App" && target.badge?.isError == true)
        #expect(target.detail == "Project App | Configuration Debug | Destination My Mac | SDK macOS 27.0")
        #expect(BuildLogMetrics.rowHeight(target) == 35)
        #expect(rows[1].title == "Compiling main.swift" && rows[2].title == "Compile main.swift")
        #expect(rows[1].errors == 1 && rows[1].warnings == 1 && rows[1].hasTranscript)
        #expect(BuildLogChrome.counters(errors: 1, warnings: 1).map(\.isError) == [false, true])
        #expect(rows[1 ... 4].allSatisfy { BuildLogMetrics.rowHeight($0) == 18 })
        let footer = try #require(rows.last)
        #expect(footer.title.hasPrefix("Build failed   ") && footer.detail == "1 error, 1 warning" && footer.status == .error)
        #expect(BuildLogPage.text(rows)[1] == "  (error) Compiling main.swift  \u{26A0}1 \u{2716}1  ≡")
        // Errors Only drops the warning.
        var errors = BuildLogPage()
        errors.messages = .errors
        #expect(errors.rows(r).filter { $0.kind == .issue }.map(\.severity) == [.error])
    }

    @Test func editorTitleJumpBarAndNavigatorRow() {
        var r = report(Self.xcodebuildLog, ok: false, errors: 1)
        r.context.containerName = "Parity"
        #expect(BuildLogChrome.editorTitle(r) == "Build App - Log")
        #expect(BuildLogChrome.jumpBar(r) == ["Parity", "Build", "No Selection"])
        let rows = ReportNavigatorModel.groups([r, report(Self.xcodebuildLog)]).first?.rows ?? []
        #expect(rows.map(\.symbol) == ["hammer", "hammer"] && rows.allSatisfy { $0.badge == nil })
        #expect(rows.map(\.errorImage).sorted { !$0 && $1 } == [false, true])
        #expect(NavigatorBars.specs[8].left == .add(nil) && NavigatorBars.placeholder(8) == "Show reports with matching name")
        #expect(NavigatorBars.specs[8].toggles.map(\.title) == ["Recent reports filter"]
                && NavigatorBars.specs[8].toggles.map(\.toolTip) == ["Show only recent reports"])
        #expect(NavigatorBars.placeholder(0) == "Filter")
    }
}
