// The Share popover's model, the same in both IDEs (Device Hub's Share
// button, the device window's More Actions ▸ Share…): make a link (View Only
// or Full Control, how long), copy it, see who is connected, revoke a link,
// stop sharing. Each action runs `ycrun share … --json` off the main thread.

import Foundation
import Observation
import YcodeSimShare
import YcodeSubprocess

@MainActor
@Observable
public final class SharePanelModel {
    /// The device to share and where its display is.
    public struct Target: Equatable, Sendable {
        public var udid: String
        public var name: String
        public var upstream: ShareUpstream
        public init(udid: String, name: String, upstream: ShareUpstream) {
            (self.udid, self.name, self.upstream) = (udid, name, upstream)
        }
    }

    /// Runs ycrun with arguments; returns its status and standard output.
    public typealias Runner = @Sendable ([String]) async -> (status: Int32, output: String)

    public private(set) var target: Target?
    public var mode: ShareMode = .watch
    public var expiry: TimeInterval = ShareDuration.defaultSeconds
    /// Share on the network (every interface, TLS) instead of this computer only.
    public var onNetwork = false
    public private(set) var listing: ShareListing?
    /// The link made last (it has the URL; the server cannot show it again).
    public private(set) var lastLink: ShareLinkInfo?
    public private(set) var busy = false
    public private(set) var failure: String?
    /// "Copied" shows for a moment after Copy Link.
    public private(set) var copied = false
    @ObservationIgnored public var runner: Runner
    @ObservationIgnored public var copyToPasteboard: (String) -> Void = { _ in }

    public init(runner: Runner? = nil) {
        self.runner = runner ?? SharePanelModel.ycrunRunner()
    }

    public func show(_ t: Target?) {
        guard t != target else { return }
        target = t
        listing = nil
        lastLink = nil
        failure = nil
        copied = false
    }

    // MARK: State the views show

    public var isShared: Bool { listing != nil }
    public var activeLinks: [ShareLinkInfo] { (listing?.links ?? []).filter { $0.state == .active } }
    public var viewers: [ShareViewerInfo] { listing?.viewers ?? [] }
    public var fingerprint: String? { listing?.server.fingerprint }
    /// What decides the popover's height (rows shown, notes, the failure):
    /// a pop-up that cannot grow is shown again at its new size when it changes.
    public var layoutKey: String {
        [target?.udid ?? "-", isShared ? "s" : "n", lastLink == nil ? "0" : "1", failure == nil ? "0" : "1",
         onNetwork ? "w" : "l", "\(activeLinks.count)", "\(viewers.count)", fingerprint == nil ? "0" : "1"].joined(separator: ".")
    }
    /// "Shared on this Mac" / "Shared on your network at …".
    public var summary: String {
        guard let s = listing?.server else { return "Not shared" }
        let n = viewers.count
        let who = n == 0 ? "No one is connected" : n == 1 ? "1 person connected" : "\(n) people connected"
        return (s.scheme == "https" ? "Shared on your network" : "Shared on this computer") + " · " + who
    }

    public nonisolated static func expiryTitle(_ s: TimeInterval) -> String { ShareDuration.describe(s).capitalizedFirst }

    public nonisolated static func remaining(_ until: Date, now: Date = Date()) -> String {
        let s = until.timeIntervalSince(now)
        if s <= 0 { return "Expired" }
        if s < 60 { return "Expires in less than a minute" }
        if s < 3600 { return "Expires in \(Int(s / 60)) min" }
        let h = Int(s / 3600), m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
        return "Expires in \(h) h" + (m > 0 ? " \(m) min" : "")
    }

    // MARK: Actions

    /// Asks the server for its links and viewers (nothing when the device is not shared).
    public func refresh() async {
        guard let t = target else { return }
        let r = await runner(["share", "list", t.udid, "--json"])
        struct Out: Decodable { var shares: [ShareListing]? }
        if r.status == 0, let o = try? ShareJSON.decoder.decode(Out.self, from: Data(r.output.utf8)) {
            listing = o.shares?.first
        } else {
            listing = nil
        }
    }

    /// Creates a link with the chosen mode and expiry (starting the server
    /// first when needed) and copies it.
    public func createLink() async {
        guard let t = target, !busy else { return }
        busy = true
        failure = nil
        defer { busy = false }
        var args = ["share", "start", "--udid", t.udid, "--name", t.name, "--mode", mode.rawValue, "--expires", "\(Int(expiry))", "--json"]
        switch t.upstream {
        case .socket(let p): args += ["--socket", p]
        case .ssh(let d, let s): args += ["--ssh", d, "--remote-socket", s]
        case .link(let h, let d): args += ["--link-host", h, "--link-device", d]
        }
        if onNetwork { args += ["--bind", "all"] }
        let r = await runner(args)
        struct Out: Decodable { var ok: Bool?; var link: ShareLinkInfo?; var error: String? }
        let o = try? ShareJSON.decoder.decode(Out.self, from: Data(r.output.split(separator: "\n").last.map(String.init)?.utf8 ?? "".utf8))
        guard r.status == 0, let link = o?.link else {
            failure = o?.error ?? "Could not share \(t.name)."
            return
        }
        lastLink = link
        if let url = link.url { copy(url) }
        await refresh()
    }

    public func copy(_ url: String) {
        copyToPasteboard(url)
        copied = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.copied = false
        }
    }

    public func revoke(_ id: String) async {
        guard let t = target else { return }
        let r = await runner(["share", "revoke", t.udid, id, "--json"])
        if r.status != 0 { failure = "Could not revoke the link." }
        if lastLink?.id == id { lastLink = nil }
        await refresh()
    }

    public func stopSharing() async {
        guard let t = target else { return }
        _ = await runner(["share", "stop", t.udid, "--json"])
        lastLink = nil
        listing = nil
    }

    // MARK: ycrun

    /// ycrun: `$YCODE_YCRUN`, next to this program, the app's Helpers folder, else on the PATH.
    public nonisolated static func ycrunPath(executable: String = CommandLine.arguments.first ?? "",
                                             environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let v = environment["YCODE_YCRUN"], !v.isEmpty { return v }
        let me = URL(fileURLWithPath: executable).resolvingSymlinksInPath().deletingLastPathComponent()
        for c in [me.appendingPathComponent("ycrun"), me.deletingLastPathComponent().appendingPathComponent("Helpers/ycrun")]
            where FileManager.default.isExecutableFile(atPath: c.path) { return c.path }
        return ProcessCommandRunner.resolve("ycrun")
    }

    public nonisolated static func ycrunRunner(path: String? = nil) -> Runner {
        let exe = path ?? ycrunPath()
        return { args in
            // `Subprocess`: close-on-exec pipes (with Foundation's `Pipe`, a
            // `share list` started at the same moment kept `share start`'s
            // output open, and the IDE waited for ever) and no blocked
            // signals in the child (the share server it starts can be stopped).
            await Task.detached {
                guard let o = try? Subprocess.run(exe, args, captureStderr: false, timeout: 60) else { return (127, "") }
                return (o.status, o.stdoutText)
            }.value
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
