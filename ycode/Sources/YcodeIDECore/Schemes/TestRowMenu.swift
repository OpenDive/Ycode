import Foundation
import YcodeBuild
import YcodeWorkspace

/// The Test navigator's row menu (parity inventory P-117;
/// `specs/ide/testing.md` §Repetitions, `specs/ide/workflows-observed.md` §6:
/// the name in curly single quotes, six groups). Both IDEs build their menus from
/// these items, in this order.
public enum TestRowCommand: String, CaseIterable, Sendable {
    case run, runWithoutBuilding, runRepeatedly, runRepeatedlyWithoutBuilding
    case profile, copyLink, exclude, jumpToReport, revealInProjectNavigator, help
}

public struct TestRowMenuItem: Equatable, Sendable {
    /// nil: a separator.
    public var command: TestRowCommand?
    public var title: String
    public var isEnabled: Bool

    public static let separator = TestRowMenuItem(command: nil, title: "", isEnabled: false)
    public var isSeparator: Bool { command == nil }
}

public enum TestRowMenu {
    /// The groups between separators (workflows-observed.md §6, observed).
    public static let groups: [[TestRowCommand]] = [
        [.run, .runWithoutBuilding, .runRepeatedly, .runRepeatedlyWithoutBuilding, .profile],
        [.copyLink],
        [.exclude],
        [.jumpToReport],
        [.revealInProjectNavigator],
        [.help],
    ]

    public static func title(_ c: TestRowCommand, row: String) -> String {
        let q = "\u{2018}\(row)\u{2019}"
        return switch c {
        case .run: "Run \(q)"
        case .runWithoutBuilding: "Run \(q) Without Building"
        case .runRepeatedly: "Run \(q) Repeatedly…"
        case .runRepeatedlyWithoutBuilding: "Run \(q) Repeatedly Without Building…"
        case .profile: "Profile \(q)"
        case .copyLink: "Copy Test Link"
        case .exclude: "Exclude \(q)"
        case .jumpToReport: "Jump to Report"
        case .revealInProjectNavigator: "Reveal in Project Navigator"
        case .help: "Test Navigator Help"
        }
    }

    /// The menu of a row titled `row`. `hasReport`: a test report exists
    /// (Jump to Report); `hasSource`: the row has a file (Reveal);
    /// `canExclude`: the scheme lists the row's target.
    public static func items(row: String, hasReport: Bool, hasSource: Bool, canExclude: Bool) -> [TestRowMenuItem] {
        var out: [TestRowMenuItem] = []
        for (i, g) in groups.enumerated() {
            if i > 0 { out.append(.separator) }
            for c in g {
                let enabled = switch c {
                case .jumpToReport: hasReport
                case .revealInProjectNavigator: hasSource
                case .exclude: canExclude
                // Profiling a test run and test help are not in Ycode yet.
                case .profile, .help: false
                default: true
                }
                out.append(TestRowMenuItem(command: c, title: title(c, row: row), isEnabled: enabled))
            }
        }
        return out
    }

    /// Copy Test Link: `Target/Suite/name()` for one test, `Target/Suite`
    /// for a suite, `Target` for a target. *Best evidence* (the link form
    /// the reference copies is being captured).
    public static func link(target: String?, suite: String?, test: String?) -> String {
        var parts: [String] = []
        if let target, !target.isEmpty { parts.append(target) }
        if let suite, !suite.isEmpty { parts.append(suite) }
        if let test, !test.isEmpty { parts.append(test.hasSuffix(")") ? test : "\(test)()") }
        return parts.joined(separator: "/")
    }
}

extension WorkspaceSession {
    /// The test target compiling `file` (the folder of a package test).
    public func testTargetName(of file: String) -> String? {
        model.kind == .package ? URL(fileURLWithPath: file).deletingLastPathComponent().lastPathComponent : model.targetName(compiling: file)
    }

    /// Copy Test Link of a selection: one test, a suite or a target.
    public func testLink(_ tests: [DiscoveredTest]) -> String? {
        guard let first = tests.first else { return nil }
        let target = testTargetName(of: first.file)
        if tests.count == 1 { return TestRowMenu.link(target: target, suite: first.suite, test: first.name) }
        let suites = Set(tests.map(\.suite))
        if suites.count == 1, let s = suites.first { return TestRowMenu.link(target: target, suite: s, test: nil) }
        return TestRowMenu.link(target: target, suite: nil, test: nil)
    }

    /// The active scheme's testable for `tests` (the target compiling the
    /// first one).
    func testable(for tests: [DiscoveredTest]) -> (Scheme, Scheme.TestableEntry)? {
        guard let first = tests.first, let target = testTargetName(of: first.file),
              let scheme = model.schemeForEditing(named: scheme) else { return nil }
        guard let entry = scheme.testableEntries.first(where: { $0.reference.blueprintName == target }) else { return nil }
        return (scheme, entry)
    }

    /// Whether Exclude can write the active scheme for `tests`.
    public func canExclude(_ tests: [DiscoveredTest]) -> Bool { model.kind != .package && testable(for: tests) != nil }

    /// Exclude “x”: one test or suite goes into the testable's
    /// `SkippedTests`; a whole target is skipped. Writes the scheme file.
    @discardableResult
    public func excludeTests(_ tests: [DiscoveredTest], wholeTarget: Bool) -> Bool {
        guard let found = testable(for: tests) else { return false }
        var scheme = found.0
        let id = found.1.reference.blueprintIdentifier
        if wholeTarget {
            scheme.setTestableSkipped(true, blueprintIdentifier: id)
        } else if tests.count == 1, let t = tests.first {
            scheme.setTestSkipped(t.suite.map { "\($0)/\(t.name)()" } ?? "\(t.name)()", true, blueprintIdentifier: id)
        } else if let suite = tests.first?.suite, tests.allSatisfy({ $0.suite == suite }) {
            scheme.setTestSkipped(suite, true, blueprintIdentifier: id)
        } else {
            for t in tests { scheme.setTestSkipped(t.suite.map { "\($0)/\(t.name)()" } ?? "\(t.name)()", true, blueprintIdentifier: id) }
        }
        guard (try? scheme.save()) != nil else { return false }
        model.writeAutocreatedSiblings(of: scheme)
        return true
    }

    /// The shown issues less the last test run's failures, which the issue
    /// capsule counts once, as Failed Tests, not again as errors (P-118).
    public var issuesWithoutTestFailures: [Diagnostic] {
        guard failedTestCount > 0, let i = lastTestReportIndex else { return displayedIssues }
        let failures = reports[i].context.tests.flatMap(\.failures)
        return displayedIssues.filter { d in !failures.contains { $0.message == d.message && $0.location == d.location } }
    }

    /// The newest test run's failure messages: the editor draws their
    /// lines as failed tests (P-118, `EditorAnnotationLook.testFailure…`).
    public var testFailureMessages: Set<String> {
        guard let i = lastTestReportIndex else { return [] }
        return Set(reports[i].context.tests.flatMap(\.failures).map(\.message))
    }

    /// Jump to Report: the newest test report's index in `reports`.
    public var lastTestReportIndex: Int? { reports.firstIndex { $0.kind == .test } }
}

/// The Test navigator's count text (P-118): "2 Tests", and after a run
/// with failures "2 Tests, 1 Failing". Both IDEs use it.
public enum TestCountText {
    public static func text(_ count: Int, failing: Int = 0) -> String {
        let tests = "\(count) Test\(count == 1 ? "" : "s")"
        return failing > 0 ? "\(tests), \(failing) Failing" : tests
    }
}

/// The "Run ‘x’ Repeatedly" sheet (parity inventory P-117;
/// `specs/ide/workflows-observed.md` §6): Stop After, Maximum Repetitions
/// and Options, then Cancel and Run. Both IDEs draw it from this.
public enum RepeatTestsSheet {
    /// Observed: 482 × 265.
    public static let size = (width: 482.0, height: 265.0)
    public static let stopAfterLabel = "Stop After:"
    public static let maximumLabel = "Maximum Repetitions:"
    public static let optionsLabel = "Options:"
    public static let pauseOnFailureTitle = "Pause on Failure"
    public static let relaunchTitle = "Relaunch Tests for Each Repetition"

    /// The bold title, without an ellipsis.
    public static func title(_ row: String) -> String { "Run \u{2018}\(row)\u{2019} Repeatedly" }

    /// Stop After's radio buttons, in order. Each maps to the xcodebuild
    /// repetition mode it names: stop after a failure (until failure), stop
    /// after a success (retry on failure), or run every repetition.
    public enum StopAfter: String, CaseIterable, Sendable {
        case failure = "Failure"
        case success = "Success"
        case maximum = "Maximum Repetitions"

        public var mode: TestRepetition.Mode {
            switch self {
            case .failure: .untilFailure
            case .success: .retryOnFailure
            case .maximum: .fixed
            }
        }

        public init(_ mode: TestRepetition.Mode) {
            self = switch mode {
            case .untilFailure: .failure
            case .retryOnFailure: .success
            case .fixed: .maximum
            }
        }
    }

    /// What the sheet holds. The defaults are the observed ones: Failure,
    /// 100, Pause on Failure on, Relaunch off.
    public struct Choice: Equatable, Sendable {
        public var stopAfter: StopAfter = .failure
        public var maximum = TestRepetition.defaultMaximum
        /// Kept with the request. Ycode runs tests without the debugger, so
        /// a failure ends its iteration as usual (a candidate for later).
        public var pausesOnFailure = true
        /// Kept with the request. Each Ycode iteration is its own test run,
        /// so the tests are launched again for every repetition either way.
        public var relaunchesEachRepetition = false

        public init() {}

        public var repetition: TestRepetition { TestRepetition(stopAfter.mode, maximum: maximum) }
    }
}
