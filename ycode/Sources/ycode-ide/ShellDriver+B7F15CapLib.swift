import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7F15CAPLIB=<prefix>: B7-F15-CAPLIB (1.0.0-beta.7 fix round,
// second pass), the capability library as a panel inside the workspace
// window. Open a macOS app project.
//
//   open          "+ Capability": the panel inside the window (one window),
//                 the first row selected with the rounded fill, the caret
//                 in "Capabilities"
//   no-matches    "zzzz" typed: "No Matches"
//   camera        "Cam" typed, Camera selected: the detail pane
//   added-first   the first row added with Return: its section on the tab
//   light         the panel in the light appearance
//
// Each state writes <prefix>-<state>.png and prints a "b7f15caplib …" line.
extension ShellDriver {
    #if os(Linux)
    static func b7F15CapLibWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else { say("b7f15caplib: no workspace"); return }
        func shot(_ state: String, settle: Double = 0.6) async {
            await pause(settle)
            say("b7f15caplib \(state): " + OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png"))
        }
        func frames() -> String {
            let all = OpenViewsAutomation.identifiedFrames()
            return ["capability library panel", "capability library", "capability selection", "capability no matches", "capability title",
                    "capability description"].map { k in
                "\(k)=\(all[k].map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "-")"
            }.joined(separator: " ")
        }
        let xcodeproj = w.session.model.projects.keys.sorted().first ?? w.session.model.url.path
        guard let e = w.projectEditor(for: xcodeproj) else { say("b7f15caplib: no project editor for \(xcodeproj)"); return }
        w.openProjectEditor(xcodeproj)
        await pause(0.6)
        let targets = e.sidebarRows.compactMap(\.target)
        let app0 = targets.first { !e.model.isTestTarget($0) } ?? targets.first
        e.select(target: app0, tab: .signing)

        // Item 1–3: the panel inside the window, first row selected.
        let library = e.showCapabilityLibrary()
        library.setFilter("")
        library.selected = library.items.first
        await shot("open", settle: 1.0)
        let size = OpenViewsAutomation.windowSize().map { "\(Int($0.points.width))x\(Int($0.points.height))" } ?? "-"
        say("b7f15caplib open: windows=\(OpenViewsAutomation.windowCount) window=\(size) \(frames())")
        say("b7f15caplib first: \(library.items.first?.name ?? "-") selected=\(library.selected?.name ?? "-") canAdd=\(library.canAdd)")

        // Item 2: "No Matches".
        library.setFilter("zzzz")
        await shot("no-matches")
        say("b7f15caplib no-matches: items=\(library.items.count) \(frames())")

        // Item 4: the detail pane.
        library.setFilter("Cam")
        library.selected = library.items.first { $0.name == "Camera" } ?? library.items.first
        await shot("camera")
        say("b7f15caplib camera: \(library.selected.map(CapabilityCatalog.detailText) ?? "-") \(frames())")

        // Item 5: the first row, added with Return.
        library.setFilter("")
        library.selected = library.items.first
        let first = library.selected?.name ?? "-"
        let added = library.add()
        if added { e.closeCapabilityLibrary() }
        await shot("added-first")
        say("b7f15caplib added-first: \(first) added=\(added) open=\(e.capabilityLibrary != nil) sections=\(e.capabilities.map(\.name))")

        // The light appearance.
        _ = e.showCapabilityLibrary()
        let before = Preferences.shared.appearance
        Preferences.shared.appearance = .light
        await shot("light", settle: 1.0)
        say("b7f15caplib light: \(frames())")
        Preferences.shared.appearance = before
        e.closeCapabilityLibrary()
        await pause(0.3)
        say("b7f15caplib closed: open=\(e.capabilityLibrary != nil) windows=\(OpenViewsAutomation.windowCount)")
    }
    #endif
}
