// Byte streams the share server speaks HTTP over: a TCP socket, or TLS on it.

import Foundation
import YcodeDisplayStream
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// A connected, blocking byte stream.
public protocol ShareByteStream: AnyObject, Sendable {
    /// Up to `max` bytes; nil at the end of the stream, on an error or a timeout.
    func read(max: Int) -> [UInt8]?
    func write(_ bytes: [UInt8]) throws
    func close()
}

/// A TCP socket.
public final class ShareSocketStream: ShareByteStream, @unchecked Sendable {
    let connection: DisplayConnection

    public init(_ c: DisplayConnection) { connection = c }

    public var fd: Int32 { connection.fd }
    public func read(max: Int) -> [UInt8]? { connection.receive(max: max) }
    public func write(_ bytes: [UInt8]) throws { try connection.send(bytes) }
    public func close() { connection.close() }

    /// Receive and send timeouts (0: none).
    public func setTimeouts(_ seconds: TimeInterval) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    public func setReceiveTimeout(_ seconds: TimeInterval) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    public func keepAlive() {
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &one, socklen_t(MemoryLayout<Int32>.size))
    }
}

/// Reads exactly what a parser asks for from a stream, keeping the rest.
final class ShareReader: @unchecked Sendable {
    let stream: ShareByteStream
    private(set) var buffer: [UInt8] = []
    private var start = 0

    init(_ s: ShareByteStream) { stream = s }

    var available: Int { buffer.count - start }

    /// Reads more; false at the end.
    func fill() -> Bool {
        guard let more = stream.read(max: 64 << 10), !more.isEmpty else { return false }
        if start > 0 && start == buffer.count {
            buffer.removeAll(keepingCapacity: true)
            start = 0
        } else if start > 1 << 20 {
            buffer.removeFirst(start)
            start = 0
        }
        buffer += more
        return true
    }

    /// Exactly n bytes; nil at the end.
    func take(_ n: Int) -> [UInt8]? {
        while available < n { guard fill() else { return nil } }
        let out = Array(buffer[start..<(start + n)])
        start += n
        return out
    }

    /// Bytes up to and including `delimiter`, at most `limit`; nil at the end or past the limit.
    func take(through delimiter: [UInt8], limit: Int) -> [UInt8]? {
        var searchFrom = start
        while true {
            if available >= delimiter.count {
                var i = max(searchFrom, start)
                let end = buffer.count - delimiter.count
                while i <= end {
                    if buffer[i] == delimiter[0] && Array(buffer[i..<(i + delimiter.count)]) == delimiter {
                        let n = i + delimiter.count - start
                        return take(n)
                    }
                    i += 1
                }
                searchFrom = end + 1
            }
            if available > limit { return nil }
            guard fill() else { return nil }
        }
    }
}
