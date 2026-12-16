// Sharing a running Ycode simulator device by link (docs/beta7/b7-share.md,
// specs/simulator/share.md): links, their tokens and expiry, the viewers
// connected through them, and the share server's control protocol. Ycode
// design; nothing here describes Apple software.

import Crypto
import Foundation

/// What a link lets its holder do.
public enum ShareMode: String, Codable, Sendable, CaseIterable {
    /// Sees the screen (and hears the device) only.
    case watch
    /// Also sends touches, keys and hardware buttons.
    case control

    public var title: String {
        switch self {
        case .watch: "View Only"
        case .control: "Full Control"
        }
    }
}

/// A link's secret: 32 random bytes, base64url without padding (43 characters).
public enum ShareToken {
    public static func make() -> String {
        var g = SystemRandomNumberGenerator()
        return base64url((0..<32).map { _ in UInt8.random(in: 0...255, using: &g) })
    }

    /// A link's short public id (12 hex digits).
    public static func makeID() -> String {
        var g = SystemRandomNumberGenerator()
        return (0..<6).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &g)) }.joined()
    }

    /// The server keeps only this (hex SHA-256 of the token).
    public static func hash(_ token: String) -> String {
        SHA256.hash(data: Array(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Compares two equal-length strings without an early exit.
    public static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var d: UInt8 = 0
        for i in 0..<x.count { d |= x[i] ^ y[i] }
        return d == 0
    }

    /// A token has this shape (anything else is refused before hashing).
    public static func isWellFormed(_ t: String) -> Bool {
        t.utf8.count == 43 && t.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2D || $0 == 0x5F }
    }

    public static func base64url(_ bytes: [UInt8]) -> String {
        Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Durations as people type them: `90`, `90s`, `30m`, `1h`, `2d`.
public enum ShareDuration {
    /// The default lifetime of a link.
    public static let defaultSeconds: TimeInterval = 3600
    /// The longest a link may live.
    public static let maximumSeconds: TimeInterval = 7 * 86400

    public static func parse(_ text: String) -> TimeInterval? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard let last = t.last else { return nil }
        let unit: Double
        var number = t
        switch last {
        case "s": unit = 1; number.removeLast()
        case "m": unit = 60; number.removeLast()
        case "h": unit = 3600; number.removeLast()
        case "d": unit = 86400; number.removeLast()
        default: unit = 1
        }
        guard let n = Double(number), n > 0, n.isFinite else { return nil }
        let s = n * unit
        return s <= maximumSeconds ? s : nil
    }

    /// "1 hour", "30 minutes", "2 days".
    public static func describe(_ s: TimeInterval) -> String {
        func unit(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }
        let i = Int(s.rounded())
        if i % 86400 == 0 { return unit(i / 86400, "day") }
        if i % 3600 == 0 { return unit(i / 3600, "hour") }
        if i % 60 == 0 { return unit(i / 60, "minute") }
        return unit(i, "second")
    }

    /// The choices the IDEs offer, in seconds.
    public static let choices: [TimeInterval] = [900, 3600, 4 * 3600, 86400]
}

/// A link as the server keeps it.
public struct ShareLink: Codable, Sendable, Equatable {
    public var id: String
    public var mode: ShareMode
    public var created: Date
    public var expires: Date
    public var revoked: Bool
    /// hex SHA-256 of the token (the token itself is never stored).
    public var tokenHash: String

    public init(id: String, mode: ShareMode, created: Date, expires: Date, revoked: Bool = false, tokenHash: String) {
        (self.id, self.mode, self.created, self.expires, self.revoked, self.tokenHash) = (id, mode, created, expires, revoked, tokenHash)
    }

    public func state(at now: Date) -> ShareLinkState {
        if revoked { return .revoked }
        return now >= expires ? .expired : .active
    }
}

public enum ShareLinkState: String, Codable, Sendable {
    case active, expired, revoked
}

/// A link as the control protocol reports it. `url` is present only in the
/// answer that created it (the server cannot rebuild it: it keeps no token).
public struct ShareLinkInfo: Codable, Sendable, Equatable {
    public var id: String
    public var mode: ShareMode
    public var created: Date
    public var expires: Date
    public var state: ShareLinkState
    public var viewers: Int
    public var url: String?

    public init(id: String, mode: ShareMode, created: Date, expires: Date, state: ShareLinkState, viewers: Int, url: String? = nil) {
        (self.id, self.mode, self.created, self.expires, self.state, self.viewers, self.url) = (id, mode, created, expires, state, viewers, url)
    }
}

/// Someone watching or controlling through a link.
public struct ShareViewerInfo: Codable, Sendable, Equatable {
    public var id: Int
    public var link: String
    public var mode: ShareMode
    /// The peer's address (`192.0.2.7:52144`).
    public var address: String
    /// A short description of the browser ("Safari on iPhone").
    public var client: String
    public var connected: Date

    public init(id: Int, link: String, mode: ShareMode, address: String, client: String, connected: Date) {
        (self.id, self.link, self.mode, self.address, self.client, self.connected) = (id, link, mode, address, client, connected)
    }
}

/// A running share server, as `server.json` in its state folder and the
/// control protocol's `list` describe it.
public struct ShareServerInfo: Codable, Sendable, Equatable {
    /// The device's UDID (the state folder's name).
    public var device: String
    public var deviceName: String
    public var pid: Int32
    /// The address the server listens on (`127.0.0.1`, `0.0.0.0`, an interface's address).
    public var bind: String
    public var port: Int
    /// `http` (loopback only) or `https`.
    public var scheme: String
    /// The host links name (an address people can reach).
    public var advertisedHost: String
    /// SHA-256 of the TLS certificate, colon-separated upper-case hex; nil for http.
    public var fingerprint: String?
    public var started: Date
    /// What the server's display stream comes from (for people: "this machine", "<host> over ssh").
    public var upstream: String

    public init(device: String, deviceName: String, pid: Int32, bind: String, port: Int, scheme: String, advertisedHost: String,
                fingerprint: String?, started: Date, upstream: String) {
        self.device = device
        self.deviceName = deviceName
        self.pid = pid
        self.bind = bind
        self.port = port
        self.scheme = scheme
        self.advertisedHost = advertisedHost
        self.fingerprint = fingerprint
        self.started = started
        self.upstream = upstream
    }

    /// `https://host:port/`.
    public var baseURL: String {
        let h = advertisedHost.contains(":") ? "[\(advertisedHost)]" : advertisedHost
        return "\(scheme)://\(h):\(port)/"
    }

    /// The link for a token: the token travels in the fragment, which
    /// browsers never send to a server or in a Referer.
    public func url(token: String) -> String { baseURL + "#" + token }
}

/// The server's state: itself, its links and who is connected.
public struct ShareListing: Codable, Sendable, Equatable {
    public var server: ShareServerInfo
    public var links: [ShareLinkInfo]
    public var viewers: [ShareViewerInfo]
    /// "live", "connecting", "paused" (the device's own window took the display back), "stopped".
    public var stream: String

    public init(server: ShareServerInfo, links: [ShareLinkInfo], viewers: [ShareViewerInfo], stream: String) {
        (self.server, self.links, self.viewers, self.stream) = (server, links, viewers, stream)
    }
}

/// One request on the control socket (one JSON line).
public struct ShareControlRequest: Codable, Sendable, Equatable {
    /// `link`, `list`, `revoke`, `stop`.
    public var op: String
    public var mode: ShareMode?
    /// Seconds.
    public var expiresIn: Double?
    /// The link to revoke; `all` revokes every link.
    public var id: String?

    public init(op: String, mode: ShareMode? = nil, expiresIn: Double? = nil, id: String? = nil) {
        (self.op, self.mode, self.expiresIn, self.id) = (op, mode, expiresIn, id)
    }
}

/// One answer on the control socket (one JSON line).
public struct ShareControlResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var error: String?
    public var link: ShareLinkInfo?
    public var listing: ShareListing?
    public var revoked: [String]?

    public init(ok: Bool, error: String? = nil, link: ShareLinkInfo? = nil, listing: ShareListing? = nil, revoked: [String]? = nil) {
        (self.ok, self.error, self.link, self.listing, self.revoked) = (ok, error, link, listing, revoked)
    }

    public static func failure(_ why: String) -> ShareControlResponse { ShareControlResponse(ok: false, error: why) }
}

/// JSON with ISO 8601 dates, sorted keys (the control protocol and the CLI).
public enum ShareJSON {
    public static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    public static var prettyEncoder: JSONEncoder {
        let e = encoder
        e.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return e
    }

    public static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public static func line<T: Encodable>(_ v: T) -> String {
        String(decoding: (try? encoder.encode(v)) ?? Data("{}".utf8), as: UTF8.self)
    }
}

/// "Safari on iPhone", "Chrome on Linux" from a User-Agent (people read it; nothing depends on it).
public enum ShareClientName {
    public static func describe(userAgent ua: String) -> String {
        let browser: String
        if ua.contains("Firefox/") { browser = "Firefox" } else if ua.contains("Edg/") { browser = "Edge" } else if ua.contains("Chrome/") || ua.contains("Chromium/") || ua.contains("CriOS/") {
            browser = ua.contains("HeadlessChrome") ? "Headless Chrome" : "Chrome"
        } else if ua.contains("Safari/") { browser = "Safari" } else if ua.isEmpty { browser = "A browser" } else { browser = "A browser" }
        let platform: String
        if ua.contains("iPhone") { platform = "iPhone" } else if ua.contains("iPad") { platform = "iPad" } else if ua.contains("Android") { platform = "Android" } else if ua.contains("Mac OS X") || ua.contains("Macintosh") {
            platform = "Mac"
        } else if ua.contains("Windows") { platform = "Windows" } else if ua.contains("Linux") || ua.contains("X11") { platform = "Linux" } else { return browser }
        return "\(browser) on \(platform)"
    }
}
