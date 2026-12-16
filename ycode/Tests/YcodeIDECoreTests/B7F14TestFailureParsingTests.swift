import Foundation
import Testing
import YcodeBuild
@testable import YcodeIDECore

/// B7-F14-TESTS, bug 2: xcodebuild's own end-of-run summary names the
/// failed test (`Test case 'Class.method()' failed on '…'`), and the
/// assertion's message and line come from the result bundle; the failure
/// then gets the test file's whole path and lands in the Issue navigator
/// under the test target.
struct B7F14TestFailureParsingTests {
    static let summary = """
    Testing started
    Test suite 'FailsTests' started on 'My Mac - Fails (83182)'
    Test case 'FailsTests.testFailsOnPurpose()' failed on 'My Mac - Fails (83182)' (0.196 seconds)
    Test case 'FailsTests.testPasses()' passed on 'My Mac - Fails (83182)' (0.001 seconds)
    """

    static let bundleJSON = #"""
    {"devices":[],"testNodes":[{"name":"Fails","nodeType":"Test Plan","result":"Failed","children":[
      {"name":"FailsTests","nodeType":"Unit test bundle","result":"Failed","children":[
        {"name":"FailsTests","nodeType":"Test Suite","result":"Failed","children":[
          {"name":"testFailsOnPurpose()","nodeIdentifier":"FailsTests/testFailsOnPurpose()","nodeType":"Test Case","result":"Failed","children":[
            {"name":"FailsTests.swift:9: XCTAssertEqual failed: (\"4\") is not equal to (\"5\") - arithmetic is off","nodeType":"Failure Message","result":"Failed"}]},
          {"name":"testPasses()","nodeIdentifier":"FailsTests/testPasses()","nodeType":"Test Case","result":"Passed"}]}]}]}]}
    """#

    @Test func summaryLinesGiveOutcomes() {
        let o = TestResultParser.parse(Self.summary)
        #expect(o.map(\.name) == ["testFailsOnPurpose", "testPasses"])
        #expect(o.map(\.suite) == ["FailsTests", "FailsTests"])
        #expect(o.map(\.status) == [.failed, .passed])
        #expect(o.first?.duration == 0.196)
    }

    /// The runner's own lines first, then xcodebuild's summary of the
    /// same test: the failure's message stays.
    @Test func summaryAfterTheRunnersLinesKeepsTheFailure() {
        let text = """
        /p/FailsTests/FailsTests.swift:9: error: -[FailsTests.FailsTests testFailsOnPurpose] : XCTAssertEqual failed - arithmetic is off
        Test Case '-[FailsTests.FailsTests testFailsOnPurpose]' failed (0.196 seconds).
        """ + "\n" + Self.summary
        let o = TestResultParser.parse(text)
        #expect(o.first { $0.name == "testFailsOnPurpose" }?.failures.map(\.message) == ["XCTAssertEqual failed - arithmetic is off"])
    }

    /// A failure under a run's device node, with its `sourceLocation`
    /// (the whole path).
    @Test func nestedFailureWithSourceLocation() throws {
        let json = #"""
        {"devices":[],"testPlanConfigurations":[],"testNodes":[{"name":"P","nodeType":"Test Plan","children":[
          {"name":"T","nodeType":"Unit test bundle","children":[{"name":"S","nodeType":"Test Suite","children":[
            {"name":"testX()","nodeType":"Test Case","result":"Failed","children":[{"name":"My Mac","nodeType":"Device","children":[
              {"name":"S.swift:4: XCTFail","nodeType":"Failure Message","sourceLocation":{"filePath":"/p/T/S.swift","lineNumber":4}}]}]}]}]}]}]}
        """#
        let f = try #require(TestResultBundleFailures.failures(fromTestsJSON: Data(json.utf8))["S/testX"]?.first)
        #expect(f.location?.file == "/p/T/S.swift" && f.location?.line == 4 && f.message == "XCTFail")
    }

    @Test func bundleMessagesFillTheFailedTests() throws {
        let failures = TestResultBundleFailures.failures(fromTestsJSON: Data(Self.bundleJSON.utf8))
        let f = try #require(failures["FailsTests/testFailsOnPurpose"]?.first)
        #expect(f.location?.file == "FailsTests.swift" && f.location?.line == 9)
        #expect(f.message == #"XCTAssertEqual failed: ("4") is not equal to ("5") - arithmetic is off"#)
        let filled = TestResultBundleFailures.fill(TestResultParser.parse(Self.summary), from: failures)
        #expect(filled.first?.failures.count == 1 && filled.last?.failures.isEmpty == true)
        // The test file's whole path (from discovery), as the session does.
        let file = "/p/FailsTests/FailsTests.swift"
        let tests = [DiscoveredTest(file: file, suite: "FailsTests", name: "testFailsOnPurpose", line: 8, kind: .xctest)]
        let resolved = TestFailureFiles.resolve(filled, tests: tests)
        #expect(resolved.first?.failures.first?.location?.file == file)
    }
}
