import Foundation
import Testing
@testable import YcodeDarwinABI

// symlink / link (B7-RT272: triald, mobileassetd and other daemons of the
// 27.x runtimes make symbolic links in their containers; they failed with
// ENOSYS before).

private func errnoOf(_ body: () throws -> Void) -> Int32? {
    do { try body() } catch let e as DarwinErrnoError { return e.errno } catch { return -1 }
    return nil
}

@Suite struct FileSystemLinkTests {
    private func fixture() throws -> (TempTree, DarwinFileSystem) {
        let tree = try TempTree()
        try tree.writeFile("ro/file", [1])
        try tree.mkdir("w/dir")
        try tree.writeFile("w/data", [7, 8, 9])
        let fs = DarwinFileSystem(prefixes: [.init(guestPath: "/R", hostPath: tree.host("ro"), writable: false),
                                             .init(guestPath: "/private/tmp", hostPath: tree.host("w"), writable: true)],
                                  console: { _, _ in })
        fs.guestSymlinks = DarwinFileSystem.darwinRootSymlinks
        return (tree, fs)
    }

    @Test func symlinkStoresTheTargetAndResolvesInTheGuest() throws {
        let (tree, fs) = try fixture()
        try fs.symlink("/private/tmp/data", at: "/tmp/abs")
        try fs.symlink("data", at: "/tmp/rel")
        try fs.symlink("/R/file", at: "/tmp/ro-file")
        #expect(try fs.readlink("/tmp/abs") == "/private/tmp/data")
        #expect(try fs.readlink("/private/tmp/rel") == "data")
        // Stored as given on the host; followed in the guest namespace.
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: tree.host("w/abs")) == "/private/tmp/data")
        #expect(try fs.stat("/tmp/abs", followSymlinks: true).size == 3)
        #expect(try fs.stat("/tmp/rel", followSymlinks: true).size == 3)
        #expect(try fs.stat("/tmp/ro-file", followSymlinks: true).size == 1)
        #expect(try fs.stat("/tmp/abs", followSymlinks: false).isSymbolicLink)
        // A dangling link can be made and read.
        try fs.symlink("/private/tmp/later", at: "/tmp/dangling")
        #expect(try fs.readlink("/tmp/dangling") == "/private/tmp/later")
        #expect(errnoOf { _ = try fs.stat("/tmp/dangling", followSymlinks: true) } == DarwinErrnoCode.ENOENT)
    }

    @Test func symlinkErrors() throws {
        let (tree, fs) = try fixture()
        defer { withExtendedLifetime(tree) {} }
        #expect(errnoOf { try fs.symlink("x", at: "/tmp/data") } == DarwinErrnoCode.EEXIST)
        #expect(errnoOf { try fs.symlink("x", at: "/tmp/dir") } == DarwinErrnoCode.EEXIST)
        #expect(errnoOf { try fs.symlink("x", at: "/tmp") } == DarwinErrnoCode.EEXIST)  // a guest link
        #expect(errnoOf { try fs.symlink("x", at: "/R/new") } == DarwinErrnoCode.EROFS)
        #expect(errnoOf { try fs.symlink("x", at: "/dev/new") } == DarwinErrnoCode.EROFS)
        #expect(errnoOf { try fs.symlink("x", at: "/tmp/no/new") } == DarwinErrnoCode.ENOENT)
        #expect(errnoOf { try fs.symlink("", at: "/tmp/empty") } == DarwinErrnoCode.ENOENT)
    }

    @Test func hardLinkSharesTheFile() throws {
        let (tree, fs) = try fixture()
        try fs.link("/tmp/data", to: "/tmp/data2")
        let a = try fs.stat("/tmp/data", followSymlinks: false), b = try fs.stat("/tmp/data2", followSymlinks: false)
        #expect(a.ino == b.ino && a.nlink == 2 && b.size == 3)
        #expect(FileManager.default.contents(atPath: tree.host("w/data2")) == Data([7, 8, 9]))
        // A final symbolic link is linked itself unless followed.
        try fs.symlink("data", at: "/tmp/sym")
        try fs.link("/tmp/sym", to: "/tmp/sym-link")
        #expect(try fs.stat("/tmp/sym-link", followSymlinks: false).isSymbolicLink)
        try fs.link("/tmp/sym", to: "/tmp/sym-followed", follow: true)
        #expect(try fs.stat("/tmp/sym-followed", followSymlinks: false).ino == a.ino)
    }

    @Test func hardLinkErrors() throws {
        let (tree, fs) = try fixture()
        defer { withExtendedLifetime(tree) {} }
        #expect(errnoOf { try fs.link("/tmp/missing", to: "/tmp/x") } == DarwinErrnoCode.ENOENT)
        #expect(errnoOf { try fs.link("/tmp/dir", to: "/tmp/x") } == DarwinErrnoCode.EPERM)
        #expect(errnoOf { try fs.link("/tmp/data", to: "/tmp/dir") } == DarwinErrnoCode.EEXIST)
        #expect(errnoOf { try fs.link("/R/file", to: "/R/copy") } == DarwinErrnoCode.EROFS)
        #expect(errnoOf { try fs.link("/dev/null", to: "/tmp/null") } == 18)  // EXDEV
    }
}
