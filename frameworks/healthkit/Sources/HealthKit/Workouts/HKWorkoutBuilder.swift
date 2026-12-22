import Foundation

/// Builds a workout step by step (`interface.md` §5.2): begin collection, add samples,
/// events, metadata and activities, end collection, then finish (saves the workout)
/// or discard.
///
/// Ycode's rules where the spec is silent: samples are saved when added (a discarded
/// workout keeps them) and associated with the workout when it is finished; calls out
/// of order, events or activities outside the collection interval, overlapping
/// activities and invalid metadata complete with code 3; the configuration's location
/// and swimming settings seed the metadata (`HKIndoorWorkout`, `HKSwimmingLocationType`,
/// `HKLapLength`); a failed finish leaves the builder ended so it can be retried.
public class HKWorkoutBuilder: NSObject, @unchecked Sendable {
    enum Phase { case created, collecting, ended, finishing, finished, discarded }

    struct State {
        var phase = Phase.created
        var start: Double?
        var end: Double?
        var metadata: [String: MetadataValue] = [:]
        var events: [WorkoutEventRecord] = []
        var activities: [WorkoutActivityRecord] = []
        /// Saved samples, in the order they were added.
        var samples: [ObjectRecord] = []
        var routeBuilder: HKWorkoutRouteBuilder?
    }

    let store: HKHealthStore
    let configurationRecord: WorkoutConfigurationRecord
    let state = Locked(State())
    /// Completions run here, never on the caller's thread.
    let callbackQueue = DispatchQueue(label: "dev.ycode.healthkit.workout-builder")

    public let device: HKDevice?

    public init(healthStore: HKHealthStore, configuration: HKWorkoutConfiguration, device: HKDevice?) {
        hkCheck { () throws(HKRaise) in try configuration.validate() }
        store = healthStore
        configurationRecord = configuration.record
        self.device = device
        super.init()
        state.withLock { $0.metadata = HKWorkoutBuilder.configurationMetadata(configurationRecord) }
    }

    /// Metadata implied by the configuration: indoor/outdoor, swimming location, lap length.
    static func configurationMetadata(_ c: WorkoutConfigurationRecord) -> [String: MetadataValue] {
        var md: [String: MetadataValue] = [:]
        switch HKWorkoutSessionLocationType(rawValue: c.locationType) {
        case .indoor?: md[HKMetadataKeyIndoorWorkout] = .bool(true)
        case .outdoor?: md[HKMetadataKeyIndoorWorkout] = .bool(false)
        default: break
        }
        if c.swimmingLocationType != HKWorkoutSwimmingLocationType.unknown.rawValue {
            md[HKMetadataKeySwimmingLocationType] = .int(Int64(c.swimmingLocationType))
        }
        if let lap = c.lapLength { md[HKMetadataKeyLapLength] = .quantity(value: lap.value, unit: lap.unit) }
        return md
    }

    // MARK: properties

    public var workoutConfiguration: HKWorkoutConfiguration { HKWorkoutConfiguration(record: configurationRecord) }
    public var startDate: Date? { state.current.start.map { Date(t: $0) } }
    public var endDate: Date? { state.current.end.map { Date(t: $0) } }
    public var metadata: [String: Any] { state.current.metadata.mapValues(\.anyValue) }
    public var workoutEvents: [HKWorkoutEvent] { state.current.events.map { HKWorkoutEvent(record: $0) } }
    public var workoutActivities: [HKWorkoutActivity] { state.current.activities.map(HKWorkoutActivity.init(record:)) }

    /// Statistics of the added samples per quantity type, prorated to active time.
    public var allStatistics: [HKQuantityType: HKStatistics] { WorkoutMath.objects(currentStatistics()) }
    public func statistics(for quantityType: HKQuantityType) -> HKStatistics? {
        currentStatistics()[quantityType.identifier].map { HKStatistics(result: $0) }
    }

    func currentStatistics() -> [String: StatisticsResult] {
        let s = state.current
        guard let start = s.start else { return [:] }
        let horizon = s.end ?? max(start, s.samples.map(\.end).max() ?? start)
        return WorkoutMath.statistics(s.samples, active: WorkoutMath.activeIntervals(start: start, end: horizon, events: s.events),
                                      start: start, end: horizon)
    }

    /// Active time from the start date to `date` (or the end date if earlier), paused time excluded.
    public func elapsedTime(at date: Date) -> TimeInterval {
        let s = state.current
        guard let start = s.start else { return 0 }
        let to = min(date.t, s.end ?? date.t)
        guard to > start else { return 0 }
        return WorkoutMath.length(WorkoutMath.activeIntervals(start: start, end: to, events: s.events))
    }

    /// A route builder whose locations are saved with this workout when it is finished
    /// (Ycode's reading); nil for other series types.
    public func seriesBuilder(for seriesType: HKSeriesType) -> HKSeriesBuilder? {
        guard seriesType == HKSeriesType.workoutRoute() else { return nil }
        return state.withLock { s in
            if let r = s.routeBuilder { return r }
            let r = HKWorkoutRouteBuilder(healthStore: store, device: device)
            s.routeBuilder = r
            return r
        }
    }

    // MARK: state checks

    static func phaseError(_ phase: Phase) -> HKError {
        let text: String
        switch phase {
        case .created: text = "Data collection has not begun."
        case .collecting: text = "Data collection has not ended."
        case .ended: text = "Data collection has already ended."
        case .finishing, .finished: text = "The workout has already been finished."
        case .discarded: text = "The workout has been discarded."
        }
        return HKError(.errorInvalidArgument, message: text)
    }

    /// Run `body` on the state when its phase is one of `allowed`.
    func mutate(_ allowed: Set<Phase>, _ body: (inout State) -> HKError?) -> HKError? {
        state.withLock { s in allowed.contains(s.phase) ? body(&s) : HKWorkoutBuilder.phaseError(s.phase) }
    }

    func reply(_ completion: @escaping @Sendable (Bool, (any Error)?) -> Void, _ error: HKError?) {
        callbackQueue.async { completion(error == nil, error) }
    }

    static let adding: Set<Phase> = [.collecting, .ended]

    // MARK: collection

    public func beginCollection(withStart startDate: Date, completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        let e = mutate([.created]) { s in
            s.start = startDate.t
            s.phase = .collecting
            return nil
        }
        if e == nil { didBeginCollection() }
        reply(completion, e)
    }

    public func endCollection(withEnd endDate: Date, completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        let e = mutate([.collecting]) { s in
            guard let start = s.start, endDate.t >= start else {
                return HKError(.errorInvalidArgument, message: "The end date precedes the start date.")
            }
            if let late = s.events.first(where: { $0.end > endDate.t }) {
                return HKError(.errorInvalidArgument, message: "An event ends after the end date (\(Date(t: late.end))).")
            }
            s.end = endDate.t
            s.phase = .ended
            return nil
        }
        if e == nil { didEndCollection() }
        reply(completion, e)
    }

    /// Save samples now and associate them with the workout when it is finished.
    public func add(_ samples: [HKSample], completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        if let e = mutate(Self.adding, { _ in nil }) { return reply(completion, e) }
        if samples.contains(where: { $0 is HKWorkout }) {
            return reply(completion, HKError(.errorInvalidArgument, message: "A workout cannot be added to a workout builder."))
        }
        let records = samples.map(\.record)
        save(records, client: store.ycodeClient, checkShare: true) { [self] e in reply(completion, e) }
    }

    /// Save records as `client` and keep them for statistics and the association.
    func save(_ records: [ObjectRecord], client: YcodeHealthClient, checkShare: Bool,
              completion: @escaping @Sendable (HKError?) -> Void) {
        store.daemon.queue.async { [self, daemon = store.daemon] in
            let e = daemon.save(records, client: client, checkShare: checkShare)
            if e == nil {
                let stamped = records.map { r -> ObjectRecord in
                    var x = r
                    x.revision = client.revisionRecord
                    return x
                }
                let accepted = state.withLock { s -> Bool in
                    guard Self.adding.contains(s.phase) || s.phase == .finishing else { return false }
                    let known = Set(s.samples.map(\.uuid))
                    s.samples += stamped.filter { !known.contains($0.uuid) }
                    return true
                }
                if accepted { didAddSamples(Set(records.compactMap { TypeRegistry.sampleType($0.type) })) }
            }
            completion(e)
        }
    }

    public func addWorkoutEvents(_ workoutEvents: [HKWorkoutEvent], completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        let e = addEvents(workoutEvents.map(\.record))
        reply(completion, e)
    }

    func addEvents(_ events: [WorkoutEventRecord]) -> HKError? {
        let e = mutate(Self.adding) { s in
            let start = s.start ?? 0, end = s.end ?? .infinity
            if let bad = events.first(where: { $0.start < start || $0.end > end }) {
                return HKError(.errorInvalidArgument, message:
                    "A workout event (\(Date(t: bad.start))) lies outside the collection interval.")
            }
            s.events = (s.events + events).sorted { $0.start < $1.start }
            return nil
        }
        if e == nil, !events.isEmpty { didAddEvents() }
        return e
    }

    public func addMetadata(_ metadata: [String: Any], completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        reply(completion, addMetadata(SeriesBuffer.validate(metadata)))
    }

    func addMetadata(_ validated: Result<[String: MetadataValue], HKError>) -> HKError? {
        switch validated {
        case .failure(let e): return e
        case .success(let md): return mutate(Self.adding) { s in s.metadata.merge(md) { $1 }; return nil }
        }
    }

    // MARK: activities

    static func overlaps(_ a: WorkoutActivityRecord, _ b: WorkoutActivityRecord) -> Bool {
        a.start < (b.end ?? .infinity) && b.start < (a.end ?? .infinity)
    }

    public func addWorkoutActivity(_ workoutActivity: HKWorkoutActivity, completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        reply(completion, addActivity(workoutActivity.record))
    }

    func addActivity(_ a: WorkoutActivityRecord) -> HKError? {
        mutate(Self.adding) { s in
            if s.activities.contains(where: { $0.uuid == a.uuid }) {
                return HKError(.errorInvalidArgument, message: "The activity has already been added.")
            }
            if let e = HKWorkoutBuilder.checkInterval(a, in: s) { return e }
            s.activities.append(a)
            s.activities.sort { $0.start < $1.start }
            return nil
        }
    }

    /// An activity must lie in the collection interval and not overlap another one.
    static func checkInterval(_ a: WorkoutActivityRecord, in s: State) -> HKError? {
        if a.start < (s.start ?? 0) || (a.end ?? .infinity) > (s.end ?? .infinity) {
            return HKError(.errorInvalidArgument, message: "The activity lies outside the collection interval.")
        }
        if s.activities.contains(where: { $0.uuid != a.uuid && overlaps($0, a) }) {
            return HKError(.errorInvalidArgument, message: "The activity overlaps another activity.")
        }
        return nil
    }

    public func updateActivity(uuid UUID: UUID, end endDate: Date, completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        reply(completion, updateActivity(UUID) { a in
            guard endDate.t >= a.start else { return HKError(.errorInvalidArgument, message: "The end date precedes the activity's start.") }
            a.end = endDate.t
            return nil
        })
    }

    public func updateActivity(uuid UUID: UUID, adding metadata: [String: Any],
                               completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        let md = SeriesBuffer.validate(metadata)
        reply(completion, updateActivity(UUID) { a in
            switch md {
            case .failure(let e): return e
            case .success(let m):
                a.metadata = (a.metadata ?? [:]).merging(m) { $1 }
                return nil
            }
        })
    }

    func updateActivity(_ id: UUID, _ change: (inout WorkoutActivityRecord) -> HKError?) -> HKError? {
        mutate(Self.adding) { s in
            guard let i = s.activities.firstIndex(where: { $0.uuid == id }) else {
                return HKError(.errorInvalidArgument, message: "No activity with UUID \(id).")
            }
            var a = s.activities[i]
            if let e = change(&a) { return e }
            if let e = HKWorkoutBuilder.checkInterval(a, in: s) { return e }
            s.activities[i] = a
            return nil
        }
    }

    // MARK: finishing

    /// Save the workout (one change set) and associate the added samples with it.
    public func finishWorkout(completion: @escaping @Sendable (HKWorkout?, (any Error)?) -> Void) {
        finish { r in
            switch r {
            case .success(let w): completion(w, nil)
            case .failure(let e): completion(nil, e)
            }
        }
    }

    func finish(_ completion: @escaping @Sendable (Result<HKWorkout, HKError>) -> Void) {
        if let e = mutate([.ended], { s in
            s.phase = .finishing
            return nil
        }) {
            return callbackQueue.async { completion(.failure(e)) }
        }
        let client = store.ycodeClient
        // On the engine's queue, after samples whose saves are already queued.
        store.daemon.queue.async { [self, daemon = store.daemon] in
            let taken = state.current
            let record: ObjectRecord
            switch makeRecord(taken) {
            case .failure(let e):
                state.withLock { $0.phase = .ended }
                return callbackQueue.async { completion(.failure(e)) }
            case .success(let r): record = r
            }
            let links = taken.samples.map { YcodeHealthDaemon.WorkoutLink(child: $0.uuid, workout: record.uuid) }
            let route = taken.routeBuilder
            if let e = daemon.save([record], client: client, links: links) {
                state.withLock { $0.phase = .ended }
                return callbackQueue.async { completion(.failure(e)) }
            }
            state.withLock { $0.phase = .finished }
            var saved = record
            saved.revision = client.revisionRecord
            let workout = HKWorkout(record: saved)
            didFinish()
            guard let route, route.hasPendingData else { return callbackQueue.async { completion(.success(workout)) } }
            route.finish(workout: workout.uuid, extra: .success([:])) { [self] _ in
                callbackQueue.async { completion(.success(workout)) }
            }
        }
    }

    /// The workout record: duration is the active time; activities (one spanning the
    /// workout when none were added) carry their events, active time and statistics.
    func makeRecord(_ s: State) -> Result<ObjectRecord, HKError> {
        guard let start = s.start, let end = s.end else { return .failure(HKWorkoutBuilder.phaseError(.collecting)) }
        let active = WorkoutMath.activeIntervals(start: start, end: end, events: s.events)
        let stats = WorkoutMath.statistics(s.samples, active: active, start: start, end: end)
        var activities: [WorkoutActivityRecord] = []
        if s.activities.isEmpty {
            activities = [WorkoutActivityRecord(uuid: implicitActivityID(), configuration: configurationRecord, start: start, end: end,
                                                metadata: nil, duration: WorkoutMath.length(active), events: s.events,
                                                statistics: stats)]
        } else {
            for var a in s.activities {
                let aEnd = a.end ?? end
                let mine = WorkoutMath.clip(active, a.start, aEnd)
                a.end = aEnd
                a.duration = WorkoutMath.length(mine)
                a.events = s.events.filter { a.start <= $0.start && $0.start <= aEnd }
                a.statistics = WorkoutMath.statistics(s.samples, active: mine, start: a.start, end: aEnd)
                activities.append(a)
            }
        }
        do throws(HKRaise) {
            try Validation.interval(HKObjectType.workoutType(), start: Date(t: start), end: Date(t: end))
        } catch {
            return .failure(HKError(.errorInvalidArgument, message: error.reason))
        }
        var r = ObjectRecord(uuid: UUID(), kind: .workout, type: HKWorkoutTypeIdentifier, start: start, end: end,
                             revision: nil, device: device?.record, metadata: s.metadata.isEmpty ? nil : s.metadata)
        r.workout = WorkoutRecord(activityType: configurationRecord.activityType, duration: WorkoutMath.length(active),
                                  events: s.events, activities: activities, statistics: stats)
        return .success(r)
    }

    /// Stop collecting; nothing more is saved (samples already added stay saved).
    public func discardWorkout() {
        let route = state.withLock { s -> HKWorkoutRouteBuilder? in
            guard [.created, .collecting, .ended].contains(s.phase) else { return nil }
            s.phase = .discarded
            return s.routeBuilder
        }
        route?.discard()
        didFinish()
    }

    // MARK: hooks for the live builder

    func didBeginCollection() {}
    func didEndCollection() {}
    func didAddSamples(_ types: Set<HKSampleType>) {}
    func didAddEvents() {}
    func didFinish() {}
    /// The UUID of the activity that spans a workout with no activities added.
    func implicitActivityID() -> UUID { UUID() }
}

// MARK: - Swift concurrency variants

extension HKWorkoutBuilder {
    private func await_(_ body: (@escaping @Sendable (Bool, (any Error)?) -> Void) -> Void) async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, any Error>) in
            body { _, e in if let e { k.resume(throwing: e) } else { k.resume() } }
        }
    }

    public func beginCollection(at startDate: Date) async throws {
        try await await_ { beginCollection(withStart: startDate, completion: $0) }
    }
    public func addSamples(_ samples: [HKSample]) async throws {
        try await await_ { add(samples, completion: $0) }
    }
    public func addWorkoutEvents(_ workoutEvents: [HKWorkoutEvent]) async throws {
        try await await_ { addWorkoutEvents(workoutEvents, completion: $0) }
    }
    public func addMetadata(_ metadata: [String: Any]) async throws {
        if let e = addMetadata(SeriesBuffer.validate(metadata)) { throw e }
    }
    public func addWorkoutActivity(_ workoutActivity: HKWorkoutActivity) async throws {
        try await await_ { addWorkoutActivity(workoutActivity, completion: $0) }
    }
    public func updateActivity(uuid UUID: UUID, end endDate: Date) async throws {
        try await await_ { updateActivity(uuid: UUID, end: endDate, completion: $0) }
    }
    public func updateActivity(uuid UUID: UUID, adding metadata: [String: Any]) async throws {
        let md = SeriesBuffer.validate(metadata)
        try await await_ { done in
            reply(done, updateActivity(UUID) { a in
                switch md {
                case .failure(let e): return e
                case .success(let m):
                    a.metadata = (a.metadata ?? [:]).merging(m) { $1 }
                    return nil
                }
            })
        }
    }
    public func endCollection(at endDate: Date) async throws {
        try await await_ { endCollection(withEnd: endDate, completion: $0) }
    }
    public func finishWorkout() async throws -> HKWorkout? {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<HKWorkout?, any Error>) in
            finish { r in k.resume(with: r.map { Optional($0) }) }
        }
    }
}
