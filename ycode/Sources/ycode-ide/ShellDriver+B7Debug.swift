import Foundation
import SwiftUI
import YcodeBuild
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7DEBUG=<prefix>: B7-DEBUG's own items on the Linux IDE
// (1.0.0-beta.7). Open a workspace whose `YCODE_IDE_B7DEBUG_FILE` (default
// `Sources/App/main.swift`) builds. The walk writes an error and a warning
// into the file, builds, and shows the Issue navigator (P-046) as is and
// with the "Kind = Build" token; then asks Product ▸ Clean Build Folder…
// (P-130) and cancels; in dark, then in light. The file is restored.
//
//   issues-<a>          the Issue navigator's rows after the failed build
//   issues-token-<a>    the filter's placeholder with the token
//   clean-<a>           Clean Build Folder's question
extension ShellDriver {
    #if os(Linux)
    static func b7DebugWalk(_ app: ShellAppModel, prefix: String) async {
        guard let w = app.workspace else { say("b7debug: no workspace"); return }
        let model = w.session.model
        let dir = model.kind == .package ? model.url : model.url.deletingLastPathComponent()
        let file = dir.appendingPathComponent(env["YCODE_IDE_B7DEBUG_FILE"] ?? "Sources/App/main.swift")
        let original = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        defer { try? original.write(to: file, atomically: true, encoding: .utf8) }
        func shot(_ state: String) async {
            await pause(0.6)
            say("b7debug \(state): " + OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png"))
        }
        try? (original + "\nlet unused = 1\nlet broken: Int = \"text\"\n").write(to: file, atomically: true, encoding: .utf8)
        w.perform(.build)
        await pause(0.5)
        for _ in 0..<2400 where w.isBusy { await pause(0.25) }
        await pause(0.5)
        for _ in 0..<40 where w.notifier.bezel != nil { await pause(0.1) }
        for dark in [true, false] {
            let a = dark ? "dark" : "light"
            Preferences.shared.appearance = dark ? .dark : .light
            w.navigator = .issues
            await shot("issues-\(a)")
            say("b7debug issues-\(a): groups=\(w.issueGroups.map { "\($0.title) \($0.countText)" }) placeholder=\"\(w.issueFilterPlaceholder)\"")
            w.chooseIssueFilter(tag: 10)
            await shot("issues-token-\(a)")
            say("b7debug issues-token-\(a): placeholder=\"\(w.issueFilterPlaceholder)\" menu=\(w.issueFilterMenu)")
            w.chooseIssueFilter(tag: 20)
            w.perform(.clean)
            await shot("clean-\(a)")
            say("b7debug clean-\(a): question=\"\(w.menuCoverage.cleanBuildFolder ?? "-")\"")
            w.answerCleanBuildFolder(clean: false)
        }
        Preferences.shared.appearance = .dark
    }
    #else
    static func b7DebugWalk(_ app: ShellAppModel, prefix: String) async {}
    #endif
}
