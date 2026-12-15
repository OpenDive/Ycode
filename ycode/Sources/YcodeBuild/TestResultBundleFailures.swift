import Foundation
import YcodeSubprocess

/// A failed test's messages when the runner's output has none (B7-F14,
/// bug 2). xcodebuild of Xcode 27 ends its output with its own summary
/// (`Test case 'Class.method()' failed on '…' (0.2 seconds)`) and writes the
/// assertion messages only to the run's result bundle, whose path follows
/// `Test session results, code coverage, and logs:`. The messages are read
/// with `xcrun xcresulttool get test-results tests --path <bundle>`, whose
/// JSON (schema 0.4.0, `--schema`) is a tree of `testNodes` (`nodeType`
/// "Test Suite", "Test Case", "Failure Message", …); a failure message's
/// `name` is `<File>.swift:<line>: <message>` and its `sourceLocation`, when
/// present, the whole path (else `TestFailureFiles` finds it).
public enum TestResultBundleFailures {
    /// The line before the result bundle's path in xcodebuild's output.
    public static let pathHeader = "Test session results, code coverage, and logs:"

    /// Failures by test, keyed `Suite/name` (no parentheses).
    public static func failures(fromTestsJSON data: Data) -> [String: [Diagnostic]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let nodes = root["testNodes"] as? [[String: Any]] else { return [:] }
        var out: [String: [Diagnostic]] = [:]
        func walk(_ node: [String: Any], suite: String?) {
            let type = node["nodeType"] as? String ?? ""
            let name = node["name"] as? String ?? ""
            let children = node["children"] as? [[String: Any]] ?? []
            if type == "Test Case" {
                let test = name.hasSuffix("()") ? String(name.dropLast(2)) : name
                let key = (suite.map { $0 + "/" } ?? "") + test
                // Failure messages, also under a run's device, repetition
                // or arguments nodes.
                func messages(_ n: [String: Any]) {
                    for c in n["children"] as? [[String: Any]] ?? [] {
                        if (c["nodeType"] as? String) == "Failure Message" {
                            out[key, default: []].append(diagnostic(c["name"] as? String ?? "", at: c["sourceLocation"] as? [String: Any]))
                        } else {
                            messages(c)
                        }
                    }
                }
                messages(node)
                return
            }
            for c in children { walk(c, suite: type == "Test Suite" ? name : suite) }
        }
        nodes.forEach { walk($0, suite: nil) }
        return out
    }

    /// `File.swift:9: XCTAssertEqual failed: …` → an error at File.swift
    /// line 9 (no location when the text does not start with one).
    /// A node's `sourceLocation` (`filePath`, `lineNumber`), when it has
    /// one, gives the whole path.
    static func diagnostic(_ text: String, at source: [String: Any]? = nil) -> Diagnostic {
        var message = text
        var location: Diagnostic.Location?
        let parts = text.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        if parts.count == 3, let line = Int(parts[1]), !parts[0].isEmpty, !parts[0].contains(" ") {
            message = parts[2].hasPrefix(" ") ? String(parts[2].dropFirst()) : String(parts[2])
            location = .init(file: String(parts[0]), line: line)
        }
        if let path = source?["filePath"] as? String, !path.isEmpty, let line = source?["lineNumber"] as? Int {
            location = .init(file: path, line: line)
        }
        return Diagnostic(severity: .error, message: message, location: location)
    }

    /// Adds the bundle's messages to failed outcomes that have none.
    public static func fill(_ outcomes: [TestOutcome], from failures: [String: [Diagnostic]]) -> [TestOutcome] {
        outcomes.map { o in
            guard o.status == .failed, o.failures.isEmpty else { return o }
            var o = o
            o.failures = failures[(o.suite.map { $0 + "/" } ?? "") + o.name] ?? failures.first { $0.key.hasSuffix("/" + o.name) }?.value ?? []
            return o
        }
    }

    /// Runs `xcrun xcresulttool get test-results tests` on a bundle
    /// (macOS; nil when the tool or the bundle is missing).
    public static func read(bundle: String, xcrun: String = "/usr/bin/xcrun") -> [String: [Diagnostic]]? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: bundle), fm.isExecutableFile(atPath: xcrun) else { return nil }
        MainThreadGuard.blockingCall("xcresulttool get test-results tests")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: xcrun)
        p.arguments = ["xcresulttool", "get", "test-results", "tests", "--path", bundle, "--compact"]
        guard let out = try? SpawnPipe(childReads: false) else { return nil }
        p.standardOutput = out.childEnd
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        let exited = ProcessExit(of: p)
        guard (try? p.runWithSignalsUnblocked(closingChildEndsOf: out)) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        exited.wait()
        guard p.terminationStatus == 0 else { return nil }
        return failures(fromTestsJSON: data)
    }
}
