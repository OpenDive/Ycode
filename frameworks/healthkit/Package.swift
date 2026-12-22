// swift-tools-version:6.0
// ycode-healthkit: clean-room open HealthKit (see README.md and specs/frameworks/healthkit/).
import PackageDescription

// Workout routes carry `CLLocation` values (`interface.md` §5.3). Apple platforms
// use the system CoreLocation; elsewhere the package builds a minimal
// `CoreLocation` module with the location value types only (`design.md` §9).
#if os(Linux) || os(Windows) || os(Android) || os(FreeBSD) || os(OpenBSD)
let coreLocationTargets: [Target] = [.target(name: "CoreLocation", path: "Sources/CoreLocation")]
let coreLocationProducts: [Product] = [.library(name: "CoreLocation", targets: ["CoreLocation"])]
let healthKitDependencies: [Target.Dependency] = ["CSQLite", "CoreLocation"]
#else
let coreLocationTargets: [Target] = []
let coreLocationProducts: [Product] = []
let healthKitDependencies: [Target.Dependency] = ["CSQLite"]
#endif

let package = Package(
    name: "ycode-healthkit",
    platforms: [.macOS(.v14)],
    products: coreLocationProducts + [
        .library(name: "HealthKit", targets: ["HealthKit"]),
    ],
    targets: coreLocationTargets + [
        // Thin wrapper over the system libsqlite3 (macOS SDK / libsqlite3-dev on Linux).
        .systemLibrary(name: "CSQLite", path: "Sources/CSQLite", providers: [.apt(["libsqlite3-dev"])]),
        .target(name: "HealthKit", dependencies: healthKitDependencies, path: "Sources/HealthKit"),
        .testTarget(name: "HealthKitTests", dependencies: ["HealthKit"], path: "Tests/HealthKitTests"),
    ]
)
