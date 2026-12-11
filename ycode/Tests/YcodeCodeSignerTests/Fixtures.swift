import Foundation
@testable import YcodeSigning

// Test material made per run: synthetic Mach-O files and bundles, and
// (in the tests) throwaway self-signed certificates. Nothing here reads a
// keychain, a real certificate or a real profile.

enum SyntheticMachO {
    static let arm64: UInt32 = 0x0100_000C
    static let x86_64: UInt32 = 0x0100_0007

    static func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
    static func le64(_ v: UInt64) -> [UInt8] { (0..<8).map { UInt8(truncatingIfNeeded: v >> (8 * UInt64($0))) } }
    static func name16(_ s: String) -> [UInt8] { Array(s.utf8) + [UInt8](repeating: 0, count: 16 - s.utf8.count) }

    static func segment(_ name: String, vmaddr: UInt64, vmsize: UInt64, fileoff: UInt64, filesize: UInt64, prot: UInt32, sections: [[UInt8]] = []) -> [UInt8] {
        var c = le32(0x19) + le32(UInt32(72 + 80 * sections.count)) + name16(name)
        c += le64(vmaddr) + le64(vmsize) + le64(fileoff) + le64(filesize)
        c += le32(prot) + le32(prot) + le32(UInt32(sections.count)) + le32(0)
        return c + sections.flatMap { $0 }
    }

    /// A small 64-bit executable (or dylib): __PAGEZERO, __TEXT with one
    /// section, __LINKEDIT; no signature. `tag` varies the code bytes.
    static func file(cpu: UInt32 = arm64, dylib: Bool = false, tag: UInt8 = 0) -> [UInt8] {
        let textSection = name16("__text") + name16("__TEXT") + le64(0x1_0000_3000) + le64(0x10) + le32(0x3000) + le32(2) + le32(0) + le32(0)
            + le32(0x8000_0400) + le32(0) + le32(0) + le32(0)
        var commands: [UInt8] = []
        var n: UInt32 = 0
        if !dylib { commands += segment("__PAGEZERO", vmaddr: 0, vmsize: 0x1_0000_0000, fileoff: 0, filesize: 0, prot: 0); n += 1 }
        commands += segment("__TEXT", vmaddr: 0x1_0000_0000, vmsize: 0x4000, fileoff: 0, filesize: 0x4000, prot: 5, sections: [textSection]); n += 1
        commands += segment("__LINKEDIT", vmaddr: 0x1_0000_4000, vmsize: 0x4000, fileoff: 0x4000, filesize: 0x80, prot: 1); n += 1
        var b = le32(0xFEED_FACF) + le32(cpu) + le32(cpu == arm64 ? 0 : 3) + le32(dylib ? 6 : 2) + le32(n) + le32(UInt32(commands.count))
            + le32(0x0020_0085) + le32(0) + commands
        b += [UInt8](repeating: 0, count: 0x3000 - b.count)
        b += [0xC0, 0x03, 0x5F, 0xD6, tag, 0, 0, 0] + [UInt8](repeating: 0, count: 8)
        b += [UInt8](repeating: 0, count: 0x4000 - b.count)
        b += (0..<0x80).map { UInt8(truncatingIfNeeded: $0 &+ Int(tag)) }
        return b
    }

    /// A universal file of the given thin files.
    static func universal(_ slices: [(cpu: UInt32, bytes: [UInt8])]) -> [UInt8] {
        func be32(_ v: UInt32) -> [UInt8] { (0..<4).reversed().map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
        var header = be32(0xCAFE_BABE) + be32(UInt32(slices.count))
        var offset = 0x4000
        var body: [UInt8] = []
        for s in slices {
            header += be32(s.cpu) + be32(s.cpu == arm64 ? 0 : 3) + be32(UInt32(offset)) + be32(UInt32(s.bytes.count)) + be32(14)
            let padded = (s.bytes.count + 0x3FFF) / 0x4000 * 0x4000
            body += s.bytes + [UInt8](repeating: 0, count: padded - s.bytes.count)
            offset += padded
        }
        return header + [UInt8](repeating: 0, count: 0x4000 - header.count) + body
    }
}

enum SyntheticBundle {
    static func plist(_ d: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0)
    }

    static func info(id: String, executable: String, packageType: String = "APPL") throws -> Data {
        try plist(["CFBundleIdentifier": id, "CFBundleExecutable": executable, "CFBundlePackageType": packageType,
                   "CFBundleName": executable, "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0"])
    }

    /// An iOS-style app (flat bundle) with a resource, a localized file, a
    /// nested framework and an app extension.
    static func iOSApp(in dir: URL, name: String = "Sample") throws -> URL {
        let fm = FileManager.default
        let app = dir.appendingPathComponent(name + ".app")
        try fm.createDirectory(at: app.appendingPathComponent("en.lproj"), withIntermediateDirectories: true)
        try info(id: "org.ycode.samples.\(name.lowercased())", executable: name).write(to: app.appendingPathComponent("Info.plist"))
        try Data(SyntheticMachO.file()).write(to: app.appendingPathComponent(name))
        try Data("APPL????".utf8).write(to: app.appendingPathComponent("PkgInfo"))
        try Data("resource".utf8).write(to: app.appendingPathComponent("image.dat"))
        try Data("\"k\" = \"v\";".utf8).write(to: app.appendingPathComponent("en.lproj/Localizable.strings"))
        let framework = app.appendingPathComponent("Frameworks/Kit.framework")
        try fm.createDirectory(at: framework, withIntermediateDirectories: true)
        try info(id: "org.ycode.samples.kit", executable: "Kit", packageType: "FMWK").write(to: framework.appendingPathComponent("Info.plist"))
        try Data(SyntheticMachO.file(dylib: true, tag: 1)).write(to: framework.appendingPathComponent("Kit"))
        let appex = app.appendingPathComponent("PlugIns/Widget.appex")
        try fm.createDirectory(at: appex, withIntermediateDirectories: true)
        try info(id: "org.ycode.samples.\(name.lowercased()).widget", executable: "Widget", packageType: "XPC!").write(to: appex.appendingPathComponent("Info.plist"))
        try Data(SyntheticMachO.file(tag: 2)).write(to: appex.appendingPathComponent("Widget"))
        return app
    }

    /// A macOS-style app (Contents/) with a resource, a helper tool and a dylib.
    static func macApp(in dir: URL, name: String = "MacSample") throws -> URL {
        let fm = FileManager.default
        let app = dir.appendingPathComponent(name + ".app")
        let contents = app.appendingPathComponent("Contents")
        for sub in ["MacOS", "Resources/en.lproj", "Frameworks"] {
            try fm.createDirectory(at: contents.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        try info(id: "org.ycode.samples.\(name.lowercased())", executable: name).write(to: contents.appendingPathComponent("Info.plist"))
        try Data(SyntheticMachO.file()).write(to: contents.appendingPathComponent("MacOS/" + name))
        try Data(SyntheticMachO.file(tag: 3)).write(to: contents.appendingPathComponent("MacOS/helper"))
        try Data(SyntheticMachO.file(dylib: true, tag: 4)).write(to: contents.appendingPathComponent("Frameworks/libKit.dylib"))
        try Data("resource".utf8).write(to: contents.appendingPathComponent("Resources/image.dat"))
        try Data("\"k\" = \"v\";".utf8).write(to: contents.appendingPathComponent("Resources/en.lproj/Localizable.strings"))
        for exe in ["MacOS/" + name, "MacOS/helper"] {
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: contents.appendingPathComponent(exe).path)
        }
        return app
    }

    static func temporaryDirectory(_ tag: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ycode-\(tag)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

/// Runs a program and returns its status and combined output.
func run(_ executable: String, _ arguments: [String], in directory: URL? = nil) -> (status: Int32, output: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: executable)
    p.arguments = arguments
    if let directory { p.currentDirectoryURL = directory }
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, "\(error)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

/// The first of the paths that is an executable file.
func tool(_ candidates: String...) -> String? {
    candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
}
