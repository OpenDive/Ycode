// The channel between Ycode's UI agent inside an app
// (SimGuestAgents/uiagent, libYcodeUIAgent.dylib) and the device's host
// process (docs/beta7/b7-simagent.md §3).
//
// The agent connects an AF_UNIX stream socket to the guest path
// `/private/var/run/dev.ycode.ui-agent`, which the VMM answers itself (a
// host channel, as the settings agent's). Every message, both ways, is one
// frame: a 4-byte big-endian length, then that many bytes of a JSON object
// (UTF-8).
//
// Agent → host:
//   {"event":"hello","pid":412,"bundleID":"com.apple.Preferences","name":"Settings",
//    "state":"active","version":1}
//   {"event":"state","state":"active"|"inactive"|"background"}
//   replies: {"id":7,"ok":true, …} / {"id":7,"ok":false,"error":"…"}
// Host → agent (requests):
//   {"id":7,"op":"snapshot"}                     → {"snapshot":<AXSnapshot, guest form>}
//   {"id":8,"op":"perform","action":"activate","element":"<guestID>"}  → {"done":true}
//   {"id":9,"op":"insertText","text":"…"}        → into the first responder (UIKeyInput)
//   {"id":10,"op":"openURL","url":"…"}           → UIApplication -openURL:options:completionHandler:
//   {"id":11,"op":"push","payload":{…}}          → a notification for the app (§5.4)
//   {"id":12,"op":"terminate"}                   → the app exits (exit(0)) after replying
//   {"id":13,"op":"ping"}

import Foundation

public enum AXAgentChannel {
    /// The guest paths a connect reaches the host end at.
    public static let guestPaths = ["/private/var/run/dev.ycode.ui-agent", "/var/run/dev.ycode.ui-agent"]
    public static let protocolVersion = 1
    /// A frame larger than this is refused (both ends). A large screen is a
    /// few hundred kilobytes.
    public static let maximumFrame = 16 << 20
    /// The library the host inserts into apps it launches.
    public static let libraryName = "libYcodeUIAgent.dylib"

    /// The settings commands (control-socket words) that turn on
    /// application accessibility (the AX domain's
    /// `ApplicationAccessibilityEnabled`, specs/simulator/simulator-features.md
    /// §4.9, without VoiceOver) and tell running apps: SwiftUI builds no
    /// accessibility elements without it. ycode-simd sends them before every
    /// `agent launch` and when an agent first connects (docs/beta7/b7-simfix.md §2).
    public static let accessibilitySettings: [[String]] = [
        ["settings", "write", SimPrefs.accessibility, SimPrefs.applicationAccessibility, "int:1"],
        ["settings", "notify", SimNotifications.appAXCache, SimNotifications.appStatus],
    ]

    /// The environment (`K=V` entries) of an app `agent launch` relaunches:
    /// the run's launch environment, as a normal launch has it (the IDE's
    /// and `--app-env`'s entries, the environment overrides, Gauge's
    /// library), with the agent's library inserted once, and
    /// `NSUnbufferedIO=YES` unless the run sets it, so the app's `print`
    /// output reaches its log file as it is written (docs/beta7/b7-simfix.md §3).
    public static func launchEnvironment(_ base: [String], library: String) -> [String] {
        var out: [String] = []
        var inserted = false
        var unbuffered = false
        for entry in base {
            if entry.hasPrefix("DYLD_INSERT_LIBRARIES=") {
                let libs = entry.dropFirst("DYLD_INSERT_LIBRARIES=".count).split(separator: ":").map(String.init)
                out.append("DYLD_INSERT_LIBRARIES=" + (libs.contains(library) ? libs : libs + [library]).joined(separator: ":"))
                inserted = true
            } else {
                if entry.hasPrefix("NSUnbufferedIO=") { unbuffered = true }
                out.append(entry)
            }
        }
        if !inserted { out.append("DYLD_INSERT_LIBRARIES=" + library) }
        if !unbuffered { out.append("NSUnbufferedIO=YES") }
        return out
    }
    /// Set in the app's environment to turn the agent off for one launch.
    public static let disableVariable = "YCODE_UI_AGENT_DISABLE"

    public static func frame(_ message: [String: Any]) -> [UInt8]? {
        guard JSONSerialization.isValidJSONObject(message),
              let data = try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys]),
              data.count <= maximumFrame else { return nil }
        return lengthPrefix(data.count) + [UInt8](data)
    }

    static func lengthPrefix(_ count: Int) -> [UInt8] {
        let n = UInt32(count)
        return [UInt8(n >> 24), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)]
    }

    public enum ChannelError: Error, Equatable {
        case frameTooLarge(Int)
        case notAnObject
    }

    /// Splits complete frames off the front of `buffer` (consumed).
    public static func takeFrames(_ buffer: inout [UInt8]) throws -> [[String: Any]] {
        var out: [[String: Any]] = []
        while buffer.count >= 4 {
            let n = Int(buffer[0]) << 24 | Int(buffer[1]) << 16 | Int(buffer[2]) << 8 | Int(buffer[3])
            guard n <= maximumFrame else { throw ChannelError.frameTooLarge(n) }
            guard buffer.count >= 4 + n else { break }
            let body = Data(buffer[4..<(4 + n)])
            buffer.removeFirst(4 + n)
            guard let o = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { throw ChannelError.notAnObject }
            out.append(o)
        }
        return out
    }

    /// A reply's snapshot (the guest form: guest IDs, no references).
    public static func snapshot(in reply: [String: Any]) throws -> AXSnapshot {
        guard let s = reply["snapshot"] else { throw AXDriverError("the agent's reply has no snapshot") }
        let data = try JSONSerialization.data(withJSONObject: s)
        return try AXSnapshot.decode(data)
    }
}

/// A failure an agent can act on (its text is the message).
public struct AXDriverError: Error, Equatable, CustomStringConvertible {
    public var description: String
    public init(_ description: String) { self.description = description }
}
