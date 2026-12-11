import Foundation
import SwiftUI
import YcodeIDECore
import YcodeIDEShell
import YcodeSimControl
import YcodeSimShare
#if os(Linux)
import OVPlatform
#endif

// Share…'s walk (docs/beta7/b7-share.md), started from ShellDriver:
//
//   YCODE_IDE_B7SHARE=<p>  open Device Hub on the stand-in host, start a
//                          device, open More Actions ▸ Share…, pick Full
//                          Control, Create Link (the real `ycrun share start`,
//                          `$YCODE_YCRUN` or next to ycode-ide), read the page
//                          through the link, then Stop Sharing. Photographs
//                          <p>-share-*.png; prints "share: …" lines and
//                          "share: ok" or "share: FAILED …". With
//                          YCODE_IDE_B7SHARE_HOLD=<s> it waits that long with
//                          the link open (a browser can use it) before stopping;
//                          the link is printed as "share: link <url>".

#if os(Linux)
@MainActor
enum B7ShareDriver {
    static var say: (String) -> Void { ShellDriver.say }
    static var window: Int { OpenViewsAutomation.windowIndex(sceneID: ShellAppModel.deviceHubWindowID) ?? 1 }
    static func frame(_ name: String) -> CGRect? { OpenViewsAutomation.identifiedFrames(window)[name] }

    static func click(_ name: String, button: Int = 1) async -> Bool {
        guard let f = frame(name) else { say("share: no target \(name)"); return false }
        await OpenViewsAutomation.click(at: CGPoint(x: f.midX, y: f.midY), window: window, button: button)
        await ShellDriver.pause(0.5)
        return true
    }

    /// A text in a pop-up (the menu, the popover: their views live in the
    /// pop-up's own graph, not in the window's identified frames).
    static func popupText(_ text: String) -> CGRect? {
        OpenViewsAutomation.texts(window).first { $0.inPopup && $0.text == text }?.frame
    }

    static func clickPopup(_ text: String) async -> Bool {
        guard let f = popupText(text) else { say("share: no pop-up text \(text)"); return false }
        await OpenViewsAutomation.click(at: CGPoint(x: f.midX, y: f.midY), window: window)
        await ShellDriver.pause(0.5)
        return true
    }

    static func shot(_ prefix: String, _ name: String) async {
        await ShellDriver.pause(0.6)
        say("share \(name): " + OpenViewsAutomation.screenshotWithPopups(window, to: "\(prefix)-share-\(name).png"))
    }

    static func waitFor(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { return false }
            await ShellDriver.pause(0.25)
        }
        return true
    }

    static func run(_ app: ShellAppModel, prefix: String) async {
        var failures: [String] = []
        func check(_ ok: Bool, _ what: String) {
            say("share: \(what) \(ok ? "yes" : "NO")")
            if !ok { failures.append(what) }
        }
        if ShellDriver.env["OV_COLOR_SCHEME"] == "dark" {
            // The headless back end has no desktop setting to follow:
            // Settings ▸ Appearance Dark for this run only (a volatile
            // domain, never written to the preferences file).
            UserDefaults.standard.setVolatileDomain(["Ycode.appearance": Preferences.Appearance.dark.rawValue], forName: UserDefaults.argumentDomain)
            NotificationCenter.default.post(name: Preferences.didChange, object: Preferences.shared)
        }
        let hub = app.deviceHub
        let standIn = DeviceHubStandInBackend(bootSeconds: 0.5)
        hub.backend = standIn
        app.performMenuAction("showDevices:")
        check(await waitFor(10) { OpenViewsAutomation.windowIndex(sceneID: ShellAppModel.deviceHubWindowID) != nil }, "hub window shown")
        check(await waitFor(20) { hub.loaded && !hub.devices.isEmpty }, "devices listed")
        guard let d = hub.devices.first else { say("share: FAILED no device"); return }
        _ = await click("hub row \(d.name)")
        hub.start(d)
        check(await waitFor(30) { hub.refresh(); return hub.devices.first { $0.id == d.id }?.state == "running" }, "\(d.name) running")
        await ShellDriver.pause(1)

        // More Actions ▸ Share…. (A second click when the first only
        // focused the window; the pop-up count and texts go to the log.)
        var more: [String] = []
        for attempt in 1...2 where !more.contains(SharePopoverSpec.menuTitle) {
            _ = await click("hub more")
            _ = await waitFor(5) { popupText(SharePopoverSpec.menuTitle) != nil }
            more = OpenViewsAutomation.texts(window).filter(\.inPopup).map(\.text)
            say("share: More Actions click \(attempt): \(OpenViewsAutomation.openPopupCount) pop-ups, frames \(OpenViewsAutomation.popupFrames(window)), hub more at \(frame("hub more").map { "\($0)" } ?? "nil")")
        }
        check(more.contains(SharePopoverSpec.menuTitle), "More Actions has Share… \(more)")
        if !(await clickPopup(SharePopoverSpec.menuTitle)) {
            if OpenViewsAutomation.openPopupCount > 0 {
                OpenViewsAutomation.press(.escape, window: window)
                await ShellDriver.pause(1)
            }
            DeviceHubSharing.shared.open(hub.selected, in: hub)
        }
        let sharing = DeviceHubSharing.shared
        check(await waitFor(10) { sharing.shown && popupText(SharePopoverSpec.createTitle) != nil },
              "the Share popover is shown (shown \(sharing.shown), \(OpenViewsAutomation.openPopupCount) pop-ups)")
        check(sharing.panel.target?.name == d.name, "it shares \(d.name)")
        await shot(prefix, "new")

        // Full Control, then Create Link.
        _ = await clickPopup(ShareMode.control.title)
        check(sharing.panel.mode == .control, "Full Control chosen")
        let base = sharing.panel.runner
        sharing.panel.runner = { args in
            let t0 = Date()
            let r = await base(args)
            let line = "share: ycrun \(args.prefix(2).joined(separator: " ")) → \(r.status) in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s"
            if args.count > 1, args[1] != "list" { await MainActor.run { say(line) } }
            return r
        }
        check(await clickPopup(SharePopoverSpec.createTitle), "Create Link clicked")
        check(await waitFor(20) { sharing.panel.lastLink != nil || sharing.panel.failure != nil }, "a link was made (\(sharing.panel.failure ?? "ok"))")
        _ = await waitFor(8) { !sharing.panel.activeLinks.isEmpty }
        let url = sharing.panel.lastLink?.url ?? ""
        say("share: link \(url)")
        check(url.hasPrefix("http://127.0.0.1:"), "the link is local")
        check(OpenViewsClipboard.string == url, "the link was copied")
        await shot(prefix, "link")

        // The page through the link.
        if let base = url.split(separator: "#").first, let u = URL(string: String(base)),
           let data = try? Data(contentsOf: u) {
            check(String(decoding: data, as: UTF8.self).contains("viewer.js"), "the link serves the viewer")
        } else {
            check(false, "the link serves the viewer")
        }
        if let hold = Double(ShellDriver.env["YCODE_IDE_B7SHARE_HOLD"] ?? ""), hold > 0 {
            say("share: holding \(Int(hold)) s")
            let end = Date().addingTimeInterval(hold)
            var shotViewers = false
            while Date() < end {
                await ShellDriver.pause(1)
                if !shotViewers, !sharing.panel.viewers.isEmpty {
                    shotViewers = true
                    await ShellDriver.pause(3)
                    await shot(prefix, "viewers")
                }
            }
            say("share: viewers \(sharing.panel.viewers.map(\.client))")
        }

        // Stop Sharing.
        check(await clickPopup(SharePopoverSpec.stopTitle), "Stop Sharing clicked")
        check(await waitFor(10) { !sharing.panel.isShared }, "sharing stopped")
        await shot(prefix, "stopped")
        sharing.shown = false
        hub.shutDown(d)
        say(failures.isEmpty ? "share: ok" : "share: FAILED \(failures)")
    }
}
#endif
