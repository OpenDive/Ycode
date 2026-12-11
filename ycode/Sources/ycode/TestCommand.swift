import Foundation

/// `ycode test …`: the same as `ycrun test …` (docs/beta7/b7-simtest.md),
/// run with the `ycrun` next to this program (else the one on the PATH).
func testCommand(_ args: [String]) -> Int32 {
    let me = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let sibling = me.deletingLastPathComponent().appendingPathComponent("ycrun").path
    let p = Process()
    if FileManager.default.isExecutableFile(atPath: sibling) {
        p.executableURL = URL(fileURLWithPath: sibling)
        p.arguments = ["test"] + args
    } else {
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["ycrun", "test"] + args
    }
    do {
        try p.run()
    } catch {
        FileHandle.standardError.write(Data("ycode: cannot run ycrun: \(error)\n".utf8))
        return 127
    }
    p.waitUntilExit()
    return p.terminationStatus
}
