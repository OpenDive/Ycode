import Foundation
import Testing
import YcodeBuild
import YcodeDebug
import YcodeLanguage
@testable import YcodeIDECore

/// B7-F15-EDITOR, items 2 to 4 (shared by both IDEs through
/// `displayedIssues`): errors from a check made before the target's
/// settings were known never show, a restarted server's first check does
/// not bring them back, and files outside the workspace add no issues.
@MainActor
@Suite(.serialized) struct B7F15LiveIssueTests {
    /// A server that publishes, per document file name, `first` on open
    /// and `later` on every later check; it can report work in progress.
    final class Server: DAPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var receiving: (@Sendable (Data?) -> Void)?
        private var decoder = DAPFraming.Decoder()
        let first: [String: [String]], later: [String: [String]]
        private(set) var changes = 0
        init(first: [String: [String]], later: [String: [String]]) { self.first = first; self.later = later }

        func start(receiving: @escaping @Sendable (Data?) -> Void) throws { lock.withLock { self.receiving = receiving } }

        func reply(_ msg: JSON) {
            let r = lock.withLock { receiving }
            r?(DAPFraming.frame(msg.encoded()))
        }

        func publish(_ uri: JSON, _ messages: [String]) {
            let d: [JSON] = messages.map { m in
                ["range": ["start": ["line": 0, "character": 0], "end": ["line": 0, "character": 6]], "severity": 1, "message": .string(m)]
            }
            reply(["jsonrpc": "2.0", "method": "textDocument/publishDiagnostics", "params": ["uri": uri, "diagnostics": .array(d)]])
        }

        func progress(_ kind: String) {
            reply(["jsonrpc": "2.0", "method": "$/progress", "params": ["token": "indexing", "value": ["kind": .string(kind), "title": "Indexing"]]])
        }

        func send(_ data: Data) {
            let bodies = lock.withLock { decoder.append(data) }
            for body in bodies {
                guard let msg = try? JSON.decode(body) else { continue }
                let method = msg["method"]?.string
                if method == "exit" { close(); continue }
                if let uri = msg["params"]?["textDocument"]?["uri"], let name = uri.string.flatMap(URL.init(string:))?.lastPathComponent {
                    if method == "textDocument/didOpen" { publish(uri, first[name] ?? []) }
                    if method == "textDocument/didChange" {
                        lock.withLock { changes += 1 }
                        publish(uri, later[name] ?? [])
                    }
                }
                guard let id = msg["id"], method != nil else { continue }
                reply(["jsonrpc": "2.0", "id": id, "result": method == "initialize" ? ["capabilities": [:]] : .null])
            }
        }

        func close() {
            let r = lock.withLock { () -> (@Sendable (Data?) -> Void)? in
                defer { receiving = nil }
                return receiving
            }
            r?(nil)
        }
    }

    /// A package shaped like the sample: an app file that uses a type of
    /// another file of its target, and a unit test that imports XCTest.
    func package() throws -> (WorkspaceSession, app: URL, test: URL, dir: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("b7f15-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sources/App"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Tests/AppTests"), withIntermediateDirectories: true)
        try "// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: \"App\", targets: [.target(name: \"App\"), .testTarget(name: \"AppTests\", dependencies: [\"App\"])])\n"
            .write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        let app = dir.appendingPathComponent("Sources/App/ParityApp.swift")
        try "let total = Counter.tally()\n".write(to: app, atomically: true, encoding: .utf8)
        try "enum Counter { static func tally() -> Int { 1 } }\n".write(to: dir.appendingPathComponent("Sources/App/Counter.swift"), atomically: true, encoding: .utf8)
        let test = dir.appendingPathComponent("Tests/AppTests/ParityTests.swift")
        try "import XCTest\nfinal class ParityTests: XCTestCase {}\n".write(to: test, atomically: true, encoding: .utf8)
        return (WorkspaceSession(model: try WorkspaceModel(url: dir)), app, test, dir)
    }

    func shownErrors(_ s: WorkspaceSession) -> [String] {
        s.displayedIssues.filter { $0.severity == .error }.map(\.message)
    }

    /// Watches the shown errors for `seconds`, returning every one ever shown.
    func everShown(_ s: WorkspaceSession, for seconds: Double) async -> Set<String> {
        var seen = Set<String>()
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            seen.formUnion(shownErrors(s))
            try? await Task.sleep(for: .milliseconds(10))
        }
        return seen.union(shownErrors(s))
    }

    func poll(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    func withShortRecheck(_ body: () async throws -> Void) async rethrows {
        let saved = LanguageService.lateRecheckDelay
        LanguageService.lateRecheckDelay = .milliseconds(250)
        defer { LanguageService.lateRecheckDelay = saved }
        try await body()
    }

    // MARK: Item 3

    /// Opening the app file: the check with fallback settings says
    /// "Cannot find 'Counter' in scope"; the next check (with the target's
    /// settings) says nothing. The error is never shown, not even briefly.
    @Test func anErrorFromBeforeTheSettingsIsNeverShown() async throws {
        try await withShortRecheck {
            let (s, app, _, dir) = try package()
            defer { try? FileManager.default.removeItem(at: dir) }
            let server = Server(first: ["ParityApp.swift": ["Cannot find 'Counter' in scope"]], later: [:])
            await s.startLanguageService(opening: [(app, try String(contentsOf: app, encoding: .utf8))], transport: server)
            #expect(s.language?.liveDiagnostics[app.standardizedFileURL.path]?.isEmpty == false)
            #expect(await everShown(s, for: 1.5).isEmpty)
            #expect(server.changes == 1)
            #expect(s.language?.liveDiagnostics[app.standardizedFileURL.path]?.isEmpty == true)
            await s.language?.stop()
        }
    }

    /// A real error (the second check says the same) is shown after it.
    @Test func aRealErrorShowsAfterTheSecondCheck() async throws {
        try await withShortRecheck {
            let (s, app, _, dir) = try package()
            defer { try? FileManager.default.removeItem(at: dir) }
            let real = ["Cannot convert value of type 'String' to specified type 'Int'"]
            let server = Server(first: ["ParityApp.swift": real], later: ["ParityApp.swift": real])
            await s.startLanguageService(opening: [(app, try String(contentsOf: app, encoding: .utf8))], transport: server)
            #expect(shownErrors(s).isEmpty)
            #expect(await poll(3) { shownErrors(s) == real })
            try await Task.sleep(for: .milliseconds(800))
            #expect(server.changes == 1 && shownErrors(s) == real)
            await s.language?.stop()
        }
    }

    /// While the server prepares the target (work in progress), a second
    /// check that still fails does not show its errors; the check after
    /// the work ends decides.
    @Test func errorsWaitWhileTheServerIsBusy() async throws {
        try await withShortRecheck {
            let (s, _, test, dir) = try package()
            defer { try? FileManager.default.removeItem(at: dir) }
            let server = Server(first: ["ParityTests.swift": ["No such module 'XCTest'"]], later: ["ParityTests.swift": ["No such module 'XCTest'"]])
            await s.startLanguageService(transport: server)
            server.progress("begin")
            #expect(await poll(2) { s.language?.progress.isActive == true })
            s.language?.open(test, text: try String(contentsOf: test, encoding: .utf8))
            // The recheck comes back with the same error while busy: still hidden.
            #expect(await poll(3) { server.changes >= 1 })
            #expect(await everShown(s, for: 0.2).isEmpty)
            #expect(s.language?.errorConfirmation.isWaiting(test.standardizedFileURL.path) == true)
            await s.language?.stop()
        }
    }

    /// An edit's errors show at once (no second check).
    @Test func errorsFromAnEditShowAtOnce() async throws {
        let (s, app, _, dir) = try package()
        defer { try? FileManager.default.removeItem(at: dir) }
        let typo = ["Cannot find 'Countr' in scope"]
        let server = Server(first: [:], later: ["ParityApp.swift": typo])
        await s.startLanguageService(opening: [(app, try String(contentsOf: app, encoding: .utf8))], transport: server)
        s.language?.typingHold = LiveIssueHold(duration: 0)
        s.language?.change(app, text: "let total = Countr.tally()\n")
        #expect(await poll(2) { shownErrors(s) == typo })
        await s.language?.stop()
    }

    // MARK: Item 2

    /// A restarted server (the build context changed, as after ⌘B picks a
    /// destination) checks the open unit test first with fallback
    /// settings: "No such module 'XCTest'" is not shown.
    @Test func aRestartedServersFallbackCheckIsNotShown() async throws {
        try await withShortRecheck {
            let (s, _, test, dir) = try package()
            defer { try? FileManager.default.removeItem(at: dir) }
            let text = try String(contentsOf: test, encoding: .utf8)
            await s.startLanguageService(opening: [(test, text)], transport: Server(first: [:], later: [:]))
            #expect(await everShown(s, for: 0.3).isEmpty)
            let restarted = Server(first: ["ParityTests.swift": ["No such module 'XCTest'"]], later: [:])
            s.languageTransportFactory = { restarted }
            await s.restartLanguageService()
            #expect(s.language?.openTexts[test] == text)
            #expect(await everShown(s, for: 1.5).isEmpty)
            #expect(restarted.changes == 1)
            await s.language?.stop()
        }
    }

    // MARK: Item 4

    /// An SDK header opened by Jump to Definition (outside the workspace)
    /// adds no issue; a workspace file's error does.
    @Test func filesOutsideTheWorkspaceAddNoIssues() async throws {
        try await withShortRecheck {
            let (s, app, _, dir) = try package()
            defer { try? FileManager.default.removeItem(at: dir) }
            let sdk = FileManager.default.temporaryDirectory.appendingPathComponent("b7f15-sdk-\(UUID().uuidString)/Foundation.framework/Headers")
            try FileManager.default.createDirectory(at: sdk, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: sdk.deletingLastPathComponent().deletingLastPathComponent()) }
            let header = sdk.appendingPathComponent("NSString.h")
            try "@interface NSString\n@end\n".write(to: header, atomically: true, encoding: .utf8)
            let headerErrors = ["Unknown type name 'NSUInteger'", "Expected a type"]
            let appError = ["Cannot convert value of type 'String' to specified type 'Int'"]
            let server = Server(first: ["NSString.h": headerErrors, "ParityApp.swift": appError],
                                later: ["NSString.h": headerErrors, "ParityApp.swift": appError])
            await s.startLanguageService(opening: [(app, try String(contentsOf: app, encoding: .utf8))], transport: server)
            s.language?.open(header, text: try String(contentsOf: header, encoding: .utf8))
            #expect(await poll(3) { shownErrors(s) == appError })
            try await Task.sleep(for: .milliseconds(600))
            #expect(shownErrors(s) == appError)
            #expect(IssueSummary(s.displayedIssues).errors == 1)
            #expect(!s.isCheckedForIssues(header.path) && s.isCheckedForIssues(app.path))
            await s.language?.stop()
        }
    }

    @Test func issueScopeRoots() {
        let roots = IssueScope.roots(container: URL(fileURLWithPath: "/w/Parity/Parity.xcodeproj"), kind: .project,
                                     projectPaths: ["/w/Parity/Parity.xcodeproj", "/elsewhere/Kit/Kit.xcodeproj"])
        #expect(IssueScope.isInside("/w/Parity/ParityTests/ParityTests.swift", roots: roots))
        #expect(IssueScope.isInside("/elsewhere/Kit/Kit.swift", roots: roots))
        #expect(!IssueScope.isInside("/w/ParityOther/x.swift", roots: roots))
        #expect(!IssueScope.isInside("/Applications/Dev.app/SDKs/MacOSX.sdk/usr/include/stdio.h", roots: roots))
    }

    // MARK: The rule itself

    @Test func confirmationRule() {
        func d(_ m: String, severity: Int = 1) -> LSPDiagnostic {
            LSPDiagnostic(["range": ["start": ["line": 0, "character": 0], "end": ["line": 0, "character": 1]], "severity": .number(Double(severity)), "message": .string(m)])
        }
        var c = LiveErrorConfirmation()
        func pub(_ p: String, _ l: [LSPDiagnostic], busy: Bool = false) -> Bool { c.published(p, l, serverBusy: busy) }
        // Opened: held; a warning alone shows.
        #expect(!pub("/a", [d("x")]))
        #expect(pub("/b", [d("w", severity: 2)]))
        // The same again before any recheck: still held.
        #expect(!pub("/a", [d("x")]))
        let rechecks = c.takeRechecks()
        #expect(rechecks == ["/a"])
        // Rechecked while busy: held until the cap.
        #expect(!pub("/a", [d("x")], busy: true))
        for _ in 1..<(LiveErrorConfirmation.attemptsCap - 1) {
            _ = c.takeRechecks()
            #expect(!pub("/a", [d("x")], busy: true))
        }
        _ = c.takeRechecks()
        #expect(pub("/a", [d("x")], busy: true))
        // Confirmed: the same errors show at once later.
        #expect(pub("/a", [d("x")]))
        // New errors with no edit wait again; an edit's errors do not.
        #expect(!pub("/a", [d("y")]))
        c.noteEdited("/a")
        #expect(pub("/a", [d("z")]))
        // No errors: nothing waits.
        #expect(pub("/a", []) && !c.isWaiting("/a"))
    }
}

/// B7-F15-EDITOR, item 5, the shared rules both IDEs use: ⌃1–⌃6 are the
/// menu bar's jump-bar commands (never text), and ⌃6's filter field sits
/// whole inside its shown row.
@Suite struct B7F15JumpBarKeyTests {
    @Test func controlDigitsAreTheJumpBarCommands() {
        let expected = ["1": "showRelatedItemsMenu:", "2": "showPreviousHistoryMenu:", "3": "showNextHistoryMenu:",
                        "4": "showTopLevelItemsMenu:", "5": "showGroupFilesMenu:", "6": "showDocumentItemsMenu:"]
        for (key, action) in expected {
            #expect(JumpBarMenuKeys.action(key: key, modifiers: .control) == action, "⌃\(key)")
        }
        #expect(JumpBarMenuKeys.action(key: "3", modifiers: []) == nil)
        #expect(JumpBarMenuKeys.action(key: "3", modifiers: [.control, .option]) == nil)
        #expect(JumpBarMenuKeys.action(key: "7", modifiers: .control) == nil)
        #expect(JumpBarMenuKeys.action(key: "a", modifiers: .control) == nil)
    }

    @Test func filterFieldIsWholeInItsRow() {
        let row = JumpBarSegmentMenus.filterFieldRowHeight
        let f = JumpBarSegmentMenus.filterFieldFrame(rowHeight: row, rowWidth: 260)
        #expect(f.y >= 0 && f.y + f.height <= row && f.height == 22)
        #expect(f.x == 10 && f.x + f.width == 250)
        // Hidden (zero-height row): the field is below it, out of sight.
        let hidden = JumpBarSegmentMenus.filterFieldFrame(rowHeight: 0, rowWidth: 260)
        #expect(hidden.y + hidden.height <= 0)
    }
}
