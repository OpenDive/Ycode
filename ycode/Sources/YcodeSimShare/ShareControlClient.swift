// Talking to running share servers: their state folders, `server.json`, and
// one request per connection on their control sockets.

import Foundation
import YcodeDisplayStream
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

public enum ShareControlClient {
    public struct Failure: Error, CustomStringConvertible, Sendable {
        public let description: String
        public init(_ d: String) { description = d }
    }

    /// The server described in a folder, if its process is alive.
    public static func server(in folder: URL) -> ShareServerInfo? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(ShareFolders.serverFile)),
              let info = try? ShareJSON.decoder.decode(ShareServerInfo.self, from: data) else { return nil }
        guard info.pid > 0, kill(info.pid, 0) == 0 || errno == EPERM else { return nil }
        return info
    }

    /// Every running server under the share root.
    public static func servers(environment: [String: String] = ProcessInfo.processInfo.environment) -> [(folder: URL, info: ShareServerInfo)] {
        let root = ShareFolders.root(environment: environment)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.sorted().compactMap { n in
            let f = root.appendingPathComponent(n)
            return server(in: f).map { (f, $0) }
        }
    }

    /// Sends one request to the server in `folder` and reads its answer.
    public static func request(_ r: ShareControlRequest, folder: URL, timeout: TimeInterval = 10) throws -> ShareControlResponse {
        let path = folder.appendingPathComponent(ShareFolders.controlSocket).path
        let c: DisplayConnection
        do { c = try DisplayConnection.connect(to: .unix(path)) } catch { throw Failure("the share server is not answering (\(error))") }
        let s = ShareSocketStream(c)
        s.setTimeouts(timeout)
        defer { s.close() }
        try s.write(Array((ShareJSON.line(r) + "\n").utf8))
        let reader = ShareReader(s)
        guard let line = reader.take(through: [0x0A], limit: 4 << 20) else { throw Failure("the share server closed the connection") }
        do { return try ShareJSON.decoder.decode(ShareControlResponse.self, from: Data(line)) } catch { throw Failure("a bad answer from the share server: \(error)") }
    }
}
