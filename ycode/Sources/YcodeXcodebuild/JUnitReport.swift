import Foundation

/// JUnit XML for a test run (`docs/beta7/b7-simtest.md`), the format CI
/// systems read: `<testsuites>` with one `<testsuite>` per test bundle and
/// one `<testcase>` per test (`classname` = `Module.Suite`, `name`, `time` in
/// seconds), a `<failure>` per failed test with its first issue's message
/// and `file:line`, `<skipped>` for skipped tests. Errors that kept tests from
/// running (a host that did not start, a bundle that did not load) are
/// `<error>` cases of a last suite named "ycodebuild".
///
/// ycodebuild writes it after a test action when `YCODE_JUNIT_PATH` names a
/// file (`ycrun test --junit`, `ycode test --junit`).
public enum JUnitReport {
    public static let variable = "YCODE_JUNIT_PATH"

    public struct Case: Equatable, Sendable {
        public var className: String
        public var name: String
        public var time: Double
        public enum Result: Equatable, Sendable { case passed, failed(message: String, detail: String), skipped(String), error(String) }
        public var result: Result
    }

    public struct Suite: Equatable, Sendable {
        public var name: String
        public var cases: [Case]
        public var failures: Int { cases.filter { if case .failed = $0.result { true } else { false } }.count }
        public var errors: Int { cases.filter { if case .error = $0.result { true } else { false } }.count }
        public var skipped: Int { cases.filter { if case .skipped = $0.result { true } else { false } }.count }
        public var time: Double { cases.reduce(0) { $0 + $1.time } }
    }

    /// The suites of a run: its bundles' results, then its errors.
    static func suites(_ outcome: TestActions.Outcome) -> [Suite] {
        var out = outcome.targets.map { run in
            Suite(name: run.target.blueprintName, cases: run.results.map { testCase($0) })
        }
        if !outcome.errors.isEmpty {
            out.append(Suite(name: "ycodebuild", cases: outcome.errors.enumerated().map { i, e in
                Case(className: "ycodebuild", name: "error \(i + 1)", time: 0, result: .error(e))
            }))
        }
        return out
    }

    static func testCase(_ r: TestCaseResult) -> Case {
        let suite = r.suite.replacingOccurrences(of: "/", with: ".")
        let className = [r.module, suite].filter { !$0.isEmpty }.joined(separator: ".")
        let args = r.arguments.isEmpty ? "" : " (" + r.arguments.map { $0.label.isEmpty ? $0.value : "\($0.label): \($0.value)" }.joined(separator: ", ") + ")"
        let result: Case.Result
        switch r.status {
        case .passed, .expectedFailure: result = .passed
        case .skipped: result = .skipped(r.skipMessage ?? "")
        case .failed:
            let first = r.issues.first
            let detail = r.issues.map { i in (i.file.map { "\($0):\(i.line ?? 0): " } ?? "") + i.message }.joined(separator: "\n")
            result = .failed(message: first?.message ?? "failed", detail: detail)
        }
        return Case(className: className, name: r.name + args, time: r.duration, result: result)
    }

    /// The document. `name`: the run's name (the scheme).
    public static func xml(suites: [Suite], name: String, timestamp: Date = Date()) -> String {
        func t(_ s: Double) -> String { String(format: "%.3f", s) }
        let tests = suites.reduce(0) { $0 + $1.cases.count }
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        x += "<testsuites name=\"\(escape(name))\" tests=\"\(tests)\" failures=\"\(suites.reduce(0) { $0 + $1.failures })\" "
            + "errors=\"\(suites.reduce(0) { $0 + $1.errors })\" skipped=\"\(suites.reduce(0) { $0 + $1.skipped })\" time=\"\(t(suites.reduce(0) { $0 + $1.time }))\">\n"
        let stamp = ISO8601DateFormatter().string(from: timestamp)
        for s in suites {
            x += "  <testsuite name=\"\(escape(s.name))\" tests=\"\(s.cases.count)\" failures=\"\(s.failures)\" errors=\"\(s.errors)\" "
                + "skipped=\"\(s.skipped)\" time=\"\(t(s.time))\" timestamp=\"\(stamp)\">\n"
            for c in s.cases {
                let open = "    <testcase classname=\"\(escape(c.className))\" name=\"\(escape(c.name))\" time=\"\(t(c.time))\""
                switch c.result {
                case .passed: x += open + "/>\n"
                case .skipped(let m): x += open + ">\n      <skipped" + (m.isEmpty ? "" : " message=\"\(escape(m))\"") + "/>\n    </testcase>\n"
                case .failed(let m, let d): x += open + ">\n      <failure message=\"\(escape(m))\" type=\"Failure\">\(escape(d))</failure>\n    </testcase>\n"
                case .error(let m): x += open + ">\n      <error message=\"\(escape(m))\" type=\"Error\">\(escape(m))</error>\n    </testcase>\n"
                }
            }
            x += "  </testsuite>\n"
        }
        return x + "</testsuites>\n"
    }

    static func escape(_ s: String) -> String {
        var o = ""
        for ch in s.unicodeScalars {
            switch ch {
            case "&": o += "&amp;"
            case "<": o += "&lt;"
            case ">": o += "&gt;"
            case "\"": o += "&quot;"
            case "'": o += "&apos;"
            case "\n", "\t", "\r": o.unicodeScalars.append(ch)
            default:
                // XML 1.0 has no other control characters.
                if ch.value < 0x20 { continue }
                o.unicodeScalars.append(ch)
            }
        }
        return o
    }

    /// Writes the report when `YCODE_JUNIT_PATH` is set; says so on the console.
    static func write(_ outcome: TestActions.Outcome, name: String, environment: [String: String], console: Console) {
        guard let path = environment[variable], !path.isEmpty else { return }
        let text = xml(suites: suites(outcome), name: name, timestamp: outcome.startedAt)
        do {
            try FileManager.default.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: URL(fileURLWithPath: path))
            console.out("JUnit report written to \(path)")
        } catch {
            console.err("Could not write the JUnit report to \(path): \(error)")
        }
    }
}
