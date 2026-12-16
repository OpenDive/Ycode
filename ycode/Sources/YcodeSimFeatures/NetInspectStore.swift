// A device's Network inspector files, wherever the device lives
// (docs/beta7/b7-netinspect.md): the store reads and writes them through a
// `NetDeviceAccess` — the file system of this machine, a host's shell
// (YcodeSimControl's ShellNetAccess, for ycrun and the macOS IDE), or
// Ycode's link (the Linux IDE; the host answers with `NetLinkFiles`).
// Original Ycode code.

import Foundation

/// The net directory of one device, somewhere. Names are relative to it
/// (`NetLinkFiles.isAllowed`).
public protocol NetDeviceAccess: Sendable {
    /// Where, for messages ("this machine", a host's name).
    var title: String { get }
    /// The file's bytes from `offset` (a missing file: none).
    func read(_ name: String, from offset: Int) throws -> Data
    /// Replaces the file in one rename (the agent never sees half of it).
    func write(_ name: String, _ data: Data) throws
    func remove(_ name: String) throws
    func exists(_ name: String) throws -> Bool
}

public struct NetStoreError: Error, CustomStringConvertible, Equatable {
    public var description: String
    public init(_ d: String) { description = d }
}

/// The inspector's operations on one device.
public struct NetDeviceStore: Sendable {
    public var access: any NetDeviceAccess

    public init(access: any NetDeviceAccess) { self.access = access }

    public func readCapture(from offset: Int = 0) throws -> Data { try access.read(NetInspectFiles.capture, from: offset) }
    public func capture() throws -> NetCapture { NetCapture(data: try readCapture()) }
    /// Empties the capture (the agent keeps appending to the same file).
    public func clearCapture() throws {
        if try access.exists(NetInspectFiles.capture) { try access.write(NetInspectFiles.capture, Data()) }
    }
    public func mocks() throws -> NetMockSet { NetMockSet.decode(try access.read(NetInspectFiles.mocks, from: 0)) }
    public func saveMocks(_ set: NetMockSet) throws { try access.write(NetInspectFiles.mocks, set.encoded) }
    /// Puts a body file next to the rules; the rule's `bodyFile`.
    public func storeBody(_ data: Data, ruleID: String, extension ext: String) throws -> String {
        let safeExt = String(ext.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(8))
        let name = NetInspectFiles.bodies + "/" + ruleID + (safeExt.isEmpty ? "" : "." + safeExt)
        try access.write(name, data)
        return name
    }
    public func body(_ relative: String) throws -> Data { try access.read(relative, from: 0) }
    public func settings() throws -> NetInspectSettings { NetInspectSettings.decode(try access.read(NetInspectFiles.settings, from: 0)) }
    public func saveSettings(_ s: NetInspectSettings) throws { try access.write(NetInspectFiles.settings, s.encoded) }
    public func isPaused() throws -> Bool { try access.exists(NetInspectFiles.paused) }
    public func setPaused(_ on: Bool) throws {
        if on { try access.write(NetInspectFiles.paused, Data()) } else { try access.remove(NetInspectFiles.paused) }
    }
}

/// The net directory on this machine's file system.
public struct LocalNetAccess: NetDeviceAccess {
    public var directory: String
    public var title: String { "this machine" }

    public init(directory: String) { self.directory = directory }
    /// The net directory of a device folder on this machine.
    public init(device: String) { directory = NetInspectFiles.directory(device: device) }

    func path(_ name: String) throws -> String {
        guard NetLinkFiles.isAllowed(name) else { throw NetStoreError("not a Network inspector file: \(name)") }
        return directory + "/" + name
    }

    public func read(_ name: String, from offset: Int) throws -> Data {
        guard let h = FileHandle(forReadingAtPath: try path(name)) else { return Data() }
        defer { try? h.close() }
        try h.seek(toOffset: UInt64(max(0, offset)))
        return try h.readToEnd() ?? Data()
    }

    public func write(_ name: String, _ data: Data) throws {
        let p = try path(name)
        try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if name == NetInspectFiles.capture {
            // The agent holds the file open with O_APPEND: truncate it in place.
            guard let h = FileHandle(forWritingAtPath: p) else { try data.write(to: URL(fileURLWithPath: p)); return }
            defer { try? h.close() }
            try h.truncate(atOffset: 0)
            try h.write(contentsOf: data)
            return
        }
        try data.write(to: URL(fileURLWithPath: p), options: .atomic)
    }

    public func remove(_ name: String) throws {
        let p = try path(name)
        if FileManager.default.fileExists(atPath: p) { try FileManager.default.removeItem(atPath: p) }
    }

    public func exists(_ name: String) throws -> Bool { FileManager.default.fileExists(atPath: try path(name)) }
}

/// The link's `net` operation (the host side of the Linux IDE's inspector):
/// a request names a device, an action and a file of its net directory.
public enum NetLinkFiles {
    /// The files a client may touch: the fixed ones and `bodies/<name>`.
    public static func isAllowed(_ name: String) -> Bool {
        if [NetInspectFiles.capture, NetInspectFiles.mocks, NetInspectFiles.paused, NetInspectFiles.settings].contains(name) { return true }
        let prefix = NetInspectFiles.bodies + "/"
        guard name.hasPrefix(prefix) else { return false }
        let file = name.dropFirst(prefix.count)
        return !file.isEmpty && file.count <= 80 && !file.hasPrefix(".")
            && file.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
    }

    /// Bytes one read returns at most (a client reads on from where it stopped).
    public static let readLimit = 512 << 10

    /// Runs one action ("read", "write", "remove", "exists") on `name` in the
    /// net directory of the device folder `device`. Answers the bytes read,
    /// or "1"/"0" for exists.
    public static func handle(action: String, name: String, offset: Int, payload: Data?, device: String) throws -> Data {
        let access = LocalNetAccess(device: device)
        switch action {
        case "read":
            let d = try access.read(name, from: offset)
            return d.count > readLimit ? d.prefix(readLimit) : d
        case "write":
            try access.write(name, payload ?? Data())
            return Data()
        case "remove":
            try access.remove(name)
            return Data()
        case "exists":
            return Data((try access.exists(name) ? "1" : "0").utf8)
        default:
            throw NetStoreError("unknown net action \(action)")
        }
    }
}
