import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7F14SETTINGS=<prefix>: B7-F14-SETTINGS (1.0.0-beta.7 fix
// round), the Linux project editor one to one with the macOS IDE. Open a
// macOS app with a unit-test target (made with `ycode new`).
//
//   general            the app target's General (layout reference)
//   build-settings     Build Settings (the navigator's and inspector's
//                      widths printed: they must match General's)
//   levels             Levels: Resolved, target, project, macOS Default;
//                      the winning cell tinted green
//   target-switch      another target selected on Build Phases: the tab stays
//   test-general       the unit-test target's General (macOS Deployment
//                      Info, Frameworks and Libraries with Embed)
//   build-rules        Build Rules cards, then "Add Build Rule"
//   build-rules-custom a custom rule's card with its Process pop-up
//   capability-library the library with "Cam" typed, Camera selected
//   inspector-project  the File inspector for the project (Name without
//                      ".xcodeproj") and the jump bar
//   inspector-files    two files selected together
//
// Each state writes <prefix>-<state>.png and prints a "b7f14 …" line.
extension ShellDriver {
    #if os(Linux)
    static func b7F14SettingsWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else { say("b7f14: no workspace"); return }
        func shot(_ state: String, popups: Bool = false, settle: Double = 0.6) async {
            await pause(settle)
            let path = "\(prefix)-\(state).png"
            say("b7f14 \(state): " + (popups ? OpenViewsAutomation.screenshotWithPopups(to: path) : OpenViewsAutomation.screenshot(to: path)))
        }
        func widths() -> String {
            let all = OpenViewsAutomation.identifiedFrames()
            return ["navigator column", "inspector"].map { k in "\(k)=\(all[k].map { "\(Int($0.width))" } ?? "-")" }.joined(separator: " ")
        }
        let xcodeproj = w.session.model.projects.keys.sorted().first ?? w.session.model.url.path
        guard let e = w.projectEditor(for: xcodeproj) else { say("b7f14: no project editor for \(xcodeproj)"); return }
        w.openProjectEditor(xcodeproj)
        await pause(0.6)
        let targets = e.sidebarRows.compactMap(\.target)
        let app0 = targets.first { !e.model.isTestTarget($0) } ?? targets.first
        let tests = targets.first { e.model.isTestTarget($0) }

        // Item 1: Build Settings keeps the window's layout.
        e.select(target: app0, tab: .general)
        await shot("general")
        let before = widths()
        e.select(tab: .buildSettings)
        await shot("build-settings")
        say("b7f14 layout: general \(before) build-settings \(widths()) same=\(before == widths())")
        // Item 2: Levels.
        e.setFilter(.all)
        e.setSettingsView(.levels)
        await shot("levels")
        let t = e.settingsTable
        say("b7f14 levels: columns=\(t.columns.map(\.title)) sections=\(t.lines.compactMap { if case .section(let s) = $0 { s } else { nil } }.prefix(8))")
        e.setSettingsView(.combined)
        e.setFilter(.basic)

        // Item 3: another target keeps the tab.
        e.select(tab: .buildPhases)
        if let tests { e.select(target: tests) }
        await shot("target-switch")
        say("b7f14 target switch: target=\(e.selectedTarget ?? "-") tab=\(e.tab.rawValue)")

        // Item 4: the unit-test target's General.
        if let tests {
            e.select(target: tests, tab: .general)
            await shot("test-general")
            say("b7f14 test general: sections=\(e.generalSections) deployments=\(e.model.minimumDeployments(target: tests, configuration: e.configuration).map(\.sdk))")
        }

        // Item 5: Build Rules.
        e.select(target: app0, tab: .buildRules)
        await shot("build-rules")
        say("b7f14 build rules: \(e.ruleEntries.prefix(3).map { "\($0.title): \(e.ruleProcessTitle($0))" })")
        if let id = e.addBuildRule() {
            e.setRuleProcess(id, title: "Swift source files")
            await shot("build-rules-custom")
            say("b7f14 custom rule: process=\(e.ruleEntries.first { $0.id == id }.map(e.ruleProcessTitle) ?? "-")")
            e.removeBuildRule(id)
        }

        // Item 6: the capability library.
        e.select(target: app0, tab: .signing)
        let library = e.showCapabilityLibrary()
        library.setFilter("Cam")
        library.selected = library.items.first { $0.name == "Camera" } ?? library.items.first
        await shot("capability-library", settle: 1.0)
        say("b7f14 library: items=\(library.items.map(\.name)) detail=\(library.selected.map(CapabilityCatalog.detailText) ?? "-")")
        e.closeCapabilityLibrary()
        library.setFilter("")
        await pause(0.3)

        // Item 8: the project's jump bar and File inspector.
        e.select(target: nil)
        w.showInspector(.file)
        await shot("inspector-project", settle: 0.8)
        say("b7f14 jump bar: \(e.jumpBarItems) name=\(w.fileInspector.first?.rows.first.map { "\($0.value)" } ?? "-")")

        // Item 7: two files selected together.
        let dir = URL(fileURLWithPath: xcodeproj).deletingLastPathComponent()
        let swift = (FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "swift" && !$0.path.contains("Tests") }.map(\.path).sorted()
        let ids = swift.prefix(2).compactMap { w.root.idPath(to: $0)?.last }
        if ids.count == 2 {
            for id in (w.root.ancestry(ofID: ids[0]) ?? []) + (w.root.ancestry(ofID: ids[1]) ?? []) { w.setExpanded(id.id, true) }
            w.clickProjectRow(ids[0], rows: w.projectRows)
            w.clickProjectRow(ids[1], rows: w.projectRows, toggle: true)
            await shot("inspector-files", settle: 0.8)
            say("b7f14 files: \(w.inspectedFiles.count) \(w.fileInspector.first?.rows.map { "\($0.key)=\($0.value)" } ?? [])")
        } else {
            say("b7f14 files: rows not found in \(swift)")
        }
    }
    #endif
}
