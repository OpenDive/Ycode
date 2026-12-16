import Foundation
import YcodeDisplayStream
@testable import YcodeSimShare

/// A stand-in for `ycode-simd --display-server`: one viewer at a time, a
/// hello, a status, and a whole-screen zlib frame (stored deflate blocks of
/// a solid colour) on every keyframe request and every input event, with the
/// event's sequence as the frame's input sequence.
final class FakeDevice: @unchecked Sendable {
    let path: String
    let listener: DisplayListener
    let width: Int, height: Int
    private let lock = NSLock()
    private(set) var inputs: [DisplayInput] = []
    private(set) var hellos: [DisplayClientHello] = []
    private(set) var keyframeRequests = 0
    private(set) var connections = 0
    private var current: DisplayConnection?
    private var sequence: UInt64 = 0
    private var colour: UInt8 = 0
    var encodings = ["jpeg", "zlib", "h264"]

    init(width: Int = 120, height: Int = 240) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ysf-\(UInt32.random(in: 0...UInt32.max))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        path = dir.appendingPathComponent("d.sock").path
        listener = try DisplayListener(address: .unix(path))
        self.width = width
        self.height = height
        let t = Thread { [weak self] in self?.acceptLoop() }
        t.start()
    }

    func stop() {
        listener.close()
        lock.withLock { current }?.close()
    }

    var snapshot: (inputs: [DisplayInput], hellos: [DisplayClientHello], keyframes: Int, connections: Int) {
        lock.withLock { (inputs, hellos, keyframeRequests, connections) }
    }

    /// Sends the "taken over" notice and closes, as a new viewer elsewhere would cause.
    func takeOver() {
        guard let c = lock.withLock({ current }) else { return }
        try? c.send(.notice(DisplayNotice.takenOver))
        c.close()
    }

    private func acceptLoop() {
        while let c = listener.accept() {
            let old = lock.withLock { () -> DisplayConnection? in
                connections += 1
                defer { current = c }
                return current
            }
            old?.close()
            var h = DisplayServerHello(deviceName: "Test Phone", model: "Test1,1", pixelWidth: width, pixelHeight: height, scale: 1,
                                       encodings: encodings, touch: true, keyboard: true, buttons: ["home", "lock"], rotation: false)
            h.osVersion = "iOS 27.1"
            try? c.send(.hello(h))
            try? c.send(.status(DisplayStatus(phase: "live", uptimeMilliseconds: 1, guestFrames: 1)))
            let t = Thread { [weak self] in self?.receive(c) }
            t.start()
        }
    }

    private func receive(_ c: DisplayConnection) {
        var parser = DisplayMessageParser()
        while let bytes = c.receive(max: 64 << 10) {
            parser.append(bytes)
            while let m = try? parser.next() {
                switch m {
                case .clientHello(let h): lock.withLock { hellos.append(h) }
                case .keyframeRequest:
                    lock.withLock { keyframeRequests += 1 }
                    sendFrame(c, input: lock.withLock { inputs.last?.sequence ?? 0 })
                case .input(let i):
                    lock.withLock { inputs.append(i) }
                    sendFrame(c, input: i.sequence)
                case .screenshotRequest(let token):
                    try? c.send(.screenshot(token: token, png: [0x89, 0x50, 0x4E, 0x47]))
                default: break
                }
            }
        }
    }

    private func sendFrame(_ c: DisplayConnection, input: UInt32) {
        let (seq, col) = lock.withLock { () -> (UInt64, UInt8) in
            sequence += 1
            colour = colour &+ 97
            return (sequence, colour)
        }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for i in stride(from: 0, to: pixels.count, by: 4) { pixels[i] = col; pixels[i + 1] = 200 &- col; pixels[i + 2] = 180 }
        let tile = DisplayTile(x: 0, y: 0, width: width, height: height, data: FakeDevice.storedZlib(pixels))
        let f = DisplayFrame(sequence: seq, guestFrame: seq, serverNanoseconds: shareMonotonicNanoseconds(), inputSequence: input,
                             width: width, height: height, encoding: .zlibBGRA, isFull: true, tiles: [tile])
        try? c.send(.frame(f))
    }

    /// RFC 1950 around stored (uncompressed) RFC 1951 blocks.
    static func storedZlib(_ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01]
        var at = 0
        repeat {
            let n = min(65535, data.count - at)
            let final: UInt8 = at + n >= data.count ? 1 : 0
            out += [final, UInt8(n & 0xFF), UInt8(n >> 8), UInt8(~n & 0xFF), UInt8((~n >> 8) & 0xFF)]
            out += data[at..<(at + n)]
            at += n
        } while at < data.count
        var a: UInt32 = 1, b: UInt32 = 0
        for x in data { a = (a + UInt32(x)) % 65521; b = (b + a) % 65521 }
        let adler = b << 16 | a
        out += [UInt8(adler >> 24), UInt8((adler >> 16) & 0xFF), UInt8((adler >> 8) & 0xFF), UInt8(adler & 0xFF)]
        return out
    }
}

/// A viewer for tests: TCP (or a given stream), the WebSocket, the hello.
final class TestViewer {
    let ws: ShareWSConnection
    var messages: [ShareWSMessage] = []

    init(port: Int, token: String, decoders: [String] = ["zlib", "jpeg"], host: String? = nil) throws {
        let c = try DisplayConnection.connect(to: .tcp(host: "127.0.0.1", port: UInt16(port)))
        let s = ShareSocketStream(c)
        s.setTimeouts(10)
        ws = try ShareWSConnection.client(stream: s, host: host ?? "127.0.0.1:\(port)", origin: "http://\(host ?? "127.0.0.1:\(port)")")
        let hello: [String: Any] = ["type": "hello", "token": token, "decoders": decoders, "audio": ["pcm"], "client": "test"]
        try ws.send(.text(String(decoding: try JSONSerialization.data(withJSONObject: hello), as: UTF8.self)))
    }

    /// Reads until a message matches (or the stream ends).
    func next(where match: (ShareWSMessage) -> Bool) -> ShareWSMessage? {
        while let m = ws.receive() {
            messages.append(m)
            if match(m) { return m }
        }
        return nil
    }

    func nextText(type: String) -> [String: Any]? {
        guard case .text(let t)? = next(where: { if case .text(let t) = $0 { return t.contains("\"type\":\"\(type)\"") } else { return false } }) else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String: Any]
    }

    /// The next display-stream message of a type (type byte + payload).
    func nextBinary(type: UInt8) -> [UInt8]? {
        guard case .binary(let b)? = next(where: { if case .binary(let b) = $0 { return b.first == type } else { return false } }) else { return nil }
        return b
    }

    func send(_ m: DisplayMessage) throws { try ws.send(.binary(Array(m.encoded().dropFirst(4)))) }
}
