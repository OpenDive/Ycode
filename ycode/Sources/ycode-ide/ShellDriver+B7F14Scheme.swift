import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
import YcodeProject
import YcodeWorkspace

// YCODE_IDE_B7F14SCHEME=<prefix>: the beta 7 fix round's scheme walk
// (B7-F14-SCHEME, items 1–8). It makes a macOS app "Parity" with unit
// tests and three schemes next to the shots ("Parity" shared, "ParityTests"
// and "Parity Tool" the user's; "Parity Tool" written by another tool) and
// opens it:
//
//   1. Manage Schemes: every scheme with its Show / Shared / Container
//   2. the scheme editor on "Parity Tool": Build (every target, every
//      column), Run ▸ Options (macOS rows), Run ▸ Arguments after "+"
//   3. every pane opened and closed: no scheme file changed
//   4. Shared on "ParityTests": the file moves
//   5. reopening: the last section and tab
//
// Each state writes <prefix>-<state>.png; each step prints
// "b7f14scheme <state>: …".
extension ShellDriver {
    #if os(Linux)
    static func b7F14SchemeProject(in dir: URL) -> URL? {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // As `ycode new --template macos.app --option testingSystem=XCTest`.
        var made: String?
        guard NewProjectCLI.run(["--template", "macos.app", "--name", "Parity", "--org", "org.ycode.tests", "--option", "testingSystem=XCTest", dir.path],
                                out: { made = $0 }, err: { _ in }) == 0, let path = made else { return nil }
        let url = URL(fileURLWithPath: path)
        guard let model = try? WorkspaceModel(url: url) else { return nil }
        // The target's default scheme (a hosted test bundle has none of
        // its own in the list, B7-F15-SCHEME).
        let proj = model.projects[url.path]
        for (name, shared) in [("Parity", true), ("ParityTests", false)] {
            guard let proj, let t = proj.targets.first(where: { $0.string("name") == name }),
                  var s = SchemeAutocreation.scheme(for: t, in: proj, containerName: url.lastPathComponent) else { continue }
            s.url = Scheme.fileURL(container: url, name: name, shared: shared)
            _ = try? s.save()
        }
        let refs = SchemeEditorSpec.buildableTargets(projects: model.projects, container: url)
        guard let a = refs.first(where: { $0.blueprintName == "Parity" }), let t = refs.first(where: { $0.blueprintName == "ParityTests" }) else { return url }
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
        try? foreign.write(to: Scheme.fileURL(container: url, name: "Parity Tool", shared: false), atomically: true, encoding: .utf8)
        return url
    }

    /// Every scheme file of the project and its bytes.
    static func b7F14SchemeFiles(_ proj: URL) -> [String: Data] {
        var out: [String: Data] = [:]
        guard let files = FileManager.default.enumerator(atPath: proj.path) else { return out }
        for case let rel as String in files where rel.hasSuffix(".xcscheme") || rel.hasSuffix(".plist") {
            out[rel] = try? Data(contentsOf: proj.appendingPathComponent(rel))
        }
        return out
    }

    static func b7F14SchemeWalk(_ app: ShellAppModel, prefix: String) async {
        let dir = URL(fileURLWithPath: prefix).deletingLastPathComponent().appendingPathComponent("b7f14scheme-project")
        guard let proj = b7F14SchemeProject(in: dir) else {
            say("b7f14scheme: no project")
            return
        }
        _ = app.open(path: proj.path)
        await pause(1.5)
        guard let w = app.workspace else {
            say("b7f14scheme: not opened")
            return
        }
        func shot(_ state: String) async {
            await pause(0.6)
            say("b7f14scheme \(state): " + OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png"))
        }
        let before = b7F14SchemeFiles(proj)

        // 1. Manage Schemes.
        if let m = w.showManageSchemes() {
            say("b7f14scheme manage: " + m.rows.map { "\($0.name) shown=\($0.isShown) shared=\($0.isShared) \(ManageSchemesModel.containerTitle($0.container))" }
                .joined(separator: "; "))
            await shot("manage-schemes")
        }
        w.closeManageSchemes()
        await pause(0.4)

        // 2. The editor on the other tool's scheme.
        guard let e = w.showSchemeEditor(named: "Parity Tool", action: 0) else {
            say("b7f14scheme editor: none")
            return
        }
        await pause(0.6)
        say("b7f14scheme build: \(e.subtitle(0)) " + SchemeEditorSpec.buildRows(e.scheme).map { "\($0.reference.blueprintName)\($0.isImplicit ? " (test)" : "")" }
            .joined(separator: ", "))
        await shot("build")
        e.select(action: 1, tab: 2)
        say("b7f14scheme run-options: platforms \(e.runPlatforms.sorted()) rows \(e.rows.map(\.label).filter { !$0.isEmpty })")
        await shot("run-options")
        e.select(action: 1, tab: 1)
        e.addListRow("arguments")
        await pause(0.4)
        say("b7f14scheme plus: editing \(e.listEdit.map { "\($0.list) row \($0.row)" } ?? "none")")
        await shot("run-arguments-plus")
        e.cancelListEdit()
        e.setListRows("arguments", [])
        // 3. Every pane, then Close: nothing written.
        for a in SchemeEditorSpec.actions.indices {
            let tabs = SchemeEditorSpec.tabs(forAction: a)
            for t in tabs.isEmpty ? [0] : Array(tabs.indices) { e.select(action: a, tab: t); _ = e.rows }
        }
        e.select(action: 2, tab: 2)
        e.close()
        await pause(0.4)
        say("b7f14scheme bytes: " + (b7F14SchemeFiles(proj) == before ? "unchanged" : "CHANGED"))

        // 5. Reopening: Test ▸ Options.
        if let again = w.showSchemeEditor() {
            say("b7f14scheme reopen: action \(again.action) tab \(again.tab)")
            await shot("reopened")
            // 4. Shared on ParityTests.
            again.close()
        }
        if let t = w.showSchemeEditor(named: "ParityTests") {
            try? t.setShared(true)
            let moved = FileManager.default.fileExists(atPath: Scheme.fileURL(container: proj, name: "ParityTests", shared: true).path)
                && !FileManager.default.fileExists(atPath: Scheme.fileURL(container: proj, name: "ParityTests", shared: false).path)
            say("b7f14scheme shared: box \(t.scheme.isShared) moved \(moved)")
            await shot("shared")
            t.close()
        }
    }
    #else
    static func b7F14SchemeWalk(_ app: ShellAppModel, prefix: String) async {}
    #endif
}
