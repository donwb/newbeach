import XCTest

@MainActor
final class HorizonUITests: XCTestCase {
    func testBoardNavigation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        app.launch()
        if tablet { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.staticTexts["surfHeadline"].waitForExistence(timeout: 15))
        if tablet {
            let access = app.staticTexts["Beach access"].firstMatch
            XCTAssertTrue(access.waitForExistence(timeout: 8))
            XCTAssertGreaterThan(access.frame.minX, app.frame.width * 0.49)
            XCTAssertTrue(app.buttons["Ask"].isHittable)
            app.buttons["Ask"].tap()
            XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 6))
            app.buttons["Done"].tap()
        } else {
            let summary = app.buttons["horizon.summary"].firstMatch
            XCTAssertTrue(summary.waitForExistence(timeout: 6))
            if app.frame.width == 466 && app.frame.height == 678 {
                let buttons = ["Today", "Ramps", "Outlook", "Ask"].map { app.buttons[$0].firstMatch }
                for button in buttons {
                    XCTAssertGreaterThan(button.frame.midX, app.frame.width * 0.8)
                    XCTAssertTrue(button.isHittable)
                }
                for (a, b) in zip(buttons, buttons.dropFirst()) {
                    // Native accessibility frames extend beyond the visual glyphs.
                    XCTAssertGreaterThanOrEqual(b.frame.midY - a.frame.midY, 44)
                }
            }
            summary.tap()
            XCTAssertTrue(app.staticTexts["Beach access"].firstMatch.waitForExistence(timeout: 6))
            XCTAssertTrue(app.buttons["Ramps"].isSelected)
            app.buttons["Outlook"].tap()
            XCTAssertTrue(app.buttons["Outlook"].isSelected)
            app.buttons["Ask"].tap()
            XCTAssertTrue(app.buttons["Ask"].isSelected)
            app.buttons["Today"].tap()
        }
        XCTAssertTrue(app.staticTexts["surfHeadline"].waitForExistence(timeout: 6))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Horizon board"
        capture.lifetime = .keepAlways
        add(capture)
    }
}
