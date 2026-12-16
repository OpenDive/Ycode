#if os(macOS)
import AppKit
import Foundation
import Testing
import YcodeBuild
import YcodeLanguage
@testable import YcodeIDECore
import YcodeProject
@testable import YcodeUI

/// B7-F14-TESTS in the macOS IDE (offscreen windows only): target
/// membership survives a drag in the Project navigator (bug 4), no stale
/// issues after a reload from disk (bug 5), and the test report's
/// Insights card (bug 3).
@MainActor
@Suite(.serialized) struct B7F14TestsUITests {
    /// A macOS App with XCTest unit tests from the New Project generator
    /// (synchronized folders `Drag` and `DragTests`), plus `Drag/Model.swift`.
    struct Sample {
        let dir: URL
        let xcodeproj: URL
        var root: URL { xcodeproj.deletingLastPathComponent() }

        init() throws {
            dir = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
                .appendingPathComponent("ycode-b7f14-ui-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let d = try #require(ProjectTemplates.find("macos.app"))
            let form = d.makeForm([TemplateOptionID.productName: "Drag", TemplateOptionID.organizationIdentifier: "org.ycode.tests",
                                   TemplateOptionID.testingSystem: "XCTest"])
            xcodeproj = try ProjectGenerator.create(d, form, in: dir)
            try "struct Model {}\n".write(to: root.appendingPathComponent("Drag/Model.swift"), atomically: true, encoding: .utf8)
        }

        func remove() { try? FileManager.default.removeItem(at: dir) }
        func path(_ rel: String) -> String { root.appendingPathComponent(rel).path }
    }

    func rows(_ wc: WorkspaceWindowController) -> [OutlineItem] {
        var out: [OutlineItem] = []
        func walk(_ items: [OutlineItem]) { for i in items { out.append(i); walk(i.children) } }
        walk(wc.navigator.rows(0))
        return out
    }

    // MARK: Bug 4

    /// A drag of a file from the app's folder onto the unit tests' folder:
    /// the File inspector's Target Membership (the project as saved) still
    /// has the app, and only the app.
    @Test func dragIntoTheTestsFolderKeepsTheAppMembership() throws {
        let s = try Sample()
        defer { s.remove() }
        let wc = try WindowChromeR32Tests().window(s.xcodeproj)
        wc.navigator.select(0)
        let all = rows(wc)
        let model = try #require(all.first { $0.nodePath.map { URL(fileURLWithPath: $0).standardizedFileURL.path } == s.path("Drag/Model.swift") },
                                 "\(all.compactMap(\.nodePath))")
        let tests = try #require(all.first { $0.objectID != nil && $0.nodePath.map { URL(fileURLWithPath: $0).lastPathComponent } == "DragTests" }
            ?? all.first { $0.title == "DragTests" && $0.objectID != nil })
        #expect(wc.moveNavigatorRows([model], to: tests, at: nil) != nil)
        let moved = s.path("DragTests/Model.swift")
        #expect(FileManager.default.fileExists(atPath: moved))
        let saved = try PBXProj(contentsOf: s.xcodeproj)
        let members = saved.targetMemberships(ofFile: moved, projectDirectory: s.root).filter(\.isMember).map(\.name)
        #expect(members == ["Drag"], "\(members)")
    }

    // MARK: Bug 5

    /// An error marked in the editor, then the file reverted on disk: no
    /// band remains and the Issue navigator has no row for it.
    @Test func noBandRemainsAfterARevertOnDisk() throws {
        let s = try Sample()
        defer { s.remove() }
        let wc = try WindowChromeR32Tests().window(s.xcodeproj)
        let file = s.path("Drag/Model.swift")
        wc.open(path: file, line: nil)
        let e = wc.editor
        try "struct Model {}\noops()\n".write(toFile: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: file)
        #expect(e.followDiskIfUnedited())
        // The build reports the error on the new line.
        wc.session.issues = [Diagnostic(severity: .error, message: "Cannot find 'oops' in scope", location: .init(file: file, line: 2, column: 1))]
        wc.session.notify(.issues)
        #expect(e.issueAnnotationLines == [2])
        // Reverted on disk.
        try "struct Model {}\n".write(toFile: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: file)
        #expect(e.followDiskIfUnedited())
        wc.session.notify(.issues)
        #expect(e.issueAnnotationLines.isEmpty)
        #expect(wc.navigator.rows(4).isEmpty, "\(wc.navigator.rows(4).map(\.title))")
        #expect(!wc.session.displayedIssues.contains { $0.location.map { IssueMerge.canonicalPath($0.file) } == IssueMerge.canonicalPath(file) })
    }

    // MARK: Bug 3

    /// Insights: "Ran for …" in the header, the results in a card, a
    /// 72-point ring, and the host Mac named once.
    @Test func insightsCardRingAndDestination() throws {
        let saved = TestReportModel.hostName
        TestReportModel.hostName = "MacBook Pro macOS 27.2"
        defer { TestReportModel.hostName = saved }
        var r = BuildReport(title: "Test Demo", date: Date(), succeeded: false, log: [], errorCount: 1, warningCount: 0)
        r.context.scheme = "Demo"
        r.context.destination = "My Mac"
        r.context.sdk = "macOS 27.2"
        r.context.duration = 3.4
        r.context.tests = [TestOutcome(suite: "DemoTests", name: "testA", status: .passed),
                           TestOutcome(suite: "DemoTests", name: "testB", status: .failed)]
        let v = TestReportView(report: r, page: .summary)
        v.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        // In a window that is never shown, so the page draws as on screen.
        let w = NSWindow(contentRect: v.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = v
        v.layoutSubtreeIfNeeded()
        #expect(v.lines.contains("Ran for 3.4 seconds"))
        #expect(!v.lines.contains { $0.hasPrefix("Started ") })
        let card = try #require(v.resultsCard)
        let ring = try #require(v.ringView)
        #expect(ring.isDescendant(of: card))
        #expect(ring.frame.width == 72 && ring.frame.height == 72)
        #expect(v.lines.filter { $0.contains("MacBook Pro") } == ["MacBook Pro macOS 27.2"], "\(v.lines)")
        // The page as drawn (docs/beta7/b7-f14-tests.md).
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build-ide/b7f14-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        w.appearance = NSAppearance(named: .aqua)
        let frame = w.contentView?.superview ?? v
        frame.layoutSubtreeIfNeeded()
        if let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("mac-insights.png"))
        }
    }
}
#endif

#if os(macOS)
/// Bug 1 with a live sourcekit-lsp and Ycode's build server: a heavy
/// integration suite (one at a time; YCODE_BSP and YCODE_DERIVED_DATA are
/// process-wide while it runs).
@MainActor
@Suite(.serialized, .heavyIntegration, .timeLimit(.minutes(5))) struct B7F14LanguageWindowTests {
    /// The window as the IDE opens it (scheme, My Mac, sourcekit-lsp and
    /// Ycode's build server), the app's view and the unit test open: the
    /// test file has no "No such module 'XCTest'" (no error at all).
    @Test func unitTestFileHasNoModuleErrorInTheWindow() async throws {
        guard SourceKitLSP.locate() != nil else { return }
        let products = Bundle(for: B7F14BundleMarker.self).bundleURL.deletingLastPathComponent()
        guard FileManager.default.isExecutableFile(atPath: products.appendingPathComponent("ycode-bsp").path)
                || FileManager.default.isExecutableFile(atPath: products.deletingLastPathComponent().appendingPathComponent("ycode-bsp").path) else { return }
        let bsp = [products.appendingPathComponent("ycode-bsp").path, products.deletingLastPathComponent().appendingPathComponent("ycode-bsp").path]
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? ""
        let s = try B7F14TestsUITests.Sample()
        defer { s.remove() }
        setenv("YCODE_BSP", bsp, 1)
        setenv("YCODE_DERIVED_DATA", s.dir.appendingPathComponent("DD").path, 1)
        defer { for v in ["YCODE_BSP", "YCODE_DERIVED_DATA"] { unsetenv(v) } }
        let tests = s.path("DragTests/DragTests.swift")
        try "import XCTest\n@testable import Drag\n\nfinal class DragTests: XCTestCase {\n    func testAdds() {\n        XCTAssertEqual(1 + 1, 2)\n    }\n}\n"
            .write(toFile: tests, atomically: true, encoding: .utf8)
        let session = WorkspaceSession(model: try WorkspaceModel(url: s.xcodeproj))
        session.scheme = "Drag"
        session.destination = .myMac
        let wc = WorkspaceWindowController(session: session, loadDestinations: false, startLanguageService: false, openFirstFile: false)
        wc.applyDefaultLayout()
        wc.open(path: s.path("Drag/ContentView.swift"), line: nil)
        wc.open(path: tests, line: nil)
        await wc.connectLanguageService(transport: nil)
        guard let language = session.language else {
            wc.window?.close()
            Issue.record("no language service")
            return
        }
        let path = URL(fileURLWithPath: tests).standardizedFileURL.path
        func errors() -> [String] {
            session.displayedIssues.filter { $0.severity == .error && ($0.location?.file).map { URL(fileURLWithPath: $0).standardizedFileURL.path } == path }.map(\.message)
        }
        // Settled: diagnostics for the file, the server idle, two seconds on.
        let end = Date().addingTimeInterval(240)
        var quietSince: Date?
        while Date() < end {
            try? await Task.sleep(for: .milliseconds(250))
            let idle = language.liveDiagnostics[path] != nil && !session.isIndexing
            quietSince = idle ? (quietSince ?? Date()) : nil
            if let q = quietSince, Date().timeIntervalSince(q) > 2, errors().isEmpty { break }
        }
        #expect(errors().isEmpty, "\(errors()) live: \((language.liveDiagnostics[path] ?? []).map(\.message))")
        #expect(wc.editor.issueAnnotationLines.isEmpty || wc.editor.fileURL?.standardizedFileURL.path != path)
        // Stopped before the test returns, as the other live-server tests
        // do: a server stopped later, with the window still open, was
        // written to after it had gone (the run ended on SIGPIPE).
        wc.window?.close()
        await language.stop()
    }
}

/// Finds the test bundle (and `ycode-bsp` beside it).
final class B7F14BundleMarker {}
#endif
