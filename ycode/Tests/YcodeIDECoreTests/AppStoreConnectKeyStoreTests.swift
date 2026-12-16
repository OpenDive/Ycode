import Foundation
import Testing
@testable import YcodeIDECore

// Settings ▸ Accounts: the App Store Connect key list (B7-SIGNING, #43).
@Suite struct AppStoreConnectKeyStoreTests {
    @Test func keysAreAddedReplacedAndRemoved() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-asc-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AppStoreConnectKeyFileStore(url: dir.appendingPathComponent("keys.json"))
        #expect(store.keys().isEmpty)
        #expect(AccountsPage.rows(from: store).isEmpty)
        let a = AppStoreConnectAPIKey(keyID: "ABCDE12345", issuerID: "6053b7fe-68a8-4acb-89be-165aa6465141", keyFile: URL(fileURLWithPath: "/keys/AuthKey_ABCDE12345.p8"))
        try store.add(a)
        var b = a
        b.keyID = "ZYXWV98765"
        b.keyFile = URL(fileURLWithPath: "/keys/second.p8")
        try store.add(b)
        var a2 = a
        a2.keyFile = URL(fileURLWithPath: "/keys/moved.p8")
        try store.add(a2)
        #expect(store.keys().map(\.keyID) == ["ZYXWV98765", "ABCDE12345"])
        #expect(store.keys().last?.keyFile.lastPathComponent == "moved.p8")
        #expect(AccountsPage.rows(from: store) == [AccountsPage.Row(title: "App Store Connect API Key", detail: "ZYXWV98765"),
                                                   AccountsPage.Row(title: "App Store Connect API Key", detail: "ABCDE12345")])
        // Only IDs and the files' paths are written; a replaced key's old path is gone.
        let text = try String(contentsOf: store.url, encoding: .utf8)
        #expect(text.contains("AuthKey") == false)
        #expect(text.contains("moved.p8") && text.contains("second.p8"))
        try store.remove(keyID: "ZYXWV98765")
        #expect(AppStoreConnectKeyFileStore(url: store.url).keys().map(\.keyID) == ["ABCDE12345"])
    }
}
