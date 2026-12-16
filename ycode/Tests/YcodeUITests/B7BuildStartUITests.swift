import AppKit
import Foundation
import Testing
import YcodeBuild
import YcodeXcodebuild
@testable import YcodeIDECore
import YcodeProject
@testable import YcodeUI

/// P-209 (`workflows-observed.md` §7): the toolbar's first change after
/// ⌘B, ⌘R and ⌘U comes at once (the reference: 46–60 ms, 57 ms and
/// 100–347 ms). The engine here does the synchronous work a real start
/// does on a project (the swift-build support check parses the project)
/// and takes 1.5 s to find the executable, as xcodebuild's settings do;
/// no build tool is launched.
@MainActor
@Suite(.serialized) struct B7BuildStartUITests {
    /// A start that parses the project, and a build that never finishes
    /// on its own (stopped by the test).
    struct ProbeEngine: BuildEngine {
        var name: String { "probe" }
        func start(_ request: BuildRequest) -> BuildOperation {
            _ = XcodePIFSource.supports(request)
            Thread.sleep(forTimeInterval: 0.4)   // the rest of a real start's synchronous work, at worst
            let (stream, c) = AsyncStream<BuildEvent>.makeStream()
            return BuildOperation(events: stream, cancel: {
                c.yield(.finished(BuildResult(status: .cancelled, exitCode: -1, issues: [])))
                c.finish()
            })
        }
        func executablePath(for request: BuildRequest) -> String? {
            Thread.sleep(forTimeInterval: 1.5)
            return nil
        }
    }

    func window() async throws -> (WorkspaceWindowController, URL) {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("b7-buildstart-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var o = ProjectOptions()
        o.productName = "Start"
        o.organizationIdentifier = "org.ycode.tests"
        o.setStorage(.none)
        let url = try ProjectTemplate.app.create(platform: "macOS", options: o, in: dir)
        let session = WorkspaceSession(model: try WorkspaceModel(url: url))
        session.engine = FallbackEngine(primary: ProbeEngine(), fallback: ProbeEngine(), supports: XcodePIFSource.supports)
        session.testRunner.xcodebuild = ["/usr/bin/false"]
        let wc = WorkspaceWindowController(session: session, loadDestinations: false, startLanguageService: false,
                                           openFirstFile: false, userStateURL: nil)
        wc.applyDefaultLayout()
        wc.window?.setFrame(NSRect(x: -6000, y: -6000, width: 1400, height: 880), display: true)
        try? await Task.sleep(nanoseconds: 300_000_000)
        return (wc, dir)
    }

    /// Milliseconds from the command until the main actor, free again,
    /// finds the toolbar's activity busy (the frame that draws it). The
    /// main actor's own work in between delays the check, as it delays
    /// drawing.
    func firstChange(_ wc: WorkspaceWindowController, _ command: () -> Void) async -> Double {
        let t0 = Date()
        command()
        while !wc.activityView.isBusy, Date().timeIntervalSince(t0) < 5 {
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        return Date().timeIntervalSince(t0) * 1000
    }

    func finish(_ wc: WorkspaceWindowController, _ dir: URL) async {
        wc.stopProduct(nil)
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        wc.close()
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func buildRunAndTestShowAtOnce() async throws {
        var ms: [String: Double] = [:]
        // "build0": a build in the first window of the process (one-time
        // costs land there; reported, not judged).
        for (name, command) in [("build0", "buildProduct"), ("build", "buildProduct"), ("run", "runProduct"), ("test", "testProduct")] {
            let (wc, dir) = try await window()
            ms[name] = await firstChange(wc) {
                switch command {
                case "buildProduct": wc.buildProduct(nil)
                case "runProduct": wc.runProduct(nil)
                default: wc.testProduct(nil)
                }
            }
            await finish(wc, dir)
        }
        print("B7BuildStart first change ms: build0=\(Int(ms["build0"]!)) build=\(Int(ms["build"]!)) run=\(Int(ms["run"]!)) test=\(Int(ms["test"]!))")
        #expect(ms["build"]! < BuildStartTiming.buildBudgetMs)
        #expect(ms["run"]! < BuildStartTiming.runBudgetMs)
        #expect(ms["test"]! < BuildStartTiming.testBudgetMs)
    }
}
