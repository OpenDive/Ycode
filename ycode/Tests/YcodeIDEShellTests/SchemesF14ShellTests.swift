import Foundation
import Testing
@testable import YcodeIDECore
@testable import YcodeIDEShell
import YcodeProject
import YcodeWorkspace

/// The beta 7 fix round's scheme items (B7-F14-SCHEME, 1–8) on the Linux
/// IDE's shell models, as `B7F14SchemeUITests` checks them on macOS.
@MainActor
@Suite(.serialized) struct SchemesF14ShellTests {
    /// A macOS app with a unit-test target and three schemes: "Parity"
    /// (shared), "ParityTests" (the user's) and "Parity Tool" (the user's,
    /// written by another tool: one line, single quotes, a comment, unknown
    /// attribute and element; builds only the app, tests the unit tests).
    func project() throws -> (URL, URL, WorkspaceShellModel) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-f14-scheme-\(UUID().uuidString)")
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
        func ref(_ r: Scheme.BuildableReference) -> String {
            "<BuildableReference BuildableIdentifier='primary' BlueprintIdentifier='\(r.blueprintIdentifier)' BuildableName='\(r.buildableName)' "
                + "BlueprintName='\(r.blueprintName)' ReferencedContainer='\(r.referencedContainer)'/>"
        }
        let foreign = "<?xml version='1.0' encoding='UTF-8'?><!-- another tool --><Scheme version='1.7' LastUpgradeVersion='2600' toolHint='x'>"
            + "<BuildAction parallelizeBuildables='YES' buildImplicitDependencies='YES'><BuildActionEntries>"
            + "<BuildActionEntry buildForRunning='YES' buildForTesting='YES' buildForProfiling='YES' buildForArchiving='YES' buildForAnalyzing='YES'>"
            + ref(a) + "</BuildActionEntry></BuildActionEntries></BuildAction>"
            + "<TestAction buildConfiguration='Debug'><Testables><TestableReference skipped='NO'>" + ref(t) + "</TestableReference></Testables></TestAction>"
            + "<LaunchAction buildConfiguration='Debug' launchStyle='0'><BuildableProductRunnable runnableDebuggingMode='0'>" + ref(a)
            + "</BuildableProductRunnable><Extension kind='custom'/></LaunchAction><ArchiveAction buildConfiguration='Release'/></Scheme>\n"
        try foreign.write(to: Scheme.fileURL(container: url, name: "Parity Tool", shared: false), atomically: true, encoding: .utf8)
        return (dir, url, try WorkspaceShellModel(url: url, engine: ScriptedEngine(lines: [], issues: [])))
    }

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

    // MARK: 1

    @Test func openingEveryPaneAndManageSchemesRewritesNothing() throws {
        let (dir, proj, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = snapshot(proj)
        #expect(before.keys.filter { $0.hasSuffix(".xcscheme") }.count == 3)
        for name in ["Parity", "ParityTests", "Parity Tool"] {
            let e = try #require(m.showSchemeEditor(named: name))
            for a in SchemeEditorSpec.actions.indices {
                let tabs = SchemeEditorSpec.tabs(forAction: a)
                for t in tabs.isEmpty ? [0] : Array(tabs.indices) {
                    e.select(action: a, tab: t)
                    _ = e.rows
                    _ = e.listRows("arguments") + e.listRows("environment")
                }
            }
            e.close()
        }
        let manage = try #require(m.showManageSchemes())
        for i in manage.rows.indices { manage.selection = i }
        m.closeManageSchemes()
        #expect(snapshot(proj) == before)
    }

    @Test func aChangeWritesOnlyWhatChanged() throws {
        let (dir, proj, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = Scheme.fileURL(container: proj, name: "Parity Tool", shared: false)
        let text = try String(contentsOf: file, encoding: .utf8)
        let e = try #require(m.showSchemeEditor(named: "Parity Tool", action: 0))
        let app = try #require(SchemeEditorSpec.buildRows(e.scheme).first)
        let archive = try #require(SchemeEditorSpec.buildColumnActions.firstIndex(of: .archiving)) + 1
        e.setCell("BuildAction.targets", row: app.reference.blueprintIdentifier, column: archive, check: false)
        e.close()
        #expect(try String(contentsOf: file, encoding: .utf8) == text.replacingOccurrences(of: "buildForArchiving='YES'", with: "buildForArchiving='NO'"))
    }

    // MARK: 2

    @Test func manageSchemesListsEverySchemeWithItsStoredValues() throws {
        let (dir, proj, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SchemeManagementFile.write(SchemeManagementFile.url(container: proj), name: "ParityTests", shared: false, isShown: false)
        let manage = try #require(m.showManageSchemes())
        let rows = manage.rows
        #expect(Set(rows.map(\.name)) == ["Parity", "ParityTests", "Parity Tool"])
        #expect(rows.first { $0.name == "Parity" }?.isShared == true)
        #expect(rows.first { $0.name == "ParityTests" }?.isShared == false)
        #expect(rows.first { $0.name == "ParityTests" }?.isShown == false)
        #expect(rows.allSatisfy { ManageSchemesModel.containerTitle($0.container) == "Parity project" })
    }

    // MARK: 3

    @Test func editorReopensWhereTheUserLeftIt() throws {
        let (dir, _, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = try #require(m.showSchemeEditor())
        e.select(action: 2, tab: 2)
        e.close()
        let again = try #require(m.showSchemeEditor())
        #expect(again.action == 2 && again.tab == 2)
        // The app's preferences keep it per workspace.
        let suite = "ycode-f14-scheme-shell-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        SchemeEditorMemory.save(action: 3, tab: 2, to: d, workspace: "/a/One.xcodeproj")
        #expect(SchemeEditorMemory.load(from: d, workspace: "/a/One.xcodeproj")! == (3, 2))
        #expect(SchemeEditorMemory.load(from: d, workspace: "/b/Two.xcodeproj") == nil)
    }

    // MARK: 4

    @Test func buildListsEveryTarget() throws {
        let (dir, _, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = try #require(m.showSchemeEditor(named: "Parity Tool", action: 0))
        guard case .table(let t)? = e.rows.first(where: { $0.id == "BuildAction.targets" })?.control else {
            Issue.record("no Build table")
            return
        }
        #expect(t.rows.map(\.cells.first) == [.text("Parity", subtitle: nil), .text("ParityTests", subtitle: nil)])
        #expect(e.subtitle(0) == "2 targets")
        try #require(t.rows.count == 2)
        let testColumn = try #require(SchemeEditorSpec.buildColumnActions.firstIndex(of: .testing)) + 1
        #expect(t.rows[1].fixedColumns == [testColumn] && t.rows[0].fixedColumns.isEmpty)
        let archive = try #require(SchemeEditorSpec.buildColumnActions.firstIndex(of: .archiving)) + 1
        e.setCell("BuildAction.targets", row: t.rows[1].id, column: archive, check: true)
        #expect(e.scheme.buildEntries.last?.actions == [.testing, .archiving])
    }

    // MARK: 5

    @Test func sharedReflectsAndMovesTheFile() throws {
        let (dir, proj, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(m.showSchemeEditor(named: "Parity")?.scheme.isShared == true)
        let e = try #require(m.showSchemeEditor(named: "ParityTests"))
        #expect(!e.scheme.isShared)
        let user = Scheme.fileURL(container: proj, name: "ParityTests", shared: false)
        let shared = Scheme.fileURL(container: proj, name: "ParityTests", shared: true)
        let bytes = try Data(contentsOf: user)
        try e.setShared(true)
        e.close()
        let moved = try Data(contentsOf: shared)
        #expect(!FileManager.default.fileExists(atPath: user.path) && moved == bytes)
        #expect(m.showSchemeEditor(named: "ParityTests")?.scheme.isShared == true)
    }

    // MARK: 6

    @Test func plusAddsARowInEditing() throws {
        let (dir, _, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = try #require(m.showSchemeEditor(action: 1, tab: 1))
        for list in ["arguments", "environment"] {
            e.addListRow(list)
            let n = e.listRows(list).count
            #expect(e.listEdit == .init(list: list, row: n - 1, field: 0, text: ""))
            #expect(e.listSelection[list] == n - 1)
        }
    }

    // MARK: 7

    @Test func macOSRunOptionsHaveNoIOSRows() throws {
        let (dir, _, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = try #require(m.showSchemeEditor(named: "Parity", action: 1, tab: 2))
        #expect(e.runPlatforms == ["macOS"])
        let labels = Set(e.rows.map(\.label))
        #expect(labels.isDisjoint(with: SchemeEditorSpec.iOSOnlyRunOptions) && !labels.contains("Default Location"))
        #expect(labels.contains("Persistent State") && labels.contains("XPC Services"))
    }

    // MARK: 8

    @Test func buildInActiveSchemeIsCheckedForEveryBuiltTarget() throws {
        let (dir, proj, m) = try project()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.scheme = "Parity Tool"
        let pe = try #require(m.projectEditor(for: proj.path))
        func item(_ t: String) -> ProjectEditorChrome.MenuItem? { pe.targetMenu(t).first { $0.action == .buildInActiveScheme } }
        #expect(item("Parity")?.checked == true && item("Parity")?.enabled == true)
        // The unit tests are built for the scheme's Test action.
        #expect(item("ParityTests")?.checked == true)
        #expect(item("ParityUITests")?.checked == false)
        pe.performTargetMenu(.buildInActiveScheme, target: "ParityUITests")
        #expect(item("ParityUITests")?.checked == true)
    }
}
