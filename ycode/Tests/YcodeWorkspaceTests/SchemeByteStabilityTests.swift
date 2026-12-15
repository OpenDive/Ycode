import Foundation
import Testing
@testable import YcodeWorkspace

/// B7-F14-SCHEME item 1: a scheme Ycode did not change is written back
/// byte for byte, whoever wrote it; a changed one keeps the rest of its
/// file as it was (attribute order, unknown elements and attributes,
/// comments, whitespace style).
@Suite struct SchemeByteStabilityTests {
    /// Schemes in several layouts: Xcode's, Ycode's autocreated one, a
    /// compact one-line file with self-closing tags, single quotes and a
    /// comment, and a two-space one with attributes on one line and
    /// elements and attributes Ycode does not know.
    static let compact = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        + #"<!-- written by a tool --><Scheme version='1.7' LastUpgradeVersion='2700'><BuildAction parallelizeBuildables='YES'>"#
        + #"<BuildActionEntries><BuildActionEntry buildForRunning='YES' buildForTesting='YES'><BuildableReference BuildableIdentifier='primary' "#
        + #"BlueprintIdentifier='AAA' BuildableName='App.app' BlueprintName='App' ReferencedContainer='container:App.xcodeproj'/>"#
        + #"</BuildActionEntry></BuildActionEntries></BuildAction><LaunchAction buildConfiguration='Debug' launchStyle='0'>"#
        + #"<BuildableProductRunnable runnableDebuggingMode='0'><BuildableReference BuildableIdentifier='primary' BlueprintIdentifier='AAA' "#
        + #"BuildableName='App.app' BlueprintName='App' ReferencedContainer='container:App.xcodeproj'/></BuildableProductRunnable>"#
        + "</LaunchAction></Scheme>"

    static let twoSpace = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Scheme LastUpgradeVersion="1600" version="1.7" customToolFlag="kept">
          <!-- keep me -->
          <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
            <BuildActionEntries>
              <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
                <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="BBB" BuildableName="Tool" BlueprintName="Tool" ReferencedContainer="container:Tool.xcodeproj">
                </BuildableReference>
              </BuildActionEntry>
            </BuildActionEntries>
          </BuildAction>
          <UnknownExtension flavor="vanilla" a="1">
            <Inner/>
          </UnknownExtension>
          <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" launchStyle="0">
            <CommandLineArguments>
              <CommandLineArgument argument="-one" isEnabled="YES">
              </CommandLineArgument>
            </CommandLineArguments>
          </LaunchAction>
        </Scheme>

        """

    func xcodeFixture() throws -> String {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/App.xcodeproj/xcshareddata/xcschemes/App", withExtension: "xcscheme"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    func autocreated() -> String {
        let ref = Scheme.BuildableReference(blueprintIdentifier: "CCC", buildableName: "Demo.app", blueprintName: "Demo",
                                            referencedContainer: "container:Demo.xcodeproj")
        return Scheme.autocreated(for: ref, isTestBundle: false, isRunnable: true, hostedTests: [], autocreateTestPlan: true).serialized()
    }

    @Test func unchangedSchemesKeepEveryByte() throws {
        for text in [try xcodeFixture(), autocreated(), Self.compact, Self.twoSpace] {
            let s = try Scheme(parsing: text, name: "S")
            #expect(s.serialized() == text)
            // Edits that set what is already there change nothing.
            var same = s
            same.setLaunchArguments(s.launchArguments)
            same.setLaunchEnvironment(s.launchEnvironment)
            same.setConfiguration(s.configuration(for: "LaunchAction"), for: "LaunchAction")
            if let r = s.launchTarget { same.setRunnable(r) }
            #expect(same.serialized() == text)
        }
    }

    @Test func aChangedValueIsTheOnlyDifference() throws {
        var s = try Scheme(parsing: Self.compact, name: "S")
        s.setConfiguration("Release", for: "LaunchAction")
        #expect(s.serialized() == Self.compact.replacingOccurrences(of: "<LaunchAction buildConfiguration='Debug'",
                                                                     with: "<LaunchAction buildConfiguration='Release'"))
        var t = try Scheme(parsing: Self.twoSpace, name: "S")
        t.setBuild(.archiving, false, blueprintIdentifier: "BBB")
        #expect(t.serialized() == Self.twoSpace.replacingOccurrences(of: #"buildForArchiving="YES""#, with: #"buildForArchiving="NO""#))
    }

    @Test func newPartsTakeTheFilesLayoutAndTheRestStays() throws {
        var s = try Scheme(parsing: Self.twoSpace, name: "S")
        s.setLaunchArguments(s.launchArguments + [.init("-two", enabled: false)])
        s.setLaunchEnvironment([.init("KEY", "v", enabled: true)])
        let out = s.serialized()
        // The new rows use two spaces and one-line attributes, like the file.
        #expect(out.contains("""
                  <CommandLineArgument argument="-one" isEnabled="YES">
                  </CommandLineArgument>
                  <CommandLineArgument argument="-two" isEnabled="NO">
                  </CommandLineArgument>
            """))
        #expect(out.contains("""
                <EnvironmentVariables>
                  <EnvironmentVariable key="KEY" value="v" isEnabled="YES">
                  </EnvironmentVariable>
                </EnvironmentVariables>
            """))
        // Unknown elements, attributes and the comment are untouched.
        #expect(out.contains("<!-- keep me -->"))
        #expect(out.contains(#"customToolFlag="kept""#))
        #expect(out.contains("""
              <UnknownExtension flavor="vanilla" a="1">
                <Inner/>
              </UnknownExtension>
            """))
        // Undoing the edits gives back the file.
        s.setLaunchArguments([.init("-one", enabled: true)])
        s.setLaunchEnvironment([])
        #expect(s.serialized() == Self.twoSpace)
    }

    @Test func xcodeLayoutEditsMatchTheCanonicalWriter() throws {
        var s = try Scheme(parsing: try xcodeFixture(), name: "App")
        s.setLaunchArguments([.init("-x", enabled: true)])
        s.setCustomWorkingDirectory("/tmp/work")
        s.setBuild(.profiling, false, blueprintIdentifier: s.buildEntries[0].reference.blueprintIdentifier)
        // On a file in Xcode's own layout a change reads as Xcode writes it.
        #expect(s.serialized() == XcodeXML.write(s.document))
    }

    @Test func compactFilesGainChildrenInTheirStyle() throws {
        var s = try Scheme(parsing: Self.compact, name: "S")
        s.setLaunchArguments([.init("-a", enabled: true)])
        let out = s.serialized()
        #expect(out.hasPrefix(#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><!-- written by a tool -->"#))
        #expect(out.contains(#"</BuildableProductRunnable><CommandLineArguments><CommandLineArgument argument='-a' isEnabled='YES'/></CommandLineArguments></LaunchAction>"#)
            || out.contains(#"</BuildableProductRunnable><CommandLineArguments><CommandLineArgument argument="-a" isEnabled="YES"/></CommandLineArguments></LaunchAction>"#))
        let again = try Scheme(parsing: out, name: "S")
        #expect(again.launchArguments == [.init("-a", enabled: true)])
        s.setLaunchArguments([])
        #expect(s.serialized() == Self.compact)
    }

    @Test func movedSubtreesAreReindented() throws {
        var root = try XcodeXML.parse("<A>\n   <B>\n      <C x = \"1\">\n      </C>\n   </B>\n</A>\n")
        let c = root.children[0].children[0]
        root.children[0].children = []
        root.children.append(c)
        let out = XcodeXML.writePreservingSource(root)
        #expect(out == "<A>\n   <B>\n   </B>\n   <C x = \"1\">\n   </C>\n</A>\n")
    }
}
