import XCTest

@MainActor
final class FieldReportUITests: XCTestCase {
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPrivateJournal() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--field-demo"]
        app.launch()
        let voice = app.buttons["field.voice"]
        XCTAssertTrue(voice.waitForExistence(timeout: 15))
        XCTAssertTrue(voice.isHittable)
        XCTAssertTrue(app.buttons["field.video"].isHittable)
        capture("Field journal")
        voice.tap()
        let note = app.descendants(matching: .any)["field.note"]
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        let save = app.buttons["field.save"]
        XCTAssertFalse(save.isEnabled)
        capture("Voice entry")
        note.tap()
        let text = "Glassy surf \(UUID().uuidString.prefix(6))"
        note.typeText(text)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        let row = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        row.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        let delete = app.buttons["field.delete"]
        if !delete.exists || !delete.isHittable { app.swipeUp() }
        delete.tap()
        app.buttons["Delete everywhere"].tap()
        XCTAssertTrue(voice.waitForExistence(timeout: 6))
        XCTAssertTrue(row.waitForNonExistence(timeout: 6))
    }

    func testReviewAndVideoEntry() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--field-demo"]
        app.launch()
        let earlier = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Bring the log")).firstMatch
        XCTAssertTrue(earlier.waitForExistence(timeout: 12))
        earlier.tap()
        XCTAssertTrue(app.descendants(matching: .any)["field.note"].waitForExistence(timeout: 6))
        capture("Review labels")
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Knee-high. Bring the log. Leave the ego."].waitForExistence(timeout: 5))
        capture("Earlier evidence")
        XCTAssertTrue(app.buttons["field.save"].isHittable)
        XCTAssertTrue(app.buttons["Cancel"].isHittable)
        app.buttons["Cancel"].tap()
        let video = app.buttons["field.video"]
        XCTAssertTrue(video.waitForExistence(timeout: 6))
        video.tap()
        XCTAssertTrue(app.buttons["Record up to 30 seconds"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Record up to 30 seconds"].isHittable)
        XCTAssertFalse(app.buttons["field.save"].isEnabled)
        capture("Video entry")
    }

    func testSaveDuringSilentSecondDictation() {
        checkDictation(existing: "Clean lines", partial: "")
    }

    func testSaveLiveTranscript() {
        checkDictation(existing: "", partial: "Waist high")
    }

    private func checkDictation(existing: String, partial: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        let id = String(UUID().uuidString.prefix(6))
        let expected = (existing.isEmpty ? partial : existing) + " " + id
        app.launchArguments = ["--field-demo"]
        app.launchEnvironment["FIELD_DEMO_DICTATION"] = partial.isEmpty ? "" : expected
        app.launch()
        let voice = app.buttons["field.voice"]
        XCTAssertTrue(voice.waitForExistence(timeout: 15))
        voice.tap()
        let mic = app.buttons["field.dictate"]
        XCTAssertTrue(mic.waitForExistence(timeout: 6))
        let note = app.descendants(matching: .any)["field.note"]
        if !existing.isEmpty {
            mic.tap()
            XCTAssertFalse(app.buttons["field.save"].isEnabled)
            XCTAssertTrue(note.wait(for: \.isEnabled, toEqual: true, timeout: 12))
            note.tap()
            note.typeText(expected)
        }
        mic.tap()
        XCTAssertTrue(app.staticTexts["Listening… Save stops dictation."].waitForExistence(timeout: 3))
        let save = app.buttons["field.save"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        let row = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", id)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, expected)
        let delete = app.buttons["field.delete"]
        if !delete.isHittable { app.swipeUp() }
        delete.tap()
        app.buttons["Delete everywhere"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 6))
    }

    func testPublicBoardHasNoReportButton() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertFalse(app.buttons["Field reports"].exists)
    }

    func testFieldReportsShortcutOpensSheet() throws {
        let app = XCUIApplication()
        app.terminate()
        app.open(try XCTUnwrap(URL(string: "beachinfo://field-reports")))
        XCTAssertTrue(app.navigationBars["Field reports"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["Done"].isHittable)
    }
}
