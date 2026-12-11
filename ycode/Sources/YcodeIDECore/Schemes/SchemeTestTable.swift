import Foundation
import YcodeWorkspace

/// Test ▸ Info's table of the scheme editor (P-115): each test target of
/// the test action, its suites and tests, each with Included, and the
/// target's parallel mode. Both IDEs draw these rows.
public struct SchemeTestRow: Equatable, Sendable, Identifiable {
    public enum Kind: Sendable, Equatable { case target, suite, test }
    public var id: String
    public var kind: Kind
    public var depth: Int
    public var title: String
    /// The test target's blueprint identifier.
    public var blueprint: String
    /// The `SkippedTests` identifier (`Suite`, `Suite/name()`); empty for a
    /// target row.
    public var identifier: String
    public var included: Bool
    /// False when a parent is excluded (drawn dimmed).
    public var enabled: Bool
    public var isExpandable: Bool
    public var isExpanded: Bool
    /// A target row's parallel mode.
    public var parallelization: Scheme.TestParallelization?
}

public enum SchemeTestTable {
    /// The rows for `scheme`'s testables, with the discovered `tests`
    /// grouped under the target `targetOf` names; `expanded` holds the
    /// open target and suite rows; `filter` matches test, suite and target
    /// names (a match keeps its parents).
    public static func rows(_ scheme: Scheme, tests: [DiscoveredTest], targetOf: (DiscoveredTest) -> String,
                            expanded: Set<String>, filter: String = "") -> [SchemeTestRow] {
        var out: [SchemeTestRow] = []
        let f = filter.trimmingCharacters(in: .whitespaces)
        func matches(_ s: String) -> Bool { f.isEmpty || s.localizedCaseInsensitiveContains(f) }
        for t in scheme.testableEntries {
            let name = t.reference.blueprintName
            let mine = tests.filter { targetOf($0) == name }
            var suites: [(String?, [DiscoveredTest])] = []
            for d in mine {
                if let i = suites.firstIndex(where: { $0.0 == d.suite }) { suites[i].1.append(d) } else { suites.append((d.suite, [d])) }
            }
            let shownTests = mine.filter { matches($0.name) || matches($0.suite ?? "") || matches(name) }
            guard matches(name) || !shownTests.isEmpty else { continue }
            let tid = "target:" + t.reference.blueprintIdentifier
            let open = expanded.contains(tid) || !f.isEmpty
            out.append(SchemeTestRow(id: tid, kind: .target, depth: 0, title: name, blueprint: t.reference.blueprintIdentifier, identifier: "",
                                     included: !t.skipped, enabled: true, isExpandable: !mine.isEmpty, isExpanded: open,
                                     parallelization: t.parallelization))
            guard open else { continue }
            for (suite, members) in suites {
                let visible = members.filter { shownTests.contains($0) }
                guard !visible.isEmpty else { continue }
                var depth = 1
                var suiteIncluded = true
                if let suite {
                    let sid = "\(tid)/\(suite)"
                    let sopen = expanded.contains(sid) || !f.isEmpty
                    suiteIncluded = !t.skippedTests.contains(suite)
                    out.append(SchemeTestRow(id: sid, kind: .suite, depth: 1, title: suite, blueprint: t.reference.blueprintIdentifier,
                                             identifier: suite, included: suiteIncluded, enabled: !t.skipped, isExpandable: true,
                                             isExpanded: sopen))
                    guard sopen else { continue }
                    depth = 2
                }
                for d in visible {
                    let ident = testIdentifier(d)
                    out.append(SchemeTestRow(id: "\(tid)/\(ident)", kind: .test, depth: depth, title: "\(d.name)()",
                                             blueprint: t.reference.blueprintIdentifier, identifier: ident,
                                             included: !t.skippedTests.contains(ident), enabled: !t.skipped && suiteIncluded,
                                             isExpandable: false, isExpanded: false))
                }
            }
        }
        return out
    }

    /// `Suite/name()` or `name()`: the form `SkippedTests` lists.
    public static func testIdentifier(_ t: DiscoveredTest) -> String {
        t.suite.map { "\($0)/\(t.name)()" } ?? "\(t.name)()"
    }

    /// Included on or off for a row.
    public static func setIncluded(_ on: Bool, row: SchemeTestRow, in s: inout Scheme) {
        if row.kind == .target {
            s.setTestableSkipped(!on, blueprintIdentifier: row.blueprint)
        } else {
            s.setTestSkipped(row.identifier, !on, blueprintIdentifier: row.blueprint)
        }
    }

    /// The test targets "+" can add: the test bundles not yet listed.
    public static func addableTargets(_ s: Scheme, available: [Scheme.BuildableReference]) -> [Scheme.BuildableReference] {
        let have = Set(s.testableEntries.map(\.reference.blueprintIdentifier))
        return available.filter { $0.buildableName.hasSuffix(".xctest") && !have.contains($0.blueprintIdentifier) }
    }

    // MARK: Convert to use Test Plans…

    /// Writes `<scheme>.xctestplan` next to the container with the scheme's
    /// test targets (and their skipped tests), then makes the scheme use it:
    /// `TestPlans` with that plan as the default, no `Testables`, no
    /// automatic plan. Returns the plan's file. The plan's keys follow
    /// `specs/ide/testing.md` §Test plans.
    @discardableResult
    public static func convertToTestPlan(_ s: inout Scheme, containerDirectory dir: URL, containerName: String) throws -> URL {
        var name = s.name
        var n = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(name).xctestplan").path) {
            name = "\(s.name) \(n)"
            n += 1
        }
        let url = dir.appendingPathComponent("\(name).xctestplan")
        let targets: [[String: Any]] = s.testableEntries.map { t in
            var e: [String: Any] = ["target": ["containerPath": t.reference.referencedContainer.isEmpty ? "container:\(containerName)"
                                                                                                      : t.reference.referencedContainer,
                                               "identifier": t.reference.blueprintIdentifier, "name": t.reference.blueprintName]]
            if t.skipped { e["enabled"] = false }
            if !t.skippedTests.isEmpty { e["skippedTests"] = t.skippedTests }
            if t.parallelization == .all { e["parallelizable"] = true }
            return e
        }
        let plan: [String: Any] = [
            "configurations": [["id": UUID().uuidString, "name": "Test Scheme Action", "options": [String: Any]()]],
            "defaultOptions": [String: Any](), "testTargets": targets, "version": 1,
        ]
        let data = try JSONSerialization.data(withJSONObject: plan, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url)
        s.setAttribute("shouldAutocreateTestPlan", nil, of: "TestAction")
        s.setActionChild("Testables", children: [], of: "TestAction")
        s.addTestPlan(reference: "container:" + url.lastPathComponent)
        return url
    }
}
