import Foundation

/// Time budgets for tests that measure how fast the IDE does something.
/// GitHub's hosted macOS runners (3 cores, shared with other jobs) run
/// the same debug build several times slower than a
/// development Mac, and their speed changes from run to run. A test that
/// measures time states its local budget and, separately, the allowance it
/// has on a hosted runner, so the allowance is visible in the test itself
/// (B7-CI-FLAKES). Only measured times use this. A wait for something that
/// happens later uses a wait helper (`waitUntil`, `spin(_:until:)`) instead.
enum CITiming {
    /// Whether the tests run on a GitHub Actions runner.
    static let isHostedRunner = ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"

    /// `local` on a development machine, `ci` on a hosted runner.
    static func budget(_ local: Double, ci: Double) -> Double { isHostedRunner ? ci : local }
}
