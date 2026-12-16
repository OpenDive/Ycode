import Foundation
import Testing
@testable import YcodeDarwinKernel

/// Moving a snapshot to another device directory (B7-POOL; SnapshotRelocation.swift):
/// only the host paths of host files, file regions and shared file views
/// change; guest paths and every other byte stay.
@Suite struct SnapshotRelocationTests {
    let old = "/data/devices/pool-template"
    let new = "/data/devices/pool-1"

    func records() -> [SnapshotRecord] {
        var file = SnapshotFields()
        file.string(ST.HostFile.guestPath, old + "/data/Library/Preferences/a.plist")
        file.string(ST.HostFile.hostPath, old + "/data/Library/Preferences/a.plist")
        file.u64(ST.HostFile.size, 42)
        var region = SnapshotFields()
        region.u64(ST.Region.va, 0x1_0000)
        region.string(ST.Region.guestPath, old + "/data/db.sqlite")
        region.string(ST.Region.hostPath, old + "/data/db.sqlite")
        var shared = SnapshotFields()
        shared.string(ST.SharedMemory.guestPath, old + "/data/db.sqlite-shm")
        shared.string(ST.SharedMemory.hostPath, old + "/data/db.sqlite-shm")
        var runtime = SnapshotFields()
        runtime.string(ST.HostFile.guestPath, "/System/Library/Frameworks/UIKit.framework/UIKit")
        runtime.string(ST.HostFile.hostPath, "/runtimes/iOS/RuntimeRoot/System/Library/Frameworks/UIKit.framework/UIKit")
        // A process record whose nested payload names the device (a guest path): untouched.
        var inner = SnapshotFields()
        inner.string(1, old + "/data/tmp")
        var process = SnapshotFields()
        process.nested(9, inner)
        process.bytes(3, [1, 2, 3])
        process.u64s(4, [7, 8])
        // A neighbour whose name starts with the old path's text: not below it.
        var neighbour = SnapshotFields()
        neighbour.string(ST.HostFile.hostPath, old + "-other/file")
        return [
            SnapshotRecord(kind: .hostFile, id: 1, fields: file),
            SnapshotRecord(kind: .region, id: 2, fields: region),
            SnapshotRecord(kind: .sharedMemory, id: 3, fields: shared),
            SnapshotRecord(kind: .hostFile, id: 4, fields: runtime),
            SnapshotRecord(kind: .process, id: 5, fields: process),
            SnapshotRecord(kind: .hostFile, id: 6, fields: neighbour),
        ]
    }

    @Test func rewritesOnlyHostPathsBelowTheOldDirectory() throws {
        let manifest = SnapshotManifest.encode(records(), createdAt: 1234)
        let r = try SnapshotRelocation.relocate(manifest: manifest, from: old, to: new)
        #expect(r.rewritten == 3)
        let (created, out) = try SnapshotManifest.decode(r.manifest)
        #expect(created == 1234)
        #expect(out.map(\.id) == [1, 2, 3, 4, 5, 6])
        let f = try out[0].fields()
        #expect(f.string(ST.HostFile.hostPath) == new + "/data/Library/Preferences/a.plist")
        #expect(f.string(ST.HostFile.guestPath) == old + "/data/Library/Preferences/a.plist")
        #expect(f.u64(ST.HostFile.size) == 42)
        #expect(try out[1].fields().string(ST.Region.hostPath) == new + "/data/db.sqlite")
        #expect(try out[1].fields().string(ST.Region.guestPath) == old + "/data/db.sqlite")
        #expect(try out[2].fields().string(ST.SharedMemory.hostPath) == new + "/data/db.sqlite-shm")
        #expect(out[3].payload == records()[3].payload)
        #expect(out[4].payload == records()[4].payload)
        #expect(out[5].payload == records()[5].payload)
        // The guest paths are reported as left alone (four: three top-level, one nested).
        #expect(r.untouched.count == 4)
        #expect(r.untouched.contains { $0.depth == 1 && $0.value == old + "/data/tmp" })
    }

    @Test func movingBackGivesTheSameBytes() throws {
        let manifest = SnapshotManifest.encode(records(), createdAt: 99)
        let there = try SnapshotRelocation.relocate(manifest: manifest, from: old, to: new)
        let back = try SnapshotRelocation.relocate(manifest: there.manifest, from: new, to: old)
        #expect(back.manifest == manifest)
        // A move to the same directory changes nothing.
        #expect(try SnapshotRelocation.relocate(manifest: manifest, from: old, to: old).manifest == manifest)
    }

    @Test func scanListsEveryPathBelowADirectory() throws {
        let found = try SnapshotRelocation.scan(manifest: SnapshotManifest.encode(records()), directory: old)
        #expect(found.count == 7)
        #expect(!found.contains { $0.value.hasPrefix(old + "-other") })
    }

    @Test func refusesRelativeOrSlashEndedPaths() {
        let m = SnapshotManifest.encode(records())
        #expect(throws: SnapshotError.self) { try SnapshotRelocation.relocate(manifest: m, from: "data/x", to: new) }
        #expect(throws: SnapshotError.self) { try SnapshotRelocation.relocate(manifest: m, from: old, to: new + "/") }
    }

    @Test func movedPath() {
        #expect(SnapshotRelocation.moved(old, from: old, to: new) == new)
        #expect(SnapshotRelocation.moved(old + "/a/b", from: old, to: new) == new + "/a/b")
        #expect(SnapshotRelocation.moved(old + "x/a", from: old, to: new) == nil)
        #expect(SnapshotRelocation.moved("/elsewhere", from: old, to: new) == nil)
    }
}
