import Foundation
import Testing
@testable import YcodeWorkspace

/// The Test and Profile actions' writers (parity inventory P-115): every
/// change round-trips, and undoing it gives the original bytes back.
@Suite struct SchemeTestActionTests {
    func fixture() throws -> (text: String, scheme: Scheme) {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/App.xcodeproj/xcshareddata/xcschemes/App", withExtension: "xcscheme"))
        let text = try String(contentsOf: url, encoding: .utf8)
        return (text, try Scheme(parsing: text, name: "App"))
    }

    static let testsID = "0E0000000000000000000002"
    static let app = Scheme.BuildableReference(blueprintIdentifier: "0E0000000000000000000001", buildableName: "App.app",
                                               blueprintName: "App", referencedContainer: "container:App.xcodeproj")
    static let more = Scheme.BuildableReference(blueprintIdentifier: "0E0000000000000000000003", buildableName: "MoreTests.xctest",
                                                blueprintName: "MoreTests", referencedContainer: "container:App.xcodeproj")

    /// The text parses back to the same scheme, which writes the same text.
    func roundTrips(_ s: Scheme) throws -> String {
        let written = s.serialized()
        let back = try Scheme(parsing: written, name: s.name)
        #expect(back.serialized() == written)
        return written
    }

    @Test func unchangedSchemeIsByteStable() throws {
        let (text, s) = try fixture()
        #expect(s.serialized() == text)
        #expect(s.testableEntries.map(\.reference.blueprintName) == ["AppTests"])
        #expect(s.testableEntries[0].parallelization == .swiftTestingOnly)
        #expect(s.usesLaunchArguments("TestAction") && s.usesLaunchArguments("ProfileAction"))
        #expect(!s.gathersCoverage && !s.capturesScreenshots && s.coverageTargets.isEmpty)
    }

    @Test func testableOptions() throws {
        var (text, s) = try fixture()
        s.setTestableSkipped(true, blueprintIdentifier: Self.testsID)
        s.setTestableParallelization(.all, blueprintIdentifier: Self.testsID)
        s.setTestableRandomOrder(true, blueprintIdentifier: Self.testsID)
        let written = try roundTrips(s)
        #expect(written.contains("""
                 <TestableReference
                    skipped = "YES"
                    parallelizable = "YES"
                    testExecutionOrdering = "random">
        """))
        let e = try #require(s.testableEntries.first)
        #expect(e.skipped && e.parallelization == .all && e.randomOrder)
        s.setTestableParallelization(.none, blueprintIdentifier: Self.testsID)
        #expect(s.testableEntries[0].parallelization == .none)
        s.setTestableSkipped(false, blueprintIdentifier: Self.testsID)
        s.setTestableParallelization(.swiftTestingOnly, blueprintIdentifier: Self.testsID)
        s.setTestableRandomOrder(false, blueprintIdentifier: Self.testsID)
        #expect(s.serialized() == text)
    }

    @Test func skippedTests() throws {
        var (text, s) = try fixture()
        s.setTestSkipped("AppTests/testLaunch()", true, blueprintIdentifier: Self.testsID)
        s.setTestSkipped("SlowTests", true, blueprintIdentifier: Self.testsID)
        s.setTestSkipped("SlowTests", true, blueprintIdentifier: Self.testsID)
        let written = try roundTrips(s)
        #expect(written.contains("""
                    </BuildableReference>
                    <SkippedTests>
                       <Test
                          Identifier = "AppTests/testLaunch()">
                       </Test>
                       <Test
                          Identifier = "SlowTests">
                       </Test>
                    </SkippedTests>
                 </TestableReference>
        """))
        #expect(s.testableEntries[0].skippedTests == ["AppTests/testLaunch()", "SlowTests"])
        s.setTestSkipped("AppTests/testLaunch()", false, blueprintIdentifier: Self.testsID)
        s.setTestSkipped("SlowTests", false, blueprintIdentifier: Self.testsID)
        #expect(s.serialized() == text)
    }

    @Test func addAndRemoveTestables() throws {
        var (text, s) = try fixture()
        s.addTestable(Self.more)
        s.addTestable(Self.more)
        #expect(s.testableEntries.map(\.reference.blueprintName) == ["AppTests", "MoreTests"])
        _ = try roundTrips(s)
        s.removeTestable(blueprintIdentifier: Self.more.blueprintIdentifier)
        #expect(s.serialized() == text)
        // The last one leaves an empty Testables element.
        s.removeTestable(blueprintIdentifier: Self.testsID)
        let written = try roundTrips(s)
        #expect(written.contains("<Testables>\n      </Testables>"))
        #expect(s.testableEntries.isEmpty)
    }

    @Test func testAndProfileArguments() throws {
        var (text, s) = try fixture()
        s.setUsesLaunchArguments(false, action: "TestAction")
        s.setArguments([.init(value: "-UITests", isEnabled: true)], of: "TestAction")
        s.setEnvironment([.init(key: "MODE", value: "ci", isEnabled: false)], of: "TestAction")
        s.setMacroExpansionOrdered(Self.app, action: "TestAction")
        let written = try roundTrips(s)
        #expect(written.contains("shouldUseLaunchSchemeArgsEnv = \"NO\""))
        // MacroExpansion before Testables, arguments after.
        let order = ["<MacroExpansion>", "<Testables>", "<CommandLineArguments>", "<EnvironmentVariables>"].map {
            written.range(of: $0, range: written.range(of: "<TestAction")!.upperBound..<written.endIndex)!.lowerBound
        }
        #expect(order == order.sorted())
        #expect(s.arguments(of: "TestAction") == [.init(value: "-UITests", isEnabled: true)])
        #expect(s.environment(of: "TestAction") == [.init(key: "MODE", value: "ci", isEnabled: false)])
        #expect(!s.usesLaunchArguments("TestAction"))
        // The Run action's lists are untouched.
        #expect(s.arguments(of: "LaunchAction").count == 2)
        s.setUsesLaunchArguments(true, action: "TestAction")
        s.setArguments([], of: "TestAction")
        s.setEnvironment([], of: "TestAction")
        s.setMacroExpansionOrdered(nil, action: "TestAction")
        #expect(s.serialized() == text)

        s.setArguments([.init(value: "-profile", isEnabled: true)], of: "ProfileAction")
        let profile = try roundTrips(s)
        #expect(profile.contains("""
           <ProfileAction
              buildConfiguration = "Release">
              <CommandLineArguments>
                 <CommandLineArgument
                    argument = "-profile"
                    isEnabled = "YES">
                 </CommandLineArgument>
              </CommandLineArguments>
           </ProfileAction>
        """))
        s.setArguments([], of: "ProfileAction")
        #expect(s.serialized() == text)
    }

    @Test func coverageAndScreenCapture() throws {
        var (text, s) = try fixture()
        s.setGathersCoverage(true)
        s.setCoverageOnlySpecifiedTargets(true)
        s.setCoverageTargets([Self.app])
        s.setCapturesScreenshots(true)
        let written = try roundTrips(s)
        #expect(written.contains("codeCoverageEnabled = \"YES\""))
        #expect(written.contains("onlyGenerateCoverageForSpecifiedTargets = \"YES\""))
        #expect(written.contains("preferredScreenCaptureFormat = \"screenshots\""))
        // CodeCoverageTargets is the action's last child.
        #expect(written.range(of: "</Testables>")!.lowerBound < written.range(of: "<CodeCoverageTargets>")!.lowerBound)
        #expect(written.range(of: "</CodeCoverageTargets>")!.lowerBound < written.range(of: "</TestAction>")!.lowerBound)
        #expect(s.gathersCoverage && s.coverageOnlySpecifiedTargets && s.capturesScreenshots)
        #expect(s.coverageTargets.map(\.blueprintName) == ["App"])
        s.setGathersCoverage(false)
        s.setCoverageOnlySpecifiedTargets(false)
        s.setCoverageTargets([])
        s.setCapturesScreenshots(false)
        #expect(s.serialized() == text)
    }

    @Test func childOrderPlacesNewElements() throws {
        var (_, s) = try fixture()
        s.setActionChild("PreActions", children: [XMLNode("ExecutionAction")], of: "TestAction")
        let written = try roundTrips(s)
        let test = written.range(of: "<TestAction")!.upperBound
        #expect(written.range(of: "<PreActions>", range: test..<written.endIndex)!.lowerBound
                < written.range(of: "<Testables>")!.lowerBound)
    }

    @Test func autocreatedSchemeBuildsHostedTests() throws {
        let s = Scheme.autocreated(for: Self.app, isTestBundle: false, isRunnable: true,
                                   hostedTests: [Self.more], autocreateTestPlan: true)
        #expect(s.buildEntries.map(\.reference.blueprintName) == ["App", "MoreTests"])
        #expect(s.buildEntries[1].actions == [.testing, .analyzing])
        _ = try roundTrips(s)
    }
}
