import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeIDECore
import YcodeProject
import YcodeWorkspace
@testable import YcodeUI

private let ycodeDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// The second scheme fix round (B7-F15-SCHEME, 1–5) on macOS, offscreen,
/// on a project shaped like the recheck's sample: no window reaches a
/// display.
@MainActor
@Suite(.serialized) struct B7F15SchemeUITests {
    static let shots = ycodeDir.appendingPathComponent(".build-ide/b7-f15-scheme-shots")

    /// A macOS app "Parity" with unit tests "ParityTests" (no
    /// `TestTargetID`), a framework "ParityKit" and an iOS app
    /// "ParityPhone"; only the shared `Parity.xcscheme` (builds the app,
    /// tests the unit tests); the user's `xcschememanagement.plist` names
    /// the three schemes, shared, with order hints 0, 1, 2.
    func project(_ name: String) throws -> URL {
        let dir = ycodeDir.appendingPathComponent(".build-ide/b7-f15-scheme-\(name)")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var made: String?
        let status = NewProjectCLI.run(["--template", "macos.app", "--name", "Parity", "--org", "org.ycode.tests",
                                        "--option", "testingSystem=XCTest", dir.path], out: { made = $0 }, err: { _ in })
        let url = URL(fileURLWithPath: try #require(status == 0 ? made : nil))
        var proj = try PBXProj(contentsOf: url)
        // The sample has no UI tests target.
        if let ui = proj.targets.first(where: { $0.string("name") == "ParityUITests" }) { proj.removeTarget(ui.id) }
        proj.addTarget(.init(name: "ParityKit", productType: "com.apple.product-type.framework", productPath: "ParityKit.framework",
                             productFileType: "wrapper.framework", settings: [("SDKROOT", "macosx")], phases: ["PBXSourcesBuildPhase"]))
        proj.addTarget(.init(name: "ParityPhone", productType: "com.apple.product-type.application", productPath: "ParityPhone.app",
                             productFileType: "wrapper.application", settings: [("SDKROOT", "iphoneos")], phases: ["PBXSourcesBuildPhase"]))
        let text = proj.serialized(projectName: "Parity")
            .replacingOccurrences(of: #"TestTargetID = [0-9A-F]{24};"#, with: "", options: .regularExpression)
        try text.write(to: url.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)
        let p = try PBXProj(contentsOf: url)
        let app = try #require(p.targets.first { $0.string("name") == "Parity" })
        let tests = try #require(p.targets.first { $0.string("name") == "ParityTests" })
        let c = url.lastPathComponent
        var s = Scheme.autocreated(for: SchemeAutocreation.reference(app, in: p, containerName: c), isTestBundle: false, isRunnable: true,
                                   hostedTests: [SchemeAutocreation.reference(tests, in: p, containerName: c)], autocreateTestPlan: false)
        s.name = "Parity"
        s.isShared = true
        s.url = Scheme.fileURL(container: url, name: "Parity", shared: true)
        try s.save()
        let plist = SchemeManagementFile.url(container: url)
        for (i, n) in ["Parity", "ParityKit", "ParityPhone"].enumerated() { try SchemeManagementFile.write(plist, name: n, shared: true, order: i) }
        return url
    }

    func window(_ proj: URL) throws -> WorkspaceWindowController {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        _ = NSApplication.shared
        return WorkspaceWindowController(session: WorkspaceSession(model: try WorkspaceModel(url: proj)), loadDestinations: false,
                                         startLanguageService: false, openFirstFile: false, userStateURL: nil)
    }

    func editor(_ wc: WorkspaceWindowController, _ name: String) throws -> SchemeEditorController {
        let s = try #require(wc.session.model.schemeForEditing(named: name))
        let e = wc.configuredSchemeEditor(s)
        _ = e.view
        return e
    }

    func host(_ e: NSViewController) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: e.view.frame.size), styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = e.view
        e.view.layoutSubtreeIfNeeded()
        return w
    }

    func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }

    func schemeFiles(_ url: URL) -> [String] {
        let files = FileManager.default.enumerator(atPath: url.path)?.compactMap { $0 as? String } ?? []
        return files.filter { $0.hasSuffix(".xcscheme") }.sorted()
    }

    func shot(_ view: NSView, _ name: String, dark: Bool = true) {
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? FileManager.default.createDirectory(at: Self.shots, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: Self.shots.appendingPathComponent(name))
    }

    /// Types into the field in editing, as the keyboard would.
    func type(_ text: String, in w: NSWindow) throws {
        let editor = try #require(w.firstResponder as? NSTextView, "no field in editing")
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    // MARK: 1. Automatic schemes

    @Test func automaticSchemesAreListedSharedInOrderAndWrittenOnlyWhenEdited() throws {
        let proj = try project("auto")
        let wc = try window(proj)
        // The toolbar's scheme menu and Manage Schemes list all three.
        #expect(wc.schemePopUp.itemTitles == ["Parity", "ParityKit", "ParityPhone"])
        let m = wc.manageSchemesController()
        _ = host(m)
        #expect(m.model.rows.map(\.name) == ["Parity", "ParityKit", "ParityPhone"])
        let shared = m.table.column(withIdentifier: .init("shared"))
        for i in 0..<3 { #expect((m.table.view(atColumn: shared, row: i, makeIfNecessary: true) as? NSButton)?.state == .on) }
        // Autocreate schemes: on, Autocreate Schemes Now off.
        #expect(m.autocreateCheck.title == "Autocreate schemes" && m.autocreateCheck.state == .on && !m.autocreateNowButton.isEnabled)
        shot(m.view, "manage-schemes-auto.png")
        #expect(schemeFiles(proj) == ["xcshareddata/xcschemes/Parity.xcscheme"])
        // Editing ParityKit writes it alone, shared; the list stays.
        let parity = try Data(contentsOf: proj.appendingPathComponent("xcshareddata/xcschemes/Parity.xcscheme"))
        let e = try editor(wc, "ParityKit")
        #expect(e.sharedCheck.state == .on)
        let w = host(e)
        e.select(action: 1, tab: 1)
        e.arguments.addButton.performClick(nil)
        try type("-verbose", in: w)
        e.closeSheet()
        #expect(schemeFiles(proj) == ["xcshareddata/xcschemes/Parity.xcscheme", "xcshareddata/xcschemes/ParityKit.xcscheme"])
        #expect(try Data(contentsOf: proj.appendingPathComponent("xcshareddata/xcschemes/Parity.xcscheme")) == parity)
        #expect(wc.schemePopUp.itemTitles == ["Parity", "ParityKit", "ParityPhone"])
    }

    @Test func autocreateOffDropsTheAutomaticSchemesFromTheMenu() throws {
        let proj = try project("auto-off")
        let wc = try window(proj)
        let m = wc.manageSchemesController()
        _ = host(m)
        m.autocreateCheck.performClick(nil)
        #expect(m.model.rows.map(\.name) == ["Parity"] && m.autocreateNowButton.isEnabled)
        m.closeSheet()
        #expect(wc.schemePopUp.itemTitles == ["Parity"])
        // Kept per workspace: a new window reads it.
        let again = try window(proj)
        #expect(again.schemePopUp.itemTitles == ["Parity"])
        let m2 = again.manageSchemesController()
        _ = m2.view
        #expect(m2.autocreateCheck.state == .off)
        #expect(schemeFiles(proj) == ["xcshareddata/xcschemes/Parity.xcscheme"])
    }

    // MARK: 2. Editing a shared scheme keeps it shared

    @Test func addingAnArgumentToTheSharedSchemeWritesItBackShared() throws {
        let proj = try project("shared")
        try checkSharedArgument(proj)
    }

    func checkSharedArgument(_ proj: URL) throws {
        let wc = try window(proj)
        wc.session.scheme = "Parity"
        let e = try #require(wc.editScheme(nil))
        let w = host(e)
        #expect(e.sharedCheck.state == .on)
        e.select(action: 1, tab: 1)
        e.arguments.addButton.performClick(nil)
        try type("-verbose", in: w)
        e.closeSheet()
        let shared = Scheme.fileURL(container: proj, name: "Parity", shared: true)
        #expect(try String(contentsOf: shared, encoding: .utf8).contains("argument = \"-verbose\""))
        #expect(!FileManager.default.fileExists(atPath: Scheme.fileURL(container: proj, name: "Parity", shared: false).path))
        #expect(!schemeFiles(proj).contains { $0.hasPrefix("xcuserdata/") })
        let again = try #require(wc.editScheme(nil))
        _ = host(again)
        #expect(again.sharedCheck.state == .on)
        #expect(again.scheme.launchArguments.map(\.value) == ["-verbose"])
        let m = wc.manageSchemesController()
        #expect(m.model.rows.first { $0.name == "Parity" }?.isShared == true)
    }

    /// The recheck's own sample (a copy), when `YCODE_F15_SAMPLE` names it:
    /// the same flow as above.
    @Test func theRechecksSampleKeepsParityShared() throws {
        guard let path = ProcessInfo.processInfo.environment["YCODE_F15_SAMPLE"] else { return }
        let dir = ycodeDir.appendingPathComponent(".build-ide/b7-f15-scheme-sample")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: dir)
        let proj = dir.appendingPathComponent("Parity.xcodeproj")
        #expect(try window(proj).schemePopUp.itemTitles == ["Parity", "ParityKit", "ParityPhone"])
        try checkSharedArgument(proj)
    }

    // MARK: 3. An empty new argument is removed

    @Test func plusThenEscapeLeavesNoEmptyArgument() throws {
        let proj = try project("escape")
        let file = Scheme.fileURL(container: proj, name: "Parity", shared: true)
        let bytes = try Data(contentsOf: file)
        let wc = try window(proj)
        let e = try editor(wc, "Parity")
        let w = host(e)
        e.select(action: 1, tab: 1)
        for list in [e.arguments, e.environment] {
            list.addButton.performClick(nil)
            #expect(list.rows.count == 1 && list.editingField != nil)
            #expect(e.escapePressed())
            #expect(list.rows.isEmpty && list.editingField == nil)
        }
        // Typed, then Escape: the typed text goes, and the empty row too.
        e.arguments.addButton.performClick(nil)
        try type("-x", in: w)
        #expect(e.escapePressed())
        #expect(e.arguments.rows.isEmpty)
        #expect(e.scheme.launchArguments.isEmpty && e.scheme.launchEnvironment.isEmpty)
        e.closeSheet()
        #expect(try Data(contentsOf: file) == bytes)
    }

    // MARK: 4. Accessibility labels

    @Test func plusAndMinusHaveAccessibilityLabels() throws {
        let wc = try window(try project("ax"))
        let e = try editor(wc, "Parity")
        _ = host(e)
        e.select(action: 1, tab: 1)
        #expect(e.arguments.addButton.accessibilityLabel() == "Add argument")
        #expect(e.arguments.removeButton.accessibilityLabel() == "Remove argument")
        #expect(e.environment.addButton.accessibilityLabel() == "Add environment variable")
        #expect(e.environment.removeButton.accessibilityLabel() == "Remove environment variable")
    }

    // MARK: 5. Test ▸ Info's columns fit

    @Test func testInfoColumnsFitTheSheet() throws {
        let wc = try window(try project("test-info"))
        let e = try editor(wc, "Parity")
        _ = host(e)
        e.select(action: 2, tab: 0)
        e.view.layoutSubtreeIfNeeded()
        let t = try #require(e.testablesTable)
        t.layoutSubtreeIfNeeded()
        #expect(t.table.tableColumns.map(\.title) == ["Included", "Test Preview"])
        let visible = try #require(t.table.enclosingScrollView).contentView.bounds
        let included = t.table.rect(ofColumn: 0)
        let name = t.table.rect(ofColumn: 1)
        #expect(t.table.tableColumns[0].width == 78)
        // The name column takes the slack and nothing is clipped.
        #expect(included.width + name.width >= visible.width - 1)
        #expect(name.width > 400)
        #expect(name.maxX <= visible.maxX + 0.5)
        let cell = try #require(t.table.view(atColumn: 1, row: 0, makeIfNecessary: true))
        cell.layoutSubtreeIfNeeded()
        let title = try #require(all(cell).compactMap { $0 as? NSTextField }.first { $0.stringValue == "ParityTests" })
        #expect(title.frame.width >= title.intrinsicContentSize.width - 0.5, "the test target's name is cut")
        let options = try #require(all(cell).compactMap { $0 as? NSPopUpButton }.first)
        let frame = options.convert(options.bounds, to: t.table)
        #expect(frame.maxX <= name.maxX + 0.5 && frame.minX >= name.minX, "Options… is outside its column")
        shot(e.view, "test-info.png")
    }
}
