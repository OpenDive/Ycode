import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeUI

/// The structure header asked TextKit for a character index from inside
/// TextKit's own viewport layout (a scroll there posts the clip view's
/// bounds change), which laid the viewport out again inside the first pass
/// and crashed (SIGSEGV in `objc_msgSend`, docs/beta7/b7-fix-runner.md).
@Suite(.serialized) @MainActor struct B7FixRunnerUITests {
    static let source: String = {
        var s = "import Foundation\n\nstruct Ledger {\n"
        for i in 0..<40 {
            s += "    func entry\(i)(value: Int, other: Int) -> Int {\n"
            s += String(repeating: "        let v = value + other + \(i) // a longer line so that a narrower view wraps it onto a second row\n", count: 6)
            s += "        return v\n    }\n\n"
        }
        return s + "}\n"
    }()

    func window() throws -> (WorkspaceWindowController, URL) {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-b7-runner-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sources/App"), withIntermediateDirectories: true)
        try "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"App\", targets: [.executableTarget(name: \"App\")])\n"
            .write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try Self.source.write(to: dir.appendingPathComponent("Sources/App/main.swift"), atomically: true, encoding: .utf8)
        _ = NSApplication.shared
        let wc = WorkspaceWindowController(session: WorkspaceSession(model: try WorkspaceModel(url: dir)), loadDestinations: false,
                                           startLanguageService: false, openFirstFile: false, userStateURL: nil)
        wc.window?.setContentSize(NSSize(width: 1400, height: 880))
        wc.showWindow(nil)
        wc.applyDefaultLayout()
        wc.open(path: dir.appendingPathComponent("Sources/App/main.swift").path, line: nil)
        wc.window?.contentView?.layoutSubtreeIfNeeded()
        pump()
        return (wc, dir)
    }

    func pump(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    /// The crash's shape: TextKit lays out the viewport and, inside that
    /// pass, scrolls (to the selection); the clip view's bounds change
    /// reaches the editor's observer at once. Here the pass is marked as
    /// TextKit's `textViewportLayoutControllerWillLayout` marks it, and the
    /// scroll is a real one through the real observer. Before the fix the
    /// structure header asked for a character index from in there, which
    /// started a second viewport layout inside the first.
    @Test func aScrollInsideTheViewportLayoutStartsNoSecondLayout() throws {
        let (wc, dir) = try window()
        defer { wc.close(); try? FileManager.default.removeItem(at: dir) }
        let e = wc.editor
        let tv = e.textView
        #expect(Preferences.shared.showCodeStructureHeaders)
        let clip = e.scrollView.contentView
        let nestedBefore = tv.rowsState.nestedViewportLayouts
        tv.rowsState.viewportLayouts += 1
        for y in stride(from: 400.0, through: 3000.0, by: 400.0) {
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: CGFloat(y)))
            e.scrollView.reflectScrolledClipView(clip)
        }
        tv.rowsState.viewportLayouts -= 1
        #expect(tv.rowsState.nestedViewportLayouts == nestedBefore, "the header laid the viewport out inside TextKit's layout")
        #expect(e.displayState.headerAfterLayout, "the header waits for the layout's end")
        pump()
        #expect(!e.displayState.headerAfterLayout)
        #expect(!e.structureHeaderLineNumbers.isEmpty, "the header caught up after the layout")
    }

    /// A motion of the window's layout (the inspector's slide) with jumps to
    /// lines in other scopes between its frames: every pass closes, no
    /// viewport layout starts inside another, the header follows.
    @Test func reWrapsDuringAMotionWithJumpsLeaveNoLayoutOpen() throws {
        let (wc, dir) = try window()
        defer { wc.close(); try? FileManager.default.removeItem(at: dir) }
        let e = wc.editor
        let tv = e.textView
        let ns = tv.string as NSString
        wc.window?.makeFirstResponder(tv)
        let nestedBefore = tv.rowsState.nestedViewportLayouts
        let scrollWidth = e.scrollView.frame.width
        EditorBlurMotion.begin()
        for step in 0..<24 {
            e.scrollView.setFrameSize(NSSize(width: scrollWidth - CGFloat(step % 12 + 1) * 40, height: e.scrollView.frame.height))
            e.scrollView.layoutSubtreeIfNeeded()
            let caret = ns.range(of: "+ \((step * 7) % 40) //").location
            tv.setSelectedRange(NSRange(location: caret, length: 0))
            tv.scrollRangeToVisible(NSRange(location: caret, length: 0))
            #expect(!tv.isLayingOutText, "a layout pass left open at step \(step)")
        }
        EditorBlurMotion.end()
        pump(0.2)
        #expect(tv.rowsState.nestedViewportLayouts == nestedBefore)
        #expect(!e.displayState.headerAfterLayout)
    }

    /// While the text view lays out (a re-wrap), the header waits: the
    /// update runs once, on the next turn of the main queue.
    @Test func aHeaderUpdateInsideALayoutWaitsForItsEnd() throws {
        let (wc, dir) = try window()
        defer { wc.close(); try? FileManager.default.removeItem(at: dir) }
        let e = wc.editor
        let tv = e.textView
        let clip = e.scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: 2000))
        e.scrollView.reflectScrolledClipView(clip)
        e.updateStructureHeader()
        let shown = e.structureHeaderLineNumbers
        #expect(!shown.isEmpty)
        // Inside a re-wrap, scrolled back near the top: the header is not touched yet.
        tv.rowsState.isRewrapping = true
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: 0))
        e.scrollView.reflectScrolledClipView(clip)
        e.updateStructureHeader()
        e.updateStructureHeader()
        #expect(e.structureHeaderLineNumbers == shown)
        #expect(e.displayState.headerAfterLayout)
        tv.rowsState.isRewrapping = false
        pump()
        #expect(!e.displayState.headerAfterLayout)
        // It ran once the layout was over, with what an update now shows.
        let deferred = e.structureHeaderLineNumbers
        #expect(deferred != shown, "\(deferred)")
        e.updateStructureHeader()
        #expect(e.structureHeaderLineNumbers == deferred)
    }
}
