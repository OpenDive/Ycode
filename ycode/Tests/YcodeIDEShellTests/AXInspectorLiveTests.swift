// The Accessibility Inspector on a live Ycode simulator (B7-AXINSPECT;
// docs/beta7/b7-axinspect.md "Live run"): the window model over
// `AXInspectorLiveSource` lists the booted device with the app under Ycode's
// UI agent, takes its hierarchy and picture, performs Activate, runs every
// audit, writes the HTML report, and says so when the home screen is in front.
//
// Runs only with YCODE_AXINSPECT_LIVE=1 on a simulator host with a booted
// device and an app opened with `ycrun ui launch <bundle id>` (ycrun's own
// settings: YCRUN_CONFIG_DIR, YCODE_DATA, YCODE_SIM_RUNTIME):
//   YCODE_AXINSPECT_LABEL   an element to activate (default "General")
//   YCODE_AXINSPECT_REPORT  a folder for the report, the hierarchy and timings

import Foundation
import Testing
import YcodeIDECore
import YcodeSimControl
import YcodeSimFeatures

private let live = ProcessInfo.processInfo.environment["YCODE_AXINSPECT_LIVE"] == "1"

@MainActor
@Suite(.enabled(if: live, "set YCODE_AXINSPECT_LIVE=1 on a simulator host with a booted device"), .serialized)
struct AXInspectorLiveTests {
    let env = ProcessInfo.processInfo.environment

    func save(_ name: String, _ text: String) {
        guard let dir = env["YCODE_AXINSPECT_REPORT"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: URL(fileURLWithPath: dir + "/" + name))
    }

    func timed<T>(_ what: String, _ log: inout [String], _ body: () async throws -> T) async rethrows -> T {
        let t0 = Date()
        let r = try await body()
        log.append("\(what): \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        return r
    }

    @Test func inspectAuditAndHomeScreen() async throws {
        var log: [String] = []
        let source = AXInspectorLiveSource()
        let m = AXInspectorModel(source: source)
        await timed("targets and first snapshot", &log) { await m.refreshTargets() }
        let t = try #require(m.target, "no booted device: \(m.status)")
        log.append("target: \(t.title) · \(t.subtitle) (\(t.id))")
        let s = try #require(m.snapshot, "no snapshot: \(m.unavailable ?? "-")")
        log.append("snapshot: \(s.info.appName) \(s.info.screenWidth)x\(s.info.screenHeight) pt, \(s.allElements.count) elements, "
                   + "\(s.navigationOrder.count) in VoiceOver order; content size \(s.info.contentSize ?? "-")")
        #expect(s.navigationOrder.count > 3)
        let px = try #require(m.pixels, "no screenshot")
        log.append("screenshot: \(px.width)x\(px.height) px, scale \(px.scale)")
        #expect(abs(px.scale - s.info.scale) < 0.01)
        if let e = try? JSONEncoder().encode(s) { save("hierarchy.json", String(decoding: e, as: UTF8.self)) }

        // Settings as the device has them.
        log.append("settings: reduce motion \(m.settings.isOn(.reduceMotion)), content size \(m.settings.contentSize.rawValue)")

        // The audit on the live screen and its picture.
        let run = try #require(await timed("audit (all checks)", &log) { await m.runAudit() })
        log.append("audit: \(run.summary)")
        for i in run.issues.prefix(12) { log.append("  \(i.kind.title): \(i.elementID) \(i.title)") }
        let html = m.reportHTML()
        #expect(html.contains(s.info.appName))
        save("report.html", html)

        // Select an element by its label and activate it.
        let label = env["YCODE_AXINSPECT_LABEL"] ?? "General"
        let el = try #require(s.navigationOrder.first { $0.label == label }, "no element \(label)")
        m.select(el.id)
        await timed("Activate \(label)", &log) { await m.perform(.activate) }
        log.append("status: \(m.status)")
        #expect(m.status.hasPrefix("Activate"))
        #expect(m.snapshot != nil && m.snapshot != s)

        // The home screen: SpringBoard is not readable yet, and the window says so.
        let device = String(t.id.split(separator: "/").last ?? "")
        let r = try SimAgentClient(env: source.makeEnvironment(), device: device).act(.press(.home, seconds: 0))
        log.append("press home: \(r.message)")
        // The app goes to the background shortly after the press.
        await timed("snapshot with the home screen in front", &log) {
            for _ in 0..<15 {
                await m.reload()
                if m.unavailable != nil { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        log.append("home screen: \(m.unavailable ?? "-")")
        #expect(m.snapshot == nil && m.unavailable == AXInspectorConstants.homeScreen)
        save("live.txt", log.joined(separator: "\n") + "\n")
        print(log.joined(separator: "\n"))
    }
}
