import Foundation

/// Real labeled turns, advancing to include the first one after midnight.
/// Positions follow elapsed time (including on DST nights). Reflected curve
/// endpoints are drawing aids only and never become forecast labels.
public struct HorizonTideWindow {
    public let turns: [TidePrediction]
    public let next: TidePrediction?
    public let range: ClosedRange<Date>
    public let points: [TideCurve.Point]
    public let direction: String

    public init(chart: TideChartData?, tide: TideInfo?, now: Date, count: Int = 4) {
        let count = max(2, count)
        var byTime = [Date: TidePrediction]()
        for turn in (chart?.highLow ?? []) + (chart?.tomorrowHighLow ?? []) + (tide?.predictions ?? []) {
            guard turn.type == "H" || turn.type == "L", turn.height?.isFinite != false else { continue }
            if byTime[turn.time]?.height == nil { byTime[turn.time] = turn }
        }
        let all = byTime.values.sorted { $0.time < $1.time }
        let index = all.firstIndex { $0.time > now } ?? all.count
        let upcoming = index < all.count ? all[index] : nil
        next = upcoming
        let start = max(0, min(index, all.count - 1) - (count - 1))
        let visible = Array(all.dropFirst(start).prefix(count))
        turns = visible
        let left = min(visible.first?.time ?? now, now)
        let right = max(visible.last?.time ?? now, now)
        let padding = max(3600, right.timeIntervalSince(left) * (count == 2 ? 0.42 : count == 3 ? 0.22 : 225.0 / 1470))
        range = left.addingTimeInterval(-padding)...right.addingTimeInterval(padding)

        let reported = tide?.tideDirection.lowercased()
        // A cached direction can lag a turn. Use the same instant as the marker.
        if let upcoming {
            direction = upcoming.type == "H" ? "Tide rising" : "Tide falling"
        } else if reported == "rising" || reported == "dropping" || reported == "falling" {
            direction = reported == "rising" ? "Tide rising" : "Tide falling"
        } else {
            direction = "Tide"
        }
        // Do not interpolate across an unknown turn or project an expired chart.
        if upcoming != nil, visible.count >= 2,
           visible.allSatisfy({ $0.height?.isFinite == true }),
           zip(visible, visible.dropFirst()).allSatisfy({ $0.type != $1.type }) {
            points = TideCurve.points(extremes: all, in: range, stepMinutes: 2)
        } else {
            points = []
        }
    }
}
