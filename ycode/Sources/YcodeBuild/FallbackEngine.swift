import Foundation

/// Uses `primary` for requests it supports and `fallback` for the rest, so
/// choosing swift-build never makes a project unbuildable. See
/// `specs/ide/settings.md`.
public struct FallbackEngine: BuildEngine {
    public let primary: BuildEngine
    public let fallback: BuildEngine
    public let supports: @Sendable (BuildRequest) -> Bool

    public init(primary: BuildEngine, fallback: BuildEngine, supports: @escaping @Sendable (BuildRequest) -> Bool) {
        self.primary = primary
        self.fallback = fallback
        self.supports = supports
    }

    public var name: String { primary.name }

    public func engine(for request: BuildRequest) -> BuildEngine { supports(request) ? primary : fallback }

    /// Returns at once: the support check (which parses the project) and
    /// the chosen engine's start run off the caller's thread, so the IDE's
    /// main thread is free to show the build (P-209).
    public func start(_ request: BuildRequest) -> BuildOperation {
        let (events, continuation) = AsyncStream<BuildEvent>.makeStream()
        let cancel = DeferredCancel()
        let primary = primary, fallback = fallback, supports = supports
        Task.detached {
            let op = (supports(request) ? primary : fallback).start(request)
            cancel.attach(op.cancel)
            for await e in op.events { continuation.yield(e) }
            continuation.finish()
        }
        return BuildOperation(events: events, cancel: { cancel.fire() })
    }

    public func executablePath(for request: BuildRequest) -> String? { engine(for: request).executablePath(for: request) }
}

/// A cancel that may come before the operation it cancels exists.
final class DeferredCancel: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (@Sendable () -> Void)?
    private var fired = false

    func attach(_ a: @escaping @Sendable () -> Void) {
        lock.lock()
        let now = fired
        if !now { action = a }
        lock.unlock()
        if now { a() }
    }

    func fire() {
        lock.lock()
        fired = true
        let a = action
        action = nil
        lock.unlock()
        a?()
    }
}
