// HTTP/1.1 (RFC 9112) as far as the share server needs it: GET of the
// viewer's files, the WebSocket upgrade (RFC 6455) and its framing.

import Crypto
import Foundation

/// A parsed request head.
public struct ShareHTTPRequest: Sendable, Equatable {
    public var method: String
    /// The path without the query.
    public var path: String
    public var query: String
    public var version: String
    /// Header names lower-cased; repeated headers joined with ", ".
    public var headers: [String: String]

    public subscript(_ name: String) -> String? { headers[name.lowercased()] }

    /// Parses the head (request line and headers, through the blank line).
    public static func parse(_ head: [UInt8]) -> ShareHTTPRequest? {
        guard let text = String(bytes: head, encoding: .utf8) else { return nil }
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let first = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard first.count == 3, first[2].hasPrefix("HTTP/1.") else { return nil }
        var headers: [String: String] = [:]
        for l in lines where !l.isEmpty {
            guard let colon = l.firstIndex(of: ":") else { return nil }
            let name = l[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            guard !name.isEmpty, !name.contains(" ") else { return nil }
            let value = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = headers[name].map { $0 + ", " + value } ?? value
        }
        let target = first[1]
        guard target.hasPrefix("/") else { return nil }
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        return ShareHTTPRequest(method: first[0], path: String(parts[0]), query: parts.count > 1 ? String(parts[1]) : "",
                                version: first[2], headers: headers)
    }

    /// Whether the header holds `token` in its comma-separated list (case-insensitive).
    public func listContains(_ name: String, _ token: String) -> Bool {
        (self[name] ?? "").split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(token) == .orderedSame }
    }

    public var isWebSocketUpgrade: Bool {
        method == "GET" && listContains("connection", "upgrade") && listContains("upgrade", "websocket")
    }
}

public enum ShareHTTP {
    public static let reasons: [Int: String] = [101: "Switching Protocols", 200: "OK", 204: "No Content", 400: "Bad Request", 403: "Forbidden",
                                                404: "Not Found", 405: "Method Not Allowed", 413: "Content Too Large", 421: "Misdirected Request",
                                                426: "Upgrade Required", 429: "Too Many Requests"]

    /// Headers every answer carries: nothing cached, nothing sniffed, no
    /// referrer, never framed, scripts only from this server.
    public static let securityHeaders: [(String, String)] = [
        ("Cache-Control", "no-store"),
        ("X-Content-Type-Options", "nosniff"),
        ("Referrer-Policy", "no-referrer"),
        ("X-Frame-Options", "DENY"),
        ("Cross-Origin-Opener-Policy", "same-origin"),
        ("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' blob: data:; "
            + "connect-src 'self'; media-src 'self' blob:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"),
        ("Permissions-Policy", "camera=(), microphone=(), geolocation=()"),
    ]

    public static func response(_ status: Int, contentType: String? = nil, body: [UInt8] = [], extra: [(String, String)] = [],
                                keepAlive: Bool = true) -> [UInt8] {
        var s = "HTTP/1.1 \(status) \(reasons[status] ?? "Status")\r\n"
        for (k, v) in securityHeaders + extra { s += "\(k): \(v)\r\n" }
        if let contentType { s += "Content-Type: \(contentType)\r\n" }
        s += "Content-Length: \(body.count)\r\n"
        s += keepAlive ? "Connection: keep-alive\r\n" : "Connection: close\r\n"
        s += "\r\n"
        return Array(s.utf8) + body
    }

    /// Sec-WebSocket-Accept for a key (RFC 6455 §4.2.2).
    public static func webSocketAccept(_ key: String) -> String {
        let d = Insecure.SHA1.hash(data: Array((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        return Data(d).base64EncodedString()
    }

    /// The 101 answer, or nil with the status to send when the request is not a valid upgrade.
    public static func upgrade(_ r: ShareHTTPRequest) -> (response: [UInt8]?, status: Int) {
        guard r.isWebSocketUpgrade else { return (nil, 426) }
        guard r["sec-websocket-version"] == "13", let key = r["sec-websocket-key"],
              let raw = Data(base64Encoded: key), raw.count == 16 else { return (nil, 400) }
        let s = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(webSocketAccept(key))\r\n\r\n"
        return (Array(s.utf8), 101)
    }
}

/// A WebSocket message.
public enum ShareWSMessage: Sendable, Equatable {
    case text(String)
    case binary([UInt8])
    case close(code: UInt16, reason: String)
}

/// RFC 6455 framing. The server sends unmasked frames and requires the
/// client's to be masked; clients (tests) mask theirs.
public enum ShareWebSocket {
    public static func frame(opcode: UInt8, _ payload: [UInt8], mask: [UInt8]? = nil) -> [UInt8] {
        var out: [UInt8] = [0x80 | opcode]
        let m: UInt8 = mask == nil ? 0 : 0x80
        let n = payload.count
        if n < 126 { out.append(m | UInt8(n)) } else if n < 65536 { out += [m | 126, UInt8(n >> 8), UInt8(n & 0xFF)] } else {
            out.append(m | 127)
            for i in (0..<8).reversed() { out.append(UInt8((UInt64(n) >> (8 * UInt64(i))) & 0xFF)) }
        }
        if let mask {
            out += mask
            out += payload.enumerated().map { $0.element ^ mask[$0.offset & 3] }
        } else {
            out += payload
        }
        return out
    }

    public static func encode(_ m: ShareWSMessage, mask: [UInt8]? = nil) -> [UInt8] {
        switch m {
        case .text(let s): frame(opcode: 1, Array(s.utf8), mask: mask)
        case .binary(let b): frame(opcode: 2, b, mask: mask)
        case .close(let code, let reason): frame(opcode: 8, [UInt8(code >> 8), UInt8(code & 0xFF)] + Array(reason.utf8.prefix(120)), mask: mask)
        }
    }

    public struct ProtocolError: Error, CustomStringConvertible, Sendable {
        public let code: UInt16
        public let description: String
    }

    /// Reads one message (joining continuation frames, answering pings with
    /// `pong`). Nil at the end of the stream.
    static func read(_ r: ShareReader, maxMessage: Int, requireMask: Bool, pong: ([UInt8]) -> Void) throws -> ShareWSMessage? {
        var message: [UInt8] = []
        var messageOpcode: UInt8?
        while true {
            guard let h = r.take(2) else { return nil }
            let fin = h[0] & 0x80 != 0
            guard h[0] & 0x70 == 0 else { throw ProtocolError(code: 1002, description: "reserved bits set") }
            let opcode = h[0] & 0x0F
            let masked = h[1] & 0x80 != 0
            guard masked || !requireMask else { throw ProtocolError(code: 1002, description: "an unmasked client frame") }
            var n = Int(h[1] & 0x7F)
            if n == 126 {
                guard let e = r.take(2) else { return nil }
                n = Int(e[0]) << 8 | Int(e[1])
            } else if n == 127 {
                guard let e = r.take(8) else { return nil }
                var v: UInt64 = 0
                for b in e { v = v << 8 | UInt64(b) }
                guard v <= UInt64(maxMessage) else { throw ProtocolError(code: 1009, description: "a frame over the size limit") }
                n = Int(v)
            }
            guard n <= maxMessage, message.count + n <= maxMessage else { throw ProtocolError(code: 1009, description: "a message over the size limit") }
            let mask = masked ? r.take(4) : nil
            if masked && mask == nil { return nil }
            guard var payload = r.take(n) else { return nil }
            if let mask { for i in payload.indices { payload[i] ^= mask[i & 3] } }
            switch opcode {
            case 0x8:
                let code = payload.count >= 2 ? UInt16(payload[0]) << 8 | UInt16(payload[1]) : 1005
                return .close(code: code, reason: String(decoding: payload.dropFirst(2), as: UTF8.self))
            case 0x9:
                guard fin, n <= 125 else { throw ProtocolError(code: 1002, description: "a bad ping") }
                pong(payload)
                continue
            case 0xA:
                continue
            case 0x1, 0x2:
                guard messageOpcode == nil else { throw ProtocolError(code: 1002, description: "a new message inside a fragmented one") }
                messageOpcode = opcode
            case 0x0:
                guard messageOpcode != nil else { throw ProtocolError(code: 1002, description: "a continuation with no message") }
            default:
                throw ProtocolError(code: 1002, description: "an unknown opcode \(opcode)")
            }
            message += payload
            if fin {
                if messageOpcode == 1 {
                    guard let s = String(bytes: message, encoding: .utf8) else { throw ProtocolError(code: 1007, description: "text that is not UTF-8") }
                    return .text(s)
                }
                return .binary(message)
            }
        }
    }
}

/// A WebSocket connection over a byte stream (either side).
public final class ShareWSConnection: @unchecked Sendable {
    public let stream: ShareByteStream
    let reader: ShareReader
    let isServer: Bool
    let maxMessage: Int
    private let sendLock = NSLock()
    private var closed = false

    init(stream: ShareByteStream, reader: ShareReader, isServer: Bool, maxMessage: Int = 1 << 20) {
        self.stream = stream
        self.reader = reader
        self.isServer = isServer
        self.maxMessage = maxMessage
    }

    private func mask() -> [UInt8]? {
        guard !isServer else { return nil }
        var g = SystemRandomNumberGenerator()
        return (0..<4).map { _ in UInt8.random(in: 0...255, using: &g) }
    }

    public func send(_ m: ShareWSMessage) throws {
        try sendLock.withLock {
            guard !closed else { throw ShareTLSError.closed }
            try stream.write(ShareWebSocket.encode(m, mask: mask()))
        }
    }

    public func ping() throws {
        try sendLock.withLock { try stream.write(ShareWebSocket.frame(opcode: 9, [], mask: mask())) }
    }

    /// The next message; nil once the stream ends or breaks the protocol.
    public func receive() -> ShareWSMessage? {
        do {
            return try ShareWebSocket.read(reader, maxMessage: maxMessage, requireMask: isServer) { [weak self] payload in
                guard let self else { return }
                self.sendLock.withLock { _ = try? self.stream.write(ShareWebSocket.frame(opcode: 0xA, payload, mask: self.mask())) }
            }
        } catch let e as ShareWebSocket.ProtocolError {
            close(code: e.code, reason: e.description)
            return nil
        } catch {
            return nil
        }
    }

    /// Sends a close frame (once) and closes the stream.
    public func close(code: UInt16 = 1000, reason: String = "") {
        let first = sendLock.withLock { () -> Bool in
            defer { closed = true }
            guard !closed else { return false }
            try? stream.write(ShareWebSocket.encode(.close(code: code, reason: reason), mask: mask()))
            return true
        }
        if first { stream.close() }
    }

    // MARK: A client (tests and probes)

    /// Opens a WebSocket on a connected stream: sends the upgrade, reads the 101.
    public static func client(stream: ShareByteStream, host: String, path: String = "/ws", origin: String? = nil) throws -> ShareWSConnection {
        var g = SystemRandomNumberGenerator()
        let key = Data((0..<16).map { _ in UInt8.random(in: 0...255, using: &g) }).base64EncodedString()
        var s = "GET \(path) HTTP/1.1\r\nHost: \(host)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n"
        if let origin { s += "Origin: \(origin)\r\n" }
        s += "User-Agent: YcodeShareTest\r\n\r\n"
        try stream.write(Array(s.utf8))
        let reader = ShareReader(stream)
        guard let head = reader.take(through: Array("\r\n\r\n".utf8), limit: 16 << 10),
              let text = String(bytes: head, encoding: .utf8) else { throw ShareTLSError.closed }
        guard text.hasPrefix("HTTP/1.1 101"), text.contains(ShareHTTP.webSocketAccept(key)) else {
            throw ShareWebSocket.ProtocolError(code: 1002, description: text.components(separatedBy: "\r\n").first ?? "no answer")
        }
        return ShareWSConnection(stream: stream, reader: reader, isServer: false)
    }
}
