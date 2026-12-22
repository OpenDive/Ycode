import Foundation

// Workout objects (`interface.md` §5.1): configuration, events, activities and the
// workout sample. The builders are in `Workouts/`.

public final class HKWorkoutEvent: NSObject, NSSecureCoding, NSCopying, @unchecked Sendable {
    let record: WorkoutEventRecord
    public var type: HKWorkoutEventType { HKWorkoutEventType(rawValue: record.type) ?? .marker }
    public var dateInterval: DateInterval { DateInterval(start: Date(t: record.start), end: Date(t: record.end)) }
    @available(*, deprecated, message: "Use dateInterval")
    public var date: Date { Date(t: record.start) }
    public var metadata: [String: Any]? { record.metadata?.mapValues(\.anyValue) }

    init(record: WorkoutEventRecord) {
        self.record = record
        super.init()
    }

    public convenience init(type: HKWorkoutEventType, dateInterval: DateInterval, metadata: [String: Any]?) {
        let md = hkCheck { () throws(HKRaise) in try Validation.metadata(metadata) }
        self.init(record: WorkoutEventRecord(type: type.rawValue, start: dateInterval.start.t,
                                             end: dateInterval.end.t, metadata: md))
    }
    @available(*, deprecated, message: "Use init(type:dateInterval:metadata:)")
    public convenience init(type: HKWorkoutEventType, date: Date) {
        self.init(type: type, dateInterval: DateInterval(start: date, duration: 0), metadata: nil)
    }
    @available(*, deprecated, message: "Use init(type:dateInterval:metadata:)")
    public convenience init(type: HKWorkoutEventType, date: Date, metadata: [String: Any]?) {
        self.init(type: type, dateInterval: DateInterval(start: date, duration: 0), metadata: metadata)
    }

    public override func isEqual(_ object: Any?) -> Bool { (object as? HKWorkoutEvent)?.record == record }
    public override var hash: Int { record.hashValue }
    public override var description: String {
        "<HKWorkoutEvent \(type) \(dateInterval.start) - \(dateInterval.end)>"
    }

    public static var supportsSecureCoding: Bool { true }
    public func encode(with coder: NSCoder) {
        coder.encode((try? JSONEncoder().encode(record)) ?? Data(), forKey: "record")
    }
    public required init?(coder: NSCoder) {
        guard let d = coder.decodeObject(of: NSData.self, forKey: "record") as Data?,
              let r = try? JSONDecoder().decode(WorkoutEventRecord.self, from: d) else { return nil }
        record = r
        super.init()
    }
    public func copy(with zone: NSZone? = nil) -> Any { self }
}

// MARK: - Workout sample

public final class HKWorkout: HKSample, @unchecked Sendable {
    public override class var supportsSecureCoding: Bool { true }
    var workoutRecord: WorkoutRecord { record.workout! }

    public var workoutActivityType: HKWorkoutActivityType {
        HKWorkoutActivityType(rawValue: workoutRecord.activityType) ?? .other
    }
    public var workoutEvents: [HKWorkoutEvent]? {
        let e = workoutRecord.events
        return e.isEmpty ? nil : e.map { HKWorkoutEvent(record: $0) }
    }
    /// The workout's activities; a single-activity workout has one spanning it (`interface.md` §5.1).
    public var workoutActivities: [HKWorkoutActivity] { (workoutRecord.activities ?? []).map(HKWorkoutActivity.init(record:)) }
    #if canImport(ObjectiveC)
    @objc public var duration: TimeInterval { workoutRecord.duration }
    #else
    public var duration: TimeInterval { workoutRecord.duration }
    #endif

    /// Per quantity type, prorated to active time (`interface.md` §5.2).
    public var allStatistics: [HKQuantityType: HKStatistics] { WorkoutMath.objects(workoutRecord.statistics ?? [:]) }
    public func statistics(for quantityType: HKQuantityType) -> HKStatistics? {
        workoutRecord.statistics?[quantityType.identifier].map { HKStatistics(result: $0) }
    }

    /// The deprecated totals read the stored total, else the sum statistics of the matching type
    /// (Ycode's bridge between the two models).
    private func total(_ stored: QuantityValueRecord?, _ types: [HKQuantityTypeIdentifier]) -> HKQuantity? {
        if let stored { return stored.quantity }
        for t in types { if let q = statistics(for: HKQuantityType(t))?.sumQuantity() { return q } }
        return nil
    }
    @available(*, deprecated, message: "Use statistics(for:)")
    public var totalEnergyBurned: HKQuantity? { total(workoutRecord.totalEnergyBurned, [.activeEnergyBurned]) }
    @available(*, deprecated, message: "Use statistics(for:)")
    public var totalDistance: HKQuantity? { total(workoutRecord.totalDistance, WorkoutMath.distanceTypes) }
    @available(*, deprecated, message: "Use statistics(for:)")
    public var totalSwimmingStrokeCount: HKQuantity? { total(workoutRecord.totalSwimmingStrokeCount, [.swimmingStrokeCount]) }
    @available(*, deprecated, message: "Use statistics(for:)")
    public var totalFlightsClimbed: HKQuantity? { total(workoutRecord.totalFlightsClimbed, [.flightsClimbed]) }

    public override var description: String {
        "\(workoutActivityType) \(duration) s \(startDate) - \(endDate) (\(uuid))"
    }

    public convenience init(activityType: HKWorkoutActivityType, start startDate: Date, end endDate: Date,
                            workoutEvents: [HKWorkoutEvent]?, totalEnergyBurned: HKQuantity?,
                            totalDistance: HKQuantity?, device: HKDevice?, metadata: [String: Any]?) {
        let r = hkCheck { () throws(HKRaise) in
            try HKWorkout.makeRecord(activityType: activityType, start: startDate, end: endDate,
                                     events: workoutEvents ?? [], duration: nil, energy: totalEnergyBurned,
                                     distance: totalDistance, device: device, metadata: metadata)
        }
        self.init(record: r)
    }
    public convenience init(activityType: HKWorkoutActivityType, start startDate: Date, end endDate: Date,
                            workoutEvents: [HKWorkoutEvent]?, totalEnergyBurned: HKQuantity?,
                            totalDistance: HKQuantity?, metadata: [String: Any]?) {
        self.init(activityType: activityType, start: startDate, end: endDate, workoutEvents: workoutEvents,
                  totalEnergyBurned: totalEnergyBurned, totalDistance: totalDistance, device: nil, metadata: metadata)
    }
    public convenience init(activityType: HKWorkoutActivityType, start startDate: Date, end endDate: Date) {
        self.init(activityType: activityType, start: startDate, end: endDate, workoutEvents: nil,
                  totalEnergyBurned: nil, totalDistance: nil, device: nil, metadata: nil)
    }
    public convenience init(activityType: HKWorkoutActivityType, start startDate: Date, end endDate: Date,
                            duration: TimeInterval, totalEnergyBurned: HKQuantity?, totalDistance: HKQuantity?,
                            metadata: [String: Any]?) {
        let r = hkCheck { () throws(HKRaise) in
            try HKWorkout.makeRecord(activityType: activityType, start: startDate, end: endDate, events: [],
                                     duration: duration, energy: totalEnergyBurned, distance: totalDistance,
                                     device: nil, metadata: metadata)
        }
        self.init(record: r)
    }

    /// Duration = end − start minus paused time (pause → resume pairs).
    static func activeDuration(start: Double, end: Double, events: [WorkoutEventRecord]) -> Double {
        WorkoutMath.length(WorkoutMath.activeIntervals(start: start, end: end, events: events))
    }

    /// The legacy constructors: the totals become sum statistics (energy as active energy,
    /// distance as the activity type's distance type) and the workout gets one activity
    /// spanning it, so both models read the same (Ycode's design).
    static func makeRecord(activityType: HKWorkoutActivityType, start: Date, end: Date, events: [HKWorkoutEvent],
                           duration: Double?, energy: HKQuantity?, distance: HKQuantity?, device: HKDevice?,
                           metadata: [String: Any]?) throws(HKRaise) -> ObjectRecord {
        if let energy, !energy.is(compatibleWith: .kilocalorie()) {
            throw .validation("Total energy burned requires an energy unit; incompatible unit: \(energy.unit.unitString)")
        }
        if let distance, !distance.is(compatibleWith: .meter()) {
            throw .validation("Total distance requires a length unit; incompatible unit: \(distance.unit.unitString)")
        }
        var r = try baseRecord(kind: .workout, type: HKObjectType.workoutType(), start: start, end: end,
                               device: device, metadata: metadata)
        let ev = events.map(\.record).sorted { $0.start < $1.start }
        let active = duration ?? activeDuration(start: start.t, end: end.t, events: ev)
        var stats: [String: StatisticsResult] = [:]
        if let energy {
            let id = HKQuantityTypeIdentifier.activeEnergyBurned.rawValue
            stats[id] = WorkoutMath.sum(id, energy, start: start.t, end: end.t)
        }
        if let distance {
            let id = WorkoutMath.distanceType(for: activityType).rawValue
            stats[id] = WorkoutMath.sum(id, distance, start: start.t, end: end.t)
        }
        let configuration = WorkoutConfigurationRecord(activityType: activityType.rawValue,
                                                       locationType: WorkoutMath.locationType(r.metadata).rawValue,
                                                       swimmingLocationType: 0, lapLength: nil)
        let activity = WorkoutActivityRecord(uuid: UUID(), configuration: configuration, start: start.t, end: end.t,
                                             metadata: nil, duration: active, events: ev, statistics: stats)
        r.workout = WorkoutRecord(activityType: activityType.rawValue, duration: active, events: ev,
                                  totalEnergyBurned: energy.map(QuantityValueRecord.init),
                                  totalDistance: distance.map(QuantityValueRecord.init),
                                  activities: [activity], statistics: stats)
        return r
    }
}

// MARK: - Configuration

/// Workout configuration (`interface.md` §5.1).
public final class HKWorkoutConfiguration: NSObject, NSSecureCoding, NSCopying, @unchecked Sendable {
    public var activityType: HKWorkoutActivityType = .other
    public var locationType: HKWorkoutSessionLocationType = .unknown
    public var swimmingLocationType: HKWorkoutSwimmingLocationType = .unknown
    public var lapLength: HKQuantity?

    public override init() { super.init() }

    convenience init(record: WorkoutConfigurationRecord) {
        self.init()
        activityType = HKWorkoutActivityType(rawValue: record.activityType) ?? .other
        locationType = HKWorkoutSessionLocationType(rawValue: record.locationType) ?? .unknown
        swimmingLocationType = HKWorkoutSwimmingLocationType(rawValue: record.swimmingLocationType) ?? .unknown
        lapLength = record.lapLength?.quantity
    }

    var record: WorkoutConfigurationRecord {
        WorkoutConfigurationRecord(activityType: activityType.rawValue, locationType: locationType.rawValue,
                                   swimmingLocationType: swimmingLocationType.rawValue,
                                   lapLength: lapLength.map(QuantityValueRecord.init))
    }

    /// A lap length must be a length (`interface.md` §5.1).
    func validate() throws(HKRaise) {
        if let lapLength, !lapLength.is(compatibleWith: .meter()) {
            throw .invalidArgument("Lap length requires a length unit; incompatible unit: \(lapLength.unit.unitString)")
        }
    }

    public static var supportsSecureCoding: Bool { true }
    public func encode(with coder: NSCoder) {
        coder.encode(activityType.rawValue, forKey: "activityType")
        coder.encode(locationType.rawValue, forKey: "locationType")
        coder.encode(swimmingLocationType.rawValue, forKey: "swimmingLocationType")
        if let lapLength { coder.encode(lapLength, forKey: "lapLength") }
    }
    public required init?(coder: NSCoder) {
        activityType = HKWorkoutActivityType(rawValue: coder.decodeInteger(forKey: "activityType")) ?? .other
        locationType = HKWorkoutSessionLocationType(rawValue: coder.decodeInteger(forKey: "locationType")) ?? .unknown
        swimmingLocationType = HKWorkoutSwimmingLocationType(rawValue: coder.decodeInteger(forKey: "swimmingLocationType")) ?? .unknown
        lapLength = coder.decodeObject(of: HKQuantity.self, forKey: "lapLength")
        super.init()
    }
    public func copy(with zone: NSZone? = nil) -> Any { HKWorkoutConfiguration(record: record) }
}

// MARK: - Activities

/// A sub-interval of a workout with its own configuration, events and statistics
/// (`interface.md` §5.1). Compared by UUID.
public final class HKWorkoutActivity: NSObject, NSSecureCoding, NSCopying, @unchecked Sendable {
    let record: WorkoutActivityRecord

    init(record: WorkoutActivityRecord) {
        self.record = record
        super.init()
    }

    /// An activity to add to a workout builder; `endDate` nil means still going.
    public convenience init(workoutConfiguration: HKWorkoutConfiguration, start startDate: Date, end endDate: Date?,
                            metadata: [String: Any]?) {
        let r = hkCheck { () throws(HKRaise) -> WorkoutActivityRecord in
            try workoutConfiguration.validate()
            if let endDate, endDate < startDate { throw .validation("startDate cannot occur after endDate") }
            return WorkoutActivityRecord(uuid: UUID(), configuration: workoutConfiguration.record, start: startDate.t,
                                         end: endDate?.t, metadata: try Validation.metadata(metadata))
        }
        self.init(record: r)
    }

    public var uuid: UUID { record.uuid }
    public var workoutConfiguration: HKWorkoutConfiguration { HKWorkoutConfiguration(record: record.configuration) }
    public var startDate: Date { Date(t: record.start) }
    public var endDate: Date? { record.end.map { Date(t: $0) } }
    public var metadata: [String: Any]? { record.metadata?.mapValues(\.anyValue) }
    /// Active (unpaused) time; outside a workout, end − start (0 while going).
    public var duration: TimeInterval { record.duration ?? record.end.map { $0 - record.start } ?? 0 }
    public var workoutEvents: [HKWorkoutEvent] { record.events.map { HKWorkoutEvent(record: $0) } }
    public var allStatistics: [HKQuantityType: HKStatistics] { WorkoutMath.objects(record.statistics) }
    public func statistics(for quantityType: HKQuantityType) -> HKStatistics? {
        record.statistics[quantityType.identifier].map { HKStatistics(result: $0) }
    }

    public override func isEqual(_ object: Any?) -> Bool { (object as? HKWorkoutActivity)?.uuid == uuid }
    public override var hash: Int { uuid.hashValue }
    public override var description: String {
        "<HKWorkoutActivity \(workoutConfiguration.activityType) \(startDate) - \(endDate.map { "\($0)" } ?? "…") (\(uuid))>"
    }

    public static var supportsSecureCoding: Bool { true }
    public func encode(with coder: NSCoder) {
        coder.encode((try? JSONEncoder().encode(record)) ?? Data(), forKey: "record")
    }
    public required init?(coder: NSCoder) {
        guard let d = coder.decodeObject(of: NSData.self, forKey: "record") as Data?,
              let r = try? JSONDecoder().decode(WorkoutActivityRecord.self, from: d) else { return nil }
        record = r
        super.init()
    }
    public func copy(with zone: NSZone? = nil) -> Any { self }
}

// MARK: - Active time and builder statistics

/// Active-time arithmetic and statistics prorated to it (`interface.md` §5.2,
/// `design.md` §6.3 "workout builder statistics"). Pure functions over records.
enum WorkoutMath {
    typealias Interval = (start: Double, end: Double)

    /// The active (unpaused) parts of [start, end]: each pause event closes the
    /// running part, the next resume event opens a new one. Other events do not count.
    static func activeIntervals(start: Double, end: Double, events: [WorkoutEventRecord]) -> [Interval] {
        guard end >= start else { return [] }
        var out: [Interval] = []
        var open: Double? = start
        for e in events.sorted(by: { $0.start < $1.start }) {
            let t = min(max(e.start, start), end)
            switch e.type {
            case HKWorkoutEventType.pause.rawValue:
                if let o = open {
                    if t > o { out.append((o, t)) }
                    open = nil
                }
            case HKWorkoutEventType.resume.rawValue:
                if open == nil { open = t }
            default:
                break
            }
        }
        if let o = open, end > o { out.append((o, end)) }
        return out
    }

    static func length(_ intervals: [Interval]) -> Double { intervals.reduce(0) { $0 + $1.end - $1.start } }

    /// The parts of `intervals` inside [from, to].
    static func clip(_ intervals: [Interval], _ from: Double, _ to: Double) -> [Interval] {
        intervals.compactMap { i in
            let s = max(i.start, from), e = min(i.end, to)
            return e > s ? (s, e) : nil
        }
    }

    /// Contributions of one sample to active time. A sample with a duration counts by
    /// the fraction of it that is active; an instant counts when it is in an active part.
    /// Cumulative samples give one part per active overlap (`split`), discrete ones one part.
    static func parts(_ r: ObjectRecord, _ active: [Interval], split: Bool) -> [StatisticsEngine.Part] {
        if r.start == r.end {
            guard active.contains(where: { $0.start <= r.start && r.start <= $0.end }) else { return [] }
            return [StatisticsEngine.Part(record: r, fraction: 1, start: r.start, end: r.end)]
        }
        let overlaps = clip(active, r.start, r.end)
        guard let first = overlaps.first, let last = overlaps.last else { return [] }
        let d = r.end - r.start
        if split {
            return overlaps.map { StatisticsEngine.Part(record: r, fraction: ($0.end - $0.start) / d, start: $0.start, end: $0.end) }
        }
        return [StatisticsEngine.Part(record: r, fraction: length(overlaps) / d, start: first.start, end: last.end)]
    }

    /// Statistics per quantity type of `records` over the active intervals. Cumulative types
    /// give sum, most recent and duration; discrete types average, minimum, maximum, most
    /// recent and duration. The result range is [start, end] (Ycode's choice).
    static func statistics(_ records: [ObjectRecord], active: [Interval], start: Double,
                           end: Double) -> [String: StatisticsResult] {
        var out: [String: StatisticsResult] = [:]
        for (id, recs) in Dictionary(grouping: records.filter { $0.kind == .quantity }, by: \.type) {
            guard let type = TypeRegistry.type(id) as? HKQuantityType else { continue }
            let cumulative = type.aggregationStyle == .cumulative
            let parts = recs.flatMap { WorkoutMath.parts($0, active, split: cumulative) }
            guard !parts.isEmpty else { continue }
            let options: HKStatisticsOptions = cumulative
                ? [.cumulativeSum, .mostRecent, .duration]
                : [.discreteAverage, .discreteMin, .discreteMax, .mostRecent, .duration]
            out[id] = StatisticsResult(type: id, start: start, end: end,
                                       unit: StatisticsEngine.displayUnit(type, parts.map(\.record)),
                                       options: options.rawValue,
                                       merged: StatisticsEngine.values(parts, style: type.aggregationStyle, options: options),
                                       perSource: [:], sources: [], hasData: true)
        }
        return out
    }

    /// A sum statistics object for a total given to a legacy constructor.
    static func sum(_ id: String, _ q: HKQuantity, start: Double, end: Double) -> StatisticsResult {
        StatisticsResult(type: id, start: start, end: end, unit: q.unit.unitString,
                         options: HKStatisticsOptions.cumulativeSum.rawValue, merged: StatValues(sum: q.referenceValue),
                         perSource: [:], sources: [], hasData: true)
    }

    static func objects(_ stats: [String: StatisticsResult]) -> [HKQuantityType: HKStatistics] {
        var out: [HKQuantityType: HKStatistics] = [:]
        for (id, r) in stats { if let t = TypeRegistry.type(id) as? HKQuantityType { out[t] = HKStatistics(result: r) } }
        return out
    }

    /// The distance types, in the order the deprecated `totalDistance` looks for one.
    static let distanceTypes: [HKQuantityTypeIdentifier] = [
        .distanceWalkingRunning, .distanceCycling, .distanceSwimming, .distanceWheelchair,
        .distanceDownhillSnowSports, .distanceCrossCountrySkiing, .distanceRowing, .distancePaddleSports,
        .distanceSkatingSports,
    ]

    /// The distance type a workout of this activity type records (Ycode's mapping;
    /// walking and running for everything without a dedicated type).
    static func distanceType(for activity: HKWorkoutActivityType) -> HKQuantityTypeIdentifier {
        switch activity {
        case .cycling, .handCycling: return .distanceCycling
        case .swimming: return .distanceSwimming
        case .wheelchairWalkPace, .wheelchairRunPace: return .distanceWheelchair
        case .downhillSkiing, .snowboarding, .snowSports: return .distanceDownhillSnowSports
        case .crossCountrySkiing: return .distanceCrossCountrySkiing
        case .rowing: return .distanceRowing
        case .paddleSports: return .distancePaddleSports
        case .skatingSports: return .distanceSkatingSports
        default: return .distanceWalkingRunning
        }
    }

    /// Location type implied by the `HKIndoorWorkout` metadata key (unknown without it).
    static func locationType(_ metadata: [String: MetadataValue]?) -> HKWorkoutSessionLocationType {
        guard let flag = metadata?[HKMetadataKeyIndoorWorkout]?.number else { return .unknown }
        return flag != 0 ? .indoor : .outdoor
    }
}
