import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeUI

private let ycodeDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// B7-CARRY on the macOS IDE (`docs/beta7/b7-carry.md`): View ▸ Show / Hide
/// Toolbar titled from the window's own toolbar (both IDEs read
/// `MenuContext.toolbarShown`), the title band left with the toolbar hidden
/// (the Linux band's height, `WorkspaceChrome.titleBarHeightWithoutToolbar`),
/// and ⌃6's filter field, shown only once something is typed. Windows stay
/// off every display (the offscreen guard); menus are built, never shown.
/// With `YCODE_B7_SHOTS=<dir>` the tests save pictures.
@MainActor
@Suite(.serialized) struct B7CarryUITests {
    nonisolated static let shots = ProcessInfo.processInfo.environment["YCODE_B7_SHOTS"]

    func withWindow(_ body: @MainActor (WorkspaceWindowController, URL) throws -> Void) throws {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        let t = TestDefaults("b7-carry")
        let dir = ycodeDir.appendingPathComponent(".build-ide/b7-carry/\(UUID().uuidString)")
        let p = Preferences(defaults: t.defaults, themesDirectory: dir.appendingPathComponent("Themes"))
        let old = Preferences.shared
        Preferences.shared = p
        defer {
            Preferences.shared = old
            t.remove()
            try? FileManager.default.removeItem(at: dir)
        }
        let src = dir.appendingPathComponent("Pkg/Sources/Demo")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"Demo\", targets: [.executableTarget(name: \"Demo\")])\n"
            .write(to: dir.appendingPathComponent("Pkg/Package.swift"), atomically: true, encoding: .utf8)
        try "// MARK: - Model\nstruct Shapes {\n    var area = 0\n    func insert(_ s: Int) {\n        print(s)\n    }\n    func totalArea(of all: [Int]) -> Int { 0 }\n}\n"
            .write(to: src.appendingPathComponent("Shapes.swift"), atomically: true, encoding: .utf8)
        _ = NSApplication.shared
        let wc = WorkspaceWindowController(session: WorkspaceSession(model: try WorkspaceModel(url: dir.appendingPathComponent("Pkg"))),
                                           loadDestinations: false, startLanguageService: false, openFirstFile: false)
        wc.window?.appearance = NSAppearance(named: .darkAqua)
        wc.window?.setFrame(NSRect(x: -9000, y: -9000, width: 1400, height: 880), display: false)
        wc.applyDefaultLayout()
        defer { wc.window?.close() }
        try body(wc, src)
    }

    func save(_ v: NSView, _ name: String) {
        guard let dir = Self.shots, let rep = CouncilRound10ChromeUITests.bitmap(v, scale: 2, dark: true) else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }

    static func find(_ action: String, in menu: NSMenu?) -> (item: NSMenuItem, menu: NSMenu)? {
        for i in menu?.items ?? [] {
            if i.action.map(NSStringFromSelector) == action, let m = menu { return (i, m) }
            if let f = find(action, in: i.submenu) { return f }
        }
        return nil
    }

    // MARK: 3. View ▸ Show / Hide Toolbar

    /// The title follows the window's own toolbar, whichever window AppKit
    /// would validate against (B6 full runs left "Show Toolbar" on a window
    /// whose toolbar showed); hiding it leaves the title-bar band.
    @Test func toolbarTitleFollowsTheWindowAndTheBandIsLeft() throws {
        try withWindow { wc, src in
            wc.open(path: src.appendingPathComponent("Shapes.swift").path, line: nil)
            let win = try #require(wc.window)
            let bar = MainMenu.make()
            let found = try #require(Self.find("toggleToolbarShown:", in: bar))
            win.toolbar?.isVisible = true
            MenuBarDelegate.shared.update(found.menu, controller: wc)
            #expect(found.item.title == "Hide Toolbar" && wc.menuContext.toolbarShown)
            let withToolbar = win.frame.height - win.contentLayoutRect.height
            save(try #require(win.contentView?.superview), "b7carry-mac-toolbar-shown.png")
            win.toolbar?.isVisible = false
            win.layoutIfNeeded()
            MenuBarDelegate.shared.update(found.menu, controller: wc)
            #expect(found.item.title == "Show Toolbar" && !wc.menuContext.toolbarShown)
            // The band the hidden toolbar leaves (the Linux band's height).
            let band = win.frame.height - win.contentLayoutRect.height
            print("B7CARRY title band without toolbar \(band) pt, with toolbar \(withToolbar) pt")
            #expect(abs(Double(band) - WorkspaceChrome.titleBarHeightWithoutToolbar) < 0.5,
                    "measured \(band), WorkspaceChrome.titleBarHeightWithoutToolbar \(WorkspaceChrome.titleBarHeightWithoutToolbar)")
            save(try #require(win.contentView?.superview), "b7carry-mac-toolbar-hidden.png")
            win.toolbar?.isVisible = true
        }
    }

    // MARK: 4. ⌃6's filter field

    /// The field's row is zero points high (its separator hidden) until
    /// something is typed; typing shows it and narrows the rows; clearing
    /// the text hides it again (`editor-depth-observed.md` §7).
    @Test func documentItemsFilterFieldShowsOnceSomethingIsTyped() throws {
        try withWindow { wc, src in
            wc.open(path: src.appendingPathComponent("Shapes.swift").path, line: 5)
            JumpBarMenuTesting.suppressPopUp = true
            defer { JumpBarMenuTesting.suppressPopUp = false }
            #expect(NSApp.sendAction(#selector(WorkspaceWindowController.showDocumentItemsMenu(_:)), to: wc, from: nil))
            let m = try #require(wc.documentItemsFilterMenu)
            #expect(!m.isFieldRowShown && m.fieldRow.frame.height == 0 && m.menu.items[1].isHidden)
            #expect(m.shownTitles.count == 5)
            m.field.stringValue = "total"
            m.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: m.field))
            #expect(m.isFieldRowShown && m.fieldRow.frame.height == CGFloat(JumpBarSegmentMenus.filterFieldRowHeight))
            #expect(m.shownTitles == ["Shapes \u{203A} totalArea(of:)"])
            m.field.stringValue = ""
            m.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: m.field))
            #expect(!m.isFieldRowShown && m.shownTitles.count == 5)
        }
    }
}
