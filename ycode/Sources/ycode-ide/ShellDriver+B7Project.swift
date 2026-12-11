import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7PROJECT=<prefix>: B7-PROJECT-LINUX (1.0.0-beta.7), the Linux
// project editor (P-107, L-150, L-152) and the File inspector's project
// document and multiple selection (P-090, P-091). Open a copy of the Hello
// fixture (a macOS app with Hello/main.swift and Hello/My-View.swift).
//
//   general, signing, resource-tags, info, build-settings,
//   build-settings-levels, build-phases, build-rules
//                     each target tab (the phases with Compile Sources open,
//                     the rules with the system rules)
//   target-menu       a target row's context menu (P-103)
//   duplicated        Duplicate's copy selected (then deleted again)
//   sidebar-hidden    the list slid away (P-103)
//   project-info, project-build-settings, packages
//                     the project's tabs (P-106)
//   new-target, new-target-options
//                     the New Target sheet's two steps (L-152)
//   ios-general       the new iOS App target's General tab
//   test-general      a unit-test bundle's General (Testing, P-106)
//   capability-library the capability library (P-098)
//   add-package       the Add Package sheet
//   inspector-project the File inspector for the project (P-090)
//   inspector-files   the File inspector for two files (P-091)
//
// Each state writes <prefix>-<state>.png and prints a "b7project …" line.
extension ShellDriver {
    #if os(Linux)
    static func b7ProjectWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else { say("b7project: no workspace"); return }
        func shot(_ state: String, popups: Bool = false, settle: Double = 0.5) async {
            await pause(settle)
            let path = "\(prefix)-\(state).png"
            say("b7project \(state): " + (popups ? OpenViewsAutomation.screenshotWithPopups(to: path) : OpenViewsAutomation.screenshot(to: path)))
        }
        func frame(_ name: String) -> CGRect? {
            let all = OpenViewsAutomation.identifiedFrames()
            return all[name] ?? all[name.replacingOccurrences(of: " ", with: "_")]
        }
        func popupTexts() -> [String] { OpenViewsAutomation.texts().filter(\.inPopup).map(\.text) }
        func escape() async {
            OpenViewsAutomation.press(.escape)
            await pause(0.3)
        }
        let xcodeproj = w.session.model.url.path
        guard let e = w.projectEditor(for: xcodeproj) else { say("b7project: no project editor for \(xcodeproj)"); return }

        // L-150: the project's row opens the editor.
        w.openProjectEditor(xcodeproj)
        await pause(0.5)
        say("b7project opened: kind=\(w.editorKind) editor=\(w.shownProjectEditor != nil) rows=\(e.sidebarRows.map(\.title))")

        // The target's tabs.
        let target = e.sidebarRows.compactMap(\.target).first
        e.select(target: target, tab: .general)
        for tab in ProjectEditorShellModel.tabs(forTarget: true) {
            e.select(tab: tab)
            if tab == .buildPhases, let compile = e.phases.first(where: { $0.name == "Compile Sources" }) { e.toggleSection(compile.title) }
            let name = tab.rawValue.lowercased().replacingOccurrences(of: " & ", with: "-").replacingOccurrences(of: " ", with: "-")
            await shot(name)
            say("b7project \(name): tabs=\(e.availableTabs.map(\.rawValue)) popUp=\(e.showsConfigurationPopUp)")
            if tab == .buildSettings {
                e.setSettingsView(.levels)
                await shot("build-settings-levels")
                e.setSettingsView(.combined)
            }
        }

        // P-103: the target's context menu, then the list slid away.
        if let t = target, let f = frame("pe target \(t)") {
            await OpenViewsAutomation.click(at: CGPoint(x: f.midX, y: f.midY), button: 3)
            await shot("target-menu", popups: true)
            say("b7project target menu: \(popupTexts())")
            await escape()
            // Duplicate selects the copy; it is deleted again.
            if let copy = e.duplicateTarget(t) {
                await shot("duplicated")
                say("b7project duplicated: \(copy) selected=\(e.selectedTarget ?? "none") rows=\(e.sidebarRows.compactMap(\.target))")
                e.deleteTarget(copy)
                e.select(target: t, tab: .general)
            }
        }
        e.select(tab: .general)
        if let f = frame("pe sidebar toggle") {
            await OpenViewsAutomation.click(at: CGPoint(x: f.midX, y: f.midY))
        } else {
            e.toggleSidebar()
        }
        // The pointer leaves the button so its tooltip doesn't stay in later shots.
        OpenViewsAutomation.move(to: CGPoint(x: 700, y: 600))
        await shot("sidebar-hidden", settle: 0.8)
        say("b7project sidebar hidden: \(e.isSidebarCollapsed) list=\(frame("pe sidebar").map { "\($0.width)" } ?? "none")")
        e.setSidebarCollapsed(false)
        await pause(0.5)

        // The project's tabs.
        e.select(target: nil, tab: .info)
        await shot("project-info")
        say("b7project project info: configurations=\(e.configurationLines.map(\.title)) localizations=\(e.localizationRows.map(\.name))")
        e.select(tab: .buildSettings)
        await shot("project-build-settings")
        e.select(tab: .packageDependencies)
        await shot("packages")
        say("b7project packages: \(e.packageRows.map(\.name))")

        // L-152: the New Target sheet, then an iOS App target.
        let sheet = e.showNewTargetSheet()
        sheet.setPlatform("iOS")
        sheet.select("App")
        await shot("new-target", settle: 0.8)
        say("b7project new target: heading=\(sheet.heading) tabs=\(sheet.tabs) selected=\(sheet.selected?.title ?? "none")")
        sheet.next()
        sheet.productName = "WalkApp"
        await shot("new-target-options")
        let added = sheet.next()
        await pause(0.5)
        say("b7project new target added=\(added) error=\(sheet.error ?? "none") selected=\(e.selectedTarget ?? "none")")
        await shot("ios-general")
        say("b7project ios general: destinations=\(e.destinations.map(\.name)) sections=\(e.generalSections)")
        // A unit-test bundle's General: Testing, Frameworks and Libraries (P-106).
        if let tests = try? e.addTarget(template: "Unit Testing Bundle", platform: "iOS", name: "WalkAppTests", hostTarget: "WalkApp") {
            await shot("test-general")
            say("b7project test general: \(tests) sections=\(e.generalSections) host=\(e.testingSection?.hostApplication ?? "none")")
        }
        e.select(target: "WalkApp", tab: .general)

        // The capability library, then Add Package.
        e.select(tab: .signing)
        let library = e.showCapabilityLibrary()
        await shot("capability-library", settle: 0.8)
        say("b7project capability library: \(library.items.count) items, error=\(library.error ?? [])")
        e.closeCapabilityLibrary()
        await pause(0.3)
        _ = e.showAddPackage()
        await shot("add-package", settle: 0.8)
        e.cancelAddPackage()
        await pause(0.3)

        // P-090: the File inspector for the project.
        w.showInspector(.file)
        await shot("inspector-project", settle: 0.8)
        say("b7project inspector project: \(w.fileInspector.map { "\($0.title): \($0.rows.map(\.key))" })")

        // P-091: two files selected together.
        let dir = URL(fileURLWithPath: xcodeproj).deletingLastPathComponent()
        let files = ["Hello/main.swift", "Hello/My-View.swift"].map { dir.appendingPathComponent($0).path }
        let ids = files.compactMap { w.root.idPath(to: $0)?.last }
        if ids.count == 2 {
            for id in w.root.ancestry(ofID: ids[0]) ?? [] { w.setExpanded(id.id, true) }
            w.clickProjectRow(ids[0], rows: w.projectRows)
            w.clickProjectRow(ids[1], rows: w.projectRows, toggle: true)
            await shot("inspector-files", settle: 0.8)
            say("b7project inspector files: \(w.inspectedFiles.count) files, \(w.fileInspector.map(\.title)) checks=\(w.inspectedFilesMemberships.map { "\($0.title)=\($0.state)" })")
        } else {
            say("b7project inspector files: rows not found")
        }
    }
    #endif
}
