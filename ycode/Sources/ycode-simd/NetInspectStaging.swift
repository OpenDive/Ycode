// The Network inspector's in-app agent in a device (docs/beta7/b7-netinspect.md;
// the model and file names are YcodeSimFeatures/NetInspect.swift).
//
// An app ycode-simd launches with `--environment-overrides` (every launch
// from the IDEs and ycrun) also gets libYcodeNetInspect.dylib, unless the
// device's `settings.json` turns capture off or YCODE_NET_INSPECT=0 is in
// ycode-simd's environment: the library is copied to
// DEV/data/Library/Ycode/lib, the net directory is made, and the app's
// environment names both (DYLD_INSERT_LIBRARIES joined with the other
// inserted libraries).

import Foundation
import YcodeSimFeatures

extension DeviceLayout {
    static let netInspectLibraryName = NetInspectFiles.libraryName
    var netInspectLibraryHostPath: String { data + "/Library/Ycode/lib/" + NetInspectFiles.libraryName }
    var netInspectDirectoryHostPath: String { NetInspectFiles.directory(device: dev) }

    /// The app's environment with the agent added (`library`: the built
    /// agent in the guest tools, nil when the app is not launched with it).
    func netInspectEnvironment(library: String?, base: [String]) -> [String] {
        guard let library, launchBundleID != nil, ProcessInfo.processInfo.environment[NetInspectFiles.switchVariable] != "0" else { return base }
        let dir = netInspectDirectoryHostPath
        let settings = NetInspectSettings.decode(FileManager.default.contents(atPath: dir + "/" + NetInspectFiles.settings))
        guard settings.capture else { return base }
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            guard try stageImage(library, to: netInspectLibraryHostPath, mode: 0o755) else { return base }
        } catch {
            FileHandle.standardError.write(Data("ycode-simd: warning: the Network inspector's agent is not staged: \(error)\n".utf8))
            return base
        }
        FileHandle.standardError.write(Data("ycode-simd: Network inspector: capture into \(dir)\n".utf8))
        return Self.mergingInsertedLibraries(base, [
            "DYLD_INSERT_LIBRARIES=" + guestPath(netInspectLibraryHostPath),
            NetInspectFiles.directoryVariable + "=" + guestPath(dir),
            NetInspectFiles.bodyLimitVariable + "=" + String(settings.bodyLimit),
            NetInspectFiles.connectionsVariable + "=" + (settings.connections ? "1" : "0"),
        ])
    }
}
