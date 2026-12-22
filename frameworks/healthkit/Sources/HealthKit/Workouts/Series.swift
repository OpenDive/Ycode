import Foundation
// Routes take and return `CLLocation` values; existing code that says only
// `import HealthKit` sees them, as through the SDK's umbrella headers.
@_exported import CoreLocation

// Series samples and their builders (`interface.md` §5.3): workout routes,
// heartbeat series and quantity series. A builder keeps its points on the client
// and sends them with the finished sample in one change set; the engine stores
// them in `series_points` (`design.md` §4).

// MARK: - Series samples

/// A sample whose data is a series of points read with its own query.
public class HKSeriesSample: HKSample, @unchecked Sendable {
    public override class var supportsSecureCoding: Bool { true }
    /// Number of points in the series.
    public var count: Int { record.count }
}

/// The locations of a workout, associated with it (`HKSeriesType.workoutRoute()`).
public final class HKWorkoutRoute: HKSeriesSample, @unchecked Sendable {
    public override class var supportsSecureCoding: Bool { true }
}

/// Heartbeat times relative to the sample's start (`HKSeriesType.heartbeat()`).
public final class HKHeartbeatSeriesSample: HKSeriesSample, @unchecked Sendable {
    public override class var supportsSecureCoding: Bool { true }
}

// MARK: - Shared builder state

/// The points and metadata a builder collects, and whether it is still open.
/// Ycode's rules: a finished or discarded builder rejects every call (code 3); a
/// failed finish leaves it open so the app can try again.
final class SeriesBuffer: @unchecked Sendable {
    enum Phase { case open, finishing, finished, discarded }
    struct State {
        var phase = Phase.open
        var points: [SeriesPoint] = []
        var metadata: [String: MetadataValue] = [:]
    }
    let state = Locked(State())
    /// Builder completions run here, never on the caller's thread.
    let callbackQueue = DispatchQueue(label: "dev.ycode.healthkit.series-builder")

    static func closedError(_ phase: Phase) -> HKError {
        HKError(.errorInvalidArgument, message: phase == .discarded
            ? "The series builder has been discarded." : "The series builder has already been finished.")
    }

    /// Run `body` on the open state; the error of a closed builder otherwise.
    func ifOpen(_ body: (inout State) -> HKError?) -> HKError? {
        state.withLock { s in s.phase == .open ? body(&s) : SeriesBuffer.closedError(s.phase) }
    }

    func append(_ points: [SeriesPoint]) -> HKError? {
        ifOpen { $0.points += points; return nil }
    }

    /// Validate and merge app metadata (invalid values answer code 3).
    func addMetadata(_ metadata: [String: Any]?) -> HKError? {
        switch SeriesBuffer.validate(metadata) {
        case .failure(let e): return e
        case .success(let md): return ifOpen { $0.metadata.merge(md) { $1 }; return nil }
        }
    }

    static func validate(_ metadata: [String: Any]?) -> Result<[String: MetadataValue], HKError> {
        do throws(HKRaise) {
            return .success(try Validation.metadata(metadata) ?? [:])
        } catch {
            return .failure(HKError(.errorInvalidArgument, message: error.reason))
        }
    }

    /// Take the content for finishing; the builder stays closed to other calls meanwhile.
    func beginFinish() -> Result<State, HKError> {
        state.withLock { s in
            guard s.phase == .open else { return .failure(SeriesBuffer.closedError(s.phase)) }
            s.phase = .finishing
            return .success(s)
        }
    }

    func endFinish(success: Bool) {
        state.withLock { $0.phase = success ? .finished : .open }
    }

    func discard() {
        state.withLock { s in
            guard s.phase == .open else { return }
            s.phase = .discarded
            s.points = []
        }
    }

    func reply(_ completion: @escaping @Sendable (Bool, (any Error)?) -> Void, _ error: HKError?) {
        callbackQueue.async { completion(error == nil, error) }
    }

    /// A series sample record with checked dates (limits of the type answer code 3).
    static func record(kind: RecordKind, type: HKSampleType, start: Double, end: Double, device: HKDevice?,
                       metadata: [String: MetadataValue], count: Int) -> Result<ObjectRecord, HKError> {
        do throws(HKRaise) {
            try Validation.interval(type, start: Date(t: start), end: Date(t: end))
        } catch {
            return .failure(HKError(.errorInvalidArgument, message: error.reason))
        }
        var r = ObjectRecord(uuid: UUID(), kind: kind, type: type.identifier, start: start, end: end, revision: nil,
                             device: device?.record, metadata: metadata.isEmpty ? nil : metadata)
        r.count = count
        return .success(r)
    }
}

/// Base of the route and heartbeat builders.
public class HKSeriesBuilder: NSObject, @unchecked Sendable {
    let store: HKHealthStore
    let buffer = SeriesBuffer()

    init(store: HKHealthStore) {
        self.store = store
        super.init()
    }

    /// Abandon the series: nothing is saved and later calls fail.
    public func discard() { buffer.discard() }

    /// Save a finished series sample with its points (and its workout association).
    func save(_ record: ObjectRecord, points: [SeriesPoint], workout: UUID?,
              completion: @escaping @Sendable (Result<ObjectRecord, HKError>) -> Void) {
        let client = store.ycodeClient, buffer = self.buffer
        let links = workout.map { [YcodeHealthDaemon.WorkoutLink(child: record.uuid, workout: $0, kind: Schema.workoutRoute)] } ?? []
        store.daemon.queue.async { [daemon = store.daemon] in
            let e = daemon.save([record], client: client, points: [record.uuid: points], links: links)
            buffer.endFinish(success: e == nil)
            let saved = { () -> ObjectRecord in
                var r = record
                r.revision = client.revisionRecord
                r.workoutParent = workout
                return r
            }()
            buffer.callbackQueue.async { completion(e.map { .failure($0) } ?? .success(saved)) }
        }
    }
}

// MARK: - Workout routes

extension LocationRecord {
    init(_ l: CLLocation) {
        self.init(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude, altitude: l.altitude,
                  horizontalAccuracy: l.horizontalAccuracy, verticalAccuracy: l.verticalAccuracy, course: l.course,
                  courseAccuracy: l.courseAccuracy, speed: l.speed, speedAccuracy: l.speedAccuracy,
                  timestamp: l.timestamp.t)
    }

    var location: CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), altitude: altitude,
                   horizontalAccuracy: horizontalAccuracy, verticalAccuracy: verticalAccuracy, course: course,
                   courseAccuracy: courseAccuracy, speed: speed, speedAccuracy: speedAccuracy, timestamp: Date(t: timestamp))
    }
}

/// Collects the locations of a workout and saves them as an `HKWorkoutRoute`
/// associated with the workout (`interface.md` §5.3).
public final class HKWorkoutRouteBuilder: HKSeriesBuilder, @unchecked Sendable {
    let device: HKDevice?

    public init(healthStore: HKHealthStore, device: HKDevice?) {
        self.device = device
        super.init(store: healthStore)
    }

    /// Add locations (any order; the route keeps them in time order).
    public func insertRouteData(_ routeData: [CLLocation], completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        let points = routeData.map { SeriesPoint.location(LocationRecord($0)) }
        buffer.reply(completion, buffer.append(points))
    }

    public func addMetadata(_ metadata: [String: Any], completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        buffer.reply(completion, buffer.addMetadata(metadata))
    }

    /// Save the route for a saved workout. `metadata` is merged over the builder's.
    /// A route needs at least one location (Ycode's rule; code 3 otherwise).
    public func finishRoute(with workout: HKWorkout, metadata: [String: Any]?,
                            completion: @escaping @Sendable (HKWorkoutRoute?, (any Error)?) -> Void) {
        let extra = SeriesBuffer.validate(metadata)
        finish(workout: workout.uuid, extra: extra) { r in
            switch r {
            case .success(let rec): completion(HKWorkoutRoute(record: rec), nil)
            case .failure(let e): completion(nil, e)
            }
        }
    }

    func finish(workout: UUID, extra: Result<[String: MetadataValue], HKError>,
                completion: @escaping @Sendable (Result<ObjectRecord, HKError>) -> Void) {
        let fail = { (e: HKError) in self.buffer.callbackQueue.async { completion(.failure(e)) } }
        if case .failure(let e) = extra { return fail(e) }
        let taken: SeriesBuffer.State
        switch buffer.beginFinish() {
        case .failure(let e): return fail(e)
        case .success(let s): taken = s
        }
        let points = taken.points.sorted { $0.time < $1.time }
        guard let first = points.first, let last = points.last else {
            buffer.endFinish(success: false)
            return fail(HKError(.errorInvalidArgument, message: "A workout route needs at least one location."))
        }
        let md = taken.metadata.merging((try? extra.get()) ?? [:]) { $1 }
        switch SeriesBuffer.record(kind: .series, type: HKSeriesType.workoutRoute(), start: first.time, end: last.time,
                                   device: device, metadata: md, count: points.count) {
        case .failure(let e):
            buffer.endFinish(success: false)
            fail(e)
        case .success(let rec):
            save(rec, points: points, workout: workout, completion: completion)
        }
    }

    /// True when locations were inserted and the builder is still open.
    var hasPendingData: Bool { buffer.state.withLock { $0.phase == .open && !$0.points.isEmpty } }
}

extension HKWorkoutRouteBuilder {
    public func insertRouteData(_ routeData: [CLLocation]) async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, any Error>) in
            insertRouteData(routeData) { _, e in if let e { k.resume(throwing: e) } else { k.resume() } }
        }
    }
    public func addMetadata(_ metadata: [String: Any]) async throws {
        let e = buffer.addMetadata(metadata)
        if let e { throw e }
    }
    public func finishRoute(with workout: HKWorkout, metadata: [String: Any]?) async throws -> HKWorkoutRoute {
        let extra = SeriesBuffer.validate(metadata)
        return try await withCheckedThrowingContinuation { (k: CheckedContinuation<HKWorkoutRoute, any Error>) in
            finish(workout: workout.uuid, extra: extra) { r in k.resume(with: r.map { HKWorkoutRoute(record: $0) }) }
        }
    }
}

// MARK: - Heartbeat series

/// Collects heartbeat times and saves them as an `HKHeartbeatSeriesSample`.
public final class HKHeartbeatSeriesBuilder: HKSeriesBuilder, @unchecked Sendable {
    /// Most heartbeats one series takes (Ycode's limit; the spec does not give one).
    public class var maximumCount: Int { 1000 }

    let device: HKDevice?
    let startDate: Date

    public init(healthStore: HKHealthStore, device: HKDevice?, start startDate: Date) {
        self.device = device
        self.startDate = startDate
        super.init(store: healthStore)
    }

    /// Add a heartbeat `timeIntervalSinceStart` seconds after the series start (≥ 0);
    /// `precededByGap` marks missing beats before it.
    public func addHeartbeatWithTimeInterval(sinceSeriesStartDate timeIntervalSinceStart: TimeInterval,
                                             precededByGap: Bool,
                                             completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        buffer.reply(completion, add(timeIntervalSinceStart, precededByGap))
    }

    func add(_ offset: TimeInterval, _ gap: Bool) -> HKError? {
        guard offset >= 0, offset.isFinite else {
            return HKError(.errorInvalidArgument, message: "A heartbeat cannot precede the series start.")
        }
        let limit = Self.maximumCount
        return buffer.ifOpen { s in
            guard s.points.count < limit else {
                return HKError(.errorInvalidArgument, message: "A heartbeat series holds at most \(limit) heartbeats.")
            }
            s.points.append(.heartbeat(offset: offset, precededByGap: gap))
            return nil
        }
    }

    public func addMetadata(_ metadata: [String: Any], completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        buffer.reply(completion, buffer.addMetadata(metadata))
    }

    /// Save the series (at least one heartbeat; Ycode's rule). It ends at the last heartbeat.
    public func finishSeries(completion: @escaping @Sendable (HKHeartbeatSeriesSample?, (any Error)?) -> Void) {
        finish { r in
            switch r {
            case .success(let rec): completion(HKHeartbeatSeriesSample(record: rec), nil)
            case .failure(let e): completion(nil, e)
            }
        }
    }

    func finish(_ completion: @escaping @Sendable (Result<ObjectRecord, HKError>) -> Void) {
        let fail = { (e: HKError) in self.buffer.callbackQueue.async { completion(.failure(e)) } }
        let taken: SeriesBuffer.State
        switch buffer.beginFinish() {
        case .failure(let e): return fail(e)
        case .success(let s): taken = s
        }
        let points = taken.points.sorted { $0.time < $1.time }
        guard let last = points.last else {
            buffer.endFinish(success: false)
            return fail(HKError(.errorInvalidArgument, message: "A heartbeat series needs at least one heartbeat."))
        }
        switch SeriesBuffer.record(kind: .series, type: HKSeriesType.heartbeat(), start: startDate.t,
                                   end: startDate.t + last.time, device: device, metadata: taken.metadata,
                                   count: points.count) {
        case .failure(let e):
            buffer.endFinish(success: false)
            fail(e)
        case .success(let rec):
            save(rec, points: points, workout: nil, completion: completion)
        }
    }
}

extension HKHeartbeatSeriesBuilder {
    public func addHeartbeat(at timeInterval: TimeInterval, precededByGap: Bool) async throws {
        if let e = add(timeInterval, precededByGap) { throw e }
    }
    public func addMetadata(_ metadata: [String: Any]) async throws {
        if let e = buffer.addMetadata(metadata) { throw e }
    }
    public func finishSeries() async throws -> HKHeartbeatSeriesSample {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<HKHeartbeatSeriesSample, any Error>) in
            finish { r in k.resume(with: r.map { HKHeartbeatSeriesSample(record: $0) }) }
        }
    }
}

// MARK: - Quantity series

/// Collects many quantities of one type into a single quantity sample whose
/// `count` is the number of quantities (`interface.md` §3, §5.3). The finished
/// sample spans the builder's start to the end date (default: the last quantity's
/// end); its quantity is the sum (cumulative types) or the mean (discrete types),
/// in the unit of the first quantity. Ycode's rules: quantities may not start before
/// the builder's start date, and a series needs at least one quantity.
public final class HKQuantitySeriesSampleBuilder: NSObject, @unchecked Sendable {
    public let quantityType: HKQuantityType
    public let startDate: Date
    public let device: HKDevice?
    let store: HKHealthStore
    let buffer = SeriesBuffer()

    public init(healthStore: HKHealthStore, quantityType: HKQuantityType, startDate: Date, device: HKDevice?) {
        self.store = healthStore
        self.quantityType = quantityType
        self.startDate = startDate
        self.device = device
        super.init()
    }

    public func insert(_ quantity: HKQuantity, for dateInterval: DateInterval) throws {
        guard quantityType.is(compatibleWith: quantity.unit) else {
            throw HKError(.errorInvalidArgument, message:
                "\(quantityType.identifier) requires a compatible unit; incompatible unit: \(quantity.unit.unitString)")
        }
        guard dateInterval.start >= startDate else {
            throw HKError(.errorInvalidArgument, message: "A quantity cannot start before the series start date.")
        }
        if let e = buffer.append([.quantity(value: quantity.value, unit: quantity.unit.unitString,
                                            start: dateInterval.start.t, end: dateInterval.end.t)]) { throw e }
    }

    public func insert(_ quantity: HKQuantity, at date: Date) throws {
        try insert(quantity, for: DateInterval(start: date, duration: 0))
    }

    public func discard() { buffer.discard() }

    public func finishSeries(metadata: [String: Any]?, endDate: Date?,
                             completion: @escaping @Sendable ([HKQuantitySample]?, (any Error)?) -> Void) {
        finish(metadata: SeriesBuffer.validate(metadata), endDate: endDate) { r in
            switch r {
            case .success(let s): completion(s, nil)
            case .failure(let e): completion(nil, e)
            }
        }
    }

    public func finishSeries(metadata: [String: Any]?, completion: @escaping @Sendable ([HKQuantitySample]?, (any Error)?) -> Void) {
        finishSeries(metadata: metadata, endDate: nil, completion: completion)
    }

    func finish(metadata: Result<[String: MetadataValue], HKError>, endDate: Date?,
                completion: @escaping @Sendable (Result<[HKQuantitySample], HKError>) -> Void) {
        let fail = { (e: HKError) in self.buffer.callbackQueue.async { completion(.failure(e)) } }
        if case .failure(let e) = metadata { return fail(e) }
        let taken: SeriesBuffer.State
        switch buffer.beginFinish() {
        case .failure(let e): return fail(e)
        case .success(let s): taken = s
        }
        switch makeRecord(taken.points, metadata: taken.metadata.merging((try? metadata.get()) ?? [:]) { $1 },
                          endDate: endDate) {
        case .failure(let e):
            buffer.endFinish(success: false)
            fail(e)
        case .success(let (rec, points)):
            let client = store.ycodeClient, buffer = self.buffer
            store.daemon.queue.async { [daemon = store.daemon] in
                let e = daemon.save([rec], client: client, points: points.count > 1 ? [rec.uuid: points] : [:])
                buffer.endFinish(success: e == nil)
                let saved = { () -> ObjectRecord in
                    var r = rec
                    r.revision = client.revisionRecord
                    return r
                }()
                // swiftlint:disable:next force_cast - quantity records materialize as quantity samples
                buffer.callbackQueue.async { completion(e.map { .failure($0) } ?? .success([HKObject.make(saved) as! HKQuantitySample])) }
            }
        }
    }

    func makeRecord(_ input: [SeriesPoint], metadata: [String: MetadataValue],
                    endDate: Date?) -> Result<(ObjectRecord, [SeriesPoint]), HKError> {
        struct Q { var ref: Double; var start: Double; var end: Double }
        let points = input.sorted { $0.time < $1.time }
        var qs: [Q] = []
        var unit: HKUnit?
        for p in points {
            guard case .quantity(let v, let u, let s, let e) = p else { continue }
            let hu = HKUnit(from: u)
            if unit == nil { unit = hu }
            qs.append(Q(ref: hu.toReference(v), start: s, end: e))
        }
        guard let unit, let lastEnd = qs.map(\.end).max() else {
            return .failure(HKError(.errorInvalidArgument, message: "A quantity series needs at least one quantity."))
        }
        let end = endDate?.t ?? lastEnd
        guard end >= lastEnd else {
            return .failure(HKError(.errorInvalidArgument, message: "The end date precedes the series' last quantity."))
        }
        let cumulative = quantityType.aggregationStyle == .cumulative
        let total = qs.reduce(0) { $0 + $1.ref }
        let ref = cumulative ? total : total / Double(qs.count)
        var rec: ObjectRecord
        switch SeriesBuffer.record(kind: .quantity, type: quantityType, start: startDate.t, end: end, device: device,
                                   metadata: metadata, count: qs.count) {
        case .failure(let e): return .failure(e)
        case .success(let r): rec = r
        }
        rec.ref = ref
        rec.unit = unit.unitString
        rec.value = unit.fromReference(ref)
        if !cumulative, qs.count > 1, let last = qs.max(by: { ($0.end, $0.start) < ($1.end, $1.start) }) {
            rec.series = QuantitySeriesSummary(minimum: qs.map(\.ref).min()!, maximum: qs.map(\.ref).max()!,
                                               mostRecent: last.ref, mostRecentStart: last.start, mostRecentEnd: last.end)
        }
        return .success((rec, points))
    }
}

extension HKQuantitySeriesSampleBuilder {
    public func finishSeries(metadata: [String: Any]?, endDate: Date?) async throws -> [HKQuantitySample] {
        let md = SeriesBuffer.validate(metadata)
        return try await withCheckedThrowingContinuation { (k: CheckedContinuation<[HKQuantitySample], any Error>) in
            finish(metadata: md, endDate: endDate) { k.resume(with: $0) }
        }
    }
    public func finishSeries(metadata: [String: Any]?) async throws -> [HKQuantitySample] {
        try await finishSeries(metadata: metadata, endDate: nil)
    }
}
