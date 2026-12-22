import Foundation

// Queries over series data (`interface.md` §5.3, `queries.md` §1): they call their
// handler repeatedly with a `done` flag, on the query's private serial queue.

// MARK: - Workout route query

/// Returns the locations of a route in time order (all of them, or those whose
/// timestamp is inside a date interval, ends included).
public final class HKWorkoutRouteQuery: HKQuery, @unchecked Sendable {
    public typealias DataHandler = @Sendable (HKWorkoutRouteQuery, [CLLocation]?, Bool, (any Error)?) -> Void

    /// Locations per handler call (Ycode's batch size).
    static let batchSize = 100

    let route: UUID
    let window: (start: Double, end: Double)?
    let dataHandler: DataHandler

    public init(route workoutRoute: HKWorkoutRoute, dataHandler: @escaping DataHandler) {
        route = workoutRoute.uuid
        window = nil
        self.dataHandler = dataHandler
        super.init(objectType: HKSeriesType.workoutRoute(), predicate: HKQuery.predicateForObject(with: workoutRoute.uuid))
    }

    public init(route workoutRoute: HKWorkoutRoute, dateInterval: DateInterval, dataHandler: @escaping DataHandler) {
        route = workoutRoute.uuid
        window = (dateInterval.start.t, dateInterval.end.t)
        self.dataHandler = dataHandler
        super.init(objectType: HKSeriesType.workoutRoute(), predicate: HKQuery.predicateForObject(with: workoutRoute.uuid))
    }

    override func run(on store: HKHealthStore) {
        let client = store.ycodeClient.bundleIdentifier
        store.daemon.queue.async { [self] in
            switch store.daemon.series(route, client: client) {
            case .failure(let e):
                deliver { [self] in dataHandler(self, nil, true, e) }
            case .success(let (_, points)):
                var locations: [LocationRecord] = points.compactMap {
                    if case .location(let l) = $0 { return l }
                    return nil
                }
                locations.sort { $0.timestamp < $1.timestamp }
                if let w = window { locations = locations.filter { w.start <= $0.timestamp && $0.timestamp <= w.end } }
                let batches = stride(from: 0, to: max(locations.count, 1), by: Self.batchSize).map {
                    Array(locations[$0..<min($0 + Self.batchSize, locations.count)])
                }
                for (i, batch) in batches.enumerated() {
                    let done = i == batches.count - 1
                    deliver { [self] in dataHandler(self, batch.map(\.location), done, nil) }
                }
            }
        }
    }
}

// MARK: - Heartbeat series query

/// Returns each heartbeat of a series: its time since the series start and whether
/// beats are missing before it. The last call has `done` set.
public final class HKHeartbeatSeriesQuery: HKQuery, @unchecked Sendable {
    public typealias DataHandler = @Sendable (HKHeartbeatSeriesQuery, TimeInterval, Bool, Bool, (any Error)?) -> Void

    let series: UUID
    let dataHandler: DataHandler

    public init(heartbeatSeries: HKHeartbeatSeriesSample, dataHandler: @escaping DataHandler) {
        series = heartbeatSeries.uuid
        self.dataHandler = dataHandler
        super.init(objectType: HKSeriesType.heartbeat(), predicate: HKQuery.predicateForObject(with: heartbeatSeries.uuid))
    }

    override func run(on store: HKHealthStore) {
        let client = store.ycodeClient.bundleIdentifier
        store.daemon.queue.async { [self] in
            switch store.daemon.series(series, client: client) {
            case .failure(let e):
                deliver { [self] in dataHandler(self, 0, false, true, e) }
            case .success(let (_, points)):
                let beats: [(Double, Bool)] = points.compactMap {
                    if case .heartbeat(let t, let gap) = $0 { return (t, gap) }
                    return nil
                }.sorted { $0.0 < $1.0 }
                deliver { [self] in
                    if beats.isEmpty { return dataHandler(self, 0, false, true, nil) }
                    for (i, b) in beats.enumerated() {
                        if isStopped { return }
                        dataHandler(self, b.0, b.1, i == beats.count - 1, nil)
                    }
                }
            }
        }
    }
}

// MARK: - Quantity series query

/// Returns every quantity of the matching quantity samples of a type: the points of
/// a series sample, or the sample's own quantity when it has none. Ordering (Ycode's
/// reading of the option): by the quantities' own start dates across samples, or, with
/// `orderByQuantitySampleStartDate`, sample by sample in start-date order.
public final class HKQuantitySeriesSampleQuery: HKQuery, @unchecked Sendable {
    public typealias QuantityHandler = @Sendable (HKQuantitySeriesSampleQuery, HKQuantity?, DateInterval?, HKQuantitySample?, Bool, (any Error)?) -> Void

    private let options = Locked((includeSample: false, orderBySample: false))
    let handler: QuantityHandler

    /// Pass the containing sample to the handler (set before executing).
    public var includeSample: Bool {
        get { options.current.includeSample }
        set { options.withLock { $0.includeSample = newValue } }
    }
    /// Deliver sample by sample instead of by quantity date (set before executing).
    public var orderByQuantitySampleStartDate: Bool {
        get { options.current.orderBySample }
        set { options.withLock { $0.orderBySample = newValue } }
    }

    public init(quantityType: HKQuantityType, predicate: NSPredicate?, quantityHandler: @escaping QuantityHandler) {
        handler = quantityHandler
        super.init(objectType: quantityType, predicate: predicate)
    }

    @available(*, deprecated, message: "Use init(quantityType:predicate:quantityHandler:)")
    public convenience init(sample quantSample: HKQuantitySample,
                            quantityHandler: @escaping @Sendable (HKQuantitySeriesSampleQuery, HKQuantity?, Date?, Bool, (any Error)?) -> Void) {
        let predicate = HKQuery.predicateForObject(with: quantSample.uuid)
        self.init(quantityType: quantSample.quantityType, predicate: predicate) { q, quantity, interval, _, done, e in
            quantityHandler(q, quantity, interval?.start, done, e)
        }
    }

    override func run(on store: HKHealthStore) {
        let client = store.ycodeClient.bundleIdentifier
        let type = objectType!.identifier
        let (include, bySample) = options.current
        store.daemon.queue.async { [self] in
            switch store.daemon.quantitySeries(type: type, node: node, client: client) {
            case .failure(let e):
                deliver { [self] in handler(self, nil, nil, nil, true, e) }
            case .success(let rows):
                struct Item { var value: Double; var unit: String; var start: Double; var end: Double; var sample: ObjectRecord }
                var items: [Item] = []
                for (rec, points) in rows.sorted(by: { ($0.0.start, $0.0.anchor) < ($1.0.start, $1.0.anchor) }) {
                    var mine: [Item] = points.compactMap {
                        if case .quantity(let v, let u, let s, let e) = $0 { return Item(value: v, unit: u, start: s, end: e, sample: rec) }
                        return nil
                    }
                    if mine.isEmpty { mine = [Item(value: rec.value, unit: rec.unit, start: rec.start, end: rec.end, sample: rec)] }
                    items += mine.sorted { $0.start < $1.start }
                }
                let ordered = bySample ? items
                    : items.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
                deliver { [self] in
                    if ordered.isEmpty { return handler(self, nil, nil, nil, true, nil) }
                    for (i, it) in ordered.enumerated() {
                        if isStopped { return }
                        let sample = include ? HKObject.make(it.sample) as? HKQuantitySample : nil
                        handler(self, HKQuantity(unit: HKUnit(from: it.unit), doubleValue: it.value),
                                DateInterval(start: Date(t: it.start), end: Date(t: it.end)), sample, i == ordered.count - 1, nil)
                    }
                }
            }
        }
    }
}
