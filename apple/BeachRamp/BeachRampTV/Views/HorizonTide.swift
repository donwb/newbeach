import SwiftUI
import BeachStatus

/// Four labeled turns, advancing to include the first one after midnight.
/// Positions follow elapsed time (including on DST nights). Reflected curve
/// endpoints are drawing aids only and never become forecast labels.
struct HorizonTideWindow {
    let turns: [TidePrediction]
    let next: TidePrediction?
    let range: ClosedRange<Date>
    let points: [TideCurve.Point]
    let direction: String

    init(chart: TideChartData?, tide: TideInfo?, now: Date) {
        var byTime = [Date: TidePrediction]()
        for turn in (chart?.highLow ?? []) + (chart?.tomorrowHighLow ?? []) + (tide?.predictions ?? []) {
            guard turn.type == "H" || turn.type == "L", turn.height?.isFinite != false else { continue }
            if byTime[turn.time]?.height == nil { byTime[turn.time] = turn }
        }
        let all = byTime.values.sorted { $0.time < $1.time }
        let index = all.firstIndex { $0.time > now } ?? all.count
        let upcoming = index < all.count ? all[index] : nil
        next = upcoming
        let start = max(0, min(index, all.count - 1) - 3)
        let visible = Array(all.dropFirst(start).prefix(4))
        turns = visible
        let left = min(visible.first?.time ?? now, now)
        let right = max(visible.last?.time ?? now, now)
        let padding = max(3600, right.timeIntervalSince(left) * 225 / 1470)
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

    func x(_ time: Date) -> CGFloat {
        time.timeIntervalSince(range.lowerBound) / range.upperBound.timeIntervalSince(range.lowerBound) * TVMetrics.pictureWidth
    }

    /// Keep the now text clear of the time labels halfway between turns.
    /// Only the caption can shift. The dashed pointer stays at the true time.
    func caption(at now: Date) -> CGPoint {
        let closest = turns.min { abs($0.time.timeIntervalSince(now)) < abs($1.time.timeIntervalSince(now)) }
        let above = closest?.type == "L"
        let row = turns.filter { ($0.type == "H") == above }
        let marker = x(now)
        var center = marker
        for turn in row {
            let other = x(turn.time)
            let clearance: CGFloat = turn.time == next?.time ? 269 : 231
            if abs(marker - other) < clearance {
                center = other + (marker < other ? -clearance : clearance)
            }
        }
        return CGPoint(x: min(1710, max(210, center)), y: above ? 34 : 198)
    }

    func label(_ turn: TidePrediction) -> String {
        let prefix = turn.time == next?.time ? "Next " : ""
        return prefix + turn.label + " " + SinceFormatter.clock(turn.time, timeZone: TVTideWave.eastern)
    }
}

struct HorizonTide: View {
    let window: HorizonTideWindow
    let now: Date
    let palette: HorizonPalette

    var body: some View {
        Group {
            if let low = window.points.map(\.height).min(),
               let high = window.points.map(\.height).max(), high > low,
               let current = window.points.min(by: { abs($0.time.timeIntervalSince(now)) < abs($1.time.timeIntervalSince(now)) }) {
                graph(low: low, high: high, current: current)
            } else {
                HStack(spacing: 36) {
                    Text(window.direction).tv(38, .semiBold)
                    if let next = window.next {
                        Text(window.label(next)).tv(34, .bold).foregroundStyle(palette.gold)
                    }
                    Text("Tide chart unavailable").tv(29).foregroundStyle(palette.dim)
                }
            }
        }
        .frame(width: TVMetrics.pictureWidth, height: 235)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("horizonTide")
    }

    private func graph(low: Double, high: Double, current: TideCurve.Point) -> some View {
        func y(_ value: Double) -> CGFloat { 159 - 80 * (value - low) / (high - low) }
        let here = CGPoint(x: window.x(now), y: y(current.height))
        let caption = window.caption(at: now)
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                var line = Path()
                for (i, point) in window.points.enumerated() {
                    let pt = CGPoint(x: window.x(point.time), y: y(point.height))
                    if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                }
                var fill = line
                fill.addLine(to: CGPoint(x: size.width, y: size.height))
                fill.addLine(to: CGPoint(x: 0, y: size.height))
                fill.closeSubpath()
                context.fill(fill, with: .linearGradient(Gradient(colors: [palette.aqua.opacity(0.25), .clear]),
                    startPoint: CGPoint(x: 0, y: 79), endPoint: CGPoint(x: 0, y: 235)))
                for i in 1...8 {
                    let offset = line.offsetBy(dx: 0, dy: CGFloat(i * 8))
                    context.stroke(offset, with: .color(palette.aqua.opacity(0.12 - 0.013 * Double(i))), lineWidth: 1.5)
                }
                context.stroke(line, with: .color(palette.aqua), lineWidth: 4)
                var pointer = Path()
                pointer.move(to: CGPoint(x: here.x, y: caption.y + (caption.y < here.y ? 25 : -25)))
                pointer.addLine(to: here)
                context.stroke(pointer, with: .color(palette.gold), style: StrokeStyle(lineWidth: 2.5, dash: [5, 5]))
            }
            ForEach(window.turns) { turn in
                let next = turn.time == window.next?.time
                let x = window.x(turn.time)
                if let value = turn.height {
                    dot(size: next ? 17 : 13, color: next ? palette.gold : palette.aqua)
                        .position(x: x, y: y(value))
                }
                Text(window.label(turn)).tv(28, next ? .bold : .semiBold)
                    .foregroundStyle(next ? palette.gold : palette.dim)
                    .lineLimit(1).minimumScaleFactor(0.82)
                    .frame(width: 310)
                    .position(x: x, y: turn.type == "H" ? 39 : 198)
            }
            dot(size: 22, color: palette.gold)
                .background(Circle().fill(palette.gold.opacity(0.18)).frame(width: 38, height: 38))
                .position(here)
            HStack(spacing: 9) {
                Text(window.direction).tv(30, .bold)
                Image(systemName: window.direction == "Tide rising" ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 26, weight: .medium)).accessibilityHidden(true)
            }
            .foregroundStyle(palette.gold)
            .position(caption)
        }
    }

    private func dot(size: CGFloat, color: Color) -> some View {
        Circle().fill(color).overlay(Circle().stroke(palette.base, lineWidth: 2))
            .frame(width: size, height: size)
    }
}
