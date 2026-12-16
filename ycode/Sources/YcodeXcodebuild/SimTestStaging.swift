import Foundation

/// Preparing an app for a test run on the Ycode simulator
/// (`RemoteTestHost`, `docs/beta7/b7-simtest.md`): the app a UI test bundle
/// drives, and the testing libraries for an app that hosts no unit tests.
enum SimTestStaging {
    /// The app a UI test target tests (`TEST_TARGET_NAME`): a hosted
    /// target's app of that name, else `<products>/<name>.app`, else the one
    /// app in the products folder that is not a UI test runner.
    static func uiTargetApp(_ t: TestTarget, others: [TestTarget], fileManager fm: FileManager = .default) -> String? {
        let name = t.uiTargetName ?? ""
        let hosted = others.compactMap { TestActions.hostApp($0)?.app }
        if let app = hosted.first(where: { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent == name }) { return app }
        let dir = t.productsDirectory
        if !name.isEmpty, fm.fileExists(atPath: dir + "/" + name + ".app") { return dir + "/" + name + ".app" }
        let apps = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".app") && !$0.hasSuffix("-Runner.app") }.sorted()
        if apps.count == 1 { return dir + "/" + apps[0] }
        return hosted.first
    }

    /// Where an app's missing testing libraries come from: a UI test
    /// runner's `Frameworks` folder (the reference build copies them there),
    /// else the platform's developer folders. Nil when the app has them.
    static func frameworkSource(app: String, targets: [TestTarget], developerDirectory: String?,
                                fileManager fm: FileManager = .default) -> String? {
        guard !fm.fileExists(atPath: app + "/Frameworks/XCTest.framework") else { return nil }
        for t in targets where t.isUITest {
            let runner = t.productsDirectory + "/" + URL(fileURLWithPath: t.bundlePath).deletingPathExtension().lastPathComponent + "-Runner.app/Frameworks"
            if fm.fileExists(atPath: runner + "/XCTest.framework") { return runner }
        }
        let platform = (developerDirectory ?? "") + "/Platforms/" + platformFolder(targets.first?.platform ?? "iphonesimulator") + "/Developer"
        return fm.fileExists(atPath: platform + "/Library/Frameworks/XCTest.framework") ? platform : nil
    }

    static func platformFolder(_ sdk: String) -> String {
        switch sdk {
        case "appletvsimulator": "AppleTVSimulator.platform"
        case "watchsimulator": "WatchSimulator.platform"
        case "xrsimulator": "XRSimulator.platform"
        default: "iPhoneSimulator.platform"
        }
    }

    /// The libraries swift-build's test-host task copies (open-source
    /// swift-build, `XCTestHostTaskProducer`), as they are found in a
    /// platform's developer folder.
    static let platformItems = [
        "Library/Frameworks/XCTest.framework", "Library/Frameworks/XCUIAutomation.framework", "Library/Frameworks/Testing.framework",
        "Library/Frameworks/_Testing_Foundation.framework",
        "Library/PrivateFrameworks/XCTestCore.framework", "Library/PrivateFrameworks/XCUnit.framework",
        "Library/PrivateFrameworks/XCTestSupport.framework", "Library/PrivateFrameworks/XCTAutomationSupport.framework",
        "usr/lib/libXCTestSwiftSupport.dylib", "usr/lib/lib_TestingInterop.dylib",
    ]

    /// Copies the testing libraries into an app copy's `Frameworks` folder:
    /// everything of a runner's folder, or the platform's items above.
    static func copyTestingFrameworks(from source: String, into frameworks: String, fileManager fm: FileManager = .default) throws {
        try fm.createDirectory(atPath: frameworks, withIntermediateDirectories: true)
        let items: [String] = source.hasSuffix("/Frameworks")
            ? ((try? fm.contentsOfDirectory(atPath: source)) ?? []).map { source + "/" + $0 }
            : platformItems.map { source + "/" + $0 }
        for item in items where fm.fileExists(atPath: item) {
            let dest = frameworks + "/" + URL(fileURLWithPath: item).lastPathComponent
            if !fm.fileExists(atPath: dest) { try fm.copyItem(atPath: item, toPath: dest) }
        }
    }
}
