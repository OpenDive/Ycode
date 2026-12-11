import Foundation
import Testing
import YcodeBuild
import YcodeProfiler
@testable import YcodeIDECore
@testable import YcodeIDEShell

/// L-158: Gauge's window on Linux, at the model: a trace file opens in it
/// (its name the title, the heaviest path open), the bar's picker, options,
/// thread menu and search, the time range, Source and the inspector, and
/// Profile on a destination Gauge cannot record says so.
@MainActor
@Suite(.serialized) struct ShellGaugeTests {
    func makeApp() -> ShellAppModel {
        ShellAppModel(recentProjects: RecentProjects(defaults: UserDefaults(suiteName: "gauge-\(UUID().uuidString)")!),
                      engine: { ScriptedEngine(lines: [], issues: []) })
    }

    /// main → work (8 samples, lines 10/11) and main → helper (2), on two
    /// threads, with a signpost, presents and a hang (as GaugeWindowTests).
    static func trace(sourceFile: String) -> GaugeTrace {
        var b = GaugeTraceBuilder(recording: .init(target: "linux", recorder: "test", command: "Demo",
                                                    device: "", durationNs: 20_000_000, sampleIntervalNs: 1_000_000,
                                                    hangThresholdNs: 4_000_000))
        b.addImage(.init(id: 0, name: "Demo", path: "/apps/Demo", uuid: "U", kind: .app, base: 0x1000, size: 0x1000,
                         symbols: [.init(start: 0, end: 0x100, name: "main"), .init(start: 0x100, end: 0x200, name: "work"),
                                   .init(start: 0x200, end: 0x300, name: "helper")],
                         files: [sourceFile], lines: [.init(offset: 0x110, file: 0, line: 10), .init(offset: 0x120, file: 0, line: 11)]))
        b.addImage(.init(id: 0, name: "libc.so.6", kind: .system, base: 0x9000, size: 0x100, symbols: [.init(start: 0, end: 0x100, name: "start")]))
        b.update {
            $0.processes = [.init(pid: 5, name: "Demo")]
            $0.threads = [.init(id: 1, pid: 5, name: "Main Thread", isMain: true, kind: "main"), .init(id: 2, pid: 5, name: "worker")]
            $0.signposts = [.init(name: "Crunch", begin: 1_000_000, end: 9_000_000, message: "round 1")]
            $0.presents = [0, 16_000_000]
        }
        let start = GaugeTrace.Frame(image: 1, offset: 0x10), main = GaugeTrace.Frame(image: 0, offset: 0x10)
        for i in 0..<10 {
            let leaf = i < 6 ? GaugeTrace.Frame(image: 0, offset: 0x110) : i < 8 ? GaugeTrace.Frame(image: 0, offset: 0x120) : GaugeTrace.Frame(image: 0, offset: 0x210)
            b.addSample(time: UInt64(i) * 1_000_000, thread: 1, state: .user, frames: [start, main, leaf])
        }
        b.addSample(time: 10_000_000, thread: 2, state: .kernel, frames: [start])
        var t = b.finish()
        t.hangs = GaugeTimeline.hangs(t)
        return t
    }

    @Test func aTraceFileOpensInTheGaugeWindow() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shell-gauge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("work.c")
        try (1...20).map { "line \($0);" }.joined(separator: "\n").write(to: source, atomically: true, encoding: .utf8)
        let url = dir.appendingPathComponent("t.gaugetrace")
        try GaugeTraceCodec.write(Self.trace(sourceFile: source.path), to: url)

        let app = makeApp()
        var opened: [String] = []
        app.openWindow = { opened.append($0) }
        // File ▸ Open and the command line: a trace goes to Gauge, not a workspace.
        #expect(app.open(path: url.path))
        #expect(app.workspace == nil && opened == [ShellAppModel.gaugeWindowID])
        let g = app.gauge
        #expect(g.wantsWindow && g.title == "t.gaugetrace" && g.placeholder == nil)
        #expect(g.targetText == "Demo" && g.timeText == "0.02 s" && g.rateText == "1000 Hz · 11 samples")
        #expect(!g.isRecording && !g.isRecordEnabled)
        // The heaviest path is open: start > main > work.
        #expect(Array(g.treeRows.prefix(3).map(\.name)) == ["start", "main", "work"])
        #expect(g.treeRows.first?.weight == GaugeTexts.weight(ms: 11, percent: 100))
        #expect(g.tracks.map(\.title) == ["CPU", "⟐ Crunch", "Hangs", "Frames", "GPU"])
        #expect(g.statusText == "11.0 ms in 11 samples")

        // Select work: the selection, its stacks and the inspector follow.
        let work = try #require(g.treeRows.first { $0.name == "work" })
        g.select(work.id)
        #expect(g.selectedPath == work.id && g.core.selectedStacks.count == 2)
        #expect(g.inspector.map(\.header) == ["HEAVIEST STACK", "SELECTION", "SIGNPOSTS", "HANGS", "RECORDING"])
        // Double-click: Source, the lines with their counts.
        g.openSource(work.id)
        #expect(g.content == .source)
        guard case .lines(let header, let rows) = g.sourceContent else { Issue.record("no source"); return }
        #expect(header == "work — \(source.path)")
        #expect(rows.contains { $0.counts + $0.text == "      6       6    10  line 10;" && ($0.heat ?? 0) > 0 })

        // A drag over the timeline: the range filters the tree.
        g.selectRange(from: 0, to: 250, plotWidth: 1000)
        #expect(g.core.range == 0..<5_000_000 && g.core.tree?.sampleCount == 5)
        g.clearRange()
        #expect(g.core.range == nil)
        // Options, threads and search.
        g.choose(option: 2)
        #expect(g.isOn(option: 2) && g.core.tree?.root.children.first?.name == "work")
        g.choose(option: 2)
        g.chooseThread(2)
        #expect(g.threadTitle == "worker  0x2" && g.core.tree?.sampleCount == 1)
        g.chooseThread(nil)
        #expect(g.threadTitle == GaugeTexts.allThreads)
        g.searchText = "help"
        #expect(g.core.selectedNode?.name == "helper" && g.treeRows.contains { $0.name == "helper" && $0.matchesSearch })
        g.content = .flameGraph
        #expect(g.core.flame?.total == 11)
    }

    @Test func aFileThatIsNotATraceSaysSo() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString).gaugetrace").path
        try Data("nope".utf8).write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }
        let app = makeApp()
        #expect(!app.open(path: path))
        #expect(app.notice?.title == "Cannot Open")
        if case .failed = app.gauge.core.phase {} else { Issue.record("no failure shown") }
        #expect(app.gauge.placeholder?.hasPrefix("No trace: ") == true)
    }

    @Test func recordingShowsTheTargetAndTheClock() async throws {
        let g = ShellGaugeModel()
        var stopped = false
        g.onStop = { stopped = true }
        g.beginRecording(target: "Demo on My Computer", rate: 500)
        #expect(g.isRecording && g.isRecordEnabled && g.targetText == "Demo on My Computer" && g.rateText == "500 Hz")
        #expect(g.placeholder == GaugeTexts.recording("Demo on My Computer"))
        #expect(g.timeText == "00:00.0")
        // The clock moves on (the main actor may be busy with other suites).
        for _ in 0..<50 where g.timeText == "00:00.0" { try await Task.sleep(nanoseconds: 100_000_000) }
        #expect(g.timeText.hasPrefix("00:") && g.timeText != "00:00.0")
        g.recordOrStop()
        #expect(stopped)
        g.load(Self.trace(sourceFile: "/nonexistent.c"), url: URL(fileURLWithPath: "/tmp/Demo-1.gaugetrace"))
        #expect(!g.isRecording && g.title == "Demo-1.gaugetrace" && g.placeholder == nil && g.timeText == "0.02 s")
    }

    @Test func profilingASimulatorDestinationSaysGaugeCannotYet() throws {
        let pkg = try TempPackage()
        defer { pkg.remove() }
        let app = makeApp()
        #expect(app.open(path: pkg.url.path))
        let w = try #require(app.workspace)
        #if os(Linux)
        #expect(ShellAppModel.canProfile(nil) && ShellAppModel.canProfile(ShellBuildSetup.hostDestination))
        #endif
        let sim = Destination(name: "iPhone 18", specifier: "platform=iOS Simulator,name=iPhone 18", platform: "iOS Simulator", kind: .simulator)
        #expect(!ShellAppModel.canProfile(sim))
        w.destination = sim
        // Product ▸ Profile Without Building (⌃⌘I) from the menu bar.
        #expect(app.menuCoverageState("profileProduct:", tag: 0)?.enabled == true)
        #expect(app.performMenuCoverage("profileWithoutBuilding:", tag: 0))
        #expect(app.notice == ShellNotice(GaugeTexts.unavailableTitle, GaugeProfiling.unavailable))
        #expect(!app.gauge.wantsWindow)
    }
}
