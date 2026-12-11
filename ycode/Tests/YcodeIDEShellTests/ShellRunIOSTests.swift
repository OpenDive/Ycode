import Foundation
import Testing
import YcodeBuild
import YcodeIDECore
import YcodeSimControl
@testable import YcodeIDEShell

/// B7-E2E: an iOS app built with the user's SDK copy and run on a Ycode
/// simulator on this computer (docs/E2E-LINUX.md). The run plan, SDK
/// discovery, the build engine and the destinations, without a simulator.
struct ShellRunIOSTests {
    /// A developer folder with the pieces ShellIOSSDK checks (empty files).
    static func fakeSDK(platform: Bool = true, toolchain: Bool = true) throws -> (dev: String, linker: String) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("b7e2e-sdk-\(UUID().uuidString)").path
        if platform { try fm.createDirectory(atPath: root + "/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator27.2.sdk", withIntermediateDirectories: true) }
        if toolchain {
            let lib = root + "/Toolchains/XcodeDefault.xctoolchain/usr/lib"
            try fm.createDirectory(atPath: lib + "/swift", withIntermediateDirectories: true)
            try fm.createDirectory(atPath: lib + "/clang/21/lib/darwin", withIntermediateDirectories: true)
            fm.createFile(atPath: lib + "/clang/21/lib/darwin/libclang_rt.iossim.a", contents: Data())
        }
        let linker = root + "/ld64.lld"
        fm.createFile(atPath: linker, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        return (root, linker)
    }

    @Test func missingSDKSaysWhereToPointYcode() {
        let r = ShellIOSSDK.locate(environment: [:], setting: { _ in nil })
        #expect(r == .failure(.notSet))
        let text = ShellIOSSDK.Problem.notSet.description
        #expect(text.contains("Settings ▸ Locations ▸ iOS Simulator SDK") && text.contains("YCODE_USER_SDK"))
        #expect(text.contains("Platforms/iPhoneSimulator.platform") && text.contains("does not include"))
    }

    @Test func settingWinsOverEnvironmentAndEachPieceIsChecked() throws {
        let sdk = try Self.fakeSDK()
        let env = ["YCODE_USER_SDK": "/elsewhere", "YCODE_LD64": sdk.linker, "YCODE_SWB": "/opt/ycode/bin/ycode-swb"]
        let found = try ShellIOSSDK.locate(environment: env, setting: { $0 == ShellIOSSDK.developerKey ? sdk.dev : nil }).get()
        #expect(found.developer == sdk.dev && found.linker == sdk.linker && found.sdkVersion == "27.2")
        #expect(found.swb == "/opt/ycode/bin/ycode-swb")
        #expect(found.environment["YCODE_USER_SDK"] == sdk.dev && found.environment["YCODE_LD64"] == sdk.linker)
        // The environment alone.
        #expect(try ShellIOSSDK.locate(environment: ["YCODE_USER_SDK": sdk.dev, "YCODE_LD64": sdk.linker], setting: { _ in nil }).get().developer == sdk.dev)
        // Each missing piece names itself.
        let noPlatform = try Self.fakeSDK(platform: false)
        #expect(ShellIOSSDK.locate(environment: ["YCODE_USER_SDK": noPlatform.dev, "YCODE_LD64": noPlatform.linker], setting: { _ in nil })
                == .failure(.noPlatform(noPlatform.dev)))
        let noToolchain = try Self.fakeSDK(toolchain: false)
        #expect(ShellIOSSDK.locate(environment: ["YCODE_USER_SDK": noToolchain.dev, "YCODE_LD64": noToolchain.linker], setting: { _ in nil })
                == .failure(.noToolchain(noToolchain.dev)))
        #expect(ShellIOSSDK.locate(environment: ["YCODE_USER_SDK": sdk.dev, "YCODE_LD64": "/nonexistent/ld64.lld"], setting: { _ in nil })
                == .failure(.noLinker))
        #expect(ShellIOSSDK.Problem.noLinker.description.contains("ld64.lld"))
    }

    @Test func buildPlanRunsTheScriptWithTheSDK() throws {
        let t = ShellIOSToolchain(developer: "/sdk", linker: "/ld64.lld", swb: "/bin/ycode-swb", ycode: "/bin/ycode")
        let r = BuildRequest(container: .project("/p/App.xcodeproj"), scheme: "App", destination: "generic/platform=iOS Simulator",
                             settings: [("SWIFT_VERSION", "6")])
        let p = try #require(ShellIOSBuildPlan.make(request: r, toolchain: t, script: "/y/scripts/ycode-ios-build-linux",
                                                    derivedDataRoot: URL(fileURLWithPath: "/cache/ycode/remote-run"), environment: ["PATH": "/usr/bin"]))
        #expect(p.argv == ["/y/scripts/ycode-ios-build-linux", "/p/App.xcodeproj", "App", "/cache/ycode/remote-run/App", "SWIFT_VERSION=6"])
        #expect(p.environment == ["PATH": "/usr/bin", "YCODE_USER_SDK": "/sdk", "YCODE_LD64": "/ld64.lld", "YCODE_SWB": "/bin/ycode-swb", "YCODE": "/bin/ycode"])
        #expect(p.productsDirectory == "/cache/ycode/remote-run/App/Products/Debug-iphonesimulator")
        #expect(ShellIOSBuildPlan.make(request: BuildRequest(container: .package("/pkg")), toolchain: t, script: "/s",
                                       derivedDataRoot: URL(fileURLWithPath: "/c"), environment: [:]) == nil)
    }

    /// Records what the fallback was asked.
    final class Recorder: BuildEngine, @unchecked Sendable {
        var name: String { "recorder" }
        var started: [BuildRequest] = []
        func start(_ request: BuildRequest) -> BuildOperation {
            started.append(request)
            return PackageBuildEngine.failed("fallback")
        }
    }

    @Test func engineTakesOnlyIOSSimulatorBuilds() async {
        let fallback = Recorder()
        let engine = ShellIOSSimulatorEngine(fallback: fallback, environment: [:], setting: { _ in nil }, toolsRoot: URL(fileURLWithPath: "/y"))
        let ios = BuildRequest(container: .project("/p/App.xcodeproj"), scheme: "App", destination: "generic/platform=iOS Simulator")
        #expect(engine.handles(ios))
        #expect(!engine.handles(BuildRequest(container: .package("/pkg"), destination: "generic/platform=iOS Simulator")))
        #expect(!engine.handles(BuildRequest(container: .project("/p/App.xcodeproj"), destination: "platform=Linux")))
        #expect(!engine.handles(BuildRequest(container: .project("/p/App.xcodeproj"), destination: "generic/platform=iOS Simulator", action: .test)))
        // Without an SDK: one issue that says how to point Ycode at one.
        let result = await engine.start(ios).run()
        #expect(result.status == .failed && result.issues.count == 1)
        #expect(result.issues.first?.message == ShellIOSSDK.Problem.notSet.description)
        #expect(fallback.started.isEmpty)
        // Anything else goes to the fallback.
        _ = await engine.start(BuildRequest(container: .project("/p/App.xcodeproj"), destination: "platform=Linux")).run()
        #expect(fallback.started.count == 1)
        #expect(engine.script == "/y/scripts/ycode-ios-build-linux")
        let custom = ShellIOSSimulatorEngine(fallback: fallback, environment: ["YCODE_IOS_BUILD": "/s/build"], setting: { _ in nil })
        #expect(custom.script == "/s/build")
    }

    @Test func cleanRemovesTheSchemesDerivedData() async throws {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("b7e2e-cache-\(UUID().uuidString)")
        let dd = cache.appendingPathComponent("ycode/remote-run/App/Build")
        try FileManager.default.createDirectory(at: dd, withIntermediateDirectories: true)
        let engine = ShellIOSSimulatorEngine(fallback: Recorder(), environment: ["XDG_CACHE_HOME": cache.path], setting: { _ in nil })
        let r = await engine.start(BuildRequest(container: .project("/p/App.xcodeproj"), scheme: "App", destination: "generic/platform=iOS Simulator",
                                                action: .clean)).run()
        #expect(r.status == .succeeded)
        #expect(!FileManager.default.fileExists(atPath: dd.deletingLastPathComponent().path))
    }

    /// A local setup with iOS 27.2 and 27.1 roots and a watch runtime.
    static func context() -> SimHostContext {
        let r272 = "/data/runtimes/iOS-27.2-24B8117/RuntimeRoot", r271 = "/data/runtimes/iOS-27.1-24A94401/RuntimeRoot"
        var e = SimHostEntry(name: "local", destination: "", dataDirectory: "/data", runtimeRoot: r271, launcher: "/data/bin/ycode-sim")
        e.otherRuntimeRoots = [r272, "/data/runtimes/watchOS-27.2-24S118/RuntimeRoot"]
        e.runtimeVersions = [r272: "27.2", r271: "27.1", "/data/runtimes/watchOS-27.2-24S118/RuntimeRoot": "27.2"]
        return SimHostContext(entry: e, settings: e.remoteSettings, shell: SimShell(location: .local))
    }

    @Test func localDevicesAreDestinationsNewestRuntimeFirst() throws {
        let ctx = Self.context()
        let rows = ShellLocalSimulator.destinations(ctx.devices)
        #expect(!rows.isEmpty && rows.allSatisfy { $0.platform == "iOS" && $0.specifier == "generic/platform=iOS Simulator" })
        #expect(rows.first?.osVersion == "27.2" && rows.last?.osVersion == "27.1")
        #expect(rows.allSatisfy { ShellLocalSimulator.isLocal($0) && $0.identifier?.hasPrefix("ycode-local:") == true })
        let dir = try #require(ShellLocalSimulator.directory(of: rows[0]))
        #expect(ctx.devices.contains { $0.directory == dir })
        // An iOS app opens on this computer's newest iPhone.
        let groups = [DestinationGroup(title: "My Computer", destinations: [ShellBuildSetup.hostDestination]),
                      DestinationGroup(title: ShellLocalSimulator.groupTitle, destinations: rows)]
        let d = try #require(ShellLocalSimulator.defaultDestination(groups, productPlatform: "iOS"))
        #expect(d.osVersion == "27.2" && d.deviceType?.hasPrefix("iphone") == true)
        #expect(ShellLocalSimulator.defaultDestination(groups, productPlatform: "macOS") == nil)
        // A link host's row and My Computer are not local.
        #expect(!ShellLocalSimulator.isLocal(ShellBuildSetup.hostDestination))
        #expect(!ShellLocalSimulator.isLocal(ShellRemoteRun.offlineDestination(host: "thor")))
    }

    @Test func runPlanCopiesThenLaunchesWithTheLauncher() throws {
        let ctx = Self.context()
        let device = try #require(ctx.devices.first { $0.type.platform == "iOS" })
        let remote = ctx.remote(device)
        let app = URL(fileURLWithPath: "/cache/App/Products/Debug-iphonesimulator/App.app")
        let p = ShellIOSRunPlan.make(app: app, bundleID: "com.example.App", remote: remote, shell: ctx.shell, debug: true)
        #expect(p.installedApp == "/data/apps/App.app")
        #expect(p.copy.suffix(4) == ["-a", "--delete", app.path + "/", "/data/apps/App.app/"])
        #expect(p.launch.hasPrefix("echo YCODE-REMOTE-PID $$; exec env YCODE_SIM_TIMEOUT_MS=604800000 YCODE_WARM_BOOT="))
        #expect(p.launch.contains("'/data/bin/ycode-sim' --device '/data/devices/\(device.directory)'"))
        #expect(p.launch.contains("--install-app '/data/apps/App.app' --launch 'com.example.App'"))
        #expect(p.launch.contains("'--debug-server' 'unix:/data/debug/\(device.directory).sock'"))
        #expect(p.launch.hasSuffix("'--app-env' 'NSUnbufferedIO=YES'"))
        #expect(p.stdoutFile == "/data/devices/\(device.directory)/data/tmp/ycode-app.out")
        #expect(p.stderrFile == "/data/devices/\(device.directory)/data/tmp/ycode-app.err")
        #expect(p.displaySocket.hasPrefix("/data/display/"))
        #expect(ShellIOSRunPlan.make(app: app, bundleID: "com.example.App", remote: remote, shell: ctx.shell, debug: false).debugSocket == nil)
    }

    @Test func consoleShowsProgressAndFailuresOnly() {
        #expect(ShellLocalSimRun.showsInConsole("ycode-sim: boot slot 1 acquired after 0.1 s"))
        #expect(ShellLocalSimRun.showsInConsole("ycode-simd: app: ylaunch: launched com.example.E2EApp pid 475"))
        #expect(ShellLocalSimRun.showsInConsole("ycode-simd: app launch: open request took 3828 ms"))
        #expect(ShellLocalSimRun.showsInConsole("ycode-simd: cannot read /rt/sbin/launchd_sim: No such file or directory"))
        #expect(!ShellLocalSimRun.showsInConsole("ycode-simd: CPU features on: caps [ff ef c7 e3]"))
        let other = "ycode-simd: [pid 402] fatal guest condition in AppIntentsLiveEntityService on thread 2 (exit 70):"
        #expect(!ShellLocalSimRun.showsInConsole(other, app: "E2EApp"))
        #expect(ShellLocalSimRun.showsInConsole("ycode-simd: [pid 399] fatal guest condition in E2EApp on thread 1 (exit 70):", app: "E2EApp"))
        #expect(!ShellLocalSimRun.showsInConsole("  crash annotation libswiftCore.dylib message: Fatal error"))
        #expect(!ShellLocalSimRun.showsInConsole("com.apple.CoreSimulator.SimDevice.X|2026-12-11 (fixup-mobile-tmp) <Error>: failed"))
    }

    @Test func appOutputTailFollowsTheFiles() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("b7e2e-tail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent("ycode-app.out").path
        let tail = ShellAppOutputTail(paths: [out, dir.appendingPathComponent("ycode-app.err").path])
        final class Box: @unchecked Sendable { let lock = NSLock(); var text = "" }
        let box = Box()
        tail.start(interval: 0.05) { t in box.lock.withLock { box.text += t } }
        FileManager.default.createFile(atPath: out, contents: Data("one\n".utf8))
        try await Task.sleep(for: .milliseconds(300))
        let h = try #require(FileHandle(forWritingAtPath: out))
        try h.seekToEnd()
        try h.write(contentsOf: Data("two\n".utf8))
        try h.close()
        try await Task.sleep(for: .milliseconds(300))
        tail.stop()
        #expect(box.lock.withLock { box.text } == "one\ntwo\n")
    }

    @Test func signLinesAndSettings() {
        #expect(ShellIOSSigning.line(ShellIOSSignResult(items: ["a", ""], identity: "Sign to Run Locally", signedByBuild: false), app: "App.app")
                == "Signed App.app (Sign to Run Locally, 2 items)\n")
        #expect(ShellIOSSigning.line(ShellIOSSignResult(items: [], identity: "Sign to Run Locally", signedByBuild: true), app: "App.app")
                == "Signed App.app (Sign to Run Locally, by the build)\n")
        let s = ShellIOSSigning.settings(app: URL(fileURLWithPath: "/dd/Products/Debug-iphonesimulator/App.app"), project: "/p/App.xcodeproj",
                                         bundleID: "com.example.App")
        #expect(s["TARGET_NAME"] == "App" && s["PROJECT_DIR"] == "/p" && s["PLATFORM_NAME"] == "iphonesimulator")
        #expect(s["PRODUCT_BUNDLE_IDENTIFIER"] == "com.example.App" && s["CODE_SIGNING_ALLOWED"] == "YES")
    }
}
