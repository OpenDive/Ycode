import Foundation

/// The scheme editor's Test and Profile actions beyond the configuration
/// and debugger rows (parity inventory P-115; `specs/ide/schemes.md`
/// §Test action, §Profile action). Elements and attributes follow the
/// open-source XcodeProj library (MIT); untouched parts of the document
/// keep their exact layout, so a scheme Ycode did not change is written back
/// byte for byte.
extension Scheme {
    /// Child elements of each action in the order they are written; a new
    /// element goes after the last present one that precedes it.
    public static let childOrder: [String: [String]] = [
        "TestAction": ["PreActions", "PostActions", "TestPlans", "MacroExpansion", "Testables", "CommandLineArguments",
                       "EnvironmentVariables", "AdditionalOptions", "CodeCoverageTargets"],
        "LaunchAction": ["PreActions", "PostActions", "BuildableProductRunnable", "PathRunnable", "RemoteRunnable",
                         "LocationScenarioReference", "MacroExpansion", "CommandLineArguments", "EnvironmentVariables",
                         "StoreKitConfigurationFileReference", "AdditionalOptions"],
        "ProfileAction": ["PreActions", "PostActions", "BuildableProductRunnable", "PathRunnable", "RemoteRunnable",
                          "CommandLineArguments", "EnvironmentVariables", "MacroExpansion"],
    ]

    /// Sets, replaces or removes one child element of an action element in
    /// the action's canonical child order.
    public mutating func setActionChild(_ element: String, children: [XMLNode], of action: String) {
        let order = Self.childOrder[action] ?? []
        let before = order.firstIndex(of: element).map { Array(order[..<$0]) } ?? order
        editAction(action) { Self.replace(&$0, element: element, children: children, after: before) }
    }

    // MARK: Arguments and environment of any action

    /// The arguments an action passes on launch (Run, Test, Profile).
    public func arguments(of action: String) -> [Argument] {
        (document.child(action)?.child("CommandLineArguments")?.children("CommandLineArgument") ?? []).map {
            Argument(value: $0["argument"] ?? "", isEnabled: $0["isEnabled"] == "YES")
        }
    }

    /// The environment variables an action sets.
    public func environment(of action: String) -> [EnvironmentVariable] {
        (document.child(action)?.child("EnvironmentVariables")?.children("EnvironmentVariable") ?? []).map {
            EnvironmentVariable(key: $0["key"] ?? "", value: $0["value"] ?? "", isEnabled: $0["isEnabled"] == "YES")
        }
    }

    /// Replaces an action's arguments (empty removes the element).
    public mutating func setArguments(_ args: [Argument], of action: String) {
        if action == "LaunchAction" { setLaunchArguments(args); return }
        setActionChild("CommandLineArguments", children: args.map {
            XMLNode("CommandLineArgument", attributes: [("argument", $0.value), ("isEnabled", $0.isEnabled ? "YES" : "NO")])
        }, of: action)
    }

    /// Replaces an action's environment variables (empty removes the element).
    public mutating func setEnvironment(_ vars: [EnvironmentVariable], of action: String) {
        if action == "LaunchAction" { setLaunchEnvironment(vars); return }
        setActionChild("EnvironmentVariables", children: vars.map {
            XMLNode("EnvironmentVariable", attributes: [("key", $0.key), ("value", $0.value), ("isEnabled", $0.isEnabled ? "YES" : "NO")])
        }, of: action)
    }

    /// Test / Profile ▸ Arguments ▸ "Use the Run action's arguments and
    /// environment variables" (`shouldUseLaunchSchemeArgsEnv`, absent: on).
    public func usesLaunchArguments(_ action: String) -> Bool {
        attribute("shouldUseLaunchSchemeArgsEnv", of: action) != "NO"
    }

    public mutating func setUsesLaunchArguments(_ on: Bool, action: String) {
        setAttribute("shouldUseLaunchSchemeArgsEnv", on ? "YES" : "NO", of: action)
    }

    /// Arguments ▸ Expand Variables Based On of any action, in the
    /// action's child order (nil removes it).
    public mutating func setMacroExpansionOrdered(_ ref: BuildableReference?, action: String) {
        if action == "LaunchAction" { setMacroExpansion(ref, action: action); return }
        setActionChild("MacroExpansion", children: ref.map { [$0.node] } ?? [], of: action)
    }

    // MARK: Test ▸ Info: testables

    /// `TestableReference@parallelizable`: absent runs Swift Testing tests
    /// in parallel only; `YES` all tests; `NO` none.
    public enum TestParallelization: String, CaseIterable, Sendable {
        case swiftTestingOnly, all, none

        var value: String? {
            switch self {
            case .swiftTestingOnly: nil
            case .all: "YES"
            case .none: "NO"
            }
        }

        init(_ value: String?) {
            switch value {
            case nil: self = .swiftTestingOnly
            case "YES"?: self = .all
            default: self = .none
            }
        }
    }

    /// A test target of the test action with its options.
    public struct TestableEntry: Equatable, Sendable {
        public var reference: BuildableReference
        /// The target is excluded (Included off).
        public var skipped: Bool
        public var parallelization: TestParallelization
        /// `testExecutionOrdering = "random"`.
        public var randomOrder: Bool
        /// `SkippedTests/Test@Identifier`: tests excluded one by one
        /// (`Class`, `Class/testName()`).
        public var skippedTests: [String]
    }

    public var testableEntries: [TestableEntry] {
        (document.child("TestAction")?.child("Testables")?.children("TestableReference") ?? []).compactMap { t in
            guard let ref = t.child("BuildableReference") else { return nil }
            return TestableEntry(reference: BuildableReference(ref), skipped: t["skipped"] == "YES",
                                 parallelization: TestParallelization(t["parallelizable"]),
                                 randomOrder: t["testExecutionOrdering"] == "random",
                                 skippedTests: (t.child("SkippedTests")?.children("Test") ?? []).compactMap { $0["Identifier"] })
        }
    }

    /// Applies `edit` to the testable whose reference is `blueprintIdentifier`.
    mutating func editTestable(_ blueprintIdentifier: String, _ edit: (inout XMLNode) -> Void) {
        editAction("TestAction") { t in
            guard let ti = t.children.firstIndex(where: { $0.name == "Testables" }) else { return }
            for i in t.children[ti].children.indices where t.children[ti].children[i].name == "TestableReference" {
                guard t.children[ti].children[i].child("BuildableReference")?["BlueprintIdentifier"] == blueprintIdentifier else { continue }
                edit(&t.children[ti].children[i])
            }
        }
    }

    /// Test ▸ Info ▸ Included of a test target.
    public mutating func setTestableSkipped(_ skipped: Bool, blueprintIdentifier: String) {
        editTestable(blueprintIdentifier) { $0["skipped"] = skipped ? "YES" : "NO" }
    }

    public mutating func setTestableParallelization(_ p: TestParallelization, blueprintIdentifier: String) {
        editTestable(blueprintIdentifier) { $0["parallelizable"] = p.value }
    }

    public mutating func setTestableRandomOrder(_ on: Bool, blueprintIdentifier: String) {
        editTestable(blueprintIdentifier) { $0["testExecutionOrdering"] = on ? "random" : nil }
    }

    /// Test ▸ Info ▸ Included of one test or suite (`Class`,
    /// `Class/test()`): listed in `SkippedTests` when excluded.
    public mutating func setTestSkipped(_ identifier: String, _ skipped: Bool, blueprintIdentifier: String) {
        editTestable(blueprintIdentifier) { t in
            var ids = (t.child("SkippedTests")?.children("Test") ?? []).compactMap { $0["Identifier"] }
            if skipped { if !ids.contains(identifier) { ids.append(identifier) } } else { ids.removeAll { $0 == identifier } }
            Self.replace(&t, element: "SkippedTests", children: ids.map { XMLNode("Test", attributes: [("Identifier", $0)]) },
                         after: ["BuildableReference", "LocationScenarioReference"])
        }
    }

    /// Adds a test target (Included, run in the default parallel mode).
    public mutating func addTestable(_ ref: BuildableReference) {
        guard !testableEntries.contains(where: { $0.reference.blueprintIdentifier == ref.blueprintIdentifier }) else { return }
        let node = XMLNode("TestableReference", attributes: [("skipped", "NO")], children: [ref.node])
        if let t = document.child("TestAction"), t.child("Testables") != nil {
            editAction("TestAction") { t in
                if let i = t.children.firstIndex(where: { $0.name == "Testables" }) { t.children[i].children.append(node) }
            }
        } else {
            setActionChild("Testables", children: [node], of: "TestAction")
        }
    }

    /// Removes a test target; the `Testables` element stays (Xcode writes
    /// it even when empty).
    public mutating func removeTestable(blueprintIdentifier: String) {
        editAction("TestAction") { t in
            guard let i = t.children.firstIndex(where: { $0.name == "Testables" }) else { return }
            t.children[i].children.removeAll {
                $0.name == "TestableReference" && $0.child("BuildableReference")?["BlueprintIdentifier"] == blueprintIdentifier
            }
        }
    }

    // MARK: Test ▸ Options

    /// `preferredScreenCaptureFormat`: absent records the screen, `screenshots`
    /// takes screenshots.
    public var capturesScreenshots: Bool { attribute("preferredScreenCaptureFormat", of: "TestAction") == "screenshots" }

    public mutating func setCapturesScreenshots(_ on: Bool) {
        setAttribute("preferredScreenCaptureFormat", on ? "screenshots" : nil, of: "TestAction")
    }

    /// Test ▸ Options ▸ Code Coverage: `codeCoverageEnabled`, and with
    /// "some targets" `onlyGenerateCoverageForSpecifiedTargets` and the
    /// `CodeCoverageTargets` list.
    public var gathersCoverage: Bool { attribute("codeCoverageEnabled", of: "TestAction") == "YES" }

    public var coverageOnlySpecifiedTargets: Bool { attribute("onlyGenerateCoverageForSpecifiedTargets", of: "TestAction") == "YES" }

    public var coverageTargets: [BuildableReference] {
        (document.child("TestAction")?.child("CodeCoverageTargets")?.children("BuildableReference") ?? []).map(BuildableReference.init)
    }

    public mutating func setGathersCoverage(_ on: Bool) {
        setAttribute("codeCoverageEnabled", on ? "YES" : nil, of: "TestAction")
    }

    /// Gather coverage for all targets (false) or some targets (true).
    public mutating func setCoverageOnlySpecifiedTargets(_ on: Bool) {
        setAttribute("onlyGenerateCoverageForSpecifiedTargets", on ? "YES" : nil, of: "TestAction")
    }

    public mutating func setCoverageTargets(_ refs: [BuildableReference]) {
        setActionChild("CodeCoverageTargets", children: refs.map(\.node), of: "TestAction")
    }

    // MARK: Profile

    /// Profile ▸ Info ▸ Executable: the runnable target.
    public var profileTarget: BuildableReference? {
        document.child("ProfileAction")?.child("BuildableProductRunnable")?.child("BuildableReference").map(BuildableReference.init)
    }
}
