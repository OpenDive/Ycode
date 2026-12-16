import Foundation
import Testing
import YcodeBuild
import YcodeSimFeatures
@testable import YcodeIDEShell

/// The Network inspector's Linux window at the model (B7-NETINSPECT): the
/// Debug navigator's Network gauge row opens it (a placeholder off a Ycode
/// simulator), a device's capture fills the table, the toolbar's actions
/// and the Mocks pane write the device's files.
@MainActor
@Suite(.serialized) struct ShellNetInspectorTests {
    static let lines = [
        #"{"e":"start","id":"7-1","kind":"http","app":"dev.ycode.samples.NetFetch","pid":7,"t":1000.0,"method":"GET","url":"http://127.0.0.1:47941/todos.json","reqHeaders":{"Accept":"application/json"}}"#,
        #"{"e":"end","id":"7-1","t":1000.2,"status":200,"resHeaders":{"Content-Type":"application/json"},"resBody":"W3siaWQiOjF9XQ==","resBodySize":10,"resBodyTruncated":false,"mime":"application/json","timing":{"connect":2,"send":0.5,"wait":150,"receive":1,"total":200}}"#,
        #"{"e":"start","id":"7-2","kind":"http","app":"dev.ycode.samples.NetFetch","pid":7,"t":1001.0,"method":"POST","url":"http://127.0.0.1:47941/echo","reqHeaders":{"Content-Type":"application/json"},"reqBody":"eyJhIjoxfQ==","reqBodySize":7}"#,
        #"{"e":"end","id":"7-2","t":1001.1,"status":500,"resHeaders":{"Content-Type":"text/plain"},"resBody":"b29wcw==","resBodySize":4,"mime":"text/plain"}"#,
    ]

    func device() throws -> String {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("net-shell-\(UUID().uuidString)").path
        let dir = NetInspectFiles.directory(device: d)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try (Self.lines.joined(separator: "\n") + "\n").write(toFile: dir + "/" + NetInspectFiles.capture, atomically: true, encoding: .utf8)
        return d
    }

    func waitFor(_ cond: () -> Bool) async {
        for _ in 0..<100 where !cond() { try? await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func networkGaugeRowOpensThePlaceholderOffAYcodeSimulator() {
        let m = ShellNetInspectorModel.shared
        var opened: [String] = []
        m.openWindow = { opened.append($0) }
        #expect(!ShellNetInspectorModel.debugRowSelected("gauge:CPU", destination: nil))
        #expect(opened.isEmpty)
        #expect(ShellNetInspectorModel.debugRowSelected("gauge:Network", destination: nil))
        #expect(opened == [ShellNetInspectorModel.windowID])
        #expect(m.core == nil)
        #expect(m.placeholder == NetInspectorTexts.notYcode)
        #expect(m.title == "Network")
        #expect(ShellNetInspectorModel.store(for: Destination.myMac) == nil)
    }

    @Test func captureFillsTheTableAndTheDetail() async throws {
        let d = try device()
        defer { try? FileManager.default.removeItem(atPath: d) }
        let m = ShellNetInspectorModel()
        var opened: [String] = []
        m.openWindow = { opened.append($0) }
        m.show(store: NetDeviceStore(access: LocalNetAccess(device: d)), device: "iPhone")
        defer { m.windowClosed() }
        await m.refresh()
        let core = try #require(m.core)
        #expect(opened == [ShellNetInspectorModel.windowID])
        #expect(m.title == "Network — iPhone")
        #expect(core.rows.map(\.method) == ["GET", "POST"])
        #expect(core.rows.map(\.statusClass) == [.success, .serverError])
        m.sort(by: .status)
        #expect(core.rows.map(\.method) == ["GET", "POST"])
        m.sort(by: .status)
        #expect(core.rows.map(\.method) == ["POST", "GET"])
        m.filter = "echo"
        #expect(core.rows.map(\.method) == ["POST"])
        m.filter = ""
        m.select("7-1")
        m.setTab(.response)
        #expect(core.tab == .response)
        #expect(core.responseBodyText(try #require(core.selected))?.contains("\"id\" : 1") == true)
        #expect(m.imageFile(for: try #require(core.selected)) == nil)
        m.setApp("other.app")
        #expect(core.rows.isEmpty)
        m.setApp(nil)
        let har = FileManager.default.temporaryDirectory.appendingPathComponent("net-\(UUID().uuidString).har").path
        defer { try? FileManager.default.removeItem(atPath: har) }
        #expect(m.exportHAR(to: har))
        #expect(((try? String(contentsOfFile: har, encoding: .utf8)) ?? "").contains("\"version\" : \"1.2\""))
    }

    @Test func pauseClearAndMocksWriteTheDevice() async throws {
        let d = try device()
        defer { try? FileManager.default.removeItem(atPath: d) }
        let dir = NetInspectFiles.directory(device: d)
        let m = ShellNetInspectorModel()
        m.show(store: NetDeviceStore(access: LocalNetAccess(device: d)), device: "iPhone")
        defer { m.windowClosed() }
        await m.refresh()
        let core = try #require(m.core)
        m.togglePause()
        await waitFor { core.paused }
        #expect(FileManager.default.fileExists(atPath: dir + "/" + NetInspectFiles.paused))
        m.togglePause()
        await waitFor { !core.paused }
        #expect(!FileManager.default.fileExists(atPath: dir + "/" + NetInspectFiles.paused))

        m.mockThis("7-1")
        #expect(core.pane == .mocks)
        #expect(core.draft?.rule.url == "http://127.0.0.1:47941/todos.json")
        m.editDraft { $0.statusText = "abc" }
        m.applyDraft()
        await waitFor { m.formMessage != nil }
        #expect(m.formMessage == "The status is a number from 100 to 599.")
        m.editDraft { $0.statusText = "201"; $0.bodyText = "[]"; $0.delayText = "100" }
        m.applyDraft()
        await waitFor { !core.mocks.rules.isEmpty }
        #expect(m.formMessage == nil)
        let mocksURL = URL(fileURLWithPath: dir + "/" + NetInspectFiles.mocks)
        let set = NetMockSet.decode(try Data(contentsOf: mocksURL))
        #expect(set.rules.map(\.status) == [201])
        #expect(set.rules.first?.delay == 100)
        let id = try #require(set.rules.first?.id)
        m.setRule(id, enabled: false)
        await waitFor { core.mocks.rules.first?.enabled == false }
        let after = NetMockSet.decode(try Data(contentsOf: mocksURL))
        #expect(after.rules.first?.enabled == false)
        m.removeRule(id)
        await waitFor { core.mocks.rules.isEmpty }
        #expect(core.draft == nil)

        m.clear()
        await waitFor { core.capture.records.isEmpty }
        #expect(core.rows.isEmpty)
        #expect(((try? Data(contentsOf: URL(fileURLWithPath: dir + "/" + NetInspectFiles.capture))) ?? Data([1])).isEmpty)
    }
}
