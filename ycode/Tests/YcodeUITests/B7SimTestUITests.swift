#if os(macOS)
import AppKit
import CYcodeTestOffscreen
import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore
@testable import YcodeUI

private let ycodeDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// ⌘U on the Ycode simulator from the macOS IDE (B7-SIMTEST,
/// docs/beta7/b7-simtest.md): the SimCounter sample's three unit tests (one
/// failing on purpose) and its UI test run on a remote simulator host, the
/// results reach the Test navigator and the issues, and the test report
/// shows them. Opt-in: `YCODE_B7SIMTEST_REMOTE` (ssh destination),
/// `YCODE_B7SIMTEST_DATA`, `YCODE_B7SIMTEST_RUNTIME`, `YCODE_B7SIMTEST_SIMD`,
/// `YCODE_B7SIMTEST_DEVICE`, the swift-build helper (`YCODE_SWB`) and the
/// simulator build of the agent (`YCODE_TEST_AGENT_IPHONESIMULATOR`).
/// Offscreen: the report is drawn into `.build-ide/b7-simtest-shots`.
@MainActor
@Suite(.serialized, .heavyIntegration, .timeLimit(.minutes(60))) struct B7SimTestUITests {
    static let shots = ycodeDir.appendingPathComponent(".build-ide/b7-simtest-shots")

    func shot(_ view: NSView, _ name: String, dark: Bool = true) {
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? FileManager.default.createDirectory(at: Self.shots, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: Self.shots.appendingPathComponent(name))
    }

    @Test func simCounterUnitAndUITestsRunOnTheYcodeSimulator() async throws {
        let env = ProcessInfo.processInfo.environment
        let ycodebuild = ycodeDir.appendingPathComponent(".build/debug/ycodebuild").path
        guard let destination = env["YCODE_B7SIMTEST_REMOTE"], let data = env["YCODE_B7SIMTEST_DATA"], let runtime = env["YCODE_B7SIMTEST_RUNTIME"],
              let simd = env["YCODE_B7SIMTEST_SIMD"], let helper = env["YCODE_SWB"], let agent = env["YCODE_TEST_AGENT_IPHONESIMULATOR"] else {
            print("skipping: YCODE_B7SIMTEST_REMOTE and friends, the swift-build helper or the simulator test agent are not set")
            return
        }
        try #require(YcodeOffscreenIsActive(), "the offscreen guard is not installed")
        _ = NSApplication.shared
        let tool = env["YCODE_B7SIMTEST_YCODEBUILD"] ?? ycodebuild
        let dir = ycodeDir.appendingPathComponent(".build-ide/b7-simtest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.copyItem(at: ycodeDir.appendingPathComponent("Samples/SimTestSamples/SimCounter"), to: dir.appendingPathComponent("SimCounter"))
        let project = dir.appendingPathComponent("SimCounter/SimCounter.xcodeproj")
        let session = WorkspaceSession(model: try WorkspaceModel(url: project))
        session.scheme = "SimCounter"
        session.testRunner.xcodebuild = [tool]
        let junit = Self.shots.appendingPathComponent("junit-macos.xml").path
        session.testRunner.environment = ["YCODE_SWB": helper, "YCODE_TEST_AGENT_IPHONESIMULATOR": agent, "YCODE_JUNIT_PATH": junit,
                                          "YCODE_UI_TESTS_IN_APP": "1"]
        var settings = RemoteSimulatorSettings(destination: destination, dataDirectory: data, runtimeRoot: runtime, simdPath: simd,
                                               deviceName: env["YCODE_B7SIMTEST_DEVICE"] ?? "ycode-simtest-1")
        settings.warmBoot = true
        session.remoteSimulatorForTests = { _ in RemoteSimulator(settings: settings, target: nil) }
        session.destination = RemoteSimulator.destination
        await session.testsDiscovered()
        let outcomes = await session.runTests()
        print("---- test log ----\n" + session.buildLog.suffix(80).joined(separator: "\n"))
        func status(_ id: String) -> TestOutcome.Status? { session.tests.first { $0.identifier == id }.flatMap { session.testResults[$0] } }
        #expect(status("SimCounterTests/testStartsAtZero") == .passed)
        #expect(status("SimCounterTests/testIncrement") == .passed)
        #expect(status("SimCounterTests/testFailsOnPurpose") == .failed)
        #expect(status("SimCounterUITests/testTapAdd") == .passed)
        #expect(outcomes.count == 4)
        #expect(session.issues.contains { $0.message.contains("fails as written") && $0.location?.file.hasSuffix("SimCounterTests.swift") == true })
        #expect(FileManager.default.fileExists(atPath: junit))
        // The report as the window shows it: Failed Tests, then All Tests.
        if let r = session.reports.first(where: { $0.kind == .test }) {
            let failed = TestReportView(report: r, page: .tests)
            failed.frame = NSRect(x: 0, y: 0, width: 1000, height: 640)
            shot(failed, "macos-test-report.png")
            shot(failed, "macos-test-report-light.png", dark: false)
        }
    }
}
#endif
