import Foundation

// Live workout sessions on iPhone (`interface.md` §5.4): the session state machine,
// its delegate, and store-level recovery. The live builder and the synthetic data
// source are in `HKLiveWorkoutBuilder.swift`.
//
// Ycode's design where the spec is silent:
// - The `state` property changes when the call is made; delegate callbacks follow on
//   the session's private serial queue.
// - Calls that do not apply to the current state (pause when not running, …) are
//   ignored: no change, no callback.
// - `stopActivity(with:)` moves to stopped at once, but the delegate hears of it only
//   after a short delay; an `end()` in that time is reported as one change from the
//   state before the stop to ended. That matches the observed run (stop then end
//   showed 2 → 3, no 6 in between).
// - One active session per app: preparing or starting a session ends the app's
//   previous active session, which fails with code 8 first.
// - "Now" is the engine's clock (`YcodeHealthDaemon.clock`), so tests can drive time.

/// Receives a session's state changes, events and activity changes.
public protocol HKWorkoutSessionDelegate: NSObjectProtocol {
    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date)
    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error)
    func workoutSession(_ workoutSession: HKWorkoutSession, didGenerate event: HKWorkoutEvent)
    func workoutSession(_ workoutSession: HKWorkoutSession, didBeginActivityWith workoutConfiguration: HKWorkoutConfiguration,
                        date: Date)
    func workoutSession(_ workoutSession: HKWorkoutSession, didEndActivityWith workoutConfiguration: HKWorkoutConfiguration,
                        date: Date)
    func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data])
    func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: (any Error)?)
}

/// The optional members do nothing by default.
extension HKWorkoutSessionDelegate {
    public func workoutSession(_ workoutSession: HKWorkoutSession, didGenerate event: HKWorkoutEvent) {}
    public func workoutSession(_ workoutSession: HKWorkoutSession, didBeginActivityWith workoutConfiguration: HKWorkoutConfiguration,
                               date: Date) {}
    public func workoutSession(_ workoutSession: HKWorkoutSession, didEndActivityWith workoutConfiguration: HKWorkoutConfiguration,
                               date: Date) {}
    public func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {}
    public func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: (any Error)?) {}
}

/// A weak reference that can sit in a lock.
struct WeakRef<T>: @unchecked Sendable {
    private weak var object: AnyObject?
    init(_ value: T?) { object = value as AnyObject? }
    var value: T? { object as? T }
}

/// A workout tracked live on this device (`interface.md` §5.4).
public final class HKWorkoutSession: NSObject, @unchecked Sendable {
    struct State {
        var state = HKWorkoutSessionState.notStarted
        var start: Double?
        var end: Double?
        var stop: Double?
        /// Pause and resume events the session generated.
        var events: [WorkoutEventRecord] = []
        var main: WorkoutActivityRecord
        var sub: WorkoutActivityRecord?
        var builder: HKLiveWorkoutBuilder?
        /// A stop not yet reported to the delegate (`token` tells reports apart).
        var pendingStop: (from: HKWorkoutSessionState, date: Double, token: Int)?
        var token = 0
    }

    let store: HKHealthStore
    let configurationRecord: WorkoutConfigurationRecord
    let state_: Locked<State>
    private let delegateRef = Locked(WeakRef<any HKWorkoutSessionDelegate>(nil))
    /// Delegate callbacks run here, never on the caller's thread.
    let delegateQueue = DispatchQueue(label: "dev.ycode.healthkit.workout-session")
    /// How long a stop waits for `end()` before it is reported on its own.
    var stopReportDelay: TimeInterval = 1

    public init(healthStore: HKHealthStore, configuration workoutConfiguration: HKWorkoutConfiguration) throws {
        do throws(HKRaise) {
            try workoutConfiguration.validate()
        } catch {
            throw HKError(.errorInvalidArgument, message: error.reason)
        }
        store = healthStore
        configurationRecord = workoutConfiguration.record
        let now = healthStore.daemon.clock().t
        state_ = Locked(State(main: WorkoutActivityRecord(uuid: UUID(), configuration: workoutConfiguration.record,
                                                          start: now, end: nil, metadata: nil)))
        super.init()
    }

    // MARK: properties

    public weak var delegate: (any HKWorkoutSessionDelegate)? {
        get { delegateRef.current.value }
        set { delegateRef.withLock { $0 = WeakRef(newValue) } }
    }
    public var workoutConfiguration: HKWorkoutConfiguration { HKWorkoutConfiguration(record: configurationRecord) }
    public var state: HKWorkoutSessionState { state_.current.state }
    /// Sessions on this device are primary (mirroring to a companion is not supported).
    public var type: HKWorkoutSessionType { .primary }
    public var startDate: Date? { state_.current.start.map { Date(t: $0) } }
    public var endDate: Date? { state_.current.end.map { Date(t: $0) } }
    /// The activity in progress: one begun with `beginNewActivity`, else the session's own.
    public var currentActivity: HKWorkoutActivity {
        let s = state_.current
        return HKWorkoutActivity(record: s.sub ?? s.main)
    }
    @available(*, deprecated, message: "Use workoutConfiguration")
    public var activityType: HKWorkoutActivityType { workoutConfiguration.activityType }
    @available(*, deprecated, message: "Use workoutConfiguration")
    public var locationType: HKWorkoutSessionLocationType { workoutConfiguration.locationType }

    var now: Double { store.daemon.clock().t }
    var events: [WorkoutEventRecord] { state_.current.events }
    var stopDate: Double? { state_.current.stop }

    /// The live builder bound to this session (the same object on every call).
    public func associatedWorkoutBuilder() -> HKLiveWorkoutBuilder {
        if let b = state_.current.builder { return b }
        let b = HKLiveWorkoutBuilder(healthStore: store, configuration: workoutConfiguration, device: .local())
        b.attach(self)
        return state_.withLock { s in
            if let existing = s.builder { return existing }
            s.builder = b
            return b
        }
    }

    // MARK: transitions

    /// Apply a transition if the current state allows it; returns the previous state.
    private func transition(from allowed: Set<HKWorkoutSessionState>, to new: HKWorkoutSessionState,
                            _ update: (inout State, HKWorkoutSessionState) -> Void = { _, _ in }) -> HKWorkoutSessionState? {
        state_.withLock { s in
            guard allowed.contains(s.state) else { return nil }
            let old = s.state
            s.state = new
            update(&s, old)
            return old
        }
    }

    private func notify(_ body: @escaping @Sendable (any HKWorkoutSessionDelegate) -> Void) {
        delegateQueue.async { [self] in
            if let d = delegate { body(d) }
        }
    }

    private func reportChange(_ to: HKWorkoutSessionState, from: HKWorkoutSessionState, at date: Double) {
        notify { [self] d in d.workoutSession(self, didChangeTo: to, from: from, date: Date(t: date)) }
    }

    /// Get ready (sensors warm up): not started → prepared.
    public func prepare() {
        guard let old = transition(from: [.notStarted], to: .prepared) else { return }
        becomeActive()
        reportChange(.prepared, from: old, at: now)
    }

    /// Start: not started or prepared → running, at `date` (default now).
    public func startActivity(with date: Date?) {
        let t = date?.t ?? now
        guard let old = transition(from: [.notStarted, .prepared], to: .running, { s, _ in
            s.start = t
            s.main.start = t
        }) else { return }
        becomeActive()
        state_.current.builder?.sessionStarted(at: t)
        reportChange(.running, from: old, at: t)
    }

    /// running → paused, with a pause event.
    public func pause() {
        let t = now
        state_.current.builder?.flush(until: t)
        let event = WorkoutEventRecord(type: HKWorkoutEventType.pause.rawValue, start: t, end: t)
        guard let old = transition(from: [.running], to: .paused, { s, _ in s.events.append(event) }) else { return }
        generated(event, old: old, new: .paused)
    }

    /// paused → running, with a resume event.
    public func resume() {
        let t = now
        let event = WorkoutEventRecord(type: HKWorkoutEventType.resume.rawValue, start: t, end: t)
        guard let old = transition(from: [.paused], to: .running, { s, _ in s.events.append(event) }) else { return }
        generated(event, old: old, new: .running)
    }

    private func generated(_ event: WorkoutEventRecord, old: HKWorkoutSessionState, new: HKWorkoutSessionState) {
        state_.current.builder?.sessionGenerated(event)
        reportChange(new, from: old, at: event.start)
        notify { [self] d in d.workoutSession(self, didGenerate: HKWorkoutEvent(record: event)) }
    }

    /// Stop collecting at `date` (default now): running or paused → stopped.
    public func stopActivity(with date: Date?) {
        let t = date?.t ?? now
        state_.current.builder?.flush(until: t)
        var next = 0
        guard transition(from: [.running, .paused], to: .stopped, { s, old in
            s.stop = t
            s.token += 1
            next = s.token
            s.pendingStop = (old, t, next)
        }) != nil else { return }
        let token = next
        delegateQueue.asyncAfter(deadline: .now() + stopReportDelay) { [self] in
            let report = state_.withLock { s -> (HKWorkoutSessionState, Double)? in
                guard let p = s.pendingStop, p.token == token else { return nil }
                s.pendingStop = nil
                return (p.from, p.date)
            }
            if let (from, date) = report, let d = delegate {
                d.workoutSession(self, didChangeTo: .stopped, from: from, date: Date(t: date))
            }
        }
    }

    /// End the session: any state but ended → ended (at the stop date if stopped).
    public func end() {
        let t = state_.current.stop ?? now
        state_.current.builder?.flush(until: t)
        var reportedFrom = HKWorkoutSessionState.notStarted
        guard transition(from: [.notStarted, .prepared, .running, .paused, .stopped], to: .ended, { s, old in
            reportedFrom = s.pendingStop?.from ?? old
            s.pendingStop = nil
            s.end = t
            s.main.end = t
            if s.sub != nil, s.sub?.end == nil { s.sub?.end = t }
        }) != nil else { return }
        resignActive()
        state_.current.builder?.sessionEnded()
        reportChange(.ended, from: reportedFrom, at: t)
    }

    /// Fail with `error` and end (another session started).
    func fail(_ error: HKError) {
        notify { [self] d in d.workoutSession(self, didFailWithError: error) }
        end()
    }

    // MARK: activities

    /// Begin a sub-activity at `date` (ending the one in progress first).
    public func beginNewActivity(configuration workoutConfiguration: HKWorkoutConfiguration, date: Date,
                                 metadata: [String: Any]?) {
        let md = hkCheck { () throws(HKRaise) in
            try workoutConfiguration.validate()
            return try Validation.metadata(metadata)
        }
        guard [.running, .paused].contains(state) else { return }
        endCurrentActivity(on: date)
        let a = WorkoutActivityRecord(uuid: UUID(), configuration: workoutConfiguration.record, start: date.t, end: nil,
                                      metadata: md)
        state_.withLock { $0.sub = a }
        state_.current.builder?.sessionBegan(a)
        let c = HKWorkoutConfiguration(record: a.configuration)
        notify { [self] d in d.workoutSession(self, didBeginActivityWith: c, date: date) }
    }

    /// End the sub-activity in progress at `date`.
    public func endCurrentActivity(on date: Date) {
        guard let a = state_.withLock({ s -> WorkoutActivityRecord? in
            guard var sub = s.sub else { return nil }
            sub.end = date.t
            s.sub = nil
            return sub
        }) else { return }
        state_.current.builder?.sessionEnded(a)
        let c = HKWorkoutConfiguration(record: a.configuration)
        notify { [self] d in d.workoutSession(self, didEndActivityWith: c, date: date) }
    }

    // MARK: the app's active session

    private func becomeActive() {
        let client = store.ycodeClient.bundleIdentifier
        let previous = store.daemon.workoutSessions.withLock { m -> HKWorkoutSession? in
            let p = m[client]
            m[client] = self
            return p === self ? nil : p
        }
        previous?.fail(HKError(.errorAnotherWorkoutSessionStarted, message: "Another workout session has started."))
    }

    private func resignActive() {
        let client = store.ycodeClient.bundleIdentifier
        store.daemon.workoutSessions.withLock { m in if m[client] === self { m[client] = nil } }
    }
}

// MARK: - Recovery

extension HKHealthStore {
    /// The app's session that is prepared, running, paused or stopped; nil when none is.
    /// Sessions live in the engine's memory (no recovery across a process restart yet).
    public func recoverActiveWorkoutSession(completion: @escaping @Sendable (HKWorkoutSession?, (any Error)?) -> Void) {
        let client = ycodeClient.bundleIdentifier
        let s = daemon.workoutSessions.withLock { $0[client] }
        callbackQueue.async { completion(s, nil) }
    }

    public func recoverActiveWorkoutSession() async throws -> HKWorkoutSession? {
        let client = ycodeClient.bundleIdentifier
        return daemon.workoutSessions.withLock { $0[client] }
    }
}
