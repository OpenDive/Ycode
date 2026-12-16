#if os(macOS)
import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore

/// B7-F14-TESTS, bug 2: a failed test is listed in the Issue navigator
/// under its test target, grouped by file, with the failing assertion's
/// message, at the failing line (the editor's inline annotation reads the
/// same issue). A macOS App with XCTest unit tests from the New Project
/// generator, run with `xcodebuild test` (Ycode's own sample project).
/// Opt in with `YCODE_B7F14_XCODEBUILD=1` (it builds and runs the app's
/// tests, about a minute).
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["YCODE_B7F14_XCODEBUILD"] == "1"), .timeLimit(.minutes(10)))
struct B7F14TestFailureIssuesTests {
    @Test func failedXCTestIsListedUnderItsTarget() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("ycode-b7f14-fail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let d = try #require(ProjectTemplates.find("macos.app"))
        let form = d.makeForm([TemplateOptionID.productName: "Fails", TemplateOptionID.organizationIdentifier: "org.ycode.tests",
                               TemplateOptionID.testingSystem: "XCTest"])
        let project = try ProjectGenerator.create(d, form, in: dir)
        let root = project.deletingLastPathComponent()
        let testFile = root.appendingPathComponent("FailsTests/FailsTests.swift")
        try """
        import XCTest

        final class FailsTests: XCTestCase {
            func testPasses() {
                XCTAssertEqual(1 + 1, 2)
            }

            func testFailsOnPurpose() {
                XCTAssertEqual(2 + 2, 5, "arithmetic is off")
            }
        }

        """.write(to: testFile, atomically: true, encoding: .utf8)

        let session = WorkspaceSession(model: try WorkspaceModel(url: project))
        session.scheme = "Fails"
        session.testRunner = TestRunner()
        session.buildSystemPreference = .xcodebuild
        await session.testsDiscovered()
        // The unit tests only (the UI tests would take over the screen).
        let unit = session.tests.filter { $0.suite == "FailsTests" }
        #expect(unit.count == 2, "\(session.tests)")
        let outcomes = await session.runTests(only: unit)
        let log = session.buildLog.filter { $0.contains("Test ") || $0.contains("error") || $0.contains("Testing") }.suffix(60).joined(separator: "\n")
        #expect(outcomes.contains { $0.name == "testFailsOnPurpose" && $0.status == .failed }, "\(log)")

        // The issue: at line 9 of the test file, the assertion's message.
        let issue = try #require(session.displayedIssues.first { $0.location?.line == 9 }, "\(session.displayedIssues) \(log)")
        #expect(IssueMerge.canonicalPath(issue.location?.file ?? "") == IssueMerge.canonicalPath(testFile.path))
        #expect(issue.message.contains("arithmetic is off") && issue.message.contains("XCTAssertEqual failed"), "\(issue.message)")
        #expect(session.testFailureMessages.contains(issue.message))

        // The Issue navigator: under the test target, in the file's row.
        var nav = IssueNavigatorModel()
        let tree = IssueNavigatorModel.tree(nav.entries(fresh: session.displayedIssues), grouping: session.issueGrouping)
        nav.errorsOnly = false
        let target = try #require(tree.first { $0.kind == .target && $0.title == "FailsTests" }, "\(tree.map(\.title))")
        #expect(target.files.map(\.title) == ["FailsTests"])
        #expect(target.files.first?.entries.contains { $0.diagnostic.message == issue.message } == true)
        #expect(!tree.contains { $0.kind == .project })
    }
}
#endif
