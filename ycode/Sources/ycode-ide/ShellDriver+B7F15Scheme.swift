import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
import YcodeProject
import YcodeWorkspace

// YCODE_IDE_B7F15SCHEME=<prefix>: the second scheme fix round's walk
// (B7-F15-SCHEME, items 1–5). It makes a project shaped like the
// recheck's sample next to the shots (a macOS app "Parity" with unit tests,
// a framework "ParityKit", an iOS app "ParityPhone"; only the shared
// `Parity.xcscheme`) and opens it:
//
//   1. the toolbar's schemes and Manage Schemes: the automatic ones,
//      shared, in order; Autocreate schemes on
//   2. Run ▸ Arguments on "Parity": "+" then Escape leaves no row
//   3. "+", "-verbose", Close: written back shared
//   4. Test ▸ Info's table
//   5. editing "ParityKit": only its file is written
//
// Each state writes <prefix>-<state>.png; each step prints
// "b7f15scheme <state>: …".
extension ShellDriver {
    #if os(Linux)
    static func b7F15SchemeProject(in dir: URL) -> URL? {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var made: String?
        guard NewProjectCLI.run(["--template", "macos.app", "--name", "Parity", "--org", "org.ycode.tests", "--option", "testingSystem=XCTest", dir.path],
                                out: { made = $0 }, err: { _ in }) == 0, let path = made else { return nil }
        let url = URL(fileURLWithPath: path)
        guard var proj = try? PBXProj(contentsOf: url) else { return nil }
        // The sample has no UI tests target.
        if let ui = proj.targets.first(where: { $0.string("name") == "ParityUITests" }) { proj.removeTarget(ui.id) }
        proj.addTarget(.init(name: "ParityKit", productType: "com.apple.product-type.framework", productPath: "ParityKit.framework",
                             productFileType: "wrapper.framework", settings: [("SDKROOT", "macosx")], phases: ["PBXSourcesBuildPhase"]))
        proj.addTarget(.init(name: "ParityPhone", productType: "com.apple.product-type.application", productPath: "ParityPhone.app",
                             productFileType: "wrapper.application", settings: [("SDKROOT", "iphoneos")], phases: ["PBXSourcesBuildPhase"]))
        let text = proj.serialized(projectName: "Parity")
            .replacingOccurrences(of: #"TestTargetID = [0-9A-F]{24};"#, with: "", options: .regularExpression)
        try? text.write(to: url.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)
        guard let p = try? PBXProj(contentsOf: url), let app = p.targets.first(where: { $0.string("name") == "Parity" }),
              let tests = p.targets.first(where: { $0.string("name") == "ParityTests" }) else { return nil }
        let c = url.lastPathComponent
        var s = Scheme.autocreated(for: SchemeAutocreation.reference(app, in: p, containerName: c), isTestBundle: false, isRunnable: true,
                                   hostedTests: [SchemeAutocreation.reference(tests, in: p, containerName: c)], autocreateTestPlan: false)
        s.name = "Parity"
        s.isShared = true
        s.url = Scheme.fileURL(container: url, name: "Parity", shared: true)
        _ = try? s.save()
        let plist = SchemeManagementFile.url(container: url)
        for (i, n) in ["Parity", "ParityKit", "ParityPhone"].enumerated() { try? SchemeManagementFile.write(plist, name: n, shared: true, order: i) }
        return url
    }

    static func b7F15SchemeFiles(_ proj: URL) -> [String] {
        let files = FileManager.default.enumerator(atPath: proj.path)?.compactMap { $0 as? String } ?? []
        return files.filter { $0.hasSuffix(".xcscheme") }.sorted()
    }

    static func b7F15SchemeWalk(_ app: ShellAppModel, prefix: String) async {
        let dir = URL(fileURLWithPath: prefix).deletingLastPathComponent().appendingPathComponent("b7f15scheme-project")
        guard let proj = b7F15SchemeProject(in: dir) else {
            say("b7f15scheme: no project")
            return
        }
        _ = app.open(path: proj.path)
        await pause(1.5)
        guard let w = app.workspace else {
            say("b7f15scheme: not opened")
            return
        }
        func shot(_ state: String) async {
            await pause(0.6)
            say("b7f15scheme \(state): " + OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png"))
        }

        // 1. The toolbar and Manage Schemes.
        say("b7f15scheme toolbar: \(w.schemes)")
        if let m = w.showManageSchemes() {
            say("b7f15scheme manage: autocreate \(m.autocreates) " + m.rows.map { "\($0.name) shared=\($0.isShared) auto=\($0.isAutocreated)" }
                .joined(separator: "; "))
            await shot("manage-schemes")
        }
        w.closeManageSchemes()
        await pause(0.4)

        // 2. "+" then Escape.
        guard let e = w.showSchemeEditor(named: "Parity", action: 1, tab: 1) else {
            say("b7f15scheme editor: none")
            return
        }
        await pause(0.6)
        e.addListRow("arguments")
        await shot("arguments-plus")
        e.escapePressed()
        say("b7f15scheme escape: rows \(e.listRows("arguments").count)")
        await shot("arguments-escape")
        // 3. "+", "-verbose", Close.
        e.addListRow("arguments")
        e.updateListEdit("-verbose")
        e.commitListEdit()
        await shot("arguments-verbose")
        // 4. Test ▸ Info.
        e.select(action: 2, tab: 0)
        await shot("test-info")
        e.close()
        await pause(0.4)
        let again = w.showSchemeEditor(named: "Parity")
        say("b7f15scheme shared: box \(again?.scheme.isShared ?? false) files \(b7F15SchemeFiles(proj))")
        again?.close()
        // 5. Editing ParityKit writes only it.
        if let kit = w.showSchemeEditor(named: "ParityKit", action: 1, tab: 1) {
            kit.addListRow("environment")
            kit.updateListEdit("LOG")
            kit.close()
        }
        await pause(0.4)
        say("b7f15scheme kit: files \(b7F15SchemeFiles(proj)) toolbar \(w.schemes)")
    }
    #else
    static func b7F15SchemeWalk(_ app: ShellAppModel, prefix: String) async {}
    #endif
}
