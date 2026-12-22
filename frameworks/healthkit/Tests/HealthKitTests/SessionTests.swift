import Foundation
import Testing
@testable import HealthKit

// C-SESSION (`plan.md` §4): live workout sessions of `interface.md` §5.4 and the L3
// session run of `simulator-baseline.md` §4 item 6 / S1 (states 1→2→4→2→3, the live
// builder finishes a workout of about the elapsed time).

/// A clock the tests move by hand; installed as the engine's clock.
final class ManualClock: @unchecked Sendable {
    let now: Locked<Date>
    init(_ start: Date) { now = Locked(start) }
    func set(_ date: Date) { now.withLock { $0 = date } }
    var date: Date { now.current }
}

private let onDelegateQueue = DispatchSpecificKey<String>()

/// Records every session and live-builder callback, and the queue it came on.
final class SessionRecorder: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate, @unchecked Sendable {
    struct Log {
        var changes: [(to: Int, from: Int, date: Date)] = []
        var errors: [HKError] = []
        var events: [HKWorkoutEventType] = []
        var began: [HKWorkoutActivityType] = []
        var ended: [HKWorkoutActivityType] = []
        var collected: Set<HKSampleType> = []
        var collectedEvents = 0
        var builderBegan: [UUID] = []
        var builderEnded: [UUID] = []
        /// Callbacks that did not run on the session's or builder's private queue.
        var offQueue = 0
    }
    let log = Locked(Log())

    private func note(_ body: (inout Log) -> Void) {
        let on = DispatchQueue.getSpecific(key: onDelegateQueue) != nil
        log.withLock { l in
            body(&l)
            if !on { l.offQueue += 1 }
        }
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date) {
        note { $0.changes.append((toState.rawValue, fromState.rawValue, date)) }
    }
    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        note { l in if let e = error as? HKError { l.errors.append(e) } }
    }
    func workoutSession(_ workoutSession: HKWorkoutSession, didGenerate event: HKWorkoutEvent) {
        note { $0.events.append(event.type) }
    }
    func workoutSession(_ workoutSession: HKWorkoutSession, didBeginActivityWith workoutConfiguration: HKWorkoutConfiguration,
                        date: Date) {
        note { $0.began.append(workoutConfiguration.activityType) }
    }
    func workoutSession(_ workoutSession: HKWorkoutSession, didEndActivityWith workoutConfiguration: HKWorkoutConfiguration,
                        date: Date) {
        note { $0.ended.append(workoutConfiguration.activityType) }
    }
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        note { $0.collected.formUnion(collectedTypes) }
    }
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {
        note { $0.collectedEvents += 1 }
    }
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didBegin workoutActivity: HKWorkoutActivity) {
        note { $0.builderBegan.append(workoutActivity.uuid) }
    }
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didEnd workoutActivity: HKWorkoutActivity) {
        note { $0.builderEnded.append(workoutActivity.uuid) }
    }

    var changes: [[Int]] { log.current.changes.map { [$0.from, $0.to] } }
}

/// A session for app A with a manual clock at 06:00 D0, its live builder and data source.
struct LiveRig {
    let store: HKHealthStore
    let clock: ManualClock
    let session: HKWorkoutSession
    let builder: HKLiveWorkoutBuilder
    let recorder = SessionRecorder()

    init(_ type: HKWorkoutActivityType = .running, store: HKHealthStore? = nil, clock: ManualClock? = nil) async throws {
        let store = try await { () async throws -> HKHealthStore in
            if let store { return store }
            return try await T.workoutStore()
        }()
        let clock = clock ?? ManualClock(T.at(0, 6))
        store.daemon.clock = { clock.date }
        self.store = store
        self.clock = clock
        let configuration = T.configuration(type)
        session = try HKWorkoutSession(healthStore: store, configuration: configuration)
        builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
        builder.ycodeTickInterval = 3600                  // no timer ticks: data comes at state changes
        session.delegate = recorder
        builder.delegate = recorder
        session.delegateQueue.setSpecific(key: onDelegateQueue, value: "session")
        builder.callbackQueue.setSpecific(key: onDelegateQueue, value: "builder")
    }

    func at(_ h: Int, _ m: Int) { clock.set(T.at(0, h, m)) }

    /// The L3 run: start 06:00, pause 06:10, resume 06:12, stop and end 06:30.
    func goldenRun(collect: Bool = true) async throws {
        at(6, 0)
        session.startActivity(with: clock.date)
        if collect { try await builder.beginCollection(at: clock.date) }
        at(6, 10)
        session.pause()
        at(6, 12)
        session.resume()
        at(6, 30)
        session.stopActivity(with: clock.date)
        session.end()
    }
}

@Suite("C-SESSION interface.md §5.4")
struct SessionTests {
    @Test("§5.4 L3 transitions 1→2→4→2→3 on a private queue, no visible 6 between stop and end")
    func goldenTransitions() async throws {
        let rig = try await LiveRig()
        // Room for end()'s flush to the store on a slow runner: a stop report
        // that fired before end() would show a 6 and fail the check below.
        rig.session.stopReportDelay = 0.5
        #expect(rig.session.state == .notStarted && rig.session.type == .primary)
        rig.at(6, 0)
        rig.session.startActivity(with: nil)
        #expect(rig.session.state == .running && rig.session.startDate == T.at(0, 6))
        rig.at(6, 10)
        rig.session.pause()
        #expect(rig.session.state == .paused)
        rig.at(6, 12)
        rig.session.resume()
        rig.at(6, 30)
        rig.session.stopActivity(with: nil)
        #expect(rig.session.state == .stopped)
        rig.session.end()
        #expect(rig.session.state == .ended && rig.session.endDate == T.at(0, 6, 30))
        #expect(await eventually { rig.recorder.changes.count == 4 })
        try await Task.sleep(nanoseconds: 700_000_000)        // past the stop report delay
        #expect(rig.recorder.changes == [[1, 2], [2, 4], [4, 2], [2, 3]])
        #expect(rig.recorder.log.current.changes.map(\.date) == [T.at(0, 6), T.at(0, 6, 10), T.at(0, 6, 12), T.at(0, 6, 30)])
        #expect(rig.recorder.log.current.events == [.pause, .resume])
        #expect(rig.recorder.log.current.offQueue == 0)
    }

    @Test("§5.4 the live builder collects active energy and distance; duration ≈ elapsed time (1680 s)")
    func goldenLiveWorkout() async throws {
        let rig = try await LiveRig()
        let distance = T.distance
        // the builder golden's rates: 300 kcal and 5000 m per 30 minutes
        rig.builder.dataSource?.ycodeSetSyntheticRate(HKQuantity(unit: .meter(), doubleValue: 5000.0 / 30), for: distance)
        #expect(rig.builder.dataSource?.typesToCollect == [T.energy, distance])
        rig.at(6, 0)
        rig.session.startActivity(with: rig.clock.date)
        try await rig.builder.beginCollection(at: rig.clock.date)
        rig.at(6, 10)
        rig.session.pause()
        rig.at(6, 12)
        rig.session.resume()
        rig.at(6, 20)
        #expect(rig.builder.elapsedTime == 1080)
        rig.at(6, 30)
        rig.session.stopActivity(with: rig.clock.date)
        rig.session.end()
        let elapsed = rig.builder.elapsedTime
        #expect(elapsed == 1680)
        try await rig.builder.endCollection(at: try #require(rig.session.endDate))
        let w = try #require(try await rig.builder.finishWorkout())
        #expect(w.duration == elapsed)
        #expect(w.workoutEvents?.map(\.type) == [.pause, .resume])
        #expect(close(w.statistics(for: T.energy)?.sumQuantity()?.doubleValue(for: T.kcal), 280, 1e-9))
        #expect(close(w.statistics(for: distance)?.sumQuantity()?.doubleValue(for: .meter()), 4666.67, 1e-6))
        #expect(w.workoutActivities.count == 1 && w.workoutActivities.first?.uuid == rig.session.currentActivity.uuid)
        #expect(w.sourceRevision.source.bundleIdentifier == T.clientA.bundleIdentifier)
        // the generated samples: written under the system source, associated with the workout
        let energy = try await rig.store.samples(T.energy, HKQuery.predicateForObjects(from: w))
        #expect(!energy.isEmpty)
        #expect(energy.allSatisfy { $0.sourceRevision.source.bundleIdentifier == HKLiveWorkoutDataSource.ycodeSystemClient.bundleIdentifier })
        #expect(energy.allSatisfy { $0.startDate >= T.at(0, 6, 12) || $0.endDate <= T.at(0, 6, 10) })   // none while paused
        #expect(await eventually { rig.recorder.log.current.collected == [T.energy, distance] })
        #expect(rig.recorder.log.current.collectedEvents == 2)
        #expect(rig.recorder.log.current.offQueue == 0)
    }

    @Test("§5.4 default synthetic rates follow the activity's distance type")
    func dataSourceDefaults() async throws {
        let store = try await T.workoutStore()
        let cycling = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: T.configuration(.cycling))
        #expect(cycling.typesToCollect == [T.energy, T.cycling])
        cycling.disableCollection(for: T.cycling)
        cycling.enableCollection(for: T.heartRate, predicate: nil)
        #expect(cycling.typesToCollect == [T.energy, T.heartRate])
        #expect(HKLiveWorkoutDataSource().typesToCollect.isEmpty)
        // running defaults: 10 kcal and 160 m per running minute
        let rig = try await LiveRig()
        try await rig.goldenRun()
        try await rig.builder.endCollection(at: T.at(0, 6, 30))
        let w = try #require(try await rig.builder.finishWorkout())
        #expect(close(w.statistics(for: T.energy)?.sumQuantity()?.doubleValue(for: T.kcal), 280, 1e-9))
        #expect(close(w.statistics(for: T.distance)?.sumQuantity()?.doubleValue(for: .meter()), 4480, 1e-9))
    }

    @Test("§5.4 recoverActiveWorkoutSession: nil when nothing is active, else the app's session")
    func recovery() async throws {
        let rig = try await LiveRig()
        #expect(try await rig.store.recoverActiveWorkoutSession() == nil)
        rig.session.prepare()
        #expect(rig.session.state == .prepared)
        #expect(try await rig.store.recoverActiveWorkoutSession() === rig.session)
        let other = HKHealthStore(ycodeDaemon: rig.store.daemon, client: T.clientB)
        #expect(try await other.recoverActiveWorkoutSession() == nil)       // per app
        let viaCompletion = Locked<HKWorkoutSession?>(nil)
        let done = Locked(false)
        rig.store.recoverActiveWorkoutSession { s, _ in
            viaCompletion.withLock { $0 = s }
            done.withLock { $0 = true }
        }
        #expect(await eventually { done.current })
        #expect(viaCompletion.current === rig.session)
        rig.session.end()
        #expect(try await rig.store.recoverActiveWorkoutSession() == nil)
    }

    @Test("§5.4 starting another session ends the first with code 8")
    func anotherSession() async throws {
        let rig = try await LiveRig()
        rig.session.startActivity(with: nil)
        let second = try HKWorkoutSession(healthStore: rig.store, configuration: T.configuration(.walking))
        second.startActivity(with: nil)
        #expect(await eventually { rig.recorder.log.current.errors.count == 1 })
        #expect(rig.recorder.log.current.errors.first?.code.rawValue == 8)
        #expect(rig.session.state == .ended && second.state == .running)
        #expect(await eventually { rig.recorder.changes.last == [2, 3] })
        #expect(try await rig.store.recoverActiveWorkoutSession() === second)
        // another app's session does not interfere
        let b = HKHealthStore(ycodeDaemon: rig.store.daemon, client: T.clientB)
        try HKWorkoutSession(healthStore: b, configuration: T.configuration(.walking)).startActivity(with: nil)
        #expect(second.state == .running)
        second.end()
    }

    @Test("§5.4 prepare, and calls that do not fit the state are ignored")
    func invalidTransitions() async throws {
        let rig = try await LiveRig()
        rig.session.pause()
        rig.session.resume()
        rig.session.stopActivity(with: nil)
        #expect(rig.session.state == .notStarted)
        rig.session.prepare()
        rig.session.prepare()
        rig.session.startActivity(with: nil)
        rig.session.startActivity(with: nil)
        rig.session.resume()
        #expect(rig.session.state == .running)
        rig.session.end()
        rig.session.end()
        rig.session.startActivity(with: nil)
        #expect(rig.session.state == .ended)
        #expect(await eventually { rig.recorder.changes.count == 3 })
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(rig.recorder.changes == [[1, 5], [5, 2], [2, 3]])
        #expect(rig.recorder.log.current.events.isEmpty)
    }

    @Test("§5.4 a stop on its own is reported (6), then the end from stopped")
    func stopAlone() async throws {
        let rig = try await LiveRig()
        rig.session.stopReportDelay = 0.05
        rig.session.startActivity(with: nil)
        rig.at(6, 20)
        rig.session.stopActivity(with: nil)
        #expect(await eventually { rig.recorder.changes == [[1, 2], [2, 6]] })
        rig.at(6, 25)
        rig.session.end()
        #expect(await eventually { rig.recorder.changes == [[1, 2], [2, 6], [6, 3]] })
        #expect(rig.session.endDate == T.at(0, 6, 20))                  // ends at the stop date
        rig.session.pause()
        #expect(rig.session.state == .ended)
    }

    @Test("§5.4 activities begun and ended on the session reach both delegates and the workout")
    func liveActivities() async throws {
        let rig = try await LiveRig(.swimBikeRun)
        rig.at(6, 0)
        rig.session.startActivity(with: rig.clock.date)
        try await rig.builder.beginCollection(at: rig.clock.date)
        rig.session.beginNewActivity(configuration: T.configuration(.running), date: T.at(0, 6), metadata: ["Leg": 1])
        #expect(rig.session.currentActivity.workoutConfiguration.activityType == .running)
        #expect(rig.builder.currentWorkoutActivity?.workoutConfiguration.activityType == .running)
        rig.at(6, 10)
        rig.session.beginNewActivity(configuration: T.configuration(.cycling), date: T.at(0, 6, 10), metadata: nil)
        rig.at(6, 30)
        rig.session.endCurrentActivity(on: T.at(0, 6, 30))
        #expect(rig.builder.currentWorkoutActivity == nil)
        #expect(rig.session.currentActivity.workoutConfiguration.activityType == .swimBikeRun)
        rig.session.stopActivity(with: rig.clock.date)
        rig.session.end()
        try await rig.builder.endCollection(at: T.at(0, 6, 30))
        let w = try #require(try await rig.builder.finishWorkout())
        let acts = w.workoutActivities
        try #require(acts.count == 2)
        #expect(acts.map(\.workoutConfiguration.activityType) == [.running, .cycling])
        #expect(acts[0].metadata?["Leg"] as? Int == 1)
        #expect(acts.map(\.duration) == [600, 1200])
        // swim-bike-run has no default distance rate: energy only, 10 kcal per minute
        #expect(close(acts[0].statistics(for: T.energy)?.sumQuantity()?.doubleValue(for: T.kcal), 100, 1e-9))
        #expect(close(acts[1].statistics(for: T.energy)?.sumQuantity()?.doubleValue(for: T.kcal), 200, 1e-9))
        #expect(await eventually { rig.recorder.log.current.ended.count == 2 })
        let log = rig.recorder.log.current
        #expect(log.began == [.running, .cycling] && log.ended == [.running, .cycling])
        #expect(log.builderBegan == acts.map(\.uuid) && log.builderEnded == acts.map(\.uuid))
        #expect(log.offQueue == 0)
    }

    @Test("§5.4 with shouldCollectWorkoutEvents off the pause stays out of the workout")
    func noSessionEvents() async throws {
        let rig = try await LiveRig()
        rig.builder.shouldCollectWorkoutEvents = false
        try await rig.goldenRun()
        try await rig.builder.endCollection(at: T.at(0, 6, 30))
        let w = try #require(try await rig.builder.finishWorkout())
        #expect(w.workoutEvents?.isEmpty ?? true)
        #expect(w.duration == 1800)
        // the data source still stopped while paused
        #expect(close(w.statistics(for: T.energy)?.sumQuantity()?.doubleValue(for: T.kcal), 280, 1e-9))
    }

    @Test("§5.4 the timer generates data while running")
    func ticks() async throws {
        let rig = try await LiveRig()
        rig.builder.ycodeTickInterval = 0.02
        rig.at(6, 0)
        rig.session.startActivity(with: rig.clock.date)
        try await rig.builder.beginCollection(at: rig.clock.date)
        rig.at(6, 5)
        #expect(await eventually { rig.builder.statistics(for: T.energy) != nil })
        #expect(close(rig.builder.statistics(for: T.energy)?.sumQuantity()?.doubleValue(for: T.kcal), 50, 1e-9))
        rig.session.end()
        try await rig.builder.endCollection(at: T.at(0, 6, 5))
        #expect(try await rig.builder.finishWorkout()?.duration == 300)
    }

    @Test("§5.4 an invalid configuration fails the session's init with code 3")
    func invalidConfiguration() async throws {
        let store = try await T.workoutStore()
        let c = T.configuration(.swimming)
        c.lapLength = HKQuantity(unit: T.count, doubleValue: 3)
        await expectCode(3) { _ = try HKWorkoutSession(healthStore: store, configuration: c) }
    }
}
