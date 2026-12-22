import Foundation
import Testing
@testable import HealthKit

// C-WORKOUT (`plan.md` §4), routes and series of `interface.md` §5.3. The route is
// the golden one of `plan.md` §3.1 (three points, 06:00/06:05/06:10).

extension T {
    /// 10.000/20.000/5 m @06:00, 10.001/20.001/6 m @06:05, 10.002/20.002/7 m @06:10.
    static func goldenRoute() -> [CLLocation] {
        (0..<3).map { i in
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: 10 + 0.001 * Double(i), longitude: 20 + 0.001 * Double(i)),
                       altitude: 5 + Double(i), horizontalAccuracy: 3, verticalAccuracy: 4, course: 90, courseAccuracy: 5,
                       speed: 2.5, speedAccuracy: 0.5, timestamp: at(0, 6, 5 * i))
        }
    }
}

extension HKHealthStore {
    /// Run a route query; every handler call's locations and `done` flag.
    func routeCalls(_ route: HKWorkoutRoute, _ interval: DateInterval? = nil) async throws -> [([CLLocation], Bool)] {
        let box = Locked<(calls: [([CLLocation], Bool)], error: (any Error)?)>(([], nil))
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            let handler: HKWorkoutRouteQuery.DataHandler = { _, locations, done, e in
                box.withLock { $0.calls.append((locations ?? [], done)); $0.error = e }
                if done { k.resume() }
            }
            execute(interval.map { HKWorkoutRouteQuery(route: route, dateInterval: $0, dataHandler: handler) }
                    ?? HKWorkoutRouteQuery(route: route, dataHandler: handler))
        }
        if let e = box.current.error { throw e }
        return box.current.calls
    }

    func heartbeats(_ series: HKHeartbeatSeriesSample) async throws -> [(TimeInterval, Bool, Bool)] {
        let box = Locked<(beats: [(TimeInterval, Bool, Bool)], error: (any Error)?)>(([], nil))
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            execute(HKHeartbeatSeriesQuery(heartbeatSeries: series) { _, t, gap, done, e in
                box.withLock { $0.beats.append((t, gap, done)); $0.error = e }
                if done { k.resume() }
            })
        }
        if let e = box.current.error { throw e }
        return box.current.beats
    }

    func seriesQuantities(_ type: HKQuantityType, _ predicate: NSPredicate? = nil, includeSample: Bool = false,
                          bySample: Bool = false) async throws -> [(HKQuantity?, DateInterval?, HKQuantitySample?, Bool)] {
        let box = Locked<(items: [(HKQuantity?, DateInterval?, HKQuantitySample?, Bool)], error: (any Error)?)>(([], nil))
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            let q = HKQuantitySeriesSampleQuery(quantityType: type, predicate: predicate) { _, quantity, interval, sample, done, e in
                box.withLock { $0.items.append((quantity, interval, sample, done)); $0.error = e }
                if done { k.resume() }
            }
            q.includeSample = includeSample
            q.orderByQuantitySampleStartDate = bySample
            execute(q)
        }
        if let e = box.current.error { throw e }
        return box.current.items
    }
}

@Suite("C-WORKOUT interface.md §5.3 routes and series")
struct SeriesTests {
    static func savedWorkout(_ store: HKHealthStore) async throws -> HKWorkout {
        let w = HKWorkout(activityType: .running, start: T.at(0, 6), end: T.at(0, 6, 30))
        try await store.save(w)
        return w
    }

    @Test("§5.3 route builder: count 3, associated with the workout, exact round trip in time order")
    func goldenRoute() async throws {
        let store = try await T.workoutStore()
        let w = try await Self.savedWorkout(store)
        let builder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        let points = T.goldenRoute()
        try await builder.insertRouteData([points[2]])                   // out of order on purpose
        try await builder.insertRouteData([points[0], points[1]])
        try await builder.addMetadata(["YcodeRoute": "golden"])
        let route = try await builder.finishRoute(with: w, metadata: [HKMetadataKeyWorkoutBrandName: "Ycode"])
        #expect(route.count == 3)
        #expect(route.startDate == T.at(0, 6) && route.endDate == T.at(0, 6, 10))
        #expect(route.metadata?["YcodeRoute"] as? String == "golden" && route.metadata?[HKMetadataKeyWorkoutBrandName] as? String == "Ycode")
        // associated with the workout, stored with its count
        let found = try await store.samples(T.route, HKQuery.predicateForObjects(from: w))
        #expect(found.map(\.uuid) == [route.uuid])
        #expect((found.first as? HKWorkoutRoute)?.count == 3)
        // one call, done YES, the three points back exactly
        let calls = try await store.routeCalls(route)
        #expect(calls.count == 1 && calls[0].1)
        let back = calls[0].0
        try #require(back.count == 3)
        for (a, b) in zip(back, points) {
            #expect(a.coordinate.latitude == b.coordinate.latitude && a.coordinate.longitude == b.coordinate.longitude)
            #expect(a.altitude == b.altitude && a.timestamp == b.timestamp)
            #expect(a.horizontalAccuracy == 3 && a.verticalAccuracy == 4 && a.course == 90 && a.speed == 2.5)
            #expect(a.courseAccuracy == 5 && a.speedAccuracy == 0.5)
        }
    }

    @Test("§5.3 route query with a date interval returns the locations inside it")
    func routeInterval() async throws {
        let store = try await T.workoutStore()
        let w = try await Self.savedWorkout(store)
        let builder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        try await builder.insertRouteData(T.goldenRoute())
        let route = try await builder.finishRoute(with: w, metadata: nil)
        let calls = try await store.routeCalls(route, DateInterval(start: T.at(0, 6, 5), end: T.at(0, 6, 20)))
        #expect(calls.flatMap(\.0).map(\.timestamp) == [T.at(0, 6, 5), T.at(0, 6, 10)])
        let none = try await store.routeCalls(route, DateInterval(start: T.at(0, 7), end: T.at(0, 8)))
        #expect(none.count == 1 && none[0].0.isEmpty && none[0].1)
    }

    @Test("§5.3 long routes arrive in several calls, the last with done")
    func routeBatches() async throws {
        let store = try await T.workoutStore()
        let w = try await Self.savedWorkout(store)
        let builder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        try await builder.insertRouteData((0..<250).map { i in
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: 10, longitude: 20 + Double(i) * 1e-5), altitude: 0,
                       horizontalAccuracy: 1, verticalAccuracy: 1, timestamp: T.at(0, 6).addingTimeInterval(Double(i)))
        })
        let route = try await builder.finishRoute(with: w, metadata: nil)
        let calls = try await store.routeCalls(route)
        #expect(calls.map(\.0.count) == [100, 100, 50])
        #expect(calls.map(\.1) == [false, false, true])
        let times = calls.flatMap(\.0).map(\.timestamp)
        #expect(times == times.sorted())
    }

    @Test("§5.3 route builder errors: unsaved workout, no data, after finish or discard (code 3)")
    func routeErrors() async throws {
        let store = try await T.workoutStore()
        let unsaved = HKWorkout(activityType: .running, start: T.at(0, 6), end: T.at(0, 6, 30))
        let b1 = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        try await b1.insertRouteData(T.goldenRoute())
        await expectCode(3) { _ = try await b1.finishRoute(with: unsaved, metadata: nil) }
        #expect(try await store.count(T.route) == 0)
        let w = try await Self.savedWorkout(store)
        _ = try await b1.finishRoute(with: w, metadata: nil)               // still open after the failure
        await expectCode(3) { try await b1.insertRouteData(T.goldenRoute()) }
        await expectCode(3) { _ = try await b1.finishRoute(with: w, metadata: nil) }
        let b2 = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        await expectCode(3) { _ = try await b2.finishRoute(with: w, metadata: nil) }
        b2.discard()
        await expectCode(3) { try await b2.insertRouteData(T.goldenRoute()) }
        #expect(try await store.count(T.route) == 1)
    }

    @Test("§5.3 a workout builder's route builder is saved with the workout")
    func builderRoute() async throws {
        let store = try await T.workoutStore()
        let b = HKWorkoutBuilder(healthStore: store, configuration: T.configuration(.running), device: nil)
        #expect(b.seriesBuilder(for: T.heartbeat) == nil)
        let routeBuilder = try #require(b.seriesBuilder(for: T.route) as? HKWorkoutRouteBuilder)
        #expect(b.seriesBuilder(for: T.route) === routeBuilder)
        try await b.beginCollection(at: T.at(0, 6))
        try await routeBuilder.insertRouteData(T.goldenRoute())
        try await b.endCollection(at: T.at(0, 6, 30))
        let w = try #require(try await b.finishWorkout())
        let routes = try await store.samples(T.route, HKQuery.predicateForObjects(from: w))
        #expect(routes.count == 1 && (routes.first as? HKWorkoutRoute)?.count == 3)
    }

    @Test("§5.3 route reads need read authorization for another app's routes")
    func routeAuthorization() async throws {
        let store = try await T.workoutStore()
        let w = try await Self.savedWorkout(store)
        let builder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        try await builder.insertRouteData(T.goldenRoute())
        let route = try await builder.finishRoute(with: w, metadata: nil)
        let b = HKHealthStore(ycodeDaemon: store.daemon, client: T.clientB)
        await expectCode(5) { _ = try await b.routeCalls(route) }           // never asked
        try await b.grant(share: [T.route], read: [T.route], readOff: [HKWorkoutRouteTypeIdentifier])
        await expectCode(11) { _ = try await b.routeCalls(route) }          // read denied: like an empty store
        let c = HKHealthStore(ycodeDaemon: store.daemon, client: YcodeHealthClient(bundleIdentifier: "dev.ycode.healthprobe.c"))
        try await c.grant(share: [T.route], read: [T.route])
        #expect(try await c.routeCalls(route).flatMap(\.0).count == 3)
    }

    @Test("§5.3 heartbeat series: builder and query, in order with gaps")
    func heartbeatSeries() async throws {
        let store = try await T.workoutStore()
        let b = HKHeartbeatSeriesBuilder(healthStore: store, device: nil, start: T.at(0, 6))
        try await b.addHeartbeat(at: 0, precededByGap: false)
        try await b.addHeartbeat(at: 1.6, precededByGap: true)
        try await b.addHeartbeat(at: 0.8, precededByGap: false)
        await expectCode(3) { try await b.addHeartbeat(at: -1, precededByGap: false) }
        try await b.addMetadata(["YcodeBeats": 3])
        let s = try await b.finishSeries()
        #expect(s.count == 3 && s.startDate == T.at(0, 6))
        #expect(close(s.endDate.timeIntervalSince(T.at(0, 6)), 1.6, 1e-6))      // the last heartbeat (store time resolution)
        #expect(s.metadata?["YcodeBeats"] as? Int == 3)
        #expect(try await store.count(T.heartbeat) == 1)
        let beats = try await store.heartbeats(s)
        #expect(beats.map(\.0) == [0, 0.8, 1.6])
        #expect(beats.map(\.1) == [false, false, true])
        #expect(beats.map(\.2) == [false, false, true])
        await expectCode(3) { try await b.addHeartbeat(at: 2, precededByGap: false) }   // finished
        let empty = HKHeartbeatSeriesBuilder(healthStore: store, device: nil, start: T.at(0, 7))
        await expectCode(3) { _ = try await empty.finishSeries() }
        #expect(HKHeartbeatSeriesBuilder.maximumCount > 0)
    }

    @Test("§5.3 cumulative quantity series: one sample, count 2, the sum")
    func cumulativeSeries() async throws {
        let store = try await T.workoutStore()
        let b = HKQuantitySeriesSampleBuilder(healthStore: store, quantityType: T.steps, startDate: T.at(0, 8), device: nil)
        try b.insert(HKQuantity(unit: T.count, doubleValue: 10), for: DateInterval(start: T.at(0, 8), end: T.at(0, 8, 1)))
        try b.insert(HKQuantity(unit: T.count, doubleValue: 20), for: DateInterval(start: T.at(0, 8, 1), end: T.at(0, 8, 2)))
        let samples = try await b.finishSeries(metadata: ["YcodeSeries": true])
        let s = try #require(samples.first as? HKCumulativeQuantitySample)
        #expect(samples.count == 1 && s.count == 2 && s.sumQuantity.doubleValue(for: T.count) == 30)
        #expect(s.startDate == T.at(0, 8) && s.endDate == T.at(0, 8, 2))
        let stored = try #require(try await store.samples(T.steps).first as? HKQuantitySample)
        #expect(stored.count == 2 && stored.quantity.doubleValue(for: T.count) == 30)
        // the query returns both quantities with their intervals, done on the last
        let items = try await store.seriesQuantities(T.steps, includeSample: true)
        #expect(items.map { $0.0?.doubleValue(for: T.count) } == [10, 20])
        #expect(items.map { $0.1?.start } == [T.at(0, 8), T.at(0, 8, 1)])
        #expect(items.map(\.3) == [false, true])
        #expect(items.allSatisfy { $0.2?.uuid == s.uuid })
        #expect(try await store.seriesQuantities(T.steps).allSatisfy { $0.2 == nil })
        // statistics see the whole sample
        #expect(await store.statistics(T.steps, nil, .cumulativeSum).0?.sumQuantity()?.doubleValue(for: T.count) == 30)
    }

    @Test("§5.3 discrete quantity series: average quantity, extremes and most recent")
    func discreteSeries() async throws {
        let store = try await T.workoutStore()
        let b = HKQuantitySeriesSampleBuilder(healthStore: store, quantityType: T.heartRate, startDate: T.at(0, 9), device: nil)
        for (v, m) in [(60.0, 0), (120, 1), (90, 2)] {
            try b.insert(HKQuantity(unit: T.bpm, doubleValue: v), at: T.at(0, 9, m))
        }
        let s = try #require(try await b.finishSeries(metadata: nil, endDate: T.at(0, 9, 5)).first as? HKDiscreteQuantitySample)
        #expect(s.count == 3 && s.endDate == T.at(0, 9, 5))
        #expect(close(s.averageQuantity.doubleValue(for: T.bpm), 90, 1e-12))
        #expect(close(s.minimumQuantity.doubleValue(for: T.bpm), 60, 1e-12))
        #expect(close(s.maximumQuantity.doubleValue(for: T.bpm), 120, 1e-12))
        #expect(close(s.mostRecentQuantity.doubleValue(for: T.bpm), 90, 1e-12))
        #expect(s.mostRecentQuantityDateInterval.start == T.at(0, 9, 2))
        let stats = try #require(await store.statistics(T.heartRate, nil, [.discreteMin, .discreteMax, .mostRecent]).0)
        #expect(close(stats.minimumQuantity()?.doubleValue(for: T.bpm), 60, 1e-12))
        #expect(close(stats.maximumQuantity()?.doubleValue(for: T.bpm), 120, 1e-12))
        #expect(close(stats.mostRecentQuantity()?.doubleValue(for: T.bpm), 90, 1e-12))
        #expect(try await store.seriesQuantities(T.heartRate).compactMap { $0.0?.doubleValue(for: T.bpm) } == [60, 120, 90])
    }

    @Test("§5.3 quantity series ordering: by quantity date, or sample by sample")
    func seriesOrdering() async throws {
        let store = try await T.workoutStore()
        for (start, offsets) in [(0, [0, 2]), (1, [1, 3])] {
            let b = HKQuantitySeriesSampleBuilder(healthStore: store, quantityType: T.steps, startDate: T.at(0, 10, start), device: nil)
            for m in offsets {
                try b.insert(HKQuantity(unit: T.count, doubleValue: Double(m)), for: DateInterval(start: T.at(0, 10, m), duration: 30))
            }
            _ = try await b.finishSeries(metadata: nil)
        }
        // plus an ordinary sample: its own quantity
        try await store.save(T.stepSample(9, T.at(0, 10, 9), T.at(0, 10, 10)))
        let byDate = try await store.seriesQuantities(T.steps).compactMap { $0.0?.doubleValue(for: T.count) }
        #expect(byDate == [0, 1, 2, 3, 9])
        let bySample = try await store.seriesQuantities(T.steps, bySample: true).compactMap { $0.0?.doubleValue(for: T.count) }
        #expect(bySample == [0, 2, 1, 3, 9])
        // nothing matching: one call, done, no quantity
        let none = try await store.seriesQuantities(T.steps, HKQuery.predicateForSamples(withStart: T.at(5), end: T.at(6)))
        #expect(none.count == 1 && none[0].0 == nil && none[0].3)
    }

    @Test("§5.3 quantity series builder errors (code 3) and discard")
    func seriesErrors() async throws {
        let store = try await T.workoutStore()
        let b = HKQuantitySeriesSampleBuilder(healthStore: store, quantityType: T.steps, startDate: T.at(0, 8), device: nil)
        #expect(throws: HKError.self) { try b.insert(HKQuantity(unit: .meter(), doubleValue: 1), at: T.at(0, 8)) }
        #expect(throws: HKError.self) { try b.insert(HKQuantity(unit: T.count, doubleValue: 1), at: T.at(0, 7)) }
        await expectCode(3) { _ = try await b.finishSeries(metadata: nil) }       // nothing inserted
        try b.insert(HKQuantity(unit: T.count, doubleValue: 1), at: T.at(0, 8, 5))
        await expectCode(3) { _ = try await b.finishSeries(metadata: nil, endDate: T.at(0, 8, 1)) }   // before the last
        b.discard()
        #expect(throws: HKError.self) { try b.insert(HKQuantity(unit: T.count, doubleValue: 1), at: T.at(0, 8, 6)) }
        await expectCode(3) { _ = try await b.finishSeries(metadata: nil) }
        #expect(try await store.count(T.steps) == 0)
    }

    @Test("§5.3 series points are removed with their sample")
    func deleteSeries() async throws {
        let store = try await T.workoutStore()
        let w = try await Self.savedWorkout(store)
        let builder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        try await builder.insertRouteData(T.goldenRoute())
        let route = try await builder.finishRoute(with: w, metadata: nil)
        try await store.delete(route)
        await expectCode(11) { _ = try await store.routeCalls(route) }
        #expect(store.daemon.queue.sync { (try? store.daemon.pointCount()) ?? -1 } == 0)
    }
}
