import Foundation
import Testing
@testable import YcodeSimFeatures

/// B7-NETINSPECT (docs/beta7/b7-netinspect.md): the agent's records, mock
/// rules and their matching, the store over a device folder, the shared
/// presentation, the inspector's core and the HAR export.
struct NetInspectTests {
    /// Lines as the agent (SimGuestAgents/netinspect/YcodeNetInspect.m) writes them.
    static let lines = [
        #"{"e":"start","id":"42-1","kind":"http","app":"dev.ycode.samples.NetFetch","pid":42,"t":1000.0,"method":"GET","url":"http://127.0.0.1:47941/todos.json?x=1","reqHeaders":{"Accept":"*/*"}}"#,
        #"{"e":"open","id":"42-s2","kind":"socket","pid":42,"app":"dev.ycode.samples.NetFetch","remote":"127.0.0.1:47941","localPort":5555,"start":1000.01,"t":1000.01,"sent":0,"received":0}"#,
        #"{"e":"end","id":"42-1","t":1000.25,"status":200,"resHeaders":{"Content-Type":"application/json"},"resBody":"W3siaWQiOjF9XQ==","resBodySize":10,"resBodyTruncated":false,"mime":"application/json","timing":{"dns":-1,"connect":3.5,"ssl":-1,"send":0.4,"wait":200,"receive":1.2,"total":250,"localPort":5555,"remote":"127.0.0.1:47941","protocol":"http/1.1","sent":120,"received":180}}"#,
        #"{"e":"conn","id":"42-s2","kind":"socket","pid":42,"app":"dev.ycode.samples.NetFetch","remote":"127.0.0.1:47941","localPort":5555,"start":1000.01,"t":1001.0,"sent":120,"received":180}"#,
        #"{"e":"open","id":"42-s3","kind":"socket","pid":42,"app":"dev.ycode.samples.NetFetch","remote":"127.0.0.1:47941","localPort":6000,"start":1000.5,"t":1000.5,"sent":0,"received":0}"#,
        #"{"e":"conn","id":"42-s3","kind":"socket","pid":42,"app":"dev.ycode.samples.NetFetch","remote":"127.0.0.1:47941","localPort":6000,"start":1000.5,"t":1000.6,"sent":40,"received":120}"#,
        #"{"e":"start","id":"42-4","kind":"http","app":"dev.ycode.samples.NetFetch","pid":42,"t":1002.0,"method":"POST","url":"http://127.0.0.1:47941/echo","reqHeaders":{"Content-Type":"application/json"},"reqBody":"eyJhIjoxfQ==","reqBodySize":7,"reqBodyTruncated":false}"#,
        #"{"e":"end","id":"42-4","t":1002.3,"status":503,"resHeaders":{"Content-Type":"text/plain"},"resBody":"ZG93bg==","resBodySize":4,"resBodyTruncated":false,"mock":"m1","timing":{"total":300}}"#,
        #"{"e":"start","id":"42-5","kind":"http","app":"other.app","pid":43,"t":1003.0,"method":"GET","url":"https://example.invalid/a","reqHeaders":{}}"#,
    ]

    static var data: Data { Data((lines.joined(separator: "\n") + "\n").utf8) }

    @Test func recordsMergeStartAndEnd() {
        let c = NetCapture(data: Self.data)
        #expect(c.records.count == 5)
        let r = c.records[0]
        #expect(r.method == "GET" && r.status == 200 && r.state == .complete)
        #expect(r.host == "127.0.0.1" && r.path == "/todos.json?x=1")
        #expect(r.typeLabel == "JSON" && r.isJSON && r.size == 10)
        #expect(r.timing?.localPort == 5555 && r.timing?.protocol == "http/1.1")
        #expect(abs(r.duration() - 0.25) < 0.0001)
        let mocked = c.records.first { $0.id == "42-4" }!
        #expect(mocked.mock == "m1" && mocked.statusClass == .serverError && mocked.requestBody == Data(#"{"a":1}"#.utf8))
        let pending = c.records.first { $0.id == "42-5" }!
        #expect(pending.state == .pending && pending.statusText == "Pending")
        let socket = c.records.first { $0.id == "42-s3" }!
        #expect(socket.kind == .socket && socket.bytesSent == 40 && socket.bytesReceived == 120 && socket.url == "tcp://127.0.0.1:47941")
    }

    @Test func incrementalIngestKeepsACutLine() {
        let all = Self.data
        var c = NetCapture()
        let cut = all.count / 2
        c.ingest(all.prefix(cut))
        c.ingest(all.suffix(from: cut))
        #expect(c.records == NetCapture(data: all).records)
        #expect(c.offset == all.count)
    }

    @Test func socketsOfRecordedRequestsAreCovered() {
        let c = NetCapture(data: Self.data)
        #expect(c.coveredSocketIDs == ["42-s2"])
        let shown = NetPresentation.rows(c, filter: "", showSockets: true, sortedBy: .start, ascending: true)
        #expect(shown.map(\.id) == ["42-1", "42-s3", "42-4", "42-5"])
        let hidden = NetPresentation.rows(c, filter: "", showSockets: false, sortedBy: .start, ascending: true)
        #expect(hidden.map(\.id) == ["42-1", "42-4", "42-5"])
    }

    @Test func filterAndSort() {
        let c = NetCapture(data: Self.data)
        #expect(NetPresentation.rows(c, filter: "post echo", showSockets: false, sortedBy: .start, ascending: true).map(\.id) == ["42-4"])
        #expect(NetPresentation.rows(c, filter: "pending", showSockets: false, sortedBy: .start, ascending: true).map(\.id) == ["42-5"])
        #expect(NetPresentation.rows(c, filter: "", showSockets: false, sortedBy: .status, ascending: false).map(\.id) == ["42-4", "42-1", "42-5"])
        #expect(NetPresentation.rows(c, filter: "", showSockets: false, sortedBy: .size, ascending: true).first?.id == "42-5")
    }

    @Test func glob() {
        #expect(NetMockRule.glob("https://api.example.com/*", "https://api.example.com/a/b?c=1"))
        #expect(NetMockRule.glob("*todos*", "http://127.0.0.1:47941/todos.json"))
        #expect(NetMockRule.glob("http://h/?", "http://h/a"))
        #expect(!NetMockRule.glob("http://h/?", "http://h/ab"))
        #expect(!NetMockRule.glob("https://api.example.com/*", "http://api.example.com/a"))
        #expect(NetMockRule.glob("*", ""))
        #expect(!NetMockRule.glob("", "x"))
        #expect(NetMockRule.glob("a*b*c", "aXXbYYc") && !NetMockRule.glob("a*b*c", "aXXbYY"))
    }

    @Test func ruleMatchingAndOrder() {
        let set = NetMockSet(rules: [
            NetMockRule(id: "off", enabled: false, url: "*"),
            NetMockRule(id: "post", method: "POST", url: "*/echo"),
            NetMockRule(id: "app", app: "other.app", url: "*"),
            NetMockRule(id: "any", url: "http://127.0.0.1:47941/*"),
        ])
        #expect(set.rule(method: "post", url: "http://127.0.0.1:47941/echo", app: "x")?.id == "post")
        #expect(set.rule(method: "GET", url: "http://127.0.0.1:47941/echo", app: "x")?.id == "any")
        #expect(set.rule(method: "GET", url: "https://elsewhere/", app: "other.app")?.id == "app")
        #expect(set.rule(method: "GET", url: "https://elsewhere/", app: "x") == nil)
    }

    @Test func mockSetRoundTripsAndToleratesMissingKeys() throws {
        let set = NetMockSet(rules: [NetMockRule(id: "m1", method: "GET", url: "*/todos*", status: 503, headers: ["X-A": "1"], body: "down", delay: 250),
                                     NetMockRule(id: "m2", url: "*/logo.png", status: nil, fail: "timedOut")])
        let back = NetMockSet.decode(set.encoded)
        #expect(back == set)
        #expect(back.encoded == set.encoded)   // byte-stable
        let minimal = NetMockSet.decode(Data(#"{"rules":[{"id":"x","url":"*"}]}"#.utf8))
        #expect(minimal.rules.first?.enabled == true && minimal.rules.first?.method == "*")
        #expect(NetMockSet.decode(Data("not json".utf8)).rules.isEmpty)
        #expect(set.rules[0].summary == "GET */todos* → 503 4 B, 250 ms")
        #expect(set.rules[1].summary == "* */logo.png → fail timedOut")
    }

    @Test func ruleFromRecord() {
        let r = NetCapture(data: Self.data).records[0]
        let rule = NetMockRule.from(r)
        #expect(rule.method == "GET" && rule.url == "http://127.0.0.1:47941/todos.json*" && rule.status == 200)
        #expect(rule.body == #"[{"id":1}]"# && rule.headers == ["Content-Type": "application/json"] && rule.app == "dev.ycode.samples.NetFetch")
    }

    @Test func settingsDefaults() {
        #expect(NetInspectSettings.decode(nil) == NetInspectSettings())
        let s = NetInspectSettings.decode(Data(#"{"capture":false}"#.utf8))
        #expect(!s.capture && s.connections && s.bodyLimit == NetInspectSettings.defaultBodyLimit)
        #expect(NetInspectSettings.decode(NetInspectSettings(capture: false, connections: false, bodyLimit: 9).encoded) == NetInspectSettings(capture: false, connections: false, bodyLimit: 9))
    }

    @Test func presentation() {
        #expect(NetPresentation.bytes(999) == "999 B" && NetPresentation.bytes(1500) == "1.5 KB" && NetPresentation.bytes(2_500_000) == "2.5 MB")
        #expect(NetPresentation.milliseconds(12.4) == "12 ms" && NetPresentation.milliseconds(1240) == "1.24 s")
        let pretty = NetPresentation.bodyText(Data(#"{"b":[1,2],"a":"x/y"}"#.utf8), size: 21, truncated: false, contentType: "application/json")
        #expect(pretty == "{\n  \"a\" : \"x/y\",\n  \"b\" : [\n    1,\n    2\n  ]\n}")
        #expect(NetPresentation.bodyText(Data([0x89, 0x50]), size: 2, truncated: false, contentType: "image/png") == "Binary data, 2 B (image/png)")
        #expect(NetPresentation.bodyText(Data("abc".utf8), size: 9, truncated: true, contentType: "text/plain")?.hasSuffix("(Showing the first 3 B of 9 B.)") == true)
        #expect(NetPresentation.bodyText(nil, size: 0, truncated: false, contentType: "") == nil)
        let r = NetCapture(data: Self.data).records[0]
        let rows = NetPresentation.timingRows(r)
        #expect(rows.map(\.title) == ["Connecting", "Sending", "Waiting", "Receiving"])
        #expect(abs(rows[2].start - 3.9 / 250) < 0.0001 && abs(rows[2].length - 200 / 250) < 0.0001)
        #expect(NetPresentation.cell(r, .status) == "200" && NetPresentation.cell(r, .method) == "GET")
        let mocked = NetCapture(data: Self.data).records.first { $0.id == "42-4" }!
        #expect(NetPresentation.cell(mocked, .status) == "503 ◆")
    }

    @Test func harExport() throws {
        let data = NetHAR.export(NetCapture(data: Self.data).records)
        let o = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let log = try #require(o["log"] as? [String: Any])
        #expect(log["version"] as? String == "1.2")
        let entries = try #require(log["entries"] as? [[String: Any]])
        #expect(entries.count == 3)   // the HTTP records, not the sockets
        let first = entries[0]
        let response = try #require(first["response"] as? [String: Any])
        #expect(response["status"] as? Int == 200)
        #expect((response["content"] as? [String: Any])?["text"] as? String == #"[{"id":1}]"#)
        #expect((first["request"] as? [String: Any])?["queryString"] as? [[String: String]] == [["name": "x", "value": "1"]])
        #expect(first["serverIPAddress"] as? String == "127.0.0.1")
        #expect((entries[1]["request"] as? [String: Any]).flatMap { $0["postData"] as? [String: Any] }?["text"] as? String == #"{"a":1}"#)
        #expect(entries[1]["comment"] as? String == "Mocked by rule m1")
    }

    @Test func bytesPerSecondCountsEachExchangeOnce() {
        let c = NetCapture(data: Self.data)
        // 42-1 (120 + 180 wire bytes) and the uncovered socket 42-s3 (160) ended within 2 s before 1001.0.
        #expect(c.bytesPerSecond(now: Date(timeIntervalSince1970: 1001.0), window: 2) == Double(300 + 160) / 2)
    }

    // MARK: The store and the inspector's core

    func tempDevice() throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("netinspect-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: NetInspectFiles.directory(device: dir), withIntermediateDirectories: true)
        return dir
    }

    @Test func localStore() throws {
        let dev = try tempDevice()
        defer { try? FileManager.default.removeItem(atPath: dev) }
        let store = NetDeviceStore(access: LocalNetAccess(device: dev))
        #expect(try store.capture().records.isEmpty && store.mocks().rules.isEmpty && !store.isPaused())
        try Self.data.write(to: URL(fileURLWithPath: NetInspectFiles.directory(device: dev) + "/capture.jsonl"))
        #expect(try store.capture().records.count == 5)
        #expect(try store.readCapture(from: Self.data.count - 10).count == 10)
        try store.clearCapture()
        #expect(try store.capture().records.isEmpty)
        try store.setPaused(true)
        #expect(try store.isPaused())
        try store.setPaused(false)
        #expect(try !store.isPaused())
        let file = try store.storeBody(Data("{}".utf8), ruleID: "m1", extension: "JSON")
        #expect(file == "bodies/m1.json")
        #expect(try store.body(file) == Data("{}".utf8))
        #expect(throws: NetStoreError.self) { try store.body("../../etc/passwd") }
        #expect(!NetLinkFiles.isAllowed("bodies/../x") && !NetLinkFiles.isAllowed("bodies/.x") && NetLinkFiles.isAllowed("mocks.json"))
        #expect(String(decoding: try NetLinkFiles.handle(action: "exists", name: "mocks.json", offset: 0, payload: nil, device: dev), as: UTF8.self) == "0")
    }

    @MainActor @Test func coreReadsIncrementallyAndAppliesRules() async throws {
        let dev = try tempDevice()
        defer { try? FileManager.default.removeItem(atPath: dev) }
        let capturePath = NetInspectFiles.directory(device: dev) + "/capture.jsonl"
        try Data((Self.lines[0...3].joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: capturePath))
        let core = NetInspectorCore(store: NetDeviceStore(access: LocalNetAccess(device: dev)), deviceName: "Phone")
        var changes = 0
        core.changed = { changes += 1 }
        await core.refresh()
        #expect(core.rows.map(\.id) == ["42-1"] && changes == 1)
        let h = try FileHandle(forWritingTo: URL(fileURLWithPath: capturePath))
        h.seekToEndOfFile()
        h.write(Data((Self.lines[4...].joined(separator: "\n") + "\n").utf8))
        try h.close()
        await core.refresh()
        #expect(core.rows.map(\.id) == ["42-1", "42-4", "42-5"])
        #expect(core.apps == ["dev.ycode.samples.NetFetch", "other.app"])
        core.app = "other.app"
        #expect(core.rows.map(\.id) == ["42-5"])
        core.app = nil
        core.sort(by: .status)
        #expect(core.sortColumn == .status && core.ascending)
        core.sort(by: .status)
        #expect(!core.ascending)
        core.select("42-4")
        let sections = core.headerSections(try #require(core.selected))
        #expect(sections.map(\.0) == ["General", "Request Headers", "Response Headers"])
        #expect(core.requestBodyText(try #require(core.selected)) == "{\n  \"a\" : 1\n}")
        #expect(NetInspectorCore.curl(try #require(core.selected)) == #"curl -X POST -H 'Content-Type: application/json' --data-binary '{"a":1}' 'http://127.0.0.1:47941/echo'"#)

        // Mock This Request, then Apply.
        core.newRule(from: core.capture.records[0])
        #expect(core.pane == .mocks && core.draft?.isNew == true)
        core.draft?.statusText = "503"
        core.draft?.delayText = "120"
        #expect(try await core.applyDraft() == nil)
        #expect(core.mocks.rules.count == 1 && core.mocks.rules[0].status == 503 && core.mocks.rules[0].delay == 120)
        #expect(try core.store.mocks() == core.mocks)
        core.draft?.statusText = "abc"
        #expect(try await core.applyDraft() == "The status is a number from 100 to 599.")
        core.draft?.statusText = "200"
        core.draft?.fails = true
        #expect(try await core.applyDraft() == nil)
        #expect(core.mocks.rules[0].fail == "timedOut" && core.mocks.rules[0].status == nil)
        try await core.setRule(core.mocks.rules[0].id, enabled: false)
        #expect(core.mocks.rules[0].enabled == false)
        try await core.removeRule(core.mocks.rules[0].id)
        #expect(core.mocks.rules.isEmpty && core.draft == nil)

        // Clear empties the file; the next read starts over.
        try await core.clear()
        await core.refresh()
        #expect(core.rows.isEmpty)
        try Data((Self.lines[0] + "\n").utf8).write(to: URL(fileURLWithPath: capturePath))
        await core.refresh()
        #expect(core.rows.map(\.id) == ["42-1"])
        try await core.setPaused(true)
        await core.refresh()
        #expect(core.paused && core.statusText.hasSuffix("Paused"))
    }

    @Test func draftValidation() {
        var d = NetRuleDraft(NetMockRule(url: ""))
        #expect(d.problem == "Enter a URL pattern.")
        d.rule.url = " */x "
        d.headersText = "Bad header"
        #expect(d.problem == "Each header line is “Name: value”.")
        d.headersText = "A: 1\nB: two: three"
        d.delayText = "-4"
        #expect(d.problem == "The delay is a number of milliseconds.")
        d.delayText = ""
        d.bodyText = "hi"
        #expect(d.problem == nil)
        let r = d.built
        #expect(r.url == "*/x" && r.headers == ["A": "1", "B": "two: three"] && r.body == "hi" && r.delay == nil && r.status == 200)
    }
}
