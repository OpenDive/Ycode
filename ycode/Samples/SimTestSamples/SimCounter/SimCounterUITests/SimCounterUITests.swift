import XCTest

/// Drives SimCounter.app through Ycode's test agent: taps Add and reads
/// the label.
final class SimCounterUITests: XCTestCase {
    @MainActor
    func testTapAdd() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Count: 0"].waitForExistence(timeout: 10))
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["Count: 1"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["count"].label, "Count: 1")
    }
}
