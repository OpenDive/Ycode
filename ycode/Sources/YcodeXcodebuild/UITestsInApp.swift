import Foundation
import YcodeBuild

/// UI test bundles for the Ycode simulator (`specs/ide/testing.md`, "UI
/// tests"; `docs/beta7/b7-simtest.md`): Ycode runs them inside the app they
/// test, with its own UI automation in the test agent, so they need no UI
/// test runner app. Built normally, a UI test target also copies the
/// platform's runner app into `<Name>-Runner.app`; a user's SDK copy on Linux
/// may lack that app's executable, and swift-build then refuses the build.
///
/// With `YCODE_UI_TESTS_IN_APP=1` in ycodebuild's environment (ycrun test and
/// the IDEs set it for Ycode simulator destinations), the PIF gives UI test
/// targets the plain test-bundle product type: the bundle builds into the
/// products folder on its own (no runner, no host), and carries the build
/// setting `YCODE_UI_TESTS_IN_APP = YES`, which tells the test action that it
/// is still a UI test bundle.
public enum UITestsInApp {
    public static let variable = "YCODE_UI_TESTS_IN_APP"
    public static let setting = "YCODE_UI_TESTS_IN_APP"
    static let uiTesting = "com.apple.product-type.bundle.ui-testing"
    static let unitTest = "com.apple.product-type.bundle.unit-test"

    public static func isOn(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        ["1", "yes", "true"].contains((environment[variable] ?? "").lowercased())
    }

    /// A PIF target's contents, changed when the mode is on and the target
    /// is a UI test bundle.
    static func adjust(_ target: inout [String: Any], environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard isOn(environment), target["productTypeIdentifier"] as? String == uiTesting else { return }
        target["productTypeIdentifier"] = unitTest
        if var configs = target["buildConfigurations"] as? [[String: Any]] {
            for i in configs.indices {
                var s = configs[i]["buildSettings"] as? [String: Any] ?? [:]
                s[setting] = "YES"
                configs[i]["buildSettings"] = s
            }
            target["buildConfigurations"] = configs
        }
    }

    /// The test action's product type for a target's build settings: a
    /// bundle built this way is a UI test bundle again.
    static func productType(_ settings: [String: String]) -> String {
        settings[setting] == "YES" ? uiTesting : settings["PRODUCT_TYPE"] ?? ""
    }

    /// The user-SDK recipe's settings for a build (`UserSDKRecipe`, Linux
    /// only), with `SDKROOT` set to the destination's simulator SDK, which
    /// the user's SDK copy cannot resolve from the destination alone.
    static func userSDKOverrides(sdk: String?, overrides: [(String, String)], destinations: [String],
                                 environment: [String: String] = ProcessInfo.processInfo.environment,
                                 isLinux: Bool = UserSDKRecipe.isLinuxHost) -> [(String, String)] {
        let generic = destinations.first.flatMap { Destinations.parse($0).fields["platform"] }.flatMap { Destinations.platforms[$0]?.platform }
        guard let sdk = sdk ?? overrides.last(where: { $0.0 == "SDKROOT" })?.1 ?? generic else { return [] }
        var out = UserSDKRecipe.overrides(sdk: sdk, commandLine: overrides, environment: environment, isLinux: isLinux)
        if !out.isEmpty, !overrides.contains(where: { $0.0 == "SDKROOT" }) { out.insert(("SDKROOT", sdk), at: 0) }
        return out
    }
}
