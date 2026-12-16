import XCTest

/// Drives SwiftUICounter.app through Ycode's test agent: taps Add and
/// reads the `@State` count.
final class SwiftUICounterUITests: XCTestCase {
    @MainActor
    func testTapAdd() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Count: 0"].waitForExistence(timeout: 30))
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["Count: 1"].waitForExistence(timeout: 10))
    }
}
