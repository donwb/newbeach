//
//  BeachRampTVUITests.swift
//  BeachRampTVUITests
//
//  Created by Don Browning on 3/11/26.
//

import XCTest

/// Siri Remote navigation of the camera, ramp list and detail surfaces.
final class BeachRampTVUITests: XCTestCase {

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
        // The camera button is ready once the roster loads.
        XCTAssertTrue(
            focusedElement(withPrefix: "camStrip.").waitForExistence(timeout: 20),
            "initial focus should land on the cam strip"
        )
    }

    private var focusedButton: XCUIElement {
        app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
    }

    private func focusedElement(withPrefix prefix: String) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", prefix)
        ).firstMatch
    }

    private var focusedID: String { focusedButton.identifier }

    @MainActor
    func testFramingTogglePersistsWithoutChangingCamera() throws {
        let camera = focusedID
        let before = focusedButton.label
        remote.press(.select)
        let changed = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label != %@", camera, before)).firstMatch
        XCTAssertTrue(changed.waitForExistence(timeout: 4))
        let newLabel = focusedButton.label
        XCTAssertEqual(focusedID, camera)
        remote.press(.down)
        XCTAssertTrue(app.buttons["rampsHeader"].waitForExistence(timeout: 4))
        remote.press(.up)
        XCTAssertTrue(changed.waitForExistence(timeout: 4))
        XCTAssertEqual(focusedButton.label, newLabel)
        app.terminate()
        app.launch()
        XCTAssertTrue(changed.waitForExistence(timeout: 20))
        XCTAssertEqual(focusedButton.label, newLabel)
        remote.press(.select)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", camera, before))
            .firstMatch.waitForExistence(timeout: 4))
    }

    @MainActor
    func testLeftRightSwitchesCam() throws {
        let before = focusedID
        remote.press(.right)
        // The control keeps focus and identifies the selected camera.
        XCTAssertTrue(focusedID.hasPrefix("camStrip."), "focus stays on the strip (got \(focusedID))")
        XCTAssertNotEqual(focusedID, before, "Right should move to the next cam")

        // The newly focused cam becomes the watched one.
        let watched = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", focusedID, "watching")
        ).firstMatch
        XCTAssertTrue(watched.waitForExistence(timeout: 3),
                      "the focused cam should become the watched cam")
    }

    /// Exercise a complete 30-second board tick after the idle deadline.
    @MainActor
    func testIdleKeepsTheWatchedCam() throws {
        app.terminate()
        app.launchArguments += ["--idle-seconds", "3"]
        app.launch()
        XCTAssertTrue(
            focusedElement(withPrefix: "camStrip.").waitForExistence(timeout: 20),
            "initial focus should land on the cam strip"
        )

        remote.press(.right)
        let chosen = focusedID
        XCTAssertTrue(chosen.hasPrefix("camStrip."), "expected a cam chip (got \(chosen))")
        let watched = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND value == %@", chosen, "watching")
        ).firstMatch
        XCTAssertTrue(watched.waitForExistence(timeout: 3), "\(chosen) should be watched")

        remote.press(.down)
        XCTAssertTrue(app.buttons["rampsHeader"].waitForExistence(timeout: 4))
        XCTAssertTrue(focusedElement(withPrefix: "camStrip.").waitForExistence(timeout: 40))
        XCTAssertTrue(
            watched.exists,
            "\(chosen) should still be the watched cam after the idle reset"
        )
    }

    @MainActor
    func testDownOpensRamps() throws {
        remote.press(.down)
        XCTAssertTrue(
            focusedID == "rampsHeader" || focusedID.hasPrefix("rampRow."),
            "Down from the strip should land in the ramps box (got \(focusedID))"
        )
    }

    @MainActor
    func testCityCycleOnRampsHeader() throws {
        focusRampsHeader()
        let before = app.buttons["rampsHeader"].value as? String
        remote.press(.right)
        // City cycling is instant and local; the header keeps focus.
        XCTAssertEqual(focusedID, "rampsHeader", "focus stays on the header")
        let after = app.buttons["rampsHeader"].value as? String
        XCTAssertNotEqual(before, after, "Right on the header should cycle the city")
    }

    @MainActor
    func testHorizontalNavigationStaysWithinRampList() throws {
        focusFirstRampRow()
        let before = focusedID
        let city = app.buttons["rampsHeader"].value as? String
        remote.press(.right)
        XCTAssertTrue(focusedID.hasPrefix("rampRow."))
        XCTAssertNotEqual(focusedID, before, "Right should reach the second column")
        XCTAssertEqual(app.buttons["rampsHeader"].value as? String, city)
        remote.press(.left)
        XCTAssertEqual(focusedID, before, "Left returns to the same ramp")
    }

    @MainActor
    func testSelectRampRowOpensDetailAndBackRestores() throws {
        focusFirstRampRow()
        let row = focusedID
        remote.press(.select)
        XCTAssertTrue(surface("surface.rampDetail").waitForExistence(timeout: 5),
                      "Select on a ramp row should open Ramp detail")

        remote.press(.menu)
        XCTAssertTrue(waitForDisappearance(of: surface("surface.rampDetail"), timeout: 5),
                      "Back should close the surface")
        // Focus returns to the row that opened it, one runloop later.
        let restored = app.buttons.matching(
            NSPredicate(format: "hasFocus == true AND identifier == %@", row)
        ).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 3),
                      "focus should return to the ramp row that opened the surface")
    }

    @MainActor
    func testOutlookButtonOpensSurface() throws {
        remote.press(.up)
        XCTAssertEqual(focusedID, "outlookButton",
                       "Up from the cam strip should reach the outlook button")
        remote.press(.select)
        XCTAssertTrue(surface("surface.outlook").waitForExistence(timeout: 5),
                      "Select should open the Beach outlook surface")

        remote.press(.menu)
        XCTAssertTrue(waitForDisappearance(of: surface("surface.outlook"), timeout: 5),
                      "Back should close the surface")
        let restored = app.buttons.matching(
            NSPredicate(format: "hasFocus == true AND identifier == %@", "outlookButton")
        ).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 3),
                      "focus should return to the outlook button")
    }

    /// Up from the cam strip reaches the header; Right from the outlook
    /// button is the Ask button. Select opens the chat surface with focus on
    /// something usable (a suggested question, or the key field on a bare
    /// simulator); Back closes it and returns focus to the button.
    @MainActor
    func testAskButtonOpensChatSurface() throws {
        remote.press(.up)
        for _ in 0..<3 where focusedID != "askButton" {
            remote.press(.right)
        }
        XCTAssertEqual(focusedID, "askButton",
                       "Right along the header should reach the Ask button (got \(focusedID))")
        remote.press(.select)
        XCTAssertTrue(surface("surface.chat").waitForExistence(timeout: 5),
                      "Select should open the Ask surface")

        let usable = app.descendants(matching: .any).matching(
            NSPredicate(format: "hasFocus == true AND (identifier == %@ OR identifier == %@)",
                        "chat.suggestion.0", "chat.key.field")
        ).firstMatch
        XCTAssertTrue(usable.waitForExistence(timeout: 3),
                      "focus should land on a suggestion or the key field, never the hidden anchor")

        remote.press(.menu)
        XCTAssertTrue(waitForDisappearance(of: surface("surface.chat"), timeout: 5),
                      "Back should close the surface")
        let restored = app.buttons.matching(
            NSPredicate(format: "hasFocus == true AND identifier == %@", "askButton")
        ).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 3),
                      "focus should return to the Ask button")
    }

    // MARK: - Helpers

    /// A pull surface by identifier, whatever element type SwiftUI exposes
    /// the container as.
    private func surface(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func focusRampsHeader() {
        remote.press(.down)
        for _ in 0..<3 where focusedID != "rampsHeader" {
            remote.press(.up)
        }
        XCTAssertEqual(focusedID, "rampsHeader",
                       "should be able to reach the ramps header (got \(focusedID))")
    }

    private func focusFirstRampRow() {
        focusRampsHeader()
        remote.press(.down)
        XCTAssertTrue(focusedID.hasPrefix("rampRow."),
                      "Down from the header should land on a ramp row (got \(focusedID))")
    }

    private func waitForDisappearance(of element: XCUIElement, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
