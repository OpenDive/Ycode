import Foundation
import Testing
import YcodeDarwinABI
@testable import YcodeDarwinKernel

/// B7-RT272: link (9), symlink (57), linkat (471), symlinkat (474) and
/// gethostuuid (142) through the trap path; daemons of the 27.x runtimes got
/// ENOSYS for them before.
@Suite(.serialized) struct LinkCallTests {
    typealias At = ProcEnv.At

    func put(_ env: ProcEnv, _ k: DarwinKernel, _ s: String, _ va: UInt64) -> UInt64 { env.putString(k, s, at: va); return va }

    @Test func symlinkAndLinkCalls() throws {
        let env = try ProcEnv()
        let k = env.rootKernel!
        let a = env.root + "/a"
        try Data("one".utf8).write(to: URL(fileURLWithPath: a))
        let pa = put(env, k, a, At.out + 0x100), pl = put(env, k, env.root + "/l", At.out + 0x300)
        let ph = put(env, k, env.root + "/h", At.out + 0x500), pr = put(env, k, "a", At.out + 0x700)
        let pr2 = put(env, k, "r", At.out + 0x780), ph2 = put(env, k, "h2", At.out + 0x7C0)
        #expect(env.bsd(k, 57, [pa, pl]) == 0)                                   // symlink
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: env.root + "/l") == a)
        #expect(env.bsd(k, 57, [pa, pl]) == -17)                                 // EEXIST
        #expect(env.bsd(k, 9, [pa, ph]) == 0)                                    // link
        #expect(try String(contentsOfFile: env.root + "/h", encoding: .utf8) == "one")
        #expect(env.bsd(k, 9, [pa, ph]) == -17)
        // The *at forms, relative to a directory descriptor.
        let pd = put(env, k, env.root, At.out + 0x900)
        let dfd = env.bsd(k, 5, [pd, 0x0010_0000, 0])                           // open(O_DIRECTORY)
        #expect(dfd >= 0)
        #expect(env.bsd(k, 474, [pr, UInt64(dfd), pr2]) == 0)                   // symlinkat("a", dfd, "r")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: env.root + "/r") == "a")
        #expect(env.bsd(k, 471, [UInt64(dfd), pr2, UInt64(dfd), ph2, 0x40]) == 0)  // linkat(AT_SYMLINK_FOLLOW)
        #expect(try String(contentsOfFile: env.root + "/h2", encoding: .utf8) == "one")
        #expect(env.bsd(k, 471, [UInt64(dfd), pr2, UInt64(dfd), ph2, 0x1]) == -22)  // unknown flag: EINVAL
    }

    @Test func gethostuuidAnswersTheDeviceUUID() throws {
        let saved = DarwinKernel.hostUUID
        defer { DarwinKernel.hostUUID = saved }
        let u = UUID(uuidString: "30A18917-A966-848A-872E-1F7E058C3F21")!
        DarwinKernel.hostUUID = withUnsafeBytes(of: u.uuid) { Array($0) }
        let env = try ProcEnv()
        let k = env.rootKernel!
        #expect(env.bsd(k, 142, [At.out, 0]) == 0)
        #expect(env.read(k, At.out, 16) == [0x30, 0xA1, 0x89, 0x17, 0xA9, 0x66, 0x84, 0x8A,
                                            0x87, 0x2E, 0x1F, 0x7E, 0x05, 0x8C, 0x3F, 0x21])
    }
}
