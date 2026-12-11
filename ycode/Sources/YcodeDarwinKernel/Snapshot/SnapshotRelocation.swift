// Moving a snapshot to another device directory (B7-POOL; docs/beta7/b7-pool.md
// §3, snapshot.md §2.7 and app-launch.md §3.3). A copied device keeps the
// guest path of the device it was copied from (DeviceRelocation.swift in
// ycode-simd), so every guest path in a snapshot stays valid for the copy.
// The *host* paths do not: a restore opens read-only files and maps file
// regions by the host path the capture recorded, which names the original
// device directory. Relocation rewrites exactly those fields (the host path
// of a host file, of a file region and of a shared file view) from the old
// device directory to the new one, byte for byte otherwise: every other
// field, record and the header stay as they were. Guest paths are never
// touched, even when they equal the old host path (a device first booted
// at its own path).

import Foundation

public enum SnapshotRelocation {
    /// The record kinds whose top-level field holds a host path, and that field's tag.
    public static let hostPathFields: [UInt16: UInt16] = [
        SnapshotRecordKind.hostFile.rawValue: ST.HostFile.hostPath,
        SnapshotRecordKind.region.rawValue: ST.Region.hostPath,
        SnapshotRecordKind.sharedMemory.rawValue: ST.SharedMemory.hostPath,
    ]

    /// One string field that names a path below a directory.
    public struct PathField: Equatable, Sendable, CustomStringConvertible {
        public var kind: UInt16
        public var tag: UInt16
        /// Nesting depth (0: a top-level field of the record).
        public var depth: Int
        public var value: String
        public var description: String { "kind \(kind) tag \(tag)\(depth > 0 ? " depth \(depth)" : ""): \(value)" }
    }

    /// The result of a relocation.
    public struct Result: Sendable {
        public var manifest: [UInt8]
        /// Host-path fields rewritten.
        public var rewritten: Int
        /// Other string fields that still name the old directory (guest paths and
        /// fields this build does not know as host paths), for the caller's report.
        public var untouched: [PathField]
    }

    /// `path` moved from below `old` to below `new` (nil: not below `old`).
    public static func moved(_ path: String, from old: String, to new: String) -> String? {
        if path == old { return new }
        if path.hasPrefix(old + "/") { return new + path.dropFirst(old.count) }
        return nil
    }

    /// Rewrites the manifest's host paths from the device directory `old` to `new`.
    /// Both must be absolute paths without a trailing slash.
    public static func relocate(manifest bytes: [UInt8], from old: String, to new: String) throws -> Result {
        guard old.hasPrefix("/"), new.hasPrefix("/"), !old.hasSuffix("/"), !new.hasSuffix("/") else {
            throw SnapshotError("relocation needs two absolute directory paths without a trailing slash")
        }
        let (created, records) = try SnapshotManifest.decode(bytes)
        var out: [SnapshotRecord] = []
        out.reserveCapacity(records.count)
        var rewritten = 0
        var untouched: [PathField] = []
        for r in records {
            let hostTag = hostPathFields[r.kind]
            var w = FieldWalker(kind: r.kind, old: old, new: new, hostTag: hostTag)
            let payload = try w.copy(r.payload[...], depth: 0)
            rewritten += w.rewritten
            untouched += w.untouched
            out.append(SnapshotRecord(kind: r.kind, version: r.version, id: r.id, payload: payload))
        }
        return Result(manifest: SnapshotManifest.encode(out, createdAt: created), rewritten: rewritten, untouched: untouched)
    }

    /// Every string field (at any depth) that names a path at or below `directory`.
    public static func scan(manifest bytes: [UInt8], directory: String) throws -> [PathField] {
        let (_, records) = try SnapshotManifest.decode(bytes)
        var found: [PathField] = []
        for r in records {
            var w = FieldWalker(kind: r.kind, old: directory, new: directory, hostTag: nil)
            _ = try w.copy(r.payload[...], depth: 0)
            found += w.untouched
        }
        return found
    }

    /// Copies a payload field by field (§6.1's encoding), rewriting the host-path
    /// field of the record's kind at depth 0.
    struct FieldWalker {
        let kind: UInt16
        let old: String
        let new: String
        let hostTag: UInt16?
        var rewritten = 0
        var untouched: [PathField] = []

        mutating func copy(_ bytes: ArraySlice<UInt8>, depth: Int) throws -> [UInt8] {
            var r = ByteCursor(bytes)
            var out: [UInt8] = []
            out.reserveCapacity(bytes.count)
            func put32(_ v: UInt32) { for i in 0..<4 { out.append(UInt8(truncatingIfNeeded: v >> (8 * UInt32(i)))) } }
            while !r.atEnd {
                let tag = try r.u16()
                let rawType = try r.u8()
                guard let type = SnapshotFields.FieldType(rawValue: rawType) else { throw SnapshotError("snapshot field \(tag): unknown type") }
                out.append(UInt8(tag & 0xFF))
                out.append(UInt8(tag >> 8))
                out.append(rawType)
                switch type {
                case .u64, .i64, .reference:
                    out.append(contentsOf: try r.take(8))
                case .bytes:
                    let n = try r.u32()
                    put32(n)
                    out.append(contentsOf: try r.take(Int(n)))
                case .string:
                    let value = String(decoding: try r.take(Int(try r.u32())), as: UTF8.self)
                    var result = value
                    if let m = SnapshotRelocation.moved(value, from: old, to: new) {
                        if depth == 0, tag == hostTag {
                            result = m
                            rewritten += 1
                        } else {
                            untouched.append(PathField(kind: kind, tag: tag, depth: depth, value: value))
                        }
                    }
                    let utf8 = Array(result.utf8)
                    put32(UInt32(utf8.count))
                    out.append(contentsOf: utf8)
                case .u64List:
                    let n = try r.u32()
                    put32(n)
                    out.append(contentsOf: try r.take(Int(n) * 8))
                case .nested:
                    let inner = try copy(try r.take(Int(try r.u32())), depth: depth + 1)
                    put32(UInt32(inner.count))
                    out.append(contentsOf: inner)
                case .nestedList:
                    let n = try r.u32()
                    put32(n)
                    for _ in 0..<n {
                        let inner = try copy(try r.take(Int(try r.u32())), depth: depth + 1)
                        put32(UInt32(inner.count))
                        out.append(contentsOf: inner)
                    }
                }
            }
            return out
        }
    }
}
