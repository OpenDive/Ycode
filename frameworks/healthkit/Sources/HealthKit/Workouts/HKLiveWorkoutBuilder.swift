import Foundation

// The live workout builder and its data source (`interface.md` §5.4).
//
// Ycode has no sensors: the data source generates synthetic samples (design.md G13)
// at fixed rates per minute of running time, written under a separate system source
// (`interface.md` §4). Ycode's design where the spec is silent:
// - Samples cover the running time only: generation stops at pause or stop and starts
//   again at resume, so statistics need no prorating.
// - The data is generated when the session changes state and on a timer
//   (`ycodeTickInterval`, 5 s), each time up to the engine clock's "now".
// - Default rates are Ycode's: 10 kcal/min of active energy for every activity; the
//   activity's distance type at a speed typical for it (walking 80 m/min, running
//   160 m/min, cycling 300 m/min, …), none for activities without one. Apps and tests
//   can change them (`ycodeSetSyntheticRate`). The reference run recorded near-zero
//   values; Ycode prefers plausible ones.
// - Types enabled with `enableCollection(for:predicate:)` that have no synthetic rate
//   are accepted but produce no data (no sensor or store feed yet).

/// Receives what a live builder collects.
public protocol HKLiveWorkoutBuilderDelegate: NSObjectProtocol {
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>)
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder)
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didBegin workoutActivity: HKWorkoutActivity)
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didEnd workoutActivity: HKWorkoutActivity)
}

/// The optional members do nothing by default.
extension HKLiveWorkoutBuilderDelegate {
    public func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didBegin workoutActivity: HKWorkoutActivity) {}
    public func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didEnd workoutActivity: HKWorkoutActivity) {}
}

/// Collects samples for a live workout (synthetic on Ycode).
public final class HKLiveWorkoutDataSource: NSObject, @unchecked Sendable {
    /// The identity the generated samples are saved under (`interface.md` §4: system source).
    public static let ycodeSystemClient = YcodeHealthClient(bundleIdentifier: "dev.ycode.healthkit.live-workout",
                                                            name: "Ycode Live Workout")

    struct State {
        var types: [String: NSPredicate?] = [:]
        /// Quantity per minute of running time.
        var rates: [String: HKQuantity] = [:]
    }

    let state = Locked(State())

    public override init() {
        super.init()
    }

    public convenience init(healthStore: HKHealthStore, workoutConfiguration configuration: HKWorkoutConfiguration?) {
        self.init()
        let energy = HKQuantityType(.activeEnergyBurned)
        var rates = [energy.identifier: HKQuantity(unit: .kilocalorie(), doubleValue: 10)]
        var types: [String: NSPredicate?] = [energy.identifier: nil]
        if let configuration {
            let distance = WorkoutMath.distanceType(for: configuration.activityType).rawValue
            types[distance] = NSPredicate?.none
            if let speed = Self.speed(configuration.activityType) {
                rates[distance] = HKQuantity(unit: .meter(), doubleValue: speed)
            }
        }
        state.withLock { s in
            s.types = types
            s.rates = rates
        }
    }

    /// Ycode's default speeds in metres per minute.
    static func speed(_ type: HKWorkoutActivityType) -> Double? {
        switch type {
        case .walking, .hiking: return 80
        case .running: return 160
        case .cycling, .handCycling: return 300
        case .swimming: return 40
        case .wheelchairWalkPace: return 70
        case .wheelchairRunPace: return 140
        case .downhillSkiing, .snowboarding, .snowSports: return 250
        case .crossCountrySkiing: return 150
        case .rowing, .paddleSports: return 150
        case .skatingSports: return 200
        default: return nil
        }
    }

    public var typesToCollect: Set<HKQuantityType> {
        Set(state.current.types.keys.compactMap { TypeRegistry.sampleType($0) as? HKQuantityType })
    }

    public func enableCollection(for quantityType: HKQuantityType, predicate: NSPredicate?) {
        state.withLock { $0.types[quantityType.identifier] = NSPredicate??.some(predicate) }
    }

    public func disableCollection(for quantityType: HKQuantityType) {
        state.withLock { _ = $0.types.removeValue(forKey: quantityType.identifier) }
    }

    /// Ycode extension: the synthetic rate per minute of running time for `type`
    /// (nil stops generating it). Collection of the type must also be enabled.
    public func ycodeSetSyntheticRate(_ perMinute: HKQuantity?, for type: HKQuantityType) {
        if let perMinute {
            hkCheck { () throws(HKRaise) in
                guard type.is(compatibleWith: perMinute.unit) else {
                    throw HKRaise.invalidArgument("The rate's unit does not fit \(type.identifier).")
                }
            }
        }
        state.withLock { $0.rates[type.identifier] = perMinute }
    }

    /// Samples for the running interval [from, to].
    func samples(from: Double, to: Double, device: HKDevice?) -> [ObjectRecord] {
        let s = state.current
        let minutes = (to - from) / 60
        return s.types.keys.sorted().compactMap { id -> ObjectRecord? in
            guard let rate = s.rates[id], let type = TypeRegistry.sampleType(id) as? HKQuantityType else { return nil }
            let amount = HKQuantity(unit: rate.unit, doubleValue: rate.doubleValue(for: rate.unit) * minutes)
            return HKQuantitySample(type: type, quantity: amount, start: Date(t: from), end: Date(t: to), device: device,
                                    metadata: nil).record
        }
    }
}

/// A workout builder bound to a live session: it follows the session's events and
/// activities and saves what its data source generates.
public final class HKLiveWorkoutBuilder: HKWorkoutBuilder, @unchecked Sendable {
    struct LiveState {
        /// Running time is generated up to here.
        var generatedUntil: Double?
        var timer: (any DispatchSourceTimer)?
    }

    private let live = Locked(LiveState())
    private let delegateRef = Locked(WeakRef<any HKLiveWorkoutBuilderDelegate>(nil))
    private let sessionRef = Locked(WeakRef<HKWorkoutSession>(nil))
    private let dataSourceRef = Locked<HKLiveWorkoutDataSource?>(nil)
    private let collectEvents = Locked(true)
    /// Ycode extension: how often the data source generates samples while running.
    public var ycodeTickInterval: TimeInterval = 5

    public override init(healthStore: HKHealthStore, configuration: HKWorkoutConfiguration, device: HKDevice?) {
        super.init(healthStore: healthStore, configuration: configuration, device: device)
    }

    func attach(_ session: HKWorkoutSession) { sessionRef.withLock { $0 = WeakRef(session) } }

    public weak var delegate: (any HKLiveWorkoutBuilderDelegate)? {
        get { delegateRef.current.value }
        set { delegateRef.withLock { $0 = WeakRef(newValue) } }
    }
    public weak var workoutSession: HKWorkoutSession? { sessionRef.current.value }
    /// Add the session's pause and resume events to the workout (default true).
    public var shouldCollectWorkoutEvents: Bool {
        get { collectEvents.current }
        set { collectEvents.withLock { $0 = newValue } }
    }
    public var dataSource: HKLiveWorkoutDataSource? {
        get { dataSourceRef.current }
        set { dataSourceRef.withLock { $0 = newValue } }
    }
    /// Active time from the start date until now (the engine's clock).
    public var elapsedTime: TimeInterval { elapsedTime(at: store.daemon.clock()) }
    /// The activity in progress (begun and not ended), if any.
    public var currentWorkoutActivity: HKWorkoutActivity? {
        state.current.activities.last { $0.end == nil }.map(HKWorkoutActivity.init(record:))
    }

    private func notify(_ body: @escaping @Sendable (any HKLiveWorkoutBuilderDelegate) -> Void) {
        callbackQueue.async { [self] in
            if let d = delegate { body(d) }
        }
    }

    // MARK: generation

    /// Generate the running time up to `t` (called before every session change and on ticks).
    func flush(until t: Double) {
        guard workoutSession?.state == .running, let source = dataSource else { return }
        let from = live.withLock { l -> Double? in
            guard let from = l.generatedUntil, t > from else { return nil }
            l.generatedUntil = t
            return from
        }
        guard let from else { return }
        let records = source.samples(from: from, to: t, device: device)
        guard !records.isEmpty else { return }
        save(records, client: HKLiveWorkoutDataSource.ycodeSystemClient, checkShare: false) { _ in }
    }

    override func didBeginCollection() {
        let start = state.current.start ?? 0
        let sessionStart = workoutSession?.startDate?.t
        live.withLock { $0.generatedUntil = max(start, sessionStart ?? start) }
        let timer = DispatchSource.makeTimerSource(queue: callbackQueue)
        let interval = max(ycodeTickInterval, 0.01)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            flush(until: store.daemon.clock().t)
        }
        live.withLock { $0.timer = timer }
        timer.resume()
    }

    private func stopTimer() {
        live.withLock { l in
            l.timer?.cancel()
            l.timer = nil
        }
    }

    deinit { live.current.timer?.cancel() }

    override func didEndCollection() { stopTimer() }
    override func didFinish() { stopTimer() }

    override func didAddSamples(_ types: Set<HKSampleType>) {
        notify { [self] d in d.workoutBuilder(self, didCollectDataOf: types) }
    }

    override func didAddEvents() {
        notify { [self] d in d.workoutBuilderDidCollectEvent(self) }
    }

    override func implicitActivityID() -> UUID { workoutSession?.currentActivity.uuid ?? UUID() }

    // MARK: following the session

    func sessionStarted(at t: Double) {
        live.withLock { l in if l.generatedUntil != nil { l.generatedUntil = t } }
    }

    func sessionGenerated(_ event: WorkoutEventRecord) {
        if event.type == HKWorkoutEventType.resume.rawValue {
            live.withLock { l in if l.generatedUntil != nil { l.generatedUntil = event.start } }
        }
        if shouldCollectWorkoutEvents { _ = addEvents([event]) }
    }

    func sessionBegan(_ activity: WorkoutActivityRecord) {
        guard addActivity(activity) == nil else { return }
        let a = HKWorkoutActivity(record: activity)
        notify { [self] d in d.workoutBuilder(self, didBegin: a) }
    }

    func sessionEnded(_ activity: WorkoutActivityRecord) {
        guard let end = activity.end, updateActivity(activity.uuid, { a in
            a.end = end
            return nil
        }) == nil else { return }
        let a = HKWorkoutActivity(record: activity)
        notify { [self] d in d.workoutBuilder(self, didEnd: a) }
    }

    func sessionEnded() { stopTimer() }
}
