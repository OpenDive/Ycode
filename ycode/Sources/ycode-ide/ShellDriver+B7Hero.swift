import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7HERO=<prefix>: the README's pictures for 1.0.0-beta.7
// (docs/images/hero-dark.png and hero-light.png): the Linux IDE's workspace
// window filling the display, an iOS app open (the project named on the
// command line), one of its files in the editor, the project navigator,
// this computer's iPhone as the run destination, and the app just run,
// its output in the debug area's console. One run, both appearances of
// the same state:
//
//   workspace      before Run
//   dark, light    the app running, its output in the console
//   device         the device's screen (a check that the app is up)
//
// Environment: YCODE_B7HERO_FILE (the file in the editor, default
// ContentView.swift), YCODE_B7HERO_DEVICE (a destination's name; default
// this computer's newest iPhone), YCODE_B7HERO_MARK (text in the app's
// output, default "TrailLog:"), YCODE_B7HERO_LINES (how many lines with it
// to wait for, default 1), YCODE_B7HERO_TIMEOUT (seconds, default 1800),
// YCODE_B7HERO_SIZE (<w>x<h>, default 1800x1190), YCODE_B7HERO_CONSOLE
// (the debug area's height in points, by dragging its divider). The run
// is stopped at the end (the device saves). Each state writes
// <prefix>-<state>.png and prints a "b7hero …" line.
extension ShellDriver {
    #if os(Linux)
    static func b7HeroWalk(_ app: ShellAppModel, prefix: String) async {
        let env = ProcessInfo.processInfo.environment
        let fileName = env["YCODE_B7HERO_FILE"] ?? "ContentView.swift"
        let mark = env["YCODE_B7HERO_MARK"] ?? "TrailLog:"
        let lines = Int(env["YCODE_B7HERO_LINES"] ?? "") ?? 1
        let timeout = Double(env["YCODE_B7HERO_TIMEOUT"] ?? "") ?? 1800
        func shot(_ state: String, settle: Double = 0.8) async {
            await pause(settle)
            say("b7hero \(state): " + OpenViewsAutomation.screenshot(to: "\(prefix)-\(state).png"))
        }
        let size = (env["YCODE_B7HERO_SIZE"] ?? "1800x1190").split(separator: "x").compactMap { Double($0) }
        func fill() async {
            guard size.count == 2 else { return }
            OpenViewsAutomation.resize(to: CGSize(width: size[0], height: size[1]))
            await pause(0.8)
        }

        // 1. The project from the command line, its window filling the display.
        var waited = 0.0
        while app.workspace == nil, waited < 30 { await pause(0.5); waited += 0.5 }
        guard let w = app.workspace else { say("b7hero: no workspace (name a project on the command line)"); return }
        await fill()

        // 2. The project navigator with the file selected; no canvas, the
        //    console alone in the debug area.
        w.navigator = .project
        if let item = find(w.root, name: fileName) {
            w.selection = item.id
        } else {
            say("b7hero: no \(fileName) in the navigator")
        }
        await pause(1)
        if w.previewCanvas.isShown { w.previewCanvas.toggleMode() }
        w.debug.showsVariables = false
        w.debug.showsConsole = true

        // 3. The destination: this computer's iPhone (or the one named).
        let local = w.destinations.filter(ShellLocalSimulator.isLocal)
        say("b7hero destinations: " + local.prefix(8).map { "\($0.name) \($0.osVersion ?? "")" }.joined(separator: ", "))
        if let name = env["YCODE_B7HERO_DEVICE"], let d = local.first(where: { $0.name == name }) { w.destination = d }
        say("b7hero destination: \(w.destination.map { "\($0.name) \($0.osVersion ?? "")" } ?? "none")")
        await shot("workspace")

        // 4. Run: wait for the launch, then for the app's output.
        let start = Date()
        say("b7hero run load: \(loadAverage())")
        w.perform(.run)
        await pause(1)
        while Date().timeIntervalSince(start) < timeout {
            if let r = w.localSimRun, r.launchedPID != nil || r.exitStatus != nil { break }
            if !w.isBusy, w.localSimRun?.isRunning != true, w.localSimRun?.launchStart == nil, Date().timeIntervalSince(start) > 5 { break }
            await pause(1)
        }
        guard let run = w.localSimRun, run.launchedPID != nil else {
            say("b7hero: no launch; issues=\(w.issueCounts.errors)E activity=\"\(w.activityText)\" build log: \(w.buildLog.suffix(15).joined(separator: " | "))")
            say("b7hero console: \(w.debug.consoleText.suffix(1500))")
            await shot("failed")
            return
        }
        say("b7hero launched after \(Int(Date().timeIntervalSince(start))) s; \(run.timings.summary)")
        func printed() -> Int { w.debug.consoleText.components(separatedBy: mark).count - 1 }
        while printed() < lines, run.isRunning, Date().timeIntervalSince(start) < timeout { await pause(1) }
        say("b7hero output lines: \(printed()) after \(Int(Date().timeIntervalSince(start))) s")
        await pause(4)   // the rest of the app's output, the first frame

        // The device's screen, to check the app is up (not for the README).
        if let remote = run.remote {
            let cmd = remote.controlCommand(["screenshot", "LCD", "\(prefix)-device.png"])
            let status = await Task.detached { () -> Int32 in
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/sh")
                p.arguments = ["-c", cmd + " >/dev/null 2>&1"]
                do { try p.run() } catch { return -1 }
                p.waitUntilExit()
                return p.terminationStatus
            }.value
            say("b7hero device: \(prefix)-device.png status \(status)")
        }

        // 5. The pictures: the same state in both appearances.
        if w.previewCanvas.isShown { w.previewCanvas.toggleMode() }
        w.navigator = .project
        if let item = find(w.root, name: fileName), w.selection != item.id { w.selection = item.id }
        w.debug.showsVariables = false
        if let h = Double(env["YCODE_B7HERO_CONSOLE"] ?? ""), let area = OpenViewsAutomation.identifiedFrames()["debug area"] {
            let from = CGPoint(x: area.midX, y: area.minY - 1)
            let to = CGPoint(x: area.midX, y: area.maxY - h)
            OpenViewsAutomation.pointer(.down, at: from)
            for i in 1...12 {
                let t = CGFloat(i) / 12
                OpenViewsAutomation.pointer(.moved, at: CGPoint(x: from.x, y: from.y + (to.y - from.y) * t))
                await pause(0.03)
            }
            OpenViewsAutomation.pointer(.up, at: to)
            await pause(0.5)
            say("b7hero debug area: \(area) → \(OpenViewsAutomation.identifiedFrames()["debug area"].map { "\($0)" } ?? "-")")
        }
        OpenViewsAutomation.move(to: CGPoint(x: size.first.map { $0 - 120 } ?? 1680, y: 760))
        say("b7hero console: \(w.debug.consoleText.suffix(2000))")
        say("b7hero issues=\(w.issueCounts.errors)E/\(w.issueCounts.warnings)W activity=\"\(w.activityText)\": "
            + w.session.issuesWithoutTestFailures.map(\.message).joined(separator: " | "))
        Preferences.shared.appearance = .dark
        await shot("dark", settle: 1.5)
        Preferences.shared.appearance = .light
        await shot("light", settle: 1.5)

        // 6. Stop: the device saves.
        w.perform(.stop)
        let stopAt = Date()
        while run.isRunning, !run.isSaved, Date().timeIntervalSince(stopAt) < 200 { await pause(0.5) }
        say("b7hero stop: \(Int(Date().timeIntervalSince(stopAt))) s saved=\(run.isSaved)")
        while run.isRunning, Date().timeIntervalSince(stopAt) < 200 { await pause(0.5) }
        say("b7hero done; launcher running=\(run.isRunning)")
    }

    /// The first file row with this name, depth first.
    private static func find(_ item: NavigatorItem, name: String) -> NavigatorItem? {
        if item.isFile, item.name == name { return item }
        for c in item.children ?? [] { if let f = find(c, name: name) { return f } }
        return nil
    }
    #endif
}
