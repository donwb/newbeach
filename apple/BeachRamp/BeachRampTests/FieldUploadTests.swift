#if targetEnvironment(simulator)
import ActivityKit
import BeachStatus
import XCTest
@testable import BeachRamp

@MainActor
final class FieldUploadTests: XCTestCase {
    func testJournalProgressAndDeletion() async {
        let indicator = FieldUploadIndicator()
        let id = UUID()
        await indicator.receive(id, .init(.preparing))
        await indicator.receive(id, .init(.uploading, received: 35_651_584, total: 152_487_823))
        XCTAssertEqual(indicator.reportID, id)
        XCTAssertEqual(indicator.state?.percent, 23)
        await indicator.receive(id, .init(.paused, received: 35_651_584, total: 152_487_823))
        XCTAssertEqual(indicator.state?.phase, .paused)
        await indicator.remove(id)
        await indicator.receive(id, .init(.archived, received: 152_487_823, total: 152_487_823))
        XCTAssertNil(indicator.reportID)
        XCTAssertNil(indicator.state)
    }

    func testLiveActivityLifecycle() async throws {
        try XCTSkipUnless(ActivityAuthorizationInfo().areActivitiesEnabled)
        let indicator = FieldUploadIndicator()
        let id = UUID()
        await indicator.receive(id, .init(.preparing))
        await indicator.receive(id, .init(.uploading, received: 25, total: 100))
        // ActivityKit publishes updates asynchronously, including changes to
        // the activity list after a prior report is removed.
        var current: Activity<FieldUploadAttributes>?
        for _ in 0..<50 {
            current = Activity<FieldUploadAttributes>.activities.first {
                $0.activityState == .active && $0.content.state.phase == .uploading
            }
            if current != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let activity = try XCTUnwrap(current)
        XCTAssertEqual(activity.content.state.percent, 25)
        XCTAssertNotNil(activity.content.staleDate)
        await indicator.receive(id, .init(.archived, received: 100, total: 100))
        for _ in 0..<50 {
            if activity.activityState != .active { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue([.ended, .dismissed].contains(activity.activityState))
        XCTAssertEqual(indicator.state?.percent, 100)
    }
}
#endif
