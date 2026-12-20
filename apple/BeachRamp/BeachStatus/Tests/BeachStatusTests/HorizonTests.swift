import Foundation
import Testing
@testable import BeachStatus

struct HorizonTests {
    @MainActor @Test func rampCountDistinguishesClosuresFromMissingData() {
        #expect(HorizonRampCount(open: 4, total: 5, stale: false, overnight: false).reading == "4/5")
        #expect(HorizonRampCount(open: 5, total: 5, stale: false, overnight: true).reading == "0/5")
        #expect(HorizonRampCount(open: 0, total: 5, stale: false, overnight: false).reading == "0/5")
        #expect(HorizonRampCount(open: 5, total: 5, stale: true, overnight: false).reading == "—/5")
        #expect(HorizonRampCount(open: 0, total: 0, stale: false, overnight: false).reading == "—")
    }

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func turn(_ hour: Int, _ type: String, _ height: Double?) -> TidePrediction {
        TidePrediction(time: start.addingTimeInterval(Double(hour) * 3600), type: type, height: height)
    }

    @Test func compactWindowRollsOverToTomorrow() {
        let now = start.addingTimeInterval(21 * 3600)
        let turns = [turn(1, "H", 4), turn(7, "L", 1), turn(13, "H", 4), turn(19, "L", 1)]
        let tomorrow = turn(25, "H", 4)
        let data = TideChartData(currentTime: now, highLow: turns, hourly: [], tomorrowHighLow: [tomorrow])
        for count in 2...4 {
            let window = HorizonTideWindow(chart: data, tide: nil, now: now, count: count)
            #expect(window.turns.count == count)
            #expect(window.next?.time == tomorrow.time)
            #expect(window.direction == "Tide rising")
            #expect(window.range.contains(now))
            #expect(!window.points.isEmpty)
        }
    }

    @Test func realLabelsOnlyWhenTheCurveIsUnavailable() {
        let now = start.addingTimeInterval(3 * 3600)
        let low = turn(7, "L", 1)
        let chart = TideChartData(currentTime: now, highLow: [turn(1, "H", nil), low], hourly: [])
        let missing = HorizonTideWindow(chart: chart, tide: nil, now: now, count: 2)
        #expect(missing.points.isEmpty)
        #expect(missing.next?.time == low.time)
        let tide = TideInfo(tideDirection: "Rising", tidePercentage: 20, predictions: [turn(1, "H", 4)])
        let filled = HorizonTideWindow(chart: chart, tide: tide, now: now, count: 2)
        #expect(!filled.points.isEmpty)
        #expect(filled.direction == "Tide falling")
        let expired = HorizonTideWindow(chart: chart, tide: tide, now: low.time, count: 2)
        #expect(expired.next == nil)
        #expect(expired.points.isEmpty)
    }
}
