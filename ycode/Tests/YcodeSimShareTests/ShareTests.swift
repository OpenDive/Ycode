import Crypto
import Foundation
import Testing
import YcodeDisplayStream
@testable import YcodeSimShare

/// Links, the certificate, HTTP and WebSocket framing.
struct ShareModelTests {
    @Test func tokensAreLongRandomAndHashed() {
        let a = ShareToken.make(), b = ShareToken.make()
        #expect(a != b)
        #expect(a.count == 43 && ShareToken.isWellFormed(a))
        #expect(!ShareToken.isWellFormed(a + "x") && !ShareToken.isWellFormed("short"))
        #expect(ShareToken.hash(a).count == 64)
        #expect(ShareToken.constantTimeEqual(ShareToken.hash(a), ShareToken.hash(a)))
        #expect(!ShareToken.constantTimeEqual(ShareToken.hash(a), ShareToken.hash(b)))
        #expect(ShareToken.makeID().count == 12)
    }

    @Test func durations() {
        #expect(ShareDuration.parse("90") == 90)
        #expect(ShareDuration.parse("30m") == 1800)
        #expect(ShareDuration.parse("1h") == 3600)
        #expect(ShareDuration.parse("2d") == 172_800)
        #expect(ShareDuration.parse("8d") == nil)
        #expect(ShareDuration.parse("-1h") == nil && ShareDuration.parse("soon") == nil)
        #expect(ShareDuration.describe(3600) == "1 hour" && ShareDuration.describe(900) == "15 minutes" && ShareDuration.describe(86400) == "1 day")
    }

    @Test func linkStates() {
        let now = Date()
        var l = ShareLink(id: "a", mode: .watch, created: now, expires: now.addingTimeInterval(60), tokenHash: "x")
        #expect(l.state(at: now) == .active)
        #expect(l.state(at: now.addingTimeInterval(61)) == .expired)
        l.revoked = true
        #expect(l.state(at: now) == .revoked)
    }

    @Test func clientNames() {
        #expect(ShareClientName.describe(userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Version/18.0 Mobile/15E148 Safari/604.1") == "Safari on iPhone")
        #expect(ShareClientName.describe(userAgent: "Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/537.36 HeadlessChrome/131.0 Safari/537.36") == "Headless Chrome on Linux")
        #expect(ShareClientName.describe(userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7; rv:133.0) Gecko/20100101 Firefox/133.0") == "Firefox on Mac")
    }

    @Test func bindNames() {
        #expect(ShareAddresses.resolveBind("localhost") == "127.0.0.1")
        #expect(ShareAddresses.resolveBind("all") == "0.0.0.0")
        #expect(ShareAddresses.resolveBind("192.0.2.4") == "192.0.2.4")
        #expect(ShareAddresses.resolveBind("no-such-interface-x") == nil)
        #expect(ShareAddresses.isLoopback("127.0.0.1") && !ShareAddresses.isLoopback("0.0.0.0"))
    }

    /// The certificate is DER whose signature verifies with its own key and names the addresses.
    @Test func selfSignedCertificate() throws {
        let id = try ShareTLSIdentity.make(names: ["192.0.2.4", "localhost"])
        let cert = id.certificate
        // Outer SEQUENCE: tbs, algorithm, BIT STRING.
        func element(_ b: [UInt8], at: Int) -> (start: Int, header: Int, length: Int) {
            var n = Int(b[at + 1]), h = 2
            if n & 0x80 != 0 {
                let k = n & 0x7F
                n = 0
                for i in 0..<k { n = n << 8 | Int(b[at + 2 + i]) }
                h = 2 + k
            }
            return (at, h, n)
        }
        let outer = element(cert, at: 0)
        #expect(cert[0] == 0x30 && outer.header + outer.length == cert.count)
        let tbs = element(cert, at: outer.header)
        let tbsBytes = Array(cert[tbs.start..<(tbs.start + tbs.header + tbs.length)])
        let alg = element(cert, at: tbs.start + tbs.header + tbs.length)
        let sig = element(cert, at: alg.start + alg.header + alg.length)
        let sigBytes = Array(cert[(sig.start + sig.header + 1)..<(sig.start + sig.header + sig.length)])
        let signature = try P256.Signing.ECDSASignature(derRepresentation: sigBytes)
        #expect(id.key.publicKey.isValidSignature(signature, for: tbsBytes))
        #expect(tbsBytes.containsSequence([0x87, 0x04, 192, 0, 2, 4]))
        #expect(tbsBytes.containsSequence([0x82, 0x09] + Array("localhost".utf8)))
        #expect(id.fingerprint.split(separator: ":").count == 32)
    }

    @Test func identityIsKeptAndRenewedForNewNames() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ysh-id-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = try ShareTLSIdentity.load(folder: dir, names: ["127.0.0.1"])
        let b = try ShareTLSIdentity.load(folder: dir, names: ["127.0.0.1"])
        #expect(a.fingerprint == b.fingerprint)
        let c = try ShareTLSIdentity.load(folder: dir, names: ["192.0.2.9"])
        #expect(c.fingerprint != a.fingerprint)
        #expect(c.key.rawRepresentation == a.key.rawRepresentation)
        let mode = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("tls-key.raw").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func httpRequestsAndUpgrade() {
        let head = Array("GET /ws?x=1 HTTP/1.1\r\nHost: 127.0.0.1:9\r\nConnection: keep-alive, Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n".utf8)
        let r = ShareHTTPRequest.parse(head)
        #expect(r?.path == "/ws" && r?.query == "x=1" && r?.isWebSocketUpgrade == true)
        // RFC 6455 §1.3's example.
        #expect(ShareHTTP.webSocketAccept("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
        #expect(ShareHTTP.upgrade(r!).status == 101)
        #expect(ShareHTTPRequest.parse(Array("NONSENSE\r\n\r\n".utf8)) == nil)
        let page = String(decoding: ShareHTTP.response(200, contentType: "text/html", body: Array("x".utf8)), as: UTF8.self)
        #expect(page.contains("Content-Security-Policy: default-src 'none'; script-src 'self'"))
        #expect(page.contains("Referrer-Policy: no-referrer") && page.contains("Cache-Control: no-store"))
    }

    @Test func webSocketFramesRoundTrip() throws {
        let pair = try SocketPair()
        let server = ShareWSConnection(stream: pair.a, reader: ShareReader(pair.a), isServer: true)
        let client = ShareWSConnection(stream: pair.b, reader: ShareReader(pair.b), isServer: false)
        let big = [UInt8](repeating: 7, count: 70_000)
        // The socket pair's buffer is smaller than the frame: send from another thread.
        let sender = Thread {
            try? client.send(.binary(big))
            try? client.send(.text("héllo"))
        }
        sender.start()
        #expect(server.receive() == .binary(big))
        #expect(server.receive() == .text("héllo"))
        try server.send(.binary([1, 2, 3]))
        #expect(client.receive() == .binary([1, 2, 3]))
        // An unmasked frame from a client is refused.
        try pair.b.write(ShareWebSocket.frame(opcode: 2, [1]))
        #expect(server.receive() == nil)
    }

    @Test func viewerAssetsAreSelfContained() {
        for p in ["/", "/viewer.js", "/viewer.css", "/icon.svg"] { #expect(ShareViewerAssets.asset(p) != nil) }
        #expect(ShareViewerAssets.asset("/../etc/passwd") == nil)
        let all = ShareViewerAssets.html + ShareViewerAssets.script + ShareViewerAssets.style
        #expect(!all.contains("http://") || !all.contains("<script src=\"http"))
        #expect(!all.contains("https://"))
        #expect(!ShareViewerAssets.html.contains("<script>") && !ShareViewerAssets.html.contains("style=\""))
    }
}

/// The server end to end against a fake device: links, viewers, input, revocation.
@Suite(.serialized) struct ShareServerTests {
    func makeServer(_ device: FakeDevice, tls: Bool = false) throws -> ShareServer {
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("ysh-\(UInt32.random(in: 0...UInt32.max))")
        var c = ShareServerConfig(device: "TEST-UDID", deviceName: "Test Phone", upstream: .socket(path: device.path), stateFolder: state)
        c.tls = tls
        let s = ShareServer(config: c)
        try s.start()
        return s
    }

    func token(_ s: ShareServer, _ mode: ShareMode, seconds: TimeInterval = 3600) -> (ShareLinkInfo, String) {
        s.createLink(mode: mode, expiresIn: seconds)
    }

    @Test func controlViewerSeesFramesAndDrivesTheDevice() throws {
        let device = try FakeDevice()
        defer { device.stop() }
        let s = try makeServer(device)
        defer { s.stop() }
        let (link, t) = token(s, .control)
        #expect(link.url?.hasPrefix("http://127.0.0.1:\(s.info.port)/#") == true)
        let v = try TestViewer(port: s.info.port, token: t)
        let welcome = v.nextText(type: "welcome")
        #expect(welcome?["mode"] as? String == "control")
        let hello = v.nextBinary(type: DisplayMessageType.hello.rawValue)
        #expect(hello != nil)
        #expect(v.nextBinary(type: DisplayMessageType.frame.rawValue) != nil)
        // A touch with the viewer's own numbering; the device sees the relay's.
        try v.send(.input(.touch(sequence: 41, contacts: [TouchContact(finger: 3, phase: .began, x: 10, y: 20)])))
        var frame: [UInt8]?
        for _ in 0..<5 {
            guard let f = v.nextBinary(type: DisplayMessageType.frame.rawValue) else { break }
            let input = UInt32(f[25]) | UInt32(f[26]) << 8 | UInt32(f[27]) << 16 | UInt32(f[28]) << 24
            if input == 41 { frame = f; break }
        }
        #expect(frame != nil, "the frame after the touch carries the viewer's own sequence")
        let inputs = device.snapshot.inputs
        guard case .touch(let seq, let contacts)? = inputs.last else { Issue.record("no touch reached the device"); return }
        #expect(seq != 41 && contacts.first?.finger == 0 && contacts.first?.phase == .began)
        // The listing shows the viewer.
        let l = s.listing()
        #expect(l.viewers.count == 1 && l.viewers[0].mode == .control && l.links[0].viewers == 1)
        // Revoking the link ends the viewer.
        #expect(s.revoke(link.id) == [link.id])
        let ended = v.nextText(type: "ended")
        #expect(ended?["reason"] as? String == "revoked")
        // Its finger was cancelled on the device when it left.
        Thread.sleep(forTimeInterval: 0.5)
        if case .touch(_, let c)? = device.snapshot.inputs.last { #expect(c.first?.phase == .cancelled) } else { Issue.record("no cancel") }
    }

    @Test func watchLinksCannotSendInput() throws {
        let device = try FakeDevice()
        defer { device.stop() }
        let s = try makeServer(device)
        defer { s.stop() }
        let (_, t) = token(s, .watch)
        let v = try TestViewer(port: s.info.port, token: t)
        #expect(v.nextText(type: "welcome")?["mode"] as? String == "watch")
        #expect(v.nextBinary(type: DisplayMessageType.frame.rawValue) != nil)
        try v.send(.input(.button(sequence: 1, button: .home, down: true)))
        #expect(v.nextText(type: "notice") != nil)
        #expect(device.snapshot.inputs.isEmpty)
    }

    @Test func badExpiredAndForeignRequestsAreRefused() throws {
        let device = try FakeDevice()
        defer { device.stop() }
        let s = try makeServer(device)
        defer { s.stop() }
        // A token that opens nothing.
        let bad = try TestViewer(port: s.info.port, token: ShareToken.make())
        #expect(bad.nextText(type: "ended")?["reason"] as? String == "unknown")
        // An expired link.
        let (_, t) = token(s, .control, seconds: 1)
        Thread.sleep(forTimeInterval: 1.2)
        let late = try TestViewer(port: s.info.port, token: t)
        #expect(late.nextText(type: "ended")?["reason"] as? String == "expired")
        // A page asked for by another host name (DNS rebinding) is refused.
        let c = try DisplayConnection.connect(to: .tcp(host: "127.0.0.1", port: UInt16(s.info.port)))
        try c.send(Array("GET / HTTP/1.1\r\nHost: attacker.example:\(s.info.port)\r\n\r\n".utf8))
        let answer = String(decoding: c.receive(max: 4096) ?? [], as: UTF8.self)
        #expect(answer.hasPrefix("HTTP/1.1 421"))
        c.close()
        // Ten failures from one address shut it out for a minute.
        for _ in 0..<10 { _ = try? TestViewer(port: s.info.port, token: ShareToken.make()).nextText(type: "ended") }
        let c2 = try DisplayConnection.connect(to: .tcp(host: "127.0.0.1", port: UInt16(s.info.port)))
        let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        try c2.send(Array("GET /ws HTTP/1.1\r\nHost: 127.0.0.1:\(s.info.port)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n\r\n".utf8))
        #expect(String(decoding: c2.receive(max: 4096) ?? [], as: UTF8.self).hasPrefix("HTTP/1.1 429"))
        c2.close()
    }

    @Test func twoControllersShareTheDeviceWithoutStealingFingers() throws {
        let device = try FakeDevice()
        defer { device.stop() }
        let s = try makeServer(device)
        defer { s.stop() }
        let (_, t) = token(s, .control)
        let a = try TestViewer(port: s.info.port, token: t), b = try TestViewer(port: s.info.port, token: t)
        for v in [a, b] { #expect(v.nextBinary(type: DisplayMessageType.frame.rawValue) != nil) }
        try a.send(.input(.touch(sequence: 1, contacts: [TouchContact(finger: 0, phase: .began, x: 1, y: 1)])))
        Thread.sleep(forTimeInterval: 0.3)
        try b.send(.input(.touch(sequence: 1, contacts: [TouchContact(finger: 0, phase: .began, x: 50, y: 50)])))
        Thread.sleep(forTimeInterval: 0.3)
        guard case .touch(_, let c)? = device.snapshot.inputs.last else { Issue.record("no touch"); return }
        // Both fingers are down, in two slots; b's is the new one.
        #expect(c.count == 2)
        #expect(Set(c.map(\.finger)) == [0, 1])
        #expect(c.first { $0.x == 50 }?.phase == .began && c.first { $0.x == 1 }?.phase == .moved)
    }

    @Test func encodingFollowsTheViewersAndPausesWhenTakenBack() throws {
        let device = try FakeDevice()
        defer { device.stop() }
        let s = try makeServer(device)
        defer { s.stop() }
        let (_, t) = token(s, .watch)
        let a = try TestViewer(port: s.info.port, token: t, decoders: ["h264", "jpeg", "zlib"])
        #expect(a.nextBinary(type: DisplayMessageType.status.rawValue) != nil)
        Thread.sleep(forTimeInterval: 0.3)
        #expect(device.snapshot.hellos.last?.encoding == "h264")
        let b = try TestViewer(port: s.info.port, token: t, decoders: ["jpeg", "zlib"])
        #expect(b.nextBinary(type: DisplayMessageType.status.rawValue) != nil)
        Thread.sleep(forTimeInterval: 0.3)
        #expect(device.snapshot.hellos.last?.encoding == "jpeg")
        // The device's own window takes the display back: the share pauses and does not reconnect by itself.
        let before = device.snapshot.connections
        device.takeOver()
        #expect(a.nextText(type: "paused") != nil)
        Thread.sleep(forTimeInterval: 1.5)
        #expect(device.snapshot.connections == before)
        #expect(s.listing().stream == "paused")
        try a.ws.send(.text("{\"type\":\"resume\"}"))
        Thread.sleep(forTimeInterval: 1.0)
        #expect(device.snapshot.connections == before + 1)
    }

    @Test func controlSocketAndScreenshots() throws {
        let device = try FakeDevice()
        defer { device.stop() }
        let s = try makeServer(device)
        defer { s.stop() }
        let folder = s.config.stateFolder
        let made = try ShareControlClient.request(ShareControlRequest(op: "link", mode: .control, expiresIn: 600), folder: folder)
        #expect(made.ok && made.link?.url != nil && made.link?.mode == .control)
        let listed = try ShareControlClient.request(ShareControlRequest(op: "list"), folder: folder)
        #expect(listed.listing?.links.count == 1)
        #expect(ShareControlClient.server(in: folder)?.port == s.info.port)
        let token = String(made.link!.url!.split(separator: "#").last!)
        let v = try TestViewer(port: s.info.port, token: token)
        #expect(v.nextBinary(type: DisplayMessageType.frame.rawValue) != nil)
        try v.send(.screenshotRequest(token: 77))
        let shot = v.nextBinary(type: DisplayMessageType.screenshot.rawValue)
        #expect(shot.map { Array($0[1..<5]) } == [77, 0, 0, 0])
        let revoked = try ShareControlClient.request(ShareControlRequest(op: "revoke", id: "all"), folder: folder)
        #expect(revoked.revoked?.count == 1)
    }

    /// TLS 1.3 (the only version the server speaks) with a real client: curl fetches a page.
    @Test func tlsWithCurl() throws {
        guard let curl = ["/opt/homebrew/bin/curl", "/usr/local/bin/curl", "/usr/bin/curl", "/bin/curl"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }
        let device = try FakeDevice()
        defer { device.stop() }
        let s = try makeServer(device, tls: true)
        defer { s.stop() }
        #expect(s.info.scheme == "https" && s.info.fingerprint != nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: curl)
        p.arguments = ["-sSk", "--max-time", "10", "https://127.0.0.1:\(s.info.port)/viewer.css"]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let why = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        #expect(p.terminationStatus == 0, "\(why)")
        #expect(String(decoding: data, as: UTF8.self) == ShareViewerAssets.style)
    }
}

/// A connected pair of Unix stream sockets.
final class SocketPair {
    let a: ShareSocketStream, b: ShareSocketStream
    init() throws {
        var fds: [Int32] = [0, 0]
        #if canImport(Glibc)
        guard socketpair(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0, &fds) == 0 else { throw DisplaySocketError("socketpair") }
        #else
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else { throw DisplaySocketError("socketpair") }
        #endif
        a = ShareSocketStream(DisplayConnection(fd: fds[0]))
        b = ShareSocketStream(DisplayConnection(fd: fds[1]))
    }
}

extension Array where Element == UInt8 {
    func containsSequence(_ s: [UInt8]) -> Bool {
        guard s.count <= count else { return false }
        for i in 0...(count - s.count) where self[i..<(i + s.count)].elementsEqual(s) { return true }
        return false
    }
}
