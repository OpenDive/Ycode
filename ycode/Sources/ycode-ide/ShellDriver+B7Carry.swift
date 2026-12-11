import Foundation
import SwiftUI
import YcodeEditorKit
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7CARRY=<prefix>: the B7-CARRY items (1.0.0-beta.7,
// `docs/beta7/b7-carry.md`) on the Linux IDE. Open a workspace with a Swift
// file that declares a type with methods.
//
//   editor           a Swift file, two issues drawn, the minimap on
//   issues-hidden    Editor ▸ Show All Issues: the issues gone
//   minimap-off      Editor ▸ Minimap: the minimap gone
//   toolbar-hidden   View ▸ Hide Toolbar: the bands give way to a title band
//   toolbar-shown    View ▸ Show Toolbar again
//   ctrl6-open       ⌃6: the document items, no filter field yet
//   ctrl6-typed      ⌃6 after typing "look": the field shows, rows narrowed
//   view-menu        the View menu (Hide Toolbar enabled, ⌥⌘T)
//
// Each state writes <prefix>-<state>.png.
extension ShellDriver {
    #if os(Linux)
    static func b7CarryWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else { say("b7carry: no workspace"); return }
        func shot(_ state: String, settle: Double = 0.8, popups: Bool = false) async {
            await pause(settle)
            let path = "\(prefix)-\(state).png"
            say("b7carry \(state): " + (popups ? OpenViewsAutomation.screenshotWithPopups(0, to: path) : OpenViewsAutomation.screenshot(0, to: path)))
        }
        func choose(_ action: String) {
            let all = CommandTable.menus.flatMap { b7Commands($0.1) } + EditorMenu.items(for: .source).flatMap { b7Commands([$0]) }
            guard let c = all.first(where: { $0.action == action && !$0.isAlternate }) else { say("b7carry: no item \(action)"); return }
            let row = ShellMenuModel.rows(app).first { $0.action == action }
            say("b7carry choose \(action): \(row.map { "\($0)" } ?? "not listed")")
            ShellMenuModel.perform(c, app: app)
        }
        let files = w.root.allFiles.compactMap(\.path).filter { $0.hasSuffix(".swift") && !$0.hasSuffix("Package.swift") }
        let withMethods = files.first { (try? String(contentsOfFile: $0, encoding: .utf8)).map { $0.contains("func ") } ?? false }
        guard let path = withMethods ?? files.first else { say("b7carry: no Swift file"); return }
        if let ids = w.root.idPath(to: path) { for id in ids.dropLast() { w.setExpanded(id, true) } }
        w.open(path, line: 2)
        w.updateCaretSymbol()
        let minimap = Preferences.shared.showMinimap
        defer { Preferences.shared.showMinimap = minimap }
        Preferences.shared.showMinimap = true
        // Two issues, as the B6-TEXT walk draws them.
        B6TextWalkOverrides.issues = [2: EditorLineIssue(isError: false, message: "Variable 'value' was never mutated; consider changing to 'let' constant"),
                                      4: EditorLineIssue(isError: true, message: "Cannot find 'missing' in scope")]
        defer { B6TextWalkOverrides.issues = nil }
        await shot("editor")
        choose("toggleInlineIssues:")
        await shot("issues-hidden")
        choose("toggleInlineIssues:")
        choose("toggleMinimap:")
        await shot("minimap-off")
        choose("toggleMinimap:")

        // View ▸ Hide Toolbar, then Show Toolbar.
        choose("toggleToolbarShown:")
        await pause(0.4)
        say("b7carry toolbar hidden: band=\(frame("hidden toolbar band").map { "\($0)" } ?? "-") navigator=\(frame("navigator column").map { "\($0)" } ?? "-") toolbar items=\(frame("tb navigator") == nil ? "gone" : "shown")")
        await shot("toolbar-hidden")
        choose("toggleToolbarShown:")
        await shot("toolbar-shown")

        // ⌃6: no field until something is typed (`editor-depth-observed.md` §7).
        choose("showDocumentItemsMenu:")
        await pause(0.6)
        say("b7carry ctrl6: popups=\(OpenViewsAutomation.popupFrames().count) field=\(frame("jump bar filter field").map { "\($0)" } ?? "-") textInput=\(OpenViewsAutomation.textInput().active)")
        await shot("ctrl6-open", settle: 0.1, popups: true)
        // The walk's typing reaches only the main window, so it sets the
        // field's text as typing in the popover does (B6-TABS' walk).
        w.jumpBarMenuRequests.documentItemsQuery = "look"
        await pause(0.4)
        say("b7carry ctrl6 typed: field=\(frame("jump bar filter field").map { "\($0)" } ?? "-")")
        await shot("ctrl6-typed", settle: 0.1, popups: true)
        OpenViewsAutomation.press(.escape)
        await pause(0.3)

        // The View menu with Hide Toolbar enabled.
        say("b7carry view menu rows: \(ShellMenuModel.rows(app).filter { $0.path == "View" }.map(\.description))")
        OpenViewsAutomation.setMenuBarRevealed(true)
        await pause(0.4)
        if let t = OpenViewsAutomation.texts().filter({ $0.text == "View" && !$0.inPopup }).min(by: { $0.frame.minY < $1.frame.minY }) {
            await OpenViewsAutomation.click(at: CGPoint(x: t.frame.midX, y: t.frame.midY))
            await shot("view-menu", settle: 0.4, popups: true)
            OpenViewsAutomation.press(.escape)
            await pause(0.3)
        }
        OpenViewsAutomation.setMenuBarRevealed(false)
    }

    static func b7Commands(_ items: [MenuItemSpec]) -> [MenuCommand] {
        items.flatMap { i -> [MenuCommand] in
            switch i {
            case .command(let c): return [c]
            case .submenu(_, let sub): return b7Commands(sub)
            default: return []
            }
        }
    }
    #endif
}
