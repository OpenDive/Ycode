import Foundation
import YcodeBuild
import Testing
import YcodeIDECore
@testable import YcodeIDEShell
import YcodeSimControl

/// ⌘U on a Ycode simulator in the Linux IDE (`ShellSimTest`,
/// docs/beta7/b7-simtest.md): a link destination tests on this machine's
/// simulator when its host is this machine, else on ycrun's host of the
/// same address; other destinations are left alone.
@Suite struct ShellSimTestTests {
    let hosts = [SimHostEntry(name: "thor", destination: "me@thor.example", dataDirectory: "/data")]

    @Test func placementOfALinkHost() {
        #expect(ShellSimTest.placement(address: "127.0.0.1", linkName: "here", hosts: hosts) == .local)
        #expect(ShellSimTest.placement(address: "thor.example", linkName: "lab", hosts: hosts, isThisMachine: { _ in false }) == .remote(host: "thor"))
        #expect(ShellSimTest.placement(address: "10.0.0.9", linkName: "thor", hosts: hosts, isThisMachine: { _ in false }) == .remote(host: "thor"))
        #expect(ShellSimTest.placement(address: "10.0.0.9", linkName: "other", hosts: hosts, isThisMachine: { _ in false }) == nil)
        // A host that is not paired is its own address.
        #expect(ShellSimTest.address(ofLinkHost: "localhost", peers: []) == "localhost")
    }

    @Test func otherDestinationsAreLeftAlone() {
        let mac = Destination(name: "My Mac", specifier: "platform=macOS", platform: "macOS", kind: .mac)
        #expect(ShellSimTest.environment(for: mac) == nil)
    }
}
