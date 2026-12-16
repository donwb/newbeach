import Foundation
import Testing
@testable import BeachStatus

struct RampFeedTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func ramp(age: Double?) -> Ramp {
        Ramp(id: 1, rampName: "FLAGLER AV", accessStatus: "CLOSED", statusCategory: "closed",
             objectID: 1, city: "NEW SMYRNA BEACH", accessID: "1", location: "",
             lastUpdated: age.map { now.addingTimeInterval(-$0) })
    }

    private func health(clean: Date) -> HealthStatus {
        HealthStatus(status: "degraded", database: "connected", ingester: .init(
            status: "degraded", lastPollAt: now.addingTimeInterval(-30), lastCleanPollAt: clean))
    }

    @Test func failedAttemptsDoNotRefreshTheBoard() {
        let old = now.addingTimeInterval(-360)
        let feed = RampFeed(ramps: [ramp(age: 30)], health: health(clean: old), now: now)
        #expect(feed?.verifiedAt == old)
        #expect(RampFeed(ramps: [], health: health(clean: now), now: now) == nil)
    }

    @Test func partialOutageAndRecovery() {
        let rows = [ramp(age: 360), ramp(age: 10)]
        for status in [nil, health(clean: .distantPast), health(clean: now)] {
            let feed = RampFeed(ramps: rows, health: status, now: now)
            #expect(feed?.verifiedAt == now.addingTimeInterval(-360))
        }
        #expect(RampFeed(ramps: [ramp(age: 10)], health: health(clean: now), now: now)?.verifiedAt == now.addingTimeInterval(-10))
        #expect(RampFeed(ramps: [ramp(age: nil)], health: nil, now: now) == nil)
    }

    @Test func freshCacheCanContainStaleRamps() {
        let snapshot = BoardSnapshot(ramps: [ramp(age: 3600)], tide: nil, tideChart: nil,
                                     weather: nil, fetchedAt: now)
        #expect(snapshot.age(now: now) == 0)
        #expect(snapshot.rampsVerifiedAt == now.addingTimeInterval(-3600))
    }
}
