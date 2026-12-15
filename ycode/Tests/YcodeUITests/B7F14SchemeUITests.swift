import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
@testable import YcodeIDECore
import YcodeProject
import YcodeWorkspace
@testable import YcodeUI

private let ycodeDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// The beta 7 fix round's scheme items (B7-F14-SCHEME, 1–8) on macOS,
/// offscreen: no window reaches a display.
@MainActor
@Suite(.serialized) struct B7F14SchemeUITests {
    static let shots = ycodeDir.appendingPathComponent(".build-ide/b7-f14-scheme-shots")

    /// A scheme another tool wrote: one line, self-closing tags, single
    /// quotes, a comment, an attribute and an element Ycode does not know.
    /// It builds only the app; its Test action tests the unit tests.
    static func foreignScheme(app: Scheme.BuildableReference, tests: Scheme.BuildableReference) -> String {
        func ref(_ r: Scheme.BuildableReference) -> String {
            "<BuildableReference BuildableIdentifier='primary' BlueprintIdentifier='\(r.blueprintIdentifier)' BuildableName='\(r.buildableName)' "
                + "BlueprintName='\(r.blueprintName)' ReferencedContainer='\(r.referencedContainer)'/>"
        }
        return "<?xml version='1.0' encoding='UTF-8'?><!-- another tool --><Scheme version='1.7' LastUpgradeVersion='2600' toolHint='x'>"
            + "<BuildAction parallelizeBuildables='YES' buildImplicitDependencies='YES'><BuildActionEntries>"
            + "<BuildActionEntry buildForRunning='YES' buildForTesting='YES' buildForProfiling='YES' buildForArchiving='YES' buildForAnalyzing='YES'>"
            + ref(app) + "</BuildActionEntry></BuildActionEntries></BuildAction>"
            + "<TestAction buildConfiguration='Debug'><Testables><TestableReference skipped='NO'>" + ref(tests) + "</TestableReference></Testables></TestAction>"
            + "<LaunchAction buildConfiguration='Debug' launchStyle='0'><BuildableProductRunnable runnableDebuggingMode='0'>" + ref(app)
            + "</BuildableProductRunnable><Extension kind='custom'/></LaunchAction><ArchiveAction buildConfiguration='Release'/></Scheme>\n"
    }

    /// A macOS app with a unit-test target and three schemes: "Parity"
    /// (shared, Ycode's), "ParityTests" (the user's, Ycode's) and "Parity
    /// Tool" (the user's, written by another tool).
    func project(_ name: String) throws -> URL {
        let dir = ycodeDir.appendingPathComponent(".build-ide/b7-f14-scheme-\(name)")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // As `ycode new --template macos.app --option testingSystem=XCTest`.
        var made: String?
        let status = NewProjectCLI.run(["--template", "macos.app", "--name", "Parity", "--org", "org.ycode.tests",
                                        "--option", "testingSystem=XCTest", dir.path], out: { made = $0 }, err: { _ in })
        let url = URL(fileURLWithPath: try #require(status == 0 ? made : nil))
        let model = try WorkspaceModel(url: url)
        let auto = model.autocreatedSchemes()
        var app = try #require(auto.first { $0.name == "Parity" })
        app.url = Scheme.fileURL(container: url, name: "Parity", shared: true)
        try app.save()
        // A hosted test bundle has no scheme of its own in the list
        // (B7-F15-SCHEME); its default scheme is written as the user's.
        let proj = try #require(model.projects[url.path])
        let testsTarget = try #require(proj.targets.first { $0.string("name") == "ParityTests" })
        var tests = try #require(SchemeAutocreation.scheme(for: testsTarget, in: proj, containerName: url.lastPathComponent))
        tests.url = Scheme.fileURL(container: url, name: "ParityTests", shared: false)
        try tests.save()
        let refs = SchemeEditorSpec.buildableTargets(projects: model.projects, container: url)
        let a = try #require(refs.first { $0.blueprintName == "Parity" })
        let t = try #require(refs.first { $0.blueprintName == "ParityTests" })
        let tool = Scheme.fileURL(container: url, name: "Parity Tool", shared: false)
        try Self.foreignScheme(app: a, tests: t).write(to: tool, atomically: true, encoding: .utf8)
        return url
    }

    func window(_ proj: URL) throws -> WorkspaceWindowController {
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        _ = NSApplication.shared
        return WorkspaceWindowController(session: WorkspaceSession(model: try WorkspaceModel(url: proj)), loadDestinations: false,
                                         startLanguageService: false, openFirstFile: false, userStateURL: nil)
    }

    /// Every file of the project bundle and its bytes.
    func snapshot(_ proj: URL) -> [String: Data] {
        var out: [String: Data] = [:]
        guard let files = FileManager.default.enumerator(atPath: proj.path) else { return out }
        for case let rel as String in files {
            var dir: ObjCBool = false
            let u = proj.appendingPathComponent(rel)
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &dir), !dir.boolValue { out[rel] = try? Data(contentsOf: u) }
        }
        return out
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

    // MARK: 1. No rewrite without a change

    @Test func openingEveryPaneAndManageSchemesRewritesNothing() throws {
        let proj = try project("bytes")
        let before = snapshot(proj)
        #expect(before.keys.filter { $0.hasSuffix(".xcscheme") }.count == 3)
        let wc = try window(proj)
        for name in ["Parity", "ParityTests", "Parity Tool"] {
            let e = try editor(wc, name)
            _ = host(e)
            for a in SchemeEditorSpec.actions.indices {
                let tabs = SchemeEditorSpec.tabs(forAction: a)
                for t in tabs.isEmpty ? [0] : Array(tabs.indices) { e.select(action: a, tab: t) }
            }
            e.closeSheet()
        }
        let m = wc.manageSchemesController()
        _ = host(m)
        for i in m.model.rows.indices { m.table.selectRowIndexes([i], byExtendingSelection: false) }
        m.closeSheet()
        #expect(snapshot(proj) == before)
    }

    @Test func aChangeWritesOnlyWhatChanged() throws {
        let proj = try project("one-change")
        let file = Scheme.fileURL(container: proj, name: "Parity Tool", shared: false)
        let text = try String(contentsOf: file, encoding: .utf8)
        let wc = try window(proj)
        let e = try editor(wc, "Parity Tool")
        let w = host(e)
        e.select(action: 0)
        w.contentView?.layoutSubtreeIfNeeded()
        let archive = try #require(all(e.view).first { $0.accessibilityIdentifier() == "BuildAction.Parity.Archiving" } as? NSButton)
        archive.performClick(nil)
        e.closeSheet()
        let after = try String(contentsOf: file, encoding: .utf8)
        let expected = text.replacingOccurrences(of: "buildForArchiving='YES'", with: "buildForArchiving='NO'")
        #expect(after == expected)
    }

    // MARK: 2. Manage Schemes lists every scheme

    @Test func manageSchemesListsEverySchemeWithItsStoredValues() throws {
        let proj = try project("manage")
        // "ParityTests" is hidden in the user's scheme management file.
        try SchemeManagementFile.write(SchemeManagementFile.url(container: proj), name: "ParityTests", shared: false, isShown: false)
        let wc = try window(proj)
        let m = wc.manageSchemesController()
        _ = host(m)
        let rows = m.model.rows
        #expect(Set(rows.map(\.name)) == ["Parity", "ParityTests", "Parity Tool"])
        #expect(rows.first { $0.name == "Parity" }?.isShared == true)
        #expect(rows.first { $0.name == "ParityTests" }?.isShared == false)
        #expect(rows.first { $0.name == "ParityTests" }?.isShown == false)
        #expect(rows.allSatisfy { ManageSchemesModel.containerTitle($0.container) == "Parity project" })
        // The table draws the stored values.
        #expect(m.table.numberOfRows == 3)
        let shared = m.table.column(withIdentifier: .init("shared"))
        let show = m.table.column(withIdentifier: .init("show"))
        for (i, r) in rows.enumerated() {
            #expect((m.table.view(atColumn: shared, row: i, makeIfNecessary: true) as? NSButton)?.state == (r.isShared ? .on : .off))
            #expect((m.table.view(atColumn: show, row: i, makeIfNecessary: true) as? NSButton)?.state == (r.isShown ? .on : .off))
        }
        shot(m.view, "manage-schemes.png")
    }

    // MARK: 3. Reopens on the last section and tab

    @Test func editorReopensWhereTheUserLeftIt() throws {
        let wc = try window(try project("reopen"))
        let e = try editor(wc, "Parity")
        _ = host(e)
        // A click on Test in the list, then on the Options tab.
        let testRow = try #require(e.listRows.firstIndex(of: .action(2)))
        e.actionList.selectRowIndexes([testRow], byExtendingSelection: false)
        e.tabs.selectedSegment = 2
        _ = e.tabs.sendAction(e.tabs.action, to: e.tabs.target)
        #expect(e.selectedAction == 2 && e.selectedRunTab == 2)
        e.closeSheet()
        let again = try #require(wc.editScheme(nil))
        _ = again.view
        #expect(again.selectedAction == 2 && again.selectedRunTab == 2 && again.tabs.selectedSegment == 2)
        // Each workspace keeps its own (the app's preferences).
        let suite = "ycode-b7f14-scheme-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        SchemeEditorMemory.save(action: 3, tab: 1, to: d, workspace: "/a/One.xcodeproj")
        SchemeEditorMemory.save(action: 0, tab: 0, to: d, workspace: "/b/Two.xcodeproj")
        #expect(SchemeEditorMemory.start(defaults: d, workspace: "/a/One.xcodeproj", fallback: (1, 0)) == (3, 1))
        #expect(SchemeEditorMemory.start(defaults: d, workspace: "/b/Two.xcodeproj", fallback: (1, 0)) == (0, 0))
        #expect(SchemeEditorMemory.start(defaults: d, workspace: "/c/New.xcodeproj", fallback: (4, 0)) == SchemeEditorMemory.initial)
    }

    // MARK: 4. Build lists every target, every column in view

    @Test func buildListsEveryTargetWithEveryColumnVisible() throws {
        let wc = try window(try project("build"))
        let e = try editor(wc, "Parity Tool")
        _ = host(e)
        e.select(action: 0)
        e.view.layoutSubtreeIfNeeded()
        let t = try #require(e.buildTargetsTable)
        // The app, and the unit tests its Test action tests.
        #expect(t.titles == ["Parity", "ParityTests"])
        #expect(e.subtitle(forAction: 0) == "2 targets")
        let testBox = try #require(all(e.view).first { $0.accessibilityIdentifier() == "BuildAction.ParityTests.Testing" } as? NSButton)
        #expect(testBox.state == .on && !testBox.isEnabled)
        t.layoutSubtreeIfNeeded()
        let visible = try #require(t.table.enclosingScrollView).contentView.bounds
        #expect(t.table.tableColumns.map(\.title) == SchemeEditorSpec.buildColumns)
        for i in t.table.tableColumns.indices {
            let r = t.table.rect(ofColumn: i)
            #expect(r.maxX <= visible.maxX + 0.5, "column \(t.table.tableColumns[i].title) is clipped")
            #expect(r.width >= (i == 0 ? 120 : 58))
        }
        shot(e.view, "build.png")
        // Turning on Archive for the implicit test target gives it an entry.
        let archive = try #require(all(e.view).first { $0.accessibilityIdentifier() == "BuildAction.ParityTests.Archiving" } as? NSButton)
        archive.performClick(nil)
        #expect(e.scheme.buildEntries.map(\.reference.blueprintName) == ["Parity", "ParityTests"])
        #expect(e.scheme.buildEntries.last?.actions == [.testing, .archiving])
    }

    // MARK: 5. Shared reflects the folder and moves the file

    @Test func sharedBoxReflectsAndMovesTheFile() throws {
        let proj = try project("shared")
        let wc = try window(proj)
        #expect(try editor(wc, "Parity").sharedCheck.state == .on)
        let e = try editor(wc, "ParityTests")
        #expect(e.sharedCheck.state == .off && e.sharedCheck.isEnabled)
        let user = Scheme.fileURL(container: proj, name: "ParityTests", shared: false)
        let shared = Scheme.fileURL(container: proj, name: "ParityTests", shared: true)
        let bytes = try Data(contentsOf: user)
        e.sharedCheck.performClick(nil)
        e.closeSheet()
        #expect(!FileManager.default.fileExists(atPath: user.path))
        #expect(try Data(contentsOf: shared) == bytes)
        // Reopened, the box reads the new place; off moves it back.
        let again = try editor(wc, "ParityTests")
        #expect(again.sharedCheck.state == .on)
        again.sharedCheck.performClick(nil)
        again.closeSheet()
        #expect(FileManager.default.fileExists(atPath: user.path) && !FileManager.default.fileExists(atPath: shared.path))
        #expect(try editor(wc, "ParityTests").sharedCheck.state == .off)
    }

    // MARK: 6. "+" starts editing

    @Test func plusAddsARowAndStartsEditingIt() throws {
        let wc = try window(try project("plus"))
        let e = try editor(wc, "Parity")
        let w = host(e)
        e.select(action: 1, tab: 1)
        for list in [e.arguments, e.environment] {
            list.addButton.performClick(nil)
            let field = try #require(list.editingField, "no field in editing after +")
            #expect(field.tag / 10 == list.rows.count - 1 && field.tag % 10 == 0)
            #expect((w.firstResponder as? NSTextView)?.delegate === field)
        }
    }

    // MARK: 7. macOS Run ▸ Options; the neutral tab strip

    @Test func macOSRunOptionsAndNeutralTabs() throws {
        let wc = try window(try project("options"))
        let e = try editor(wc, "Parity")
        #expect(e.runPlatforms == ["macOS"])
        e.select(action: 1, tab: 2)
        let labels = Set(all(e.view).compactMap { ($0 as? NSTextField)?.stringValue })
        for iOSOnly in SchemeEditorSpec.iOSOnlyRunOptions { #expect(!labels.contains(iOSOnly), "\(iOSOnly) shown for a macOS app") }
        #expect(!labels.contains("Default Location"))
        #expect(labels.contains("Persistent State") && labels.contains("Document Versions") && labels.contains("XPC Services"))
        #expect(SchemeEditorSpec.runOptions(platforms: ["iOS"]).contains { $0.label == "Core Location" })
        #expect(e.tabs.selectedSegmentBezelColor == .systemGray)
        shot(e.view, "run-options-macos.png")
        shot(e.view, "run-options-macos-light.png", dark: false)
    }

    // MARK: 8. Build in Active Scheme's checkmark

    @Test func buildInActiveSchemeShowsItsCheckmark() throws {
        let proj = try project("build-in-scheme")
        let wc = try window(proj)
        wc.session.scheme = "Parity Tool"
        let pe = try #require(wc.openProjectEditor(proj.path))
        let items = pe.targetMenuItems(for: "Parity")
        let item = try #require(items.first { $0.title == "Build in Active Scheme" })
        #expect(item.state == .on && item.isEnabled)
        // The unit tests are built for the scheme's Test action (a Build
        // table row with Test on): checked too.
        let tests = try #require(pe.targetMenuItems(for: "ParityTests").first { $0.title == "Build in Active Scheme" })
        #expect(tests.state == .on)
        // The scheme does not build the UI tests: no checkmark; choosing it
        // adds them and the checkmark shows.
        let ui = try #require(pe.targetMenuItems(for: "ParityUITests").first { $0.title == "Build in Active Scheme" })
        #expect(ui.state == .off)
        pe.targetMenuChosen(ui)
        #expect(pe.targetMenuItems(for: "ParityUITests").first { $0.title == "Build in Active Scheme" }?.state == .on)
    }
}
