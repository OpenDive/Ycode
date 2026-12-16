import Foundation
import YcodeLanguage

/// Errors that no edit caused wait for a second check (B7-F15, items 2
/// and 3; P-070).
///
/// sourcekit-lsp diagnoses a document as soon as it is opened, and again
/// when its server restarts or its build settings are reloaded. A check
/// made before the build server's arguments arrive uses fallback settings:
/// no other file of the target ("Cannot find 'Counter' in scope"), no
/// test frameworks ("No such module 'XCTest'"). Those errors are wrong, and
/// sourcekit-lsp does not always publish again when the arguments come.
///
/// So errors in diagnostics that no edit of the document caused (opening
/// it, a restarted server, a check the server made by itself) are not
/// shown at once. The document is sent again, unchanged, a while later
/// (`LanguageService.lateRecheckDelay`) and when the server's work in
/// progress ends; the errors are shown when that check returns the same
/// errors while the server is idle (no indexing or preparing), or after
/// `attemptsCap` checks in any case. Errors from a check of text the user
/// edited show at once, as before (with the typing hold, P-080).
public struct LiveErrorConfirmation: Sendable {
    /// A document whose errors wait.
    struct Waiting: Equatable, Sendable {
        /// The errors' key (`key(_:)`).
        var errors: Int
        /// The document was sent again since these errors came.
        var rechecked = false
        /// How many times it was sent again for them.
        var attempts = 0
    }

    /// After this many checks the errors show even while the server is busy.
    nonisolated(unsafe) public static var attemptsCap = 4

    private(set) var waiting: [String: Waiting] = [:]
    /// Per path, the errors last shown (nil: none).
    private var confirmed: [String: Int] = [:]
    /// Paths whose text changed since their last diagnostics.
    private var edited = Set<String>()

    public init() {}

    /// The key of a diagnostics list's errors (message and line), nil when
    /// it has none.
    public static func key(_ list: [LSPDiagnostic]) -> Int? {
        let errors = list.filter { $0.severity == 1 }
        guard !errors.isEmpty else { return nil }
        var h = Hasher()
        for d in errors { h.combine(d.message); h.combine(d.start.line) }
        return h.finalize()
    }

    /// The document's text was edited (the next diagnostics describe the edit).
    public mutating func noteEdited(_ path: String) { edited.insert(path) }

    /// The document is closed or was read again from disk.
    public mutating func forget(_ path: String) {
        waiting[path] = nil
        confirmed[path] = nil
        edited.remove(path)
    }

    /// Diagnostics arrived for `path`; returns whether its errors show.
    /// `serverBusy`: the server reports work in progress.
    @discardableResult
    public mutating func published(_ path: String, _ list: [LSPDiagnostic], serverBusy: Bool) -> Bool {
        let byEdit = edited.remove(path) != nil
        guard let errors = Self.key(list) else {
            waiting[path] = nil
            confirmed[path] = nil
            return true
        }
        if byEdit || confirmed[path] == errors {
            waiting[path] = nil
            confirmed[path] = errors
            return true
        }
        if let w = waiting[path], w.errors == errors, w.rechecked, !serverBusy || w.attempts >= Self.attemptsCap {
            waiting[path] = nil
            confirmed[path] = errors
            return true
        }
        let attempts = waiting[path].map { $0.errors == errors ? $0.attempts : 0 } ?? 0
        waiting[path] = Waiting(errors: errors, attempts: attempts)
        return false
    }

    /// Whether `path`'s errors wait.
    public func isWaiting(_ path: String) -> Bool { waiting[path] != nil }

    /// The paths to send again now (each is marked as sent).
    public mutating func takeRechecks() -> [String] {
        let paths = waiting.keys.sorted()
        for p in paths {
            waiting[p]?.rechecked = true
            waiting[p]?.attempts += 1
        }
        return paths
    }
}
