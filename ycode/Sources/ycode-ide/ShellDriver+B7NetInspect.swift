import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
import YcodeSimFeatures
#if os(Linux)
import OVPlatform
#endif

// YCODE_IDE_B7NETINSPECT=<prefix>  The Network inspector's Linux window
// (B7-NETINSPECT, docs/beta7/b7-netinspect.md):
//   0. the Debug navigator's Network gauge row on a destination that is not
//      a Ycode simulator: the window with its placeholder;
//   1. YCODE_IDE_NET_DEVICE=<device folder> (a Ycode simulator device on
//      this machine, after an app ran with capture on, or a fixture): the
//      requests; a JSON response, the headers, the timing, an image
//      response; Other Traffic; the filter; Mock This Request… on a JSON
//      request, Apply (mocks.json written), the Mocks pane.
//   Writes <prefix>-<state>.png after each and prints "net: …" lines.
//   YCODE_IDE_NET_KEEP_MOCK=1 leaves the rule in place (the live run then
//   sees the app get the mocked answer); otherwise the walk removes it.

#if os(Linux)
extension ShellDriver {
    static func b7NetInspectWalk(_ app: ShellAppModel, prefix: String) async {
        let m = ShellNetInspectorModel.shared
        m.openWindow = { app.openWindow($0) }
        ShellNetInspectorModel.debugRowSelected("gauge:Network", destination: nil)
        await pause(2.0)
        guard let window = OpenViewsAutomation.windowIndex(sceneID: ShellNetInspectorModel.windowID) else {
            say("net: no Network window")
            return
        }
        func shot(_ state: String) async {
            await pause(0.9)
            say("net \(state): " + OpenViewsAutomation.screenshot(window, to: "\(prefix)-\(state).png"))
        }
        say("net: placeholder=\"\(m.placeholder ?? "-")\" title=\"\(m.title)\" target=\(frame("net placeholder") != nil)")
        await shot("0-placeholder")
        guard let device = env["YCODE_IDE_NET_DEVICE"] else { return }
        let name = env["YCODE_IDE_NET_NAME"] ?? (device as NSString).lastPathComponent
        m.show(store: NetDeviceStore(access: LocalNetAccess(device: device)), device: name)
        for _ in 0..<40 where (m.core?.rows.isEmpty ?? true) { await pause(0.25) }
        guard let core = m.core else { return }
        let rows = core.rows
        say("net: title=\"\(m.title)\" rows=\(rows.count) apps=\(core.apps) status=\"\(core.statusText)\" error=\(core.error ?? "-")")
        for r in rows.prefix(12) {
            say("net: row \(r.method) \(r.url) \(r.statusText) \(NetPresentation.cell(r, .size)) \(NetPresentation.cell(r, .duration)) mock=\(r.mock ?? "-")")
        }
        let json = rows.first { $0.isJSON && $0.state != .failed && $0.method == "GET" } ?? rows.first
        guard let json else { await shot("1-empty"); return }
        m.select(json.id)
        m.setTab(.response)
        say("net: selected \(json.url) response=\(core.responseBodyText(json)?.prefix(60).replacingOccurrences(of: "\n", with: " ") ?? "-")")
        await shot("1-response-json")
        m.setTab(.headers)
        say("net: headers sections=\(core.headerSections(json).map { "\($0.0):\($0.1.count)" })")
        await shot("2-headers")
        m.setTab(.timing)
        say("net: timing \(NetPresentation.timingRows(json).map { "\($0.title)=\(Int($0.ms))" })")
        await shot("3-timing")
        if let img = rows.first(where: { $0.isImage }) {
            m.select(img.id)
            m.setTab(.response)
            say("net: image \(img.url) file=\(m.imageFile(for: img)?.lastPathComponent ?? "-") target=\(frame("net image") != nil)")
            await shot("4-response-image")
        }
        m.setShowSockets(true)
        say("net: other traffic rows=\(core.rows.count) sockets=\(core.rows.filter { $0.kind == .socket }.map { "\($0.remote ?? "?") sent=\($0.bytesSent) received=\($0.bytesReceived)" })")
        await shot("5-other-traffic")
        m.setShowSockets(false)
        m.filter = "secure"
        say("net: filter secure rows=\(core.rows.map(\.url))")
        await shot("6-filter")
        m.filter = ""
        // Mock This Request… → the Mocks pane, the form filled; Apply.
        m.select(json.id)
        m.mockThis(json.id)
        m.editDraft {
            $0.statusText = "200"
            $0.bodyText = "[{\"id\": 99, \"title\": \"Mocked by the Network inspector\", \"done\": true}]"
            $0.delayText = "250"
        }
        say("net: draft url=\(core.draft?.rule.url ?? "-") method=\(core.draft?.rule.method ?? "-") problem=\(core.draft?.problem ?? "none")")
        await shot("7-mock-draft")
        m.applyDraft()
        for _ in 0..<20 where core.mocks.rules.isEmpty { await pause(0.25) }
        let file = NetInspectFiles.directory(device: device) + "/" + NetInspectFiles.mocks
        let written = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        say("net: applied rules=\(core.mocks.rules.map(\.summary)) mocks.json=\(written.count) bytes message=\(m.formMessage ?? "-")")
        await shot("8-mocks")
        if env["YCODE_IDE_NET_KEEP_MOCK"] != "1", let id = core.mocks.rules.first?.id {
            m.removeRule(id)
            await pause(1.0)
            say("net: removed rules=\(core.mocks.rules.count)")
        }
        m.setPane(.requests)
        await shot("9-requests")
    }
}
#endif
