import Foundation
import YcodeBuild

// P-122: the build log's sections (`reference-ui-2.md` §5,
// `parity-inventory.md` P-122): a "Prepare build" section, then one section
// per target; steps with human titles (`BuildLogTitles`), each with a status
// (succeeded, warning, error, cancelled) for its glyph and the raw lines of
// its transcript.

/// A step's result, for its status glyph.
public enum BuildLogStatus: String, Equatable, Sendable {
    case succeeded, warning, error, cancelled
}

extension BuildLogStep {
    /// The glyph's status: an error (an error issue or a failed task) wins
    /// over a warning; a step cut short by Stop is cancelled.
    public var status: BuildLogStatus {
        if failed || errorCount > 0 || children.contains(where: { $0.status == .error }) { return .error }
        if warningCount > 0 { return .warning }
        if cancelled || children.contains(where: { $0.cancelled }) { return .cancelled }
        return .succeeded
    }

    /// The task's title: the nested task's for a group step, else its own.
    var taskTitle: String { children.first?.title ?? title }

    /// The step's transcript: its own, else its task's.
    public var shownTranscript: [String] { transcript.isEmpty ? (children.first?.transcript ?? []) : transcript }

    /// Adds a transcript line to the task (the nested one for a group).
    mutating func appendTranscript(_ line: String) {
        if children.isEmpty { transcript.append(line) } else { children[0].transcript.append(line) }
    }

    mutating func appendIssue(_ d: Diagnostic) {
        if children.isEmpty { issues.append(d) } else { children[0].issues.append(d) }
    }

    mutating func setDuration(_ d: TimeInterval) {
        duration = d
        if !children.isEmpty { children[0].duration = d }
    }

    mutating func markFailed() {
        failed = true
        if !children.isEmpty { children[0].failed = true }
    }

    mutating func markCancelled() {
        cancelled = true
        if !children.isEmpty { children[0].cancelled = true }
    }
}

extension BuildLogModel {
    /// A recognized step line: its target (nil for the "Prepare build"
    /// section), titles and a duration when the line gives one.
    struct ParsedStep: Equatable {
        var target: String?
        var group: String?
        var task: String
        var duration: TimeInterval?
        /// The line repeats one step (swift-build progress, tool-version
        /// probes): later lines join the first one's transcript.
        var merges = false
    }

    /// Reads one log line as a step, or nil.
    static func parseStep(_ line: String, isPackage: Bool) -> ParsedStep? {
        // Indented lines are a task's transcript (xcodebuild's command
        // lines, the failure summary's tab-indented list).
        guard let first = line.first, !first.isWhitespace || first == "\r" else { return nil }
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("["), s != "[Planning deferred tasks]" { return swiftPMStep(s, isPackage: isPackage) }
        if s.hasPrefix("Linking ") || s.range(of: " (in target '") != nil {
            return xcodebuildTargetStep(s, isPackage: isPackage)
        }
        // Global tasks (no target): planning, the dependency graph, the
        // build description, tool versions.
        for whole in ["Prepare packages", "Resolve Package Graph", "Planning build"] where s == whole {
            return prepareStep(raw: whole, object: "")
        }
        // SwiftPM 6.4: "Building for debugging...", "[Planning deferred tasks]".
        if s.hasPrefix("Building for ") && s.hasSuffix("...") || s == "[Planning deferred tasks]" {
            return prepareStep(raw: "Planning build", object: "")
        }
        let words = s.split(separator: " ", maxSplits: 1).map(String.init)
        guard let cmd = words.first, let rule = BuildLogTitles.rule(cmd), rule.prepare else { return nil }
        let object = words.count > 1 ? lastPathComponent(words[1].split(separator: " ").last.map(String.init) ?? "") : ""
        return prepareStep(raw: cmd, object: object)
    }

    private static func prepareStep(raw: String, object: String) -> ParsedStep {
        let t = BuildLogTitles.titles(raw: raw, object: object, target: "")
        return ParsedStep(target: nil, group: t.group, task: t.task, merges: true)
    }

    private static func lastPathComponent(_ word: String) -> String {
        URL(fileURLWithPath: word.replacingOccurrences(of: "\\ ", with: " ")).lastPathComponent
    }

    /// SwiftPM's "[3/7] Compiling Demo a.swift" and swift-build's
    /// "[19 / 23] Greeter-product".
    private static func swiftPMStep(_ s: String, isPackage: Bool) -> ParsedStep? {
        guard let close = s.firstIndex(of: "]") else { return nil }
        let words = s[s.index(after: close)...].split(separator: " ").map(String.init)
        if words.first == "Write", words.count >= 2 {
            let object = words.dropFirst().joined(separator: " ")
            let raw = object == "sources" ? "SwiftPM Write sources" : object.hasPrefix("swift-version") ? "SwiftPM Write swift-version" : "SwiftPM Write"
            return prepareStep(raw: raw, object: object)
        }
        guard let (target, group, task, duration) = task(s, isPackage: isPackage) else { return nil }
        return ParsedStep(target: target, group: group, task: task, duration: duration, merges: isProgressLine(s))
    }

    /// xcodebuild's "<Rule> args… (in target 'T' from project 'P')" and the
    /// plain "Linking <product>".
    private static func xcodebuildTargetStep(_ s: String, isPackage: Bool) -> ParsedStep? {
        guard let r = s.range(of: " (in target '") else {
            return task(s, isPackage: isPackage).map { ParsedStep(target: $0.0, group: $0.1, task: $0.2, duration: $0.3) }
        }
        let rest = s[r.upperBound...]
        guard let q = rest.firstIndex(of: "'") else { return nil }
        let target = String(rest[..<q])
        let words = escapedWords(s[..<r.lowerBound])
        guard let cmd = words.first else { return nil }
        // The object is the task's first path ("Ld <product> normal",
        // "CompileSwift normal arm64 <file>"); a C compile's is its source,
        // the second path ("CompileC <object file> <source> …").
        let args = Array(words.dropFirst())
        let paths = args.filter { $0.contains("/") }
        let raw: String = switch cmd {
        case "CompileC", "ScanDependencies", "ProcessPCH": paths.count >= 2 ? paths[1] : paths.last ?? ""
        default: paths.first ?? args.last ?? ""
        }
        let object = raw.isEmpty ? "" : URL(fileURLWithPath: raw).lastPathComponent
        let t = BuildLogTitles.titles(raw: cmd, object: object, target: target)
        return ParsedStep(target: t.prepare ? nil : target, group: t.group, task: t.task, merges: t.prepare)
    }

    /// swift-build's "error: SwiftCompile normal x86_64 /p/Sources/App/main.swift
    /// failed with a nonzero exit code. …" as a step: the rule's titles, the
    /// target from the source's `Sources/<target>/` folder (else the
    /// scheme's); a compile without a file is the module's emit job.
    static func failedTaskStep(_ line: String, fallback: String) -> ParsedStep? {
        guard line.hasPrefix("error: "), let end = line.range(of: " failed with a nonzero exit code") else { return nil }
        let words = escapedWords(line[line.index(line.startIndex, offsetBy: 7)..<end.lowerBound])
        guard var cmd = words.first, BuildLogTitles.rule(cmd) != nil else { return nil }
        let path = words.dropFirst().first { $0.contains("/") }
        var target = fallback
        if let path {
            let parts = path.split(separator: "/").map(String.init)
            if let i = parts.lastIndex(of: "Sources"), i + 2 < parts.count { target = parts[i + 1] }
        } else if cmd == "SwiftCompile" || cmd == "CompileSwift" {
            cmd = "SwiftEmitModule"
        }
        let t = BuildLogTitles.titles(raw: cmd, object: path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "", target: target)
        return ParsedStep(target: t.prepare ? nil : target, group: t.group, task: t.task)
    }

    /// The line without terminal colour codes (ESC [ … m).
    static func withoutColors(_ line: String) -> String {
        guard line.contains("\u{1B}[") else { return line }
        var out = ""
        var skipping = false
        for ch in line {
            if skipping {
                if ch == "m" { skipping = false }
                continue
            }
            if ch == "\u{1B}" { skipping = true; continue }
            out.append(ch)
        }
        return out
    }

    /// Words split at spaces, a backslash-escaped space kept in its word.
    static func escapedWords(_ s: Substring) -> [String] {
        var words: [String] = []
        var word = ""
        var escaped = false
        for ch in s {
            if escaped { word.append(ch); escaped = false; continue }
            if ch == "\\" { escaped = true; continue }
            if ch == " " {
                if !word.isEmpty { words.append(word) }
                word = ""
                continue
            }
            word.append(ch)
        }
        if !word.isEmpty { words.append(word) }
        return words
    }

    /// The header of xcodebuild's failure summary; the tab-indented lines
    /// under it name the failed tasks.
    static let failureSummaryHeader = "The following build commands failed:"

    /// Splits a log into the "Prepare build" section (when it has steps)
    /// and the target sections. A group step (Compiling, Linking, …) holds
    /// its task; other steps are one row. Lines that are not steps join the
    /// current task's transcript; issues go to the task that compiled their
    /// file, else the current one, else an "Issues" step.
    public static func sections(_ r: BuildReport) -> [BuildLogSection] {
        let fallback = r.context.scheme ?? r.context.containerName
        let isPackage = r.context.containerKind == "Package"
        var prepare = BuildLogSection(target: "", steps: [], isPrepare: true)
        var sections: [BuildLogSection] = []
        // (section index, -1 for Prepare build; step index).
        typealias At = (section: Int, step: Int)
        func withStep(_ at: At, _ body: (inout BuildLogStep) -> Void) {
            if at.section < 0 { body(&prepare.steps[at.step]) } else { body(&sections[at.section].steps[at.step]) }
        }
        func section(_ target: String) -> Int {
            if let i = sections.firstIndex(where: { $0.target == target }) { return i }
            sections.append(BuildLogSection(target: target, steps: []))
            return sections.count - 1
        }
        func append(_ p: ParsedStep, line: String) -> At {
            var step: BuildLogStep
            if let group = p.group {
                var t = BuildLogStep(title: p.task, duration: p.duration)
                t.transcript = [line]
                step = BuildLogStep(title: group, duration: p.duration, children: [t])
            } else {
                step = BuildLogStep(title: p.task, duration: p.duration)
                step.transcript = [line]
            }
            let si = p.target.map(section) ?? -1
            // A repeated step (progress lines, tool probes) keeps one row.
            if p.merges {
                let steps = si < 0 ? prepare.steps : sections[si].steps
                if let ti = steps.firstIndex(where: { $0.title == step.title }) {
                    withStep((si, ti)) { $0.appendTranscript(line) }
                    return (si, ti)
                }
            }
            if si < 0 { prepare.steps.append(step) } else { sections[si].steps.append(step) }
            return (si, (si < 0 ? prepare.steps.count : sections[si].steps.count) - 1)
        }
        // Durations: a step runs from its task line to the next task line
        // (or the end of the operation), from the lines' arrival times.
        // Neither SwiftPM nor xcodebuild prints per-task times, so this is
        // the time the log shows the step as current.
        let times = r.context.logTimes.count == r.log.count ? r.context.logTimes : nil
        var current: At?
        var open: (at: At, start: TimeInterval)?
        var last: At?
        func close(at end: TimeInterval) {
            guard let o = open else { return }
            withStep(o.at) { $0.setDuration(max(0, end - o.start)) }
            open = nil
        }
        var inFailureSummary = false
        var failedTasks: [String] = []
        for (index, raw) in r.log.enumerated() {
            // Transcripts read as plain text (the compiler colours its output).
            let line = withoutColors(raw)
            if inFailureSummary {
                if line.hasPrefix("\t") { failedTasks.append(line.trimmingCharacters(in: .whitespaces)); continue }
                inFailureSummary = false
            }
            if line == failureSummaryHeader { inFailureSummary = true; current = nil; continue }
            if line.hasPrefix("** ") && line.hasSuffix(" **") || line == "error: Build failed" { current = nil; continue }
            // swift-build (SwiftPM 6.4) names a failed task in an error line:
            // the step, failed; the lines after it are its transcript.
            if let p = failedTaskStep(line, fallback: fallback) {
                let a = append(p, line: line)
                withStep(a) { $0.markFailed() }
                last = a
                current = a
                continue
            }
            if let d = DiagnosticParser.parseLine(line), d.severity != .note {
                let file = d.location.map { URL(fileURLWithPath: $0.file).lastPathComponent }
                var at: At?
                if let file {
                    outer: for (si, s) in sections.enumerated() {
                        for (ti, t) in s.steps.enumerated() where t.taskTitle.split(separator: " ").contains(Substring(file)) { at = (si, ti); break outer }
                    }
                }
                if let a = at ?? current {
                    withStep(a) { $0.appendIssue(d); $0.appendTranscript(line) }
                } else {
                    let si = section(fallback)
                    if let ii = sections[si].steps.firstIndex(where: { $0.title == "Issues" }) { sections[si].steps[ii].issues.append(d) }
                    else { sections[si].steps.append(BuildLogStep(title: "Issues", issues: [d])) }
                }
                continue
            }
            if let p = parseStep(line, isPackage: isPackage) {
                let a = append(p, line: line)
                last = a
                // swift-build's progress lines repeat one task: issues after
                // them are not that task's.
                current = p.merges && p.target != nil ? nil : a
                if let times, p.duration == nil, !p.merges || open?.at.section != a.section || open?.at.step != a.step {
                    close(at: times[index])
                    open = (a, times[index])
                }
                continue
            }
            if let a = current, !line.trimmingCharacters(in: .whitespaces).isEmpty {
                withStep(a) { $0.appendTranscript(line) }
            }
        }
        if times != nil { close(at: max(r.context.duration, open?.start ?? 0)) }
        // The failure summary names failed tasks by their task line.
        for name in failedTasks {
            for si in sections.indices {
                for ti in sections[si].steps.indices where sections[si].steps[ti].shownTranscript.first?.trimmingCharacters(in: .whitespaces) == name {
                    sections[si].steps[ti].markFailed()
                }
            }
        }
        // Stopped: no error explains the failure, so the step that was
        // running last was cut short.
        if !r.succeeded, r.errorCount == 0, failedTasks.isEmpty, let l = last { withStep(l) { $0.markCancelled() } }
        if sections.isEmpty { sections = [BuildLogSection(target: fallback, steps: [])] }
        return prepare.steps.isEmpty ? sections : [prepare] + sections
    }
}
