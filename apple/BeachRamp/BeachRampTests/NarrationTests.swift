import XCTest
import BeachStatus
@testable import BeachRamp

final class NarrationTests: XCTestCase {
    func testFinalPhrasesStayInOrderAcrossPauses() {
        let text = NarrationAudio.join([" Pretty small today. ", "", " Not even waist high.\n",
                                         "Nobody out.", " Not a lot of rideability. "])
        XCTAssertEqual(text, "Pretty small today. Not even waist high. Nobody out. Not a lot of rideability.")
        XCTAssertNil(FieldLabels(suggesting: text).size)
        XCTAssertEqual(FieldLabels(suggesting: text).rides, "Nobody out")
        XCTAssertEqual(NarrationAudio.join([" ", "\n"]), "")
    }

    @MainActor
    func testSkippingBeforeAuthorizationCannotPublishLateText() async {
        let narration = MovieNarration()
        narration.start(URL(fileURLWithPath: "/missing.mov")) { _ in XCTFail("Cancelled") }
        XCTAssertTrue(narration.running)
        narration.stop()
        await Task.yield()
        XCTAssertFalse(narration.running)
        XCTAssertFalse(narration.unavailable)
    }
}
