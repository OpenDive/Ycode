// The share server (`ycrun share serve`, started by `ycrun share start`): one
// process per shared device. It serves the built-in web viewer, takes the
// viewers' WebSockets (a link's token first), relays the device's display
// stream to them (ShareRelay), and answers `ycrun share` on a control socket
// in its state folder.
//
// Security: links are 256-bit random tokens that travel in the URL's
// fragment; the server keeps only their SHA-256 and compares in constant
// time. A link is watch-only or full control, expires (1 h by default) and
// can be revoked; viewers of an expired or revoked link are disconnected
// within a second. The server listens on 127.0.0.1 by default (plain HTTP,
// with the Host header checked against DNS rebinding); on any other address
// only over TLS with a self-signed certificate people check by fingerprint.
// Failed tokens are limited to 10 a minute per address. The state folder is
// 0700; the control socket 0600.

import Foundation
import YcodeDisplayStream
import YcodeSimLink
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Where share servers keep their state: `$YCODE_SHARE_HOME`, else
/// `$XDG_CONFIG_HOME/ycode/share`, else `~/.config/ycode/share`.
public enum ShareFolders {
    public static func root(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let d = environment["YCODE_SHARE_HOME"], d.hasPrefix("/") { return URL(fileURLWithPath: d) }
        let base = environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory() + "/.config"
        return URL(fileURLWithPath: base).appendingPathComponent("ycode/share")
    }

    /// A device's folder (its UDID, or another safe key).
    public static func device(_ key: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        root(environment: environment).appendingPathComponent(safe(key))
    }

    public static func safe(_ key: String) -> String {
        let s = String(key.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? Character($0) : "_" })
        return s.isEmpty ? "device" : String(s.prefix(80))
    }

    public static let serverFile = "server.json"
    public static let controlSocket = "control.sock"
    public static let logFile = "server.log"
}

/// The monotonic clock (ns) the device's display server also uses.
public func shareMonotonicNanoseconds() -> UInt64 {
    var ts = timespec()
    clock_gettime(CLOCK_MONOTONIC, &ts)
    return UInt64(ts.tv_sec) * 1_000_000_000 + UInt64(ts.tv_nsec)
}

/// A viewer's outgoing queue and its writer thread. Frames and sound may be
/// dropped when the browser falls behind (the relay then resynchronizes on a
/// full frame); everything else is always delivered.
final class ShareOutbox: @unchecked Sendable {
    enum Kind { case control, frame, audio }
    private enum Item { case binary([UInt8], Kind), text(String) }
    let ws: ShareWSConnection
    private let cond = NSCondition()
    private var queue: [Item] = []
    private var frames = 0, audio = 0
    private var closed = false
    static let frameLimit = 3
    static let audioLimit = 40

    init(_ ws: ShareWSConnection) {
        self.ws = ws
        let t = Thread { [weak self] in self?.run() }
        t.name = "share-viewer-writer"
        t.start()
    }

    func push(_ bytes: [UInt8], _ kind: Kind) -> Bool {
        cond.lock()
        defer { cond.unlock() }
        guard !closed else { return false }
        if kind == .frame { guard frames < Self.frameLimit else { return false }; frames += 1 }
        if kind == .audio { guard audio < Self.audioLimit else { return false }; audio += 1 }
        queue.append(.binary(bytes, kind))
        cond.signal()
        return true
    }

    func push(text: String) {
        cond.lock()
        defer { cond.unlock() }
        guard !closed else { return }
        queue.append(.text(text))
        cond.signal()
    }

    func close() {
        cond.lock()
        closed = true
        cond.signal()
        cond.unlock()
    }

    private func run() {
        while true {
            cond.lock()
            while queue.isEmpty && !closed { cond.wait() }
            if queue.isEmpty && closed { cond.unlock(); return }
            let item = queue.removeFirst()
            cond.unlock()
            do {
                switch item {
                case .binary(let b, let kind):
                    try ws.send(.binary(b))
                    cond.lock()
                    if kind == .frame { frames -= 1 }
                    if kind == .audio { audio -= 1 }
                    cond.unlock()
                case .text(let t):
                    try ws.send(.text(t))
                }
            } catch {
                close()
                ws.close(code: 1011, reason: "send failed")
                return
            }
        }
    }
}

public struct ShareServerConfig: Sendable {
    public var device: String
    public var deviceName: String
    public var upstream: ShareUpstream
    /// `127.0.0.1` (default), `0.0.0.0`, an interface's address or name.
    public var bind = "127.0.0.1"
    public var port = 0
    /// TLS even on loopback (it is always on elsewhere).
    public var tls = false
    /// The host links name; nil: the bind address, or this machine's first LAN address for 0.0.0.0.
    public var advertise: String?
    public var stateFolder: URL
    /// Test hook: the viewer's autotest report is written here (POST /report).
    public var testReport: String?
    /// Exit after this long with no active link and no viewer.
    public var idleExit: TimeInterval = 15 * 60
    public var videoQP = 24

    public init(device: String, deviceName: String, upstream: ShareUpstream, stateFolder: URL) {
        self.device = device
        self.deviceName = deviceName
        self.upstream = upstream
        self.stateFolder = stateFolder
    }
}

public enum ShareAddresses {
    public static func isLoopback(_ host: String) -> Bool { host == "127.0.0.1" || host == "localhost" || host.hasPrefix("127.") || host == "::1" }

    /// This machine's IPv4 addresses by interface (loopback left out).
    public static func interfaces() -> [(name: String, address: String)] {
        var out: [(String, String)] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let i = p {
            defer { p = i.pointee.ifa_next }
            guard let a = i.pointee.ifa_addr, a.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let flags = Int32(i.pointee.ifa_flags)
            guard flags & Int32(IFF_UP) != 0, flags & Int32(IFF_LOOPBACK) == 0 else { continue }
            var sin = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            var buf = [CChar](repeating: 0, count: 64)
            inet_ntop(AF_INET, &sin.sin_addr, &buf, 64)
            let address = String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            out.append((String(cString: i.pointee.ifa_name), address))
        }
        return out
    }

    /// The address to bind for what people typed: `localhost`, `all`, an address, or an interface name.
    public static func resolveBind(_ s: String) -> String? {
        switch s {
        case "", "localhost", "loopback": return "127.0.0.1"
        case "all", "any", "*", "0.0.0.0": return "0.0.0.0"
        default:
            if ShareTLSIdentity.ipv4Bytes(s) != nil { return s }
            return interfaces().first { $0.name == s }?.address
        }
    }
}

public final class ShareServer: @unchecked Sendable {
    public let config: ShareServerConfig
    public private(set) var info: ShareServerInfo!
    let relay: ShareRelay
    let log: (String) -> Void
    private var listener: LinkListener?
    private var control: DisplayListener?
    private var identity: ShareTLSIdentity?
    private let lock = NSLock()
    private var links: [ShareLink] = []
    private struct Viewer { var info: ShareViewerInfo; var outbox: ShareOutbox; var ws: ShareWSConnection }
    private var viewers: [Int: Viewer] = [:]
    private var nextViewer = 1
    private var failures: [String: [Date]] = [:]
    private var stopping = false
    private var lastBusy = Date()
    private let done = NSCondition()
    private var finished = false
    /// Called once the server stops (the daemon exits).
    public var onStop: (() -> Void)?

    public init(config: ShareServerConfig, log: @escaping (String) -> Void = { _ in }) {
        self.config = config
        self.log = log
        let opener = ShareUpstreamOpener(config.upstream, stateFolder: config.stateFolder)
        relay = ShareRelay(opener: opener, log: log)
        relay.videoQP = config.videoQP
    }

    // MARK: Starting and stopping

    public func start() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: config.stateFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        _ = chmod(config.stateFolder.path, 0o700)
        guard let bind = ShareAddresses.resolveBind(config.bind) else { throw DisplaySocketError(message: "no interface or address named \(config.bind)") }
        let loopback = ShareAddresses.isLoopback(bind)
        let advertised = config.advertise ?? (bind == "0.0.0.0" ? ShareAddresses.interfaces().first?.address ?? "127.0.0.1" : bind)
        let tls = config.tls || !loopback
        if tls {
            let names = Array(NSOrderedSet(array: [advertised] + (bind == "0.0.0.0" ? ShareAddresses.interfaces().map(\.address) : [bind])
                + ["localhost", "127.0.0.1"])) as? [String] ?? [advertised]
            identity = try ShareTLSIdentity.load(folder: ShareFolders.root(), names: names)
        }
        let l = try LinkListener(host: bind, port: config.port)
        listener = l
        let controlPath = config.stateFolder.appendingPathComponent(ShareFolders.controlSocket).path
        control = try DisplayListener(address: .unix(controlPath))
        info = ShareServerInfo(device: config.device, deviceName: config.deviceName, pid: getpid(), bind: bind, port: l.port,
                               scheme: tls ? "https" : "http", advertisedHost: advertised, fingerprint: identity?.fingerprint,
                               started: Date(), upstream: config.upstream.description)
        try writeInfo()
        log("share: serving \(config.deviceName) at \(info.baseURL) (\(tls ? "TLS, certificate SHA-256 \(identity!.fingerprint)" : "plain HTTP, this machine only"))")
        spawn("share-accept") { [self] in acceptLoop(l) }
        spawn("share-control") { [self] in controlLoop() }
        spawn("share-clock") { [self] in clockLoop() }
    }

    private func spawn(_ name: String, _ body: @escaping @Sendable () -> Void) {
        let t = Thread(block: body)
        t.name = name
        t.start()
    }

    private func writeInfo() throws {
        let url = config.stateFolder.appendingPathComponent(ShareFolders.serverFile)
        let tmp = config.stateFolder.appendingPathComponent(".server.json.tmp")
        FileManager.default.createFile(atPath: tmp.path, contents: try ShareJSON.prettyEncoder.encode(info), attributes: [.posixPermissions: 0o600])
        _ = rename(tmp.path, url.path)
    }

    /// Ends every viewer, the relay and the listeners; removes the server's files.
    public func stop() {
        let vs = lock.withLock { () -> [Viewer]? in
            guard !stopping else { return nil }
            stopping = true
            return Array(viewers.values)
        }
        guard let vs else { return }
        log("share: stopping")
        for v in vs {
            v.outbox.push(text: "{\"type\":\"ended\",\"reason\":\"stopped\",\"message\":\"Sharing stopped.\"}")
            Thread.sleep(forTimeInterval: 0.05)
            v.outbox.close()
            v.ws.close(code: 1001, reason: "sharing stopped")
        }
        relay.stop()
        listener?.close()
        control?.close()
        try? FileManager.default.removeItem(at: config.stateFolder.appendingPathComponent(ShareFolders.serverFile))
        unlink(config.stateFolder.appendingPathComponent(ShareFolders.controlSocket).path)
        done.lock()
        finished = true
        done.broadcast()
        done.unlock()
        onStop?()
    }

    /// Blocks until `stop`.
    public func wait() {
        done.lock()
        while !finished { done.wait() }
        done.unlock()
    }

    // MARK: Links

    public func createLink(mode: ShareMode, expiresIn: TimeInterval) -> (ShareLinkInfo, token: String) {
        let token = ShareToken.make()
        let now = Date()
        let secs = min(max(expiresIn, 1), ShareDuration.maximumSeconds)
        let link = ShareLink(id: ShareToken.makeID(), mode: mode, created: now, expires: now.addingTimeInterval(secs), tokenHash: ShareToken.hash(token))
        lock.withLock { links.append(link) }
        log("share: link \(link.id) (\(mode.rawValue), \(ShareDuration.describe(secs)))")
        var i = linkInfo(link, now: now)
        i.url = info.url(token: token)
        return (i, token)
    }

    private func linkInfo(_ l: ShareLink, now: Date) -> ShareLinkInfo {
        let n = viewers.values.filter { $0.info.link == l.id }.count
        return ShareLinkInfo(id: l.id, mode: l.mode, created: l.created, expires: l.expires, state: l.state(at: now), viewers: n)
    }

    public func listing() -> ShareListing {
        let now = Date()
        let (ls, vs) = lock.withLock { (links.map { linkInfo($0, now: now) }, viewers.values.map(\.info).sorted { $0.id < $1.id }) }
        return ShareListing(server: info, links: ls, viewers: vs, stream: relay.state)
    }

    /// Revokes a link (`all`: every link); its viewers are disconnected.
    @discardableResult
    public func revoke(_ id: String) -> [String] {
        let ids = lock.withLock { () -> [String] in
            var out: [String] = []
            for i in links.indices where (id == "all" || links[i].id == id) && !links[i].revoked {
                links[i].revoked = true
                out.append(links[i].id)
            }
            return out
        }
        if !ids.isEmpty { log("share: revoked \(ids.joined(separator: ", "))") }
        enforceLinks()
        return ids
    }

    /// The link a token opens (constant-time over every link), with its state.
    func lookup(_ token: String) -> ShareLink? {
        guard ShareToken.isWellFormed(token) else { return nil }
        let h = ShareToken.hash(token)
        return lock.withLock {
            var found: ShareLink?
            for l in links where ShareToken.constantTimeEqual(l.tokenHash, h) { found = l }
            return found
        }
    }

    /// Disconnects viewers whose link expired or was revoked.
    private func enforceLinks() {
        let now = Date()
        let gone = lock.withLock { () -> [(Viewer, ShareLinkState)] in
            var out: [(Viewer, ShareLinkState)] = []
            for v in viewers.values {
                guard let l = links.first(where: { $0.id == v.info.link }) else { continue }
                let s = l.state(at: now)
                if s != .active { out.append((v, s)) }
            }
            return out
        }
        for (v, s) in gone {
            let message = s == .revoked ? "The owner stopped sharing this link." : "This link has expired."
            v.outbox.push(text: ShareJSON.line(["type": "ended", "reason": s.rawValue, "message": message]))
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
                v.outbox.close()
                v.ws.close(code: 4003, reason: s.rawValue)
            }
        }
    }

    private func clockLoop() {
        while !lock.withLock({ stopping }) {
            Thread.sleep(forTimeInterval: 1)
            enforceLinks()
            let now = Date()
            let busy = lock.withLock { !viewers.isEmpty || links.contains { $0.state(at: now) == .active } }
            if busy { lock.withLock { lastBusy = now } }
            let idleFor = now.timeIntervalSince(lock.withLock { lastBusy })
            if idleFor >= config.idleExit {
                log("share: no active link and no viewer for \(Int(idleFor)) s; exiting")
                stop()
                return
            }
        }
    }

    // MARK: Connections

    private func acceptLoop(_ l: LinkListener) {
        while let (c, peer) = l.accept() {
            if lock.withLock({ stopping }) { c.close(); return }
            let address = LinkSockets.describe(peer)
            spawn("share-connection") { [self] in serve(ShareSocketStream(c), address: address) }
        }
    }

    private func serve(_ socket: ShareSocketStream, address: String) {
        socket.setTimeouts(15)
        var stream: ShareByteStream = socket
        if let identity {
            let tls = ShareTLSStream(raw: socket, identity: identity)
            do { try tls.handshake() } catch {
                log("share: TLS handshake from \(address) failed: \(error)")
                socket.close()
                return
            }
            stream = tls
        }
        let reader = ShareReader(stream)
        while true {
            guard let head = reader.take(through: Array("\r\n\r\n".utf8), limit: 16 << 10) else { stream.close(); return }
            guard let request = ShareHTTPRequest.parse(head) else {
                try? stream.write(ShareHTTP.response(400, keepAlive: false))
                stream.close()
                return
            }
            if !hostAllowed(request["host"]) {
                try? stream.write(ShareHTTP.response(421, contentType: "text/plain", body: Array("Wrong host.\n".utf8), keepAlive: false))
                stream.close()
                return
            }
            if request.path == "/ws" {
                webSocket(request, stream: stream, reader: reader, socket: socket, address: address)
                return
            }
            let keepAlive = !request.listContains("connection", "close")
            if request.method == "POST" && request.path == "/report" {
                report(request, reader: reader, stream: stream)
                continue
            }
            guard request.method == "GET" || request.method == "HEAD" else {
                try? stream.write(ShareHTTP.response(405, keepAlive: keepAlive))
                if !keepAlive { stream.close(); return }
                continue
            }
            var answer: [UInt8]
            if let asset = ShareViewerAssets.asset(request.path) {
                answer = ShareHTTP.response(200, contentType: asset.type, body: request.method == "HEAD" ? [] : asset.body, keepAlive: keepAlive)
            } else {
                answer = ShareHTTP.response(404, contentType: "text/plain; charset=utf-8", body: Array("Not found.\n".utf8), keepAlive: keepAlive)
            }
            do { try stream.write(answer) } catch { stream.close(); return }
            answer.removeAll()
            if !keepAlive { stream.close(); return }
        }
    }

    /// On loopback only names of this machine may be in Host (DNS rebinding);
    /// elsewhere TLS and the token protect.
    func hostAllowed(_ host: String?) -> Bool {
        guard ShareAddresses.isLoopback(info.bind) else { return true }
        guard let host else { return false }
        let p = info.port
        return ["127.0.0.1:\(p)", "localhost:\(p)", "[::1]:\(p)"].contains(host.lowercased())
    }

    private func originAllowed(_ origin: String?, host: String?) -> Bool {
        guard let origin, origin != "null" else { return true }  // not a browser, or a browser's opaque origin with the token
        guard let host else { return false }
        return origin.lowercased() == "\(info.scheme)://\(host.lowercased())"
    }

    private func tooManyFailures(_ address: String) -> Bool {
        let ip = String(address.split(separator: ":").first ?? "")
        return lock.withLock {
            let now = Date()
            failures[ip] = (failures[ip] ?? []).filter { now.timeIntervalSince($0) < 60 }
            return (failures[ip]?.count ?? 0) >= 10
        }
    }

    private func noteFailure(_ address: String) {
        let ip = String(address.split(separator: ":").first ?? "")
        lock.withLock { failures[ip, default: []].append(Date()) }
    }

    private struct ViewerHello: Decodable {
        var type: String
        var token: String
        var decoders: [String]?
        var audio: [String]?
        var downscale: Int?
        var client: String?
    }

    private func webSocket(_ request: ShareHTTPRequest, stream: ShareByteStream, reader: ShareReader, socket: ShareSocketStream, address: String) {
        if tooManyFailures(address) {
            try? stream.write(ShareHTTP.response(429, keepAlive: false))
            stream.close()
            return
        }
        guard originAllowed(request["origin"], host: request["host"]) else {
            try? stream.write(ShareHTTP.response(403, keepAlive: false))
            stream.close()
            return
        }
        let (response, status) = ShareHTTP.upgrade(request)
        guard let response else {
            try? stream.write(ShareHTTP.response(status, keepAlive: false))
            stream.close()
            return
        }
        do { try stream.write(response) } catch { stream.close(); return }
        let ws = ShareWSConnection(stream: stream, reader: reader, isServer: true, maxMessage: 64 << 10)
        // The first message must be the hello with the token, within the 15 s timeout.
        guard case .text(let text)? = ws.receive(),
              let hello = try? JSONDecoder().decode(ViewerHello.self, from: Data(text.utf8)), hello.type == "hello" else {
            ws.close(code: 4000, reason: "expected a hello")
            return
        }
        guard let link = lookup(hello.token) else {
            noteFailure(address)
            log("share: \(address) offered a token that opens no link")
            try? ws.send(.text(ShareJSON.line(["type": "ended", "reason": "unknown", "message": "This link is not valid."])))
            ws.close(code: 4001, reason: "unknown link")
            return
        }
        let state = link.state(at: Date())
        guard state == .active else {
            try? ws.send(.text(ShareJSON.line(["type": "ended", "reason": state.rawValue,
                                                "message": state == .revoked ? "The owner stopped sharing this link." : "This link has expired."])))
            ws.close(code: 4003, reason: state.rawValue)
            return
        }
        socket.setReceiveTimeout(0)
        socket.keepAlive()
        let outbox = ShareOutbox(ws)
        let ua = request["user-agent"] ?? hello.client ?? ""
        let id: Int = lock.withLock {
            defer { nextViewer += 1 }
            let v = Viewer(info: ShareViewerInfo(id: nextViewer, link: link.id, mode: link.mode, address: address,
                                                 client: ShareClientName.describe(userAgent: ua), connected: Date()),
                           outbox: outbox, ws: ws)
            viewers[nextViewer] = v
            return nextViewer
        }
        log("share: viewer \(id) (\(link.mode.rawValue)) from \(address), \(ShareClientName.describe(userAgent: ua))")
        let welcome: [String: Any] = ["type": "welcome", "mode": link.mode.rawValue, "expires": ISO8601DateFormatter().string(from: link.expires),
                                      "expiresInSeconds": Int(link.expires.timeIntervalSinceNow), "device": config.deviceName,
                                      "viewer": id, "sameClock": config.upstream.sameClock, "serverNow": shareMonotonicNanoseconds(),
                                      "stream": relay.state]
        outbox.push(text: String(decoding: (try? JSONSerialization.data(withJSONObject: welcome, options: [.sortedKeys])) ?? Data("{}".utf8), as: UTF8.self))
        let viewer = ShareRelayViewer(id: id, mode: link.mode, decoders: Set(hello.decoders ?? ["jpeg"]), audioCodecs: hello.audio ?? [],
                                      deliver: { outbox.push($0, $1) }, notify: { outbox.push(text: $0) })
        viewer.downscale = max(1, min(4, hello.downscale ?? 1))
        relay.add(viewer)
        broadcastViewerCount()
        while let m = ws.receive() {
            switch m {
            case .binary(let b):
                guard let type = b.first, let msg = try? DisplayMessage.decode(type: type, payload: b[1...]) else { continue }
                if case .ping(let token) = msg {
                    _ = outbox.push(Array(DisplayMessage.pong(token: token, serverNanoseconds: shareMonotonicNanoseconds()).encoded().dropFirst(4)), .control)
                } else {
                    relay.input(from: id, msg)
                }
            case .text(let t):
                guard let o = try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String: Any], let type = o["type"] as? String else { continue }
                switch type {
                case "resume": relay.resume()
                case "audio": relay.update(id) { $0.wantsAudio = (o["on"] as? Bool) ?? false }
                case "downscale": relay.update(id) { $0.downscale = max(1, min(4, (o["value"] as? Int) ?? 1)) }
                default: break
                }
            case .close:
                ws.close()
            }
            if case .close = m { break }
        }
        outbox.close()
        ws.close()
        relay.remove(id)
        lock.withLock { _ = viewers.removeValue(forKey: id) }
        log("share: viewer \(id) left")
        broadcastViewerCount()
    }

    private func broadcastViewerCount() {
        let vs = lock.withLock { Array(viewers.values) }
        let line = ShareJSON.line(["type": "viewers", "count": "\(vs.count)"])
        for v in vs { v.outbox.push(text: line) }
    }

    /// The viewer's autotest report (only when the server was started with a report file).
    private func report(_ request: ShareHTTPRequest, reader: ShareReader, stream: ShareByteStream) {
        let length = Int(request["content-length"] ?? "") ?? -1
        guard let path = config.testReport, length >= 0, length <= 1 << 20, let body = reader.take(length),
              let o = try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Any],
              let token = o["token"] as? String, lookup(token) != nil else {
            try? stream.write(ShareHTTP.response(403, keepAlive: false))
            stream.close()
            return
        }
        var clean = o
        clean["token"] = nil
        if let data = try? JSONSerialization.data(withJSONObject: clean, options: [.sortedKeys, .prettyPrinted]) {
            FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600])
            log("share: wrote the viewer's test report to \(path)")
        }
        try? stream.write(ShareHTTP.response(204))
    }

    // MARK: Control socket

    private func controlLoop() {
        guard let control else { return }
        while let c = control.accept() {
            if lock.withLock({ stopping }) { c.close(); return }
            spawn("share-control-connection") { [self] in
                let s = ShareSocketStream(c)
                s.setTimeouts(10)
                let r = ShareReader(s)
                guard let line = r.take(through: [0x0A], limit: 64 << 10),
                      let req = try? ShareJSON.decoder.decode(ShareControlRequest.self, from: Data(line)) else {
                    try? s.write(Array((ShareJSON.line(ShareControlResponse.failure("a bad request")) + "\n").utf8))
                    s.close()
                    return
                }
                let response = answer(req)
                try? s.write(Array((ShareJSON.line(response) + "\n").utf8))
                s.close()
                if req.op == "stop" { stop() }
            }
        }
    }

    public func answer(_ req: ShareControlRequest) -> ShareControlResponse {
        switch req.op {
        case "link":
            let (link, _) = createLink(mode: req.mode ?? .watch, expiresIn: req.expiresIn ?? ShareDuration.defaultSeconds)
            return ShareControlResponse(ok: true, link: link)
        case "list":
            return ShareControlResponse(ok: true, listing: listing())
        case "revoke":
            guard let id = req.id else { return .failure("revoke needs a link id or `all`") }
            let ids = revoke(id)
            if ids.isEmpty && id != "all" { return .failure("no active link \(id)") }
            return ShareControlResponse(ok: true, revoked: ids)
        case "stop":
            return ShareControlResponse(ok: true)
        default:
            return .failure("unknown op \(req.op)")
        }
    }
}
