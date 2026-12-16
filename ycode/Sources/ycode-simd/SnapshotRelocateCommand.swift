// `ycode-simd --relocate-snapshot <source dir> <target dir> <old device> <new device> [--verbose]`
// (B7-POOL, docs/beta7/b7-pool.md §3): writes the source snapshot's manifest
// into the target directory with its host paths moved from the old device
// directory to the new one (SnapshotRelocation), and the target's
// `device-path`. The page files are the caller's (ycrun links them, so a
// pool of devices restored from one snapshot shares their page cache).
// Nothing else starts.

import Foundation
import YcodeDarwinKernel

func isRelocateCommand(_ arguments: [String]) -> Bool {
    arguments.dropFirst().first == "--relocate-snapshot"
}

func runRelocateCommand(_ arguments: [String]) -> Never {
    let a = Array(arguments.dropFirst(2))
    let verbose = a.contains("--verbose")
    let words = a.filter { $0 != "--verbose" }
    guard words.count == 4 else {
        FileHandle.standardError.write(Data("usage: ycode-simd --relocate-snapshot <source dir> <target dir> <old device> <new device> [--verbose]\n".utf8))
        exit(64)
    }
    let (source, target, old, new) = (words[0], words[1], words[2], words[3])
    do {
        let bytes = try [UInt8](Data(contentsOf: URL(fileURLWithPath: source + "/" + SnapshotManifest.fileName)))
        let result = try SnapshotRelocation.relocate(manifest: bytes, from: old, to: new)
        let manifest = target + "/" + SnapshotManifest.fileName
        // The target may hold a link to the source's manifest: replace, never write through.
        unlink(manifest)
        try Data(result.manifest).write(to: URL(fileURLWithPath: manifest))
        let devicePath = target + "/device-path"
        unlink(devicePath)
        try Data((new + "\n").utf8).write(to: URL(fileURLWithPath: devicePath))
        print("relocated: \(result.rewritten) host paths; \(result.untouched.count) other fields name the old device directory (guest paths)")
        if verbose { for f in result.untouched { print("  \(f)") } }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("ycode-simd: relocate-snapshot: \(error)\n".utf8))
        exit(1)
    }
}
