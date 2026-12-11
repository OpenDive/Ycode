import Foundation
import Testing
@testable import YcodeSimControl
import YcodeSimShare

/// `ycrun share` (docs/beta7/b7-share.md): start runs the built ycrun's
/// `share serve` in the background, then link, list, revoke and stop talk
/// to it over its control socket. The device's display socket is never
/// opened (no one opens a link), so no simulator is needed.
@Suite(.serialized) struct YcrunShareTests {
    /// The ycrun this build made, next to the test bundle.
    static var ycrun: String? {
        if let p = ProcessInfo.processInfo.environment["YCODE_TEST_YCRUN"] { return p }
        var dirs = [Bundle(for: Probe.self).bundleURL.deletingLastPathComponent()]
        dirs += Bundle.allBundles.map { $0.bundleURL.deletingLastPathComponent() }
        dirs.append(Bundle.main.bundleURL)
        dirs.append(URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent())
        return dirs.map { $0.appendingPathComponent("ycrun").path }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    @Test func optionsAndUsage() throws {
        let h = Harness()
        let c = ShareCommands(env: h.env())
        #expect(c.run([]) == YcrunExit.usage)
        #expect(c.run(["bogus"]) == YcrunExit.usage)
        let o = try ShareCommands.Options(["dev", "--mode", "control", "--expires", "30m", "--tls"], valued: ["mode", "expires"])
        #expect(o.positional == ["dev"] && o.tls)
        #expect(try o.mode() == .control && o.expires() == 1800)
        #expect(throws: (any Error).self) { try ShareCommands.Options(["--nope", "x"], valued: ["mode"]) }
        #expect(throws: (any Error).self) { try ShareCommands.Options(["--expires", "9d"], valued: ["expires"]).expires() }
        // Nothing shared: list says so, stop all is fine.
        h.out = []
        var e = h.env()
        e.environment["YCODE_SHARE_HOME"] = h.dir.appendingPathComponent("share").path
        #expect(ShareCommands(env: e).run(["list", "--json"]) == 0)
        #expect(h.out.last == "{\"ok\":true,\"shares\":[]}")
    }

    final class Probe {}

    @Test func startLinkListRevokeStop() throws {
        guard let ycrun = Self.ycrun else { print("YcrunShareTests: no built ycrun next to the tests; skipped"); return }
        let h = Harness()
        var e = h.env()
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ysh-\(UInt32.random(in: 0...UInt32.max))")
        defer { try? FileManager.default.removeItem(at: home) }
        e.environment["YCODE_SHARE_HOME"] = home.path
        e.environment["YCODE_YCRUN"] = ycrun
        e.environment["PATH"] = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        let c = ShareCommands(env: e)
        let socket = home.appendingPathComponent("no-device.sock").path
        #expect(c.run(["start", "--udid", "TEST-1", "--name", "Test Phone", "--socket", socket, "--mode", "control", "--expires", "2h", "--json"]) == 0,
                "\(h.err)")
        struct Started: Decodable { var server: ShareServerInfo; var link: ShareLinkInfo }
        let started = try ShareJSON.decoder.decode(Started.self, from: Data(try #require(h.out.last).utf8))
        defer { kill(started.server.pid, SIGTERM) }
        #expect(started.link.mode == .control && started.server.scheme == "http" && started.server.bind == "127.0.0.1")
        #expect(started.link.url?.hasPrefix("http://127.0.0.1:\(started.server.port)/#") == true)
        #expect(abs(started.link.expires.timeIntervalSince(started.link.created) - 7200) < 2)
        // The page is served.
        let page = try Data(contentsOf: URL(string: "http://127.0.0.1:\(started.server.port)/")!)
        #expect(String(decoding: page, as: UTF8.self).contains("viewer.js"))
        // A second start reuses the server; link makes another.
        #expect(c.run(["start", "--udid", "TEST-1", "--name", "Test Phone", "--socket", socket, "--json"]) == 0)
        #expect(c.run(["link", "TEST-1", "--expires", "15m", "--json"]) == 0)
        #expect(c.run(["list", "TEST-1", "--json"]) == 0)
        struct Listed: Decodable { var shares: [ShareListing] }
        let listed = try ShareJSON.decoder.decode(Listed.self, from: Data(try #require(h.out.last).utf8))
        #expect(listed.shares.count == 1 && listed.shares[0].links.count == 3 && listed.shares[0].server.pid == started.server.pid)
        #expect(c.run(["revoke", "Test Phone", started.link.id]) == 0)
        #expect(h.out.last == "Revoked \(started.link.id).")
        #expect(c.run(["stop", "TEST-1", "--json"]) == 0)
        // The server is this test's child: reap it.
        var gone = false, status: Int32 = 0
        for _ in 0..<50 where !gone {
            gone = waitpid(started.server.pid, &status, WNOHANG) == started.server.pid || kill(started.server.pid, 0) != 0
            if !gone { Thread.sleep(forTimeInterval: 0.1) }
        }
        #expect(gone, "the server ended")
        #expect(c.run(["list", "TEST-1"]) != 0)
    }

    /// The IDE's way (`SharePanelModel.ycrunRunner`): `share start` answers
    /// as soon as the server is up, though the server outlives it (it once
    /// kept a descriptor from the IDE's `Process` and the IDE waited until
    /// the server stopped).
    @Test func panelRunnerReturnsWhileTheServerRuns() async throws {
        guard let ycrun = Self.ycrun else { print("YcrunShareTests: no built ycrun next to the tests; skipped"); return }
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ysr-\(UInt32.random(in: 0...UInt32.max))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let script = home.appendingPathComponent("ycrun.sh")
        try "#!/bin/sh\nYCODE_SHARE_HOME='\(home.path)' exec '\(ycrun)' \"$@\"\n".write(to: script, atomically: true, encoding: .utf8)
        chmod(script.path, 0o755)
        let run = SharePanelModel.ycrunRunner(path: script.path)
        let t0 = Date()
        let r = await run(["share", "start", "--udid", "TEST-2", "--name", "Test Phone", "--socket", home.appendingPathComponent("none.sock").path, "--json"])
        let took = Date().timeIntervalSince(t0)
        struct Started: Decodable { var server: ShareServerInfo }
        let started = try? ShareJSON.decoder.decode(Started.self, from: Data(r.output.utf8))
        defer { if let p = started?.server.pid { kill(p, SIGTERM) } }
        #expect(r.status == 0 && started != nil, "\(r.output)")
        #expect(took < 10, "share start took \(took) s")
        let stop = await run(["share", "stop", "TEST-2", "--json"])
        #expect(stop.status == 0)
    }
}
