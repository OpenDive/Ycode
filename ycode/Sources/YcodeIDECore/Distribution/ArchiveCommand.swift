import Foundation
import YcodeXcodebuild

/// Product ▸ Archive on both IDEs (`distribution.md` §1): ycodebuild's
/// archive action for the scheme. On macOS the project's own SDK decides
/// (an iOS app archives for the generic device, `generic/platform=iOS`).
/// On Linux an iOS app is built with the swift-build engine and the user's
/// own SDK copy (`YCODE_USER_SDK`, the recipe of `scripts/ycode-ios-build-linux`):
/// for the generic device when the copy has `iPhoneOS.platform`, else for
/// the generic simulator (an archive that exports, but that App Store
/// Connect does not take).
public enum ArchiveCommand {
    #if os(Linux)
    public static let onLinux = true
    #else
    public static let onLinux = false
    #endif

    public struct Invocation: Equatable, Sendable {
        public var arguments: [String]
        public var environment: [String: String]
        public var developerDirectory: String?
        /// Why the archive is a simulator build (shown with the result).
        public var note: String?
    }

    public static func invocation(container: URL, scheme: String, archivePath: URL? = nil,
                                  environment env: [String: String] = ProcessInfo.processInfo.environment,
                                  linux: Bool = ArchiveCommand.onLinux) -> Invocation {
        var args = [container.pathExtension == "xcworkspace" ? "-workspace" : "-project", container.path, "-scheme", scheme]
        if let archivePath { args += ["-archivePath", archivePath.path] }
        guard linux, let sdk = env["YCODE_USER_SDK"], !sdk.isEmpty else {
            return Invocation(arguments: args + ["archive"], environment: env, developerDirectory: nil, note: nil)
        }
        let fm = FileManager.default
        let device = fm.fileExists(atPath: sdk + "/Platforms/iPhoneOS.platform")
        let platform = device ? "iphoneos" : "iphonesimulator"
        let tc = sdk + "/Toolchains/XcodeDefault.xctoolchain"
        let ld64 = env["YCODE_LD64"] ?? newest(glob: "/usr/lib", prefix: "llvm-", suffix: "/bin/ld64.lld") ?? "ld64.lld"
        let clangLib = newest(glob: tc + "/usr/lib/clang", prefix: "", suffix: "/lib/darwin/libclang_rt.\(device ? "ios" : "iossim").a")
        var ldflags = "-fuse-ld=lld --ld-path=\(ld64)"
        if let clangLib { ldflags += " " + clangLib }
        args += ["-destination", device ? "generic/platform=iOS" : "generic/platform=iOS Simulator", "SDKROOT=\(platform)", "ARCHS=arm64",
                 // As scripts/ycode-ios-build-linux: signing happens at export (Distribute App).
                 "CODE_SIGNING_ALLOWED=NO",
                 // The host's strip does not read Mach-O and its chmod has no -H: the
                 // archive keeps an unstripped binary with the files' own modes.
                 "STRIP_INSTALLED_PRODUCT=NO", "INSTALL_MODE_FLAG=",
                 "OTHER_SWIFT_FLAGS=-resource-dir \(tc)/usr/lib/swift", "OTHER_LDFLAGS=\(ldflags)",
                 "DONT_RUN_SWIFT_STDLIB_TOOL=YES", "LM_SKIP_METADATA_EXTRACTION=YES", "archive"]
        var e = env
        e["DEVELOPER_DIR"] = sdk
        return Invocation(arguments: args, environment: e, developerDirectory: sdk,
                          note: device ? nil : "The SDK copy has no iPhoneOS platform: the archive is a simulator build, which exports but cannot be uploaded.")
    }

    /// The newest `<dir>/<prefix>*<suffix>` that exists.
    static func newest(glob dir: String, prefix: String, suffix: String) -> String? {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasPrefix(prefix) }
        return names.sorted { $0.compare($1, options: .numeric) == .orderedAscending }.reversed()
            .map { dir + "/" + $0 + suffix }.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Runs the archive in-process; returns status and output.
    public static func run(_ inv: Invocation, cwd: URL, home: String = NSHomeDirectory()) -> (status: Int32, output: String) {
        let capture = CapturingConsole()
        var ctx = XcodebuildContext.current(console: capture.console)
        ctx.home = home
        ctx.cwd = cwd.path
        ctx.environment = inv.environment
        if let d = inv.developerDirectory { ctx.developerDirectory = d }
        let status = Xcodebuild.run(inv.arguments, context: ctx)
        return (status, capture.stdout + capture.stderr + (inv.note.map { "\nnote: " + $0 } ?? ""))
    }
}
