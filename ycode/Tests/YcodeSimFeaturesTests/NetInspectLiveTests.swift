import Foundation
import Testing
@testable import YcodeSimFeatures

/// The live run's capture (docs/beta7/b7-netinspect.md, "Live run"): with
/// YCODE_NET_LIVE_DIR=<a device's Library/Ycode/net folder, or a copy> after
/// NetFetch ran against the local test server, captured and then mocked.
/// Skipped without it.
@Suite struct NetInspectLiveTests {
    static let dir = ProcessInfo.processInfo.environment["YCODE_NET_LIVE_DIR"]

    @Test(.enabled(if: dir != nil)) func netFetchWasCapturedThenMocked() throws {
        let store = NetDeviceStore(access: LocalNetAccess(directory: try #require(Self.dir)))
        let records = try store.capture().records
        let http = records.filter { $0.kind == .http && $0.app == "dev.ycode.samples.NetFetch" }
        // Captured from the network: JSON over HTTP, a POST with its body, a PNG, JSON over HTTPS (readable, no MITM).
        let todos = http.filter { $0.url.hasSuffix("/todos.json") && $0.mock == nil && $0.status == 200 }
        #expect(!todos.isEmpty)
        #expect(todos.first.flatMap { $0.responseBody.flatMap { String(data: $0, encoding: .utf8) } }?.contains("\"title\"") == true)
        #expect((todos.first?.timing?.total ?? 0) > 0)
        #expect(http.contains { $0.method == "POST" && $0.url.hasSuffix("/echo") && $0.status == 201 && ($0.requestBodySize) > 0 })
        #expect(http.contains { $0.url.hasSuffix("/logo.png") && $0.isImage && $0.responseBody != nil })
        let tls = http.filter { $0.url.hasPrefix("https://") && $0.status == 200 }
        #expect(!tls.isEmpty)
        #expect(tls.first.flatMap { $0.responseBody.flatMap { String(data: $0, encoding: .utf8) } }?.contains("secure") == true)
        // Outside URLSession: the raw socket, as connection metadata.
        #expect(records.contains { $0.kind == .socket && ($0.remote ?? "").hasSuffix(":47941") && $0.bytesReceived > 0 })
        // Mocked: the JSON body with its delay, and the POST failing with "timed out".
        let mocked = http.filter { $0.url.hasSuffix("/todos.json") && $0.mock != nil }
        #expect(!mocked.isEmpty)
        #expect(mocked.first.flatMap { $0.responseBody.flatMap { String(data: $0, encoding: .utf8) } }?.contains("Mocked by Ycode") == true)
        #expect((mocked.first?.duration() ?? 0) >= 0.3)
        #expect(http.contains { $0.url.hasSuffix("/echo") && $0.mock != nil && $0.error?.code == -1001 })
        let har = String(decoding: NetHAR.export(records), as: UTF8.self)
        #expect(har.contains("Mocked by Ycode"))
    }
}
