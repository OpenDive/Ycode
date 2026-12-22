# ycode-healthkit — open HealthKit (clean room)

A Linux-buildable reimplementation of Apple's HealthKit, written only from
`specs/frameworks/healthkit/` (plus public documentation) under the clean-room
protocol of the repository's `AGENTS.md`. Library module: **`HealthKit`**, so
existing source that says `import HealthKit` compiles against it.

Status: rounds **R2–R5** and **R7** of `specs/frameworks/healthkit/plan.md`,
plus the Swift query descriptors of R10 that wrap the R4/R5 queries.

| Round | Scope | Conformance suites |
|---|---|---|
| R2 | Generated type registry, `HKUnit`/`HKQuantity`, object and sample classes, metadata rules, validation exceptions, secure coding | C-UNITS, C-TYPES, C-VALIDATE |
| R3 | SQLite store engine: save/delete transactions (one call = one change set), shared anchor sequence, tombstones with metadata, sync identifiers, sources/revisions/devices, correlations, characteristics, persistence | C-STORE, C-ANCHOR |
| R4 | Predicates (interval rules, metadata, quantity, category, source, device, UUID, workout, correlation, compound/block), sample/anchored/observer/correlation/source queries, sorting, limits, long-running updates | C-QUERY, C-OBSERVE |
| R5 | Statistics and collection queries: whole-sample statistics, prorated buckets, merging by source priority, arithmetic / temporally weighted (duration + 45 s) / equivalent-continuous-level averages, duration as interval union, historical-range clamp | C-STATS, C-COLLECT, C-MERGE |
| R7 | Workouts (`interface.md` §5): configuration, events, activities; `HKWorkoutBuilder` with statistics prorated to active time; route, heartbeat and quantity series builders and queries; `HKWorkoutSession` state machine, `HKLiveWorkoutBuilder` and a synthetic `HKLiveWorkoutDataSource`; `recoverActiveWorkoutSession` | C-WORKOUT, C-SESSION |
| R10 (part) | `HKSamplePredicate`, sample/anchored/statistics/collection/source query descriptors, async store methods | C-SWIFT (subset) |

Each test names the spec section it checks; the golden values are those of
`plan.md` §3.2 and `queries.md` / `units.md`; the workout builder's golden run
(`interface.md` §5.2: elapsed 1080 s at 06:20, duration 1680 s, 280 kcal,
4666.67 m, heart rate 2.5 count/s, one activity, two events) is run both
through `HKWorkoutBuilder` and through a live session with a manual clock.

## Build and test

    swift build && swift test        # macOS 14+ or Linux, Swift 6.4

Linux needs the SQLite development package (`libsqlite3-dev`). Swift Testing's
exit tests are used for two "the public API traps" checks.

## Dependencies

| Dependency | Version | Licence | How |
|---|---|---|---|
| SQLite (system `libsqlite3`) | whatever the OS ships (3.x) | public domain | `CSQLite` system-library target (`Sources/CSQLite`), header + `-lsqlite3` |

No third-party Swift packages. Off Apple platforms the package also builds a
small `CoreLocation` module (`Sources/CoreLocation`, Ycode's own:
`CLLocation`, `CLLocationCoordinate2D` and the degree/distance/accuracy type
aliases) that `HealthKit` re-exports, so route code that uses `CLLocation`
compiles unchanged; on Apple platforms the system CoreLocation is used.

## Module name on macOS

The library module is named `HealthKit` on every platform. In this package's own
build, SwiftPM puts the package's module directory ahead of the SDK frameworks,
so `import HealthKit` resolves to this module and Apple's framework is never
loaded or linked (checked with Swift 6.4 / macOS 27: the tests import
`HealthKit` and get these types). Per `frameworks/README.md`, the package is
self-contained: do not add it to a target that also uses Apple's HealthKit.
Swift class names are module-qualified (`HealthKit.HKUnit`) and no class is
exported under an Objective-C name, so nothing clashes in the Objective-C runtime.

## Architecture (`design.md` §3–§7)

    HKHealthStore / HKQuery (API, validation, callback queues)
          │  value-type records (Codable), predicate nodes
          ▼
    YcodeHealthDaemon (engine: SQLite store, authorization store, change journal,
                       query back end) ──► StatisticsEngine (pure functions)

- **Objects** are thin immutable wrappers over `Codable` records
  (`Objects/Records.swift`); the same records are the storage form and the
  future wire form. Secure coding archives the record.
- **The engine** (`Store/HealthDaemon.swift`) runs in-process on its own serial
  queue over one SQLite connection (WAL for files). Every entry point takes
  records plus a client identity, so a later round can move it behind a socket
  or XPC daemon without touching the API layer. Predicate nodes are
  serialisable except block predicates (`NSPredicate(block:)`), which a remote
  daemon would evaluate client-side after a coarse server-side filter.
- **Schema** (`Store/Schema.swift`): Ycode's own, after `design.md` §4 —
  objects keyed by their anchor, typed side tables, metadata rows, associations,
  tombstones sharing the anchor sequence, sync identifiers, authorization,
  source priority, background-delivery registrations, settings. Version 2 adds
  `series_points` (route locations, heartbeats and quantity-series points,
  removed with their sample) and `quantity_series` (a series sample's
  minimum, maximum and most recent value).
- **Workouts** (`Workouts/`): the builder keeps its samples, events and
  activities in memory and saves the workout, its activities and statistics
  and the sample associations in one transaction at finish. `WorkoutMath`
  (`Objects/HKWorkout.swift`) computes active intervals and the prorated
  statistics for builders, activities and the legacy constructors. Live
  sessions run on the engine's clock (`YcodeHealthDaemon.clock`, settable in
  tests).
- **Callbacks** never run on the caller's thread: store completions on a private
  serial queue per store, query results on a private serial queue per query.
- **Exceptions** (`errors.md` §3): validation throws an internal typed error;
  the public API turns it into a trap — a real `NSException` with the interop
  name on Darwin, `fatalError` with the same name and reason on Linux.

## Ycode extensions (not Apple API)

| Name | Purpose |
|---|---|
| `YcodeHealthClient` | The app identity (bundle identifier, name, version, product type, OS version) that becomes `HKSource`/`HKSourceRevision`. `.processDefault` comes from `YCODE_HEALTHKIT_BUNDLE_IDENTIFIER` / `YCODE_HEALTHKIT_APP_NAME`, else the main bundle, else `local.<process name>`. |
| `YcodeHealthDaemon` | The engine. `.shared` opens `YCODE_HEALTHKIT_STORE`, else `~/Library/Application Support/ycode-healthkit/healthdb.sqlite` (macOS) or `$XDG_DATA_HOME`/`~/.local/share/ycode-healthkit/healthdb.sqlite` (Linux); `init(databaseURL: nil)` is in memory. |
| `YcodeHealthDaemon.setConsentResponder` | Answers authorization requests (the R6 consent UI does not exist yet). Default: allow everything requested, all recorded data. Return `nil` to cancel (code 7). |
| `setSourcePriority(_:for:)`, `setCharacteristic(_:value:)`, `objectCounts()` | Developer tools: the Health app's source list, characteristics, store census. |
| `HKHealthStore(ycodeDaemon:client:)`, `ycodeClient` | A store acting as a given client on a given engine (tests, tools, multi-app simulations). |
| `ycodeCalendar` on collection queries/descriptors | Calendar for bucket layout (default `Calendar.current`). |
| `HKLiveWorkoutDataSource.ycodeSetSyntheticRate(_:for:)` | The synthetic data source's rate per minute of running time for a type (nil stops it). |
| `HKLiveWorkoutDataSource.ycodeSystemClient` | The system source the synthetic samples are saved under (`dev.ycode.healthkit.live-workout`). |
| `HKLiveWorkoutBuilder.ycodeTickInterval` | How often the data source generates samples while running (default 5 s). |
| `CoreLocation` module (Linux) | `CLLocation` and friends for routes; see Dependencies. |

## Differences from the reference to know about

- `HKUnit(from:)` and the type initializers (`HKQuantityType(.stepCount)`)
  return the interned object through protocol-extension initializers
  (`_HKUnitInterning`, `_HKTypeInterning`); quantity-sample initializers return
  the cumulative/discrete subclass the same way.
- Sort descriptors: on Darwin by key (`HKSampleSortIdentifierStartDate`, …); on
  Linux, swift-corelibs-foundation has no key-value coding, so use key paths
  (`NSSortDescriptor(keyPath: \HKSample.startDate, …)`) or `SortDescriptor`
  with the descriptors.
- Plain `NSPredicate(format:)` predicates exist only on Darwin; comparisons on
  `startDate`, `endDate`, `UUID`, `value`, `quantity`, `duration` and
  `metadata.<key>` are translated, anything else matches nothing. Block and
  constant predicates work everywhere. On Linux the predicate constructors that
  take `NSComparisonPredicate.Operator` compile with a deprecation warning
  (corelibs marks the class unsupported; only its operator enum is used).
- No entitlement or Info.plist checks yet (R6); a missing bundle identifier
  falls back to `local.<process name>` instead of raising `NSGenericException`.
- Live workouts have no sensors: the data source generates active energy and
  distance at fixed rates (see open question 27). Sessions are in memory, so
  `recoverActiveWorkoutSession` finds a session only in the same process.
- Preferred units: the `en_US` table only (regions are R8).

## Deferred

- **R6** authorization: consent UI and broker, usage-string and entitlement
  checks, required-read types, per-object authorization, clinical records flow.
- **R7** leftovers: workout zones (`HKLiveWorkoutZoneUpdate`,
  `workoutBuilder(_:didUpdate:)`; 27.0, and the reference reported no zone
  configuration), mirrored and remote sessions (`sendToRemoteWorkoutSession`,
  the remote-data delegate calls never fire), `startWatchApp(with:)`, data-source
  collection of types without a synthetic rate (accepted, produces nothing),
  and session recovery across a process restart.
- **R8** background launch on change (registrations are stored), preferred units
  by region, activity summaries. **R9** records and medications. **R10** the
  remaining descriptors and `HKAttachment*`. **R11** drop-in guest framework.
- The daemon/IPC split of R3 (the engine is in-process; see Architecture).
- Formatter bridges (`unitFromMassFormatterUnit:` …), walking-steadiness and
  breathing-disturbance classification functions.

## Open spec questions (choices made here)

1. `unitString` factor order (plan.md §5 Q5): ranked scalar, length, volume,
   time, energy, pressure, other, temperature, mass; ties by symbol.
2. Molar masses: units.md §3 says "shortest round-trip decimal", but its example
   (`180.15588000005408` → `180.1558800000541`) is `%.16g`, not the shortest
   round trip; `%.16g` is implemented.
3. identifiers.md lacks the category type → value enumeration mapping and the
   value class of each metadata key; both are taken from public documentation
   (level 1, listed in `Scripts/gen_types.py` and `Objects/Validation.swift`).
4. Identifier strings of the activity-summary and electrocardiogram singleton
   types are not in identifiers.md (`HKActivitySummaryTypeIdentifier`,
   `HKDataTypeIdentifierElectrocardiogram` used).
5. The sample layouts behind the "day-3 body temperature" golden values are not
   given; 10 °C over 06:46–07:05 plus 20 °C over 07:05–07:15 reproduces all of
   them (avg 15, duration 1740 s, [07:00, 07:05] → 10).
6. Equivalent-continuous-level weights: queries.md (level 1) says duration
   weights, design.md says the temporal weights (duration + 45 s); design.md's
   is implemented.
7. Merging: dedup is done once over the query range (not per bucket);
   touching intervals do not overlap; an instant overlaps an interval that
   contains it. Statistics result ranges use all matching samples.
8. Discrete statistics in collections: a sample belongs to every bucket it
   overlaps (instants: the bucket containing them), with whole-sample weights.
9. Historical range: a sample is excluded when its start precedes the bound.
10. Observer queries with a predicate fire for matching additions and for any
    deletion of the type (plan.md §5 Q7).
11. Anchored queries return tombstones of the type regardless of the predicate.
12. `HKStatistics` quantities use the unit of the most recent contributing
    sample; `statistics(for:)` returns an empty statistics object for an empty
    bucket.
13. Minimum duration "0" means duration must be > 0; `maximumAllowedDuration`
    of an unrestricted type answers 0.
14. Deleting a correlation is allowed for its own source without a share check
    (correlation types cannot be shared); afterwards its members match
    `predicateForObjectsWithNoCorrelation` (queries.md §8 left this open).

Workouts (R7; `interface.md` §5 gives the golden run and the L3 session, not
these rules, so each is Ycode's design):

15. The builder saves samples when they are added (a discarded builder leaves
    them saved) and associates them with the workout at finish; finishing
    needs share authorization for workouts and leaves the builder ended (so it
    can be retried) when it fails.
16. Builder calls out of order, events or activities outside the collection
    interval, overlapping or duplicate activities and invalid metadata
    complete with code 3; samples added after `endCollection` are accepted.
17. Builder statistics: a cumulative sample counts in proportion to its
    overlap with active time; a discrete sample counts whole when it touches
    active time (an instant at a pause or resume counts). Cumulative options:
    sum, most recent, duration; discrete: average, min, max, most recent,
    duration. The range is the collection interval and the display unit that
    of the most recent sample (so the golden heart rate reads 150 count/min;
    the tests check 2.5 count/s and 150 count/min).
18. Only pause and resume events shape active time; motion pause/resume,
    laps, markers and segments do not.
19. The configuration seeds the builder's metadata: `HKIndoorWorkout` YES for
    indoor, NO for outdoor, absent for unknown; `HKSwimmingLocationType` and
    `HKLapLength` when set. Metadata the app adds wins.
20. A workout with no activities added gets one activity spanning it with the
    builder's configuration, its events, active time and statistics (a live
    builder reuses the session's activity UUID). The legacy `HKWorkout`
    initializers do the same, turning the totals into statistics: energy as
    active energy, distance as the activity's distance type (cycling,
    swimming, wheelchair, snow sports, cross-country skiing, rowing, paddle
    sports, skating; walking/running otherwise). The deprecated totals read
    those statistics.
21. An activity's events are those that start inside it; its statistics are
    prorated to its own active time.
22. Series builders: calls after finish or discard complete with code 3; a
    failed finish leaves the builder open; finishing needs at least one
    point. `HKHeartbeatSeriesBuilder.maximumCount` is 1000; negative offsets
    are refused. Quantity series: an incompatible unit, a date before the
    start date, or an end date before the last quantity's end is code 3; the
    sample is in the first quantity's unit, sums (cumulative) or averages
    (discrete, keeping min, max and most recent from the points), and the
    finish returns one sample.
23. Route queries deliver up to 100 locations per call in time order, the
    date interval inclusive; a route with no locations in range gets one
    call with an empty array and done. A missing, deleted or unreadable
    series answers code 11 (5 before the app asked).
24. Quantity-series queries go in quantity start order across samples, or
    sample by sample with `orderByQuantitySampleStartDate`; an ordinary
    sample yields its own quantity. Statistics treat a series sample as one
    sample.
25. `seriesBuilder(for:)` returns one route builder per workout builder (nil
    for other series types); its locations are saved with the workout.
26. Sessions: `state` changes when the call is made, delegate calls follow
    on a private queue; calls that do not fit the state are ignored. A stop
    is reported (6) after one second unless `end()` comes first, in which
    case the end is reported from the state before the stop (the L3 run
    showed no 6 between stop and end); the end date is then the stop date.
    One active session per app: starting or preparing another fails the old
    one with code 8 and ends it.
27. The synthetic data source collects active energy (10 kcal per running
    minute) and the activity's distance type at a typical speed (walking
    80 m/min, running 160, cycling 300, swimming 40, …), only while running,
    at each state change and every 5 s, under its own system source. The
    reference run recorded near-zero values; Ycode prefers plausible ones,
    and the rates are settable. Its samples need no share authorization from
    the app.
28. A live builder reports `workoutBuilderDidCollectEvent` for every event
    added (from the session or the app); `currentWorkoutActivity` is the
    latest activity without an end date.

## Layout

    Package.swift
    Scripts/gen_types.py          identifiers.md → Sources/HealthKit/Generated/*.swift
    Sources/CSQLite/              system SQLite
    Sources/CoreLocation/         CLLocation shim (non-Apple platforms only)
    Sources/HealthKit/
      Generated/                  type tables, string constants, enumerations (do not edit)
      Units/ Types/ Objects/      R2
      Store/                      R3 engine and schema
      Queries/                    R4 predicates, queries, descriptors
      Statistics/                 R5
      Workouts/                   R7 builder, series, sessions, live builder
      HKHealthStore.swift
    Tests/HealthKitTests/         one suite per conformance test of plan.md §4
