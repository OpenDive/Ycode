import Foundation
import Testing
@testable import HealthKit

// C-WORKOUT (`plan.md` §4): the workout builder, activities, routes and series of
// `interface.md` §5.1–§5.3, with the golden values of `plan.md` §3.2 ("workout builder").

extension T {
    static var route: HKSeriesType { HKSeriesType.workoutRoute() }
    static var heartbeat: HKSeriesType { HKSeriesType.heartbeat() }
    static var cycling: HKQuantityType { q(.distanceCycling) }
    static let kcal = HKUnit.kilocalorie()
    static let perSecond = HKUnit(from: "count/s")

    /// A fresh store for app A with workouts, routes and heartbeat series granted.
    static func workoutStore(_ daemon: YcodeHealthDaemon? = nil) async throws -> HKHealthStore {
        let store = HKHealthStore(ycodeDaemon: try daemon ?? T.daemon(), client: T.clientA)
        let extra: Set<HKSampleType> = [route, heartbeat, cycling]
        try await store.grant(share: allShare.union(extra), read: allRead.union(extra.map { $0 as HKObjectType }))
        return store
    }

    static func configuration(_ type: HKWorkoutActivityType, _ location: HKWorkoutSessionLocationType = .outdoor)
        -> HKWorkoutConfiguration {
        let c = HKWorkoutConfiguration()
        c.activityType = type
        c.locationType = location
        return c
    }

    static func event(_ type: HKWorkoutEventType, _ date: Date) -> HKWorkoutEvent {
        HKWorkoutEvent(type: type, dateInterval: DateInterval(start: date, duration: 0), metadata: nil)
    }

    /// The golden samples: 300 kcal and 5000 m over 06:00–06:30, heart rate 150/min at 06:15.
    static func goldenSamples() -> [HKQuantitySample] {
        [qs(energy, 300, kcal, at(0, 6), at(0, 6, 30)), qs(distance, 5000, .meter(), at(0, 6), at(0, 6, 30)),
         qs(heartRate, 150, bpm, at(0, 6, 15))]
    }
}

/// The value of a quantity in a unit (nil stays nil).
private func value(_ q: HKQuantity?, _ unit: HKUnit) -> Double? { q?.doubleValue(for: unit) }

@Suite("C-WORKOUT interface.md §5.1–§5.3")
struct WorkoutTests {
    /// The golden run of `interface.md` §5.2 up to `endCollection`.
    static func goldenBuilder(_ store: HKHealthStore) async throws -> HKWorkoutBuilder {
        let b = HKWorkoutBuilder(healthStore: store, configuration: T.configuration(.running), device: nil)
        try await b.beginCollection(at: T.at(0, 6))
        try await b.addSamples(T.goldenSamples())
        try await b.addWorkoutEvents([T.event(.pause, T.at(0, 6, 10)), T.event(.resume, T.at(0, 6, 12))])
        try await b.addMetadata(["YcodeProbe": "golden"])
        try await b.endCollection(at: T.at(0, 6, 30))
        return b
    }

    static func expectGoldenStatistics(_ stats: (HKQuantityType) -> HKStatistics?,
                                       sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(close(value(stats(T.energy)?.sumQuantity(), T.kcal), 280, 1e-9), sourceLocation: sourceLocation)
        #expect(close(value(stats(T.distance)?.sumQuantity(), .meter()), 4666.67, 1e-6), sourceLocation: sourceLocation)
        let hr = stats(T.heartRate)
        for q in [hr?.averageQuantity(), hr?.minimumQuantity(), hr?.maximumQuantity()] {
            #expect(close(value(q, T.perSecond), 2.5, 1e-12), sourceLocation: sourceLocation)
            #expect(close(value(q, T.bpm), 150, 1e-12), sourceLocation: sourceLocation)
        }
    }

    @Test("§5.2 golden run: elapsed 1080 s at 06:20, duration 1680 s, 2 events, 1 activity")
    func goldenRun() async throws {
        let store = try await T.workoutStore()
        let b = try await Self.goldenBuilder(store)
        #expect(b.elapsedTime(at: T.at(0, 6, 20)) == 1080)
        #expect(b.elapsedTime(at: T.at(0, 6, 30)) == 1680)
        #expect(b.elapsedTime(at: T.at(0, 7)) == 1680)            // clamped to the end date
        #expect(b.elapsedTime(at: T.at(0, 6, 11)) == 600)         // paused at 06:10
        #expect(b.elapsedTime(at: T.at(0, 5)) == 0)
        let w = try #require(try await b.finishWorkout())
        #expect(w.duration == 1680)
        #expect(w.startDate == T.at(0, 6) && w.endDate == T.at(0, 6, 30))
        #expect(w.workoutActivityType == .running)
        #expect(w.workoutEvents?.map(\.type) == [.pause, .resume])
        #expect(w.workoutActivities.count == 1)
        Self.expectGoldenStatistics { w.statistics(for: $0) }
        #expect(Set(w.allStatistics.keys) == [T.energy, T.distance, T.heartRate])
    }

    @Test("§5.2 statistics are prorated to active time: 280 kcal, 4666.67 m, heart rate 2.5 count/s")
    func proratedStatistics() async throws {
        let b = try await Self.goldenBuilder(try await T.workoutStore())
        Self.expectGoldenStatistics { b.statistics(for: $0) }
        #expect(b.allStatistics.count == 3)
        // in the builder's collection interval
        #expect(b.statistics(for: T.energy)?.startDate == T.at(0, 6) && b.statistics(for: T.energy)?.endDate == T.at(0, 6, 30))
        #expect(b.statistics(for: T.steps) == nil)
    }

    @Test("§5.1 a single-activity workout has one activity spanning it")
    func singleActivity() async throws {
        let b = try await Self.goldenBuilder(try await T.workoutStore())
        #expect(b.workoutActivities.isEmpty)                      // none added
        let w = try #require(try await b.finishWorkout())
        let a = try #require(w.workoutActivities.first)
        #expect(a.startDate == w.startDate && a.endDate == w.endDate)
        #expect(a.duration == 1680)
        #expect(a.workoutConfiguration.activityType == .running && a.workoutConfiguration.locationType == .outdoor)
        #expect(a.workoutEvents.count == 2)
        Self.expectGoldenStatistics { a.statistics(for: $0) }
    }

    @Test("§5.2 builder metadata ends up on the workout (HKIndoorWorkout = NO, app keys)")
    func metadata() async throws {
        let store = try await T.workoutStore()
        let b = try await Self.goldenBuilder(store)
        #expect(b.metadata[HKMetadataKeyIndoorWorkout] as? Bool == false)
        let w = try #require(try await b.finishWorkout())
        #expect(w.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == false)
        #expect(w.metadata?["YcodeProbe"] as? String == "golden")
        // indoor and swimming configurations seed their keys
        let c = T.configuration(.swimming, .indoor)
        c.swimmingLocationType = .pool
        c.lapLength = HKQuantity(unit: .meter(), doubleValue: 25)
        let s = HKWorkoutBuilder(healthStore: store, configuration: c, device: nil)
        #expect(s.metadata[HKMetadataKeyIndoorWorkout] as? Bool == true)
        #expect(s.metadata[HKMetadataKeySwimmingLocationType] as? Int == HKWorkoutSwimmingLocationType.pool.rawValue)
        #expect((s.metadata[HKMetadataKeyLapLength] as? HKQuantity)?.doubleValue(for: .meter()) == 25)
        #expect(HKWorkoutBuilder(healthStore: store, configuration: T.configuration(.running, .unknown), device: nil)
            .metadata[HKMetadataKeyIndoorWorkout] == nil)
    }

    @Test("§5.2 added samples are saved and associated with the workout")
    func association() async throws {
        let store = try await T.workoutStore()
        let b = try await Self.goldenBuilder(store)
        #expect(try await store.count(T.energy) == 1)            // saved when added
        let w = try #require(try await b.finishWorkout())
        let from = HKQuery.predicateForObjects(from: w)
        #expect(try await store.count(T.energy, from) == 1)
        #expect(try await store.count(T.distance, from) == 1)
        #expect(try await store.count(T.heartRate, from) == 1)
        // the stored workout reads back with its duration, events, activity and statistics
        let stored = try #require(try await store.samples(HKObjectType.workoutType()).first as? HKWorkout)
        #expect(stored.uuid == w.uuid && stored.duration == 1680 && stored.workoutEvents?.count == 2)
        #expect(stored.workoutActivities.map(\.uuid) == w.workoutActivities.map(\.uuid))
        Self.expectGoldenStatistics { stored.statistics(for: $0) }
        #expect(try await store.count(HKObjectType.workoutType(), HKQuery.predicateForWorkouts(with: .running)) == 1)
        // deleting the workout keeps the samples (`queries.md` §8)
        try await store.delete(stored)
        #expect(try await store.count(T.energy) == 1)
        #expect(try await store.count(T.energy, from) == 0)
    }

    @Test("§5.2 the deprecated totals read the builder's statistics")
    func deprecatedTotals() async throws {
        let w = try #require(try await Self.goldenBuilder(try await T.workoutStore()).finishWorkout())
        let legacy: (HKWorkout) -> (HKQuantity?, HKQuantity?) = { w in
            @available(*, deprecated) func read() -> (HKQuantity?, HKQuantity?) { (w.totalEnergyBurned, w.totalDistance) }
            return read()
        }
        let (energy, distance) = legacy(w)
        #expect(close(value(energy, T.kcal), 280, 1e-9))
        #expect(close(value(distance, .meter()), 4666.67, 1e-6))
    }

    @Test("§5.1 legacy constructors: totals become statistics, one activity spans the workout")
    func legacyConstructor() throws {
        let events = [T.event(.pause, T.at(0, 6, 10)), T.event(.resume, T.at(0, 6, 12))]
        let w = HKWorkout(activityType: .cycling, start: T.at(0, 6), end: T.at(0, 6, 30), workoutEvents: events,
                          totalEnergyBurned: HKQuantity(unit: T.kcal, doubleValue: 300),
                          totalDistance: HKQuantity(unit: .meter(), doubleValue: 9000), metadata: [HKMetadataKeyIndoorWorkout: true])
        #expect(w.duration == 1680)
        #expect(value(w.statistics(for: T.energy)?.sumQuantity(), T.kcal) == 300)
        #expect(value(w.statistics(for: T.cycling)?.sumQuantity(), .meter()) == 9000)
        #expect(w.statistics(for: T.distance) == nil)
        let a = try #require(w.workoutActivities.first)
        #expect(w.workoutActivities.count == 1 && a.duration == 1680 && a.workoutEvents.count == 2)
        #expect(a.startDate == w.startDate && a.endDate == w.endDate)
        #expect(a.workoutConfiguration.activityType == .cycling && a.workoutConfiguration.locationType == .indoor)
    }

    @Test("§5.1 activities: each with its own configuration, events, active time and statistics")
    func multipleActivities() async throws {
        let store = try await T.workoutStore()
        let b = HKWorkoutBuilder(healthStore: store, configuration: T.configuration(.swimBikeRun), device: nil)
        try await b.beginCollection(at: T.at(0, 6))
        let swim = HKWorkoutActivity(workoutConfiguration: T.configuration(.swimming), start: T.at(0, 6), end: T.at(0, 6, 10),
                                     metadata: ["Leg": 1])
        let bike = HKWorkoutActivity(workoutConfiguration: T.configuration(.cycling), start: T.at(0, 6, 10), end: nil, metadata: nil)
        try await b.addWorkoutActivity(swim)
        try await b.addWorkoutActivity(bike)
        // overlapping, duplicate and early activities are refused
        await expectCode(3) {
            try await b.addWorkoutActivity(HKWorkoutActivity(workoutConfiguration: T.configuration(.walking),
                                                             start: T.at(0, 6, 5), end: T.at(0, 6, 8), metadata: nil))
        }
        await expectCode(3) { try await b.addWorkoutActivity(swim) }
        await expectCode(3) {
            try await b.addWorkoutActivity(HKWorkoutActivity(workoutConfiguration: T.configuration(.walking),
                                                             start: T.at(0, 5), end: T.at(0, 5, 30), metadata: nil))
        }
        await expectCode(3) { try await b.updateActivity(uuid: UUID(), end: T.at(0, 7)) }
        try await b.addSamples([T.qs(T.energy, 300, T.kcal, T.at(0, 6), T.at(0, 6, 30)),
                                T.qs(T.cycling, 6000, .meter(), T.at(0, 6, 10), T.at(0, 6, 30))])
        try await b.addWorkoutEvents([T.event(.pause, T.at(0, 6, 20)), T.event(.resume, T.at(0, 6, 25)),
                                      T.event(.lap, T.at(0, 6, 5))])
        try await b.updateActivity(uuid: bike.uuid, end: T.at(0, 6, 30))
        try await b.updateActivity(uuid: swim.uuid, adding: ["Pool": "outdoor"])
        #expect(b.workoutActivities.map(\.uuid) == [swim.uuid, bike.uuid])
        #expect(b.workoutActivities[1].endDate == T.at(0, 6, 30))
        try await b.endCollection(at: T.at(0, 6, 30))
        let w = try #require(try await b.finishWorkout())
        #expect(w.workoutActivityType == .swimBikeRun && w.duration == 1500)
        let acts = w.workoutActivities
        try #require(acts.count == 2)
        #expect(acts[0].uuid == swim.uuid && acts[0].duration == 600 && acts[0].workoutEvents.map(\.type) == [.lap])
        #expect(acts[0].metadata?["Leg"] as? Int == 1 && acts[0].metadata?["Pool"] as? String == "outdoor")
        #expect(acts[1].workoutConfiguration.activityType == .cycling && acts[1].duration == 900)
        #expect(acts[1].workoutEvents.map(\.type) == [.pause, .resume])
        // 300 kcal over 30 min: 100 in the first leg; 25 active of 30 minutes in all
        #expect(close(value(acts[0].statistics(for: T.energy)?.sumQuantity(), T.kcal), 100, 1e-9))
        #expect(close(value(acts[1].statistics(for: T.energy)?.sumQuantity(), T.kcal), 150, 1e-9))
        #expect(close(value(w.statistics(for: T.energy)?.sumQuantity(), T.kcal), 250, 1e-9))
        // 6000 m over 06:10–06:30 with 5 minutes paused
        #expect(close(value(acts[1].statistics(for: T.cycling)?.sumQuantity(), .meter()), 4500, 1e-9))
        #expect(acts[0].statistics(for: T.cycling) == nil)
    }

    @Test("§5.2 calls out of order, events outside the interval and discarding complete with code 3")
    func lifecycle() async throws {
        let store = try await T.workoutStore()
        let b = HKWorkoutBuilder(healthStore: store, configuration: T.configuration(.walking), device: nil)
        await expectCode(3) { try await b.addSamples(T.goldenSamples()) }        // not begun
        await expectCode(3) { try await b.endCollection(at: T.at(0, 7)) }
        await expectCode(3) { _ = try await b.finishWorkout() }
        try await b.beginCollection(at: T.at(0, 6))
        await expectCode(3) { try await b.beginCollection(at: T.at(0, 6)) }       // twice
        await expectCode(3) { try await b.addWorkoutEvents([T.event(.marker, T.at(0, 5))]) }
        await expectCode(3) { try await b.endCollection(at: T.at(0, 5)) }         // before the start
        await expectCode(3) { _ = try await b.finishWorkout() }                   // not ended
        await expectCode(3) { try await b.addMetadata(["Bad": [1, 2]]) }          // invalid value class
        try await b.endCollection(at: T.at(0, 7))
        await expectCode(3) { try await b.addWorkoutEvents([T.event(.marker, T.at(0, 8))]) }
        try await b.addSamples([T.qs(T.energy, 10, T.kcal, T.at(0, 6), T.at(0, 6, 1))])   // late data is accepted
        b.discardWorkout()
        await expectCode(3) { try await b.addSamples(T.goldenSamples()) }
        await expectCode(3) { _ = try await b.finishWorkout() }
        #expect(try await store.count(HKObjectType.workoutType()) == 0)
        #expect(try await store.count(T.energy) == 1)                            // added samples stay saved
        #expect(b.statistics(for: T.energy) != nil)
    }

    @Test("§5.2 finishing needs share authorization for workouts (code 5 before asking)")
    func finishNeedsAuthorization() async throws {
        let store = HKHealthStore(ycodeDaemon: try T.daemon(), client: T.clientA)
        try await store.grant(share: [T.energy], read: [T.energy])
        let b = HKWorkoutBuilder(healthStore: store, configuration: T.configuration(.running), device: nil)
        try await b.beginCollection(at: T.at(0, 6))
        await expectCode(5) { try await b.addSamples([T.qs(T.heartRate, 150, T.bpm, T.at(0, 6, 15))]) }
        try await b.addSamples([T.qs(T.energy, 10, T.kcal, T.at(0, 6), T.at(0, 6, 1))])
        try await b.endCollection(at: T.at(0, 6, 30))
        await expectCode(5) { _ = try await b.finishWorkout() }
        // still ended: granting and retrying works
        try await store.grant(share: [HKObjectType.workoutType()], read: [HKObjectType.workoutType()])
        let w = try #require(try await b.finishWorkout())
        #expect(w.duration == 1800)
    }

    @Test("§5.1 configuration, activity and workout round-trip through secure coding")
    func secureCoding() async throws {
        let w = try #require(try await Self.goldenBuilder(try await T.workoutStore()).finishWorkout())
        let data = try NSKeyedArchiver.archivedData(withRootObject: w, requiringSecureCoding: true)
        let back = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: HKWorkout.self, from: data))
        #expect(back.uuid == w.uuid && back.duration == 1680 && back.workoutActivities.count == 1)
        Self.expectGoldenStatistics { back.statistics(for: $0) }
        let a = try #require(w.workoutActivities.first)
        let ad = try NSKeyedArchiver.archivedData(withRootObject: a, requiringSecureCoding: true)
        #expect(try NSKeyedUnarchiver.unarchivedObject(ofClass: HKWorkoutActivity.self, from: ad) == a)
        let c = T.configuration(.swimming, .indoor)
        c.lapLength = HKQuantity(unit: .meter(), doubleValue: 50)
        let cd = try NSKeyedArchiver.archivedData(withRootObject: c, requiringSecureCoding: true)
        let cb = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: HKWorkoutConfiguration.self, from: cd))
        #expect(cb.activityType == .swimming && cb.locationType == .indoor && cb.lapLength?.doubleValue(for: .meter()) == 50)
    }

    @Test("§5.2 the finished workout survives a daemon restart")
    func persistence() async throws {
        let url = T.tempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let id: UUID
        do {
            let daemon = try YcodeHealthDaemon(databaseURL: url)
            let w = try #require(try await Self.goldenBuilder(try await T.workoutStore(daemon)).finishWorkout())
            id = w.uuid
            daemon.close()
        }
        let store = HKHealthStore(ycodeDaemon: try YcodeHealthDaemon(databaseURL: url), client: T.clientA)
        let w = try #require(try await store.samples(HKObjectType.workoutType()).first as? HKWorkout)
        #expect(w.uuid == id && w.duration == 1680 && w.workoutActivities.count == 1)
        Self.expectGoldenStatistics { w.statistics(for: $0) }
        #expect(try await store.count(T.energy, HKQuery.predicateForObjects(from: w)) == 1)
    }
}
