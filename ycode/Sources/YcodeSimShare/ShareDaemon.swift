// `ycrun share serve …`: the share server's process. `ycrun share start`
// starts it in the background (its own session; output to the state
// folder's server.log) and waits for its `server.json`.

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

public enum ShareDaemon {
    public static let usage = """
        usage: ycrun share serve --udid <id> --name <device name> --state <folder>
                                 (--socket <path> | --ssh <user@host> --remote-socket <path> | --link-host <host> --link-device <device>)
                                 [--bind <address|interface|all>] [--port <n>] [--tls] [--advertise <host>]
                                 [--idle-exit <seconds>] [--video-qp <n>] [--test-report <file>]
        """

    /// The configuration from `serve`'s arguments.
    public static func config(_ a: [String]) throws -> ShareServerConfig {
        var values: [String: String] = [:]
        var tls = false
        var i = 0
        while i < a.count {
            let k = a[i]
            if k == "--tls" { tls = true; i += 1; continue }
            guard k.hasPrefix("--"), i + 1 < a.count else { throw ShareControlClient.Failure("unexpected argument \(k)\n" + usage) }
            values[String(k.dropFirst(2))] = a[i + 1]
            i += 2
        }
        guard let udid = values["udid"], let name = values["name"], let state = values["state"] else { throw ShareControlClient.Failure(usage) }
        let upstream: ShareUpstream
        if let s = values["socket"] {
            upstream = .socket(path: s)
        } else if let d = values["ssh"], let r = values["remote-socket"] {
            upstream = .ssh(destination: d, socket: r)
        } else if let h = values["link-host"], let d = values["link-device"] {
            upstream = .link(host: h, device: d)
        } else {
            throw ShareControlClient.Failure("no display: --socket, --ssh with --remote-socket, or --link-host with --link-device\n" + usage)
        }
        var c = ShareServerConfig(device: udid, deviceName: name, upstream: upstream, stateFolder: URL(fileURLWithPath: state))
        c.bind = values["bind"] ?? "127.0.0.1"
        c.port = Int(values["port"] ?? "0") ?? 0
        c.tls = tls
        c.advertise = values["advertise"]
        c.testReport = values["test-report"]
        if let s = values["idle-exit"], let v = Double(s) { c.idleExit = v }
        if let s = values["video-qp"], let v = Int(s) { c.videoQP = max(1, min(51, v)) }
        return c
    }

    /// Runs the server until it stops (SIGTERM, SIGINT, `ycrun share stop`, idle).
    public static func run(_ arguments: [String]) -> Int32 {
        _ = setsid()
        signal(SIGPIPE, SIG_IGN)
        let config: ShareServerConfig
        do { config = try self.config(arguments) } catch {
            FileHandle.standardError.write(Data("ycrun share serve: \(error)\n".utf8))
            return 64
        }
        let formatter = ISO8601DateFormatter()
        let server = ShareServer(config: config) { line in
            FileHandle.standardError.write(Data("\(formatter.string(from: Date())) \(line)\n".utf8))
        }
        do { try server.start() } catch {
            FileHandle.standardError.write(Data("ycrun share serve: \(error)\n".utf8))
            return 1
        }
        for s in [SIGTERM, SIGINT, SIGHUP] { signal(s, SIG_IGN) }
        let sources = [SIGTERM, SIGINT, SIGHUP].map { s -> DispatchSourceSignal in
            let src = DispatchSource.makeSignalSource(signal: s, queue: .global())
            src.setEventHandler { server.stop() }
            src.resume()
            return src
        }
        server.wait()
        _ = sources
        return 0
    }
}
