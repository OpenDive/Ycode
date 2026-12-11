import XCTest
@testable import SimCounter

/// Unit tests hosted in SimCounter.app (TEST_HOST). One fails on purpose,
/// so a run shows a failure with its file and line.
final class SimCounterTests: XCTestCase {
    func testStartsAtZero() {
        XCTAssertEqual(Counter().value, 0)
    }

    func testIncrement() {
        var c = Counter()
        c.increment()
        c.increment()
        XCTAssertEqual(c.text, "Count: 2")
    }

    func testFailsOnPurpose() {
        XCTAssertEqual(Counter().text, "Count: 1", "fails as written")
    }
}
