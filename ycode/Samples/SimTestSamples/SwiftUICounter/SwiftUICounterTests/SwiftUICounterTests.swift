import XCTest
@testable import SwiftUICounter

/// Unit tests hosted in SwiftUICounter.app (TEST_HOST).
final class SwiftUICounterTests: XCTestCase {
    func testIncrement() {
        var c = Counter()
        c.increment()
        c.increment()
        XCTAssertEqual(c.text, "Count: 2")
    }

    /// The view whose `@State` properties the SDK's macro expanded.
    @MainActor
    func testTheViewIsMade() {
        let body = ContentView().body
        XCTAssertFalse(String(describing: type(of: body)).isEmpty)
    }
}
