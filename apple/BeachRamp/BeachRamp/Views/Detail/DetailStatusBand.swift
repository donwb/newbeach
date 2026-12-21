import SwiftUI
import BeachStatus

struct DetailLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased()).font(.archivo(11, weight: .bold)).tracking(1.35)
            .foregroundStyle(HorizonInk.gold)
    }
}

struct DetailStatusBand: View {
    let model: BeachViewModel
    let ramp: Ramp
    let wide: Bool

    var body: some View {
        let overnight = model.isOvernightClosed(ramp)
        let color = model.isStale || overnight ? HorizonInk.dim : HorizonInk.status(ramp.category)
        let kicker = ramp.sortOrder.map { String(format: "Ramp %02d · ", $0) } ?? ""
        VStack(alignment: .leading, spacing: 10) {
            DetailLabel(kicker + ramp.cityDisplay)
            Text(ramp.rampDisplayName)
                .font(.custom("Georgia", size: wide ? 50 : 39, relativeTo: .largeTitle))
                .tracking(-1.5).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("detail.name")
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(overnight ? "Closed overnight" : ramp.statusLabel)
                    .foregroundStyle(color).font(.archivo(19, weight: .semiBold))
                if !overnight, !model.isStale, let since = ramp.statusSince {
                    Text("since \(SinceFormatter.string(from: since))")
                        .font(.archivo(14)).foregroundStyle(HorizonInk.dim)
                }
            }
            .accessibilityElement(children: .combine)
            if model.isStale {
                Label("Last known status · Ramp updates delayed", systemImage: "clock")
                    .foregroundStyle(HorizonInk.gold).font(.archivo(15, weight: .semiBold))
            } else if let line = model.outlookLine(for: ramp), !line.isEmpty {
                Text(line).font(.archivo(16)).fixedSize(horizontal: false, vertical: true)
            }
            if let surf = model.outlook?.surfReport?.line, !surf.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: "water.waves").foregroundStyle(HorizonInk.aqua).accessibilityLabel("Surf")
                    Text(surf).font(.archivo(14)).foregroundStyle(HorizonInk.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TodayStatusBandView: View {
    let intervals: RampIntervals?
    let now: Date
    let loading: Bool

    private var day: DateInterval {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = SinceFormatter.eastern
        return calendar.dateInterval(of: .day, for: now)!
    }

    var body: some View {
        let history = segments
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                DetailLabel("Today")
                Spacer()
                Text("Now · \(SinceFormatter.clock(now))").font(.archivo(12)).foregroundStyle(HorizonInk.dim)
            }
            if intervals == nil {
                Text(loading ? "Loading history…" : "History unavailable.")
                    .font(.archivo(13)).foregroundStyle(HorizonInk.dim)
            } else if history.isEmpty {
                Text("No status history yet today.").font(.archivo(13)).foregroundStyle(HorizonInk.dim)
            } else {
                GeometryReader { geo in
                    let width = geo.size.width
                    ZStack(alignment: .topLeading) {
                        ZStack(alignment: .leading) {
                            Rectangle().fill(HorizonInk.rule)
                            ForEach(history.indices, id: \.self) { i in
                                let seg = history[i]
                                Rectangle().fill(HorizonInk.status(seg.category))
                                    .frame(width: max(1, seg.fraction * width - 1))
                                    .offset(x: seg.startFraction * width)
                            }
                        }
                        .frame(height: 9).clipShape(Capsule()).padding(.top, 6)
                        Capsule().fill(HorizonInk.cream).frame(width: 2, height: 21)
                            .offset(x: nowFraction * width - 1)
                        ForEach(labelPositions(history, width: width), id: \.index) { item in
                            let seg = history[item.index]
                            VStack(alignment: .leading, spacing: 2) {
                                Text(SinceFormatter.clock(seg.start))
                                    .font(.archivo(12, weight: .semiBold)).monospacedDigit()
                                Text(seg.label).font(.archivo(11)).foregroundStyle(HorizonInk.dim)
                            }
                            .frame(width: Self.labelWidth, alignment: .leading)
                            .offset(x: item.x, y: 25)
                        }
                    }
                }
                .frame(height: 56)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private struct Segment {
        let category: StatusCategory
        let label: String
        let start: Date
        let fraction: CGFloat
        /// Where this segment begins in the day, 0...1.
        let startFraction: CGFloat
    }

    private static let labelWidth: CGFloat = 76

    /// Every segment keeps its label at (or as near as fits to) its true
    /// start position: greedy left-to-right, each label pushed right past the
    /// previous one when starts cluster, trailing labels dropped only when
    /// the row is genuinely out of room.
    private func labelPositions(_ segments: [Segment], width: CGFloat) -> [(index: Int, x: CGFloat)] {
        var placed: [(index: Int, x: CGFloat)] = []
        var nextFree: CGFloat = 0
        for (i, seg) in segments.enumerated() {
            let ideal = seg.startFraction * width
            let x = max(ideal, nextFree)
            guard x <= width - Self.labelWidth else { break }
            placed.append((index: i, x: x))
            nextFree = x + Self.labelWidth + 6
        }
        return placed
    }

    /// Today's intervals, clipped midnight → now (the band runs to midnight,
    /// but the future is unknown — segments end at now and the remainder of
    /// the day stays empty in the math below by scaling to the full day).
    private var segments: [Segment] {
        guard let intervals else { return [] }
        let dayStart = day.start
        let dayLength = day.duration
        var result: [Segment] = []
        for interval in intervals.intervals {
            let start = max(interval.start, dayStart)
            let end = min(interval.end, now)
            guard end > start else { continue }
            result.append(Segment(
                category: interval.statusCategory,
                label: interval.statusCategory.label(for: interval.status),
                start: start,
                fraction: CGFloat(end.timeIntervalSince(start) / dayLength),
                startFraction: CGFloat(start.timeIntervalSince(dayStart) / dayLength)
            ))
        }
        return result
    }

    private var nowFraction: CGFloat {
        return CGFloat(min(now.timeIntervalSince(day.start) / day.duration, 1))
    }
}

/// The ramp's facts — Address, Driving hours, Closes above, Selected cam —
/// showing only the ones that have a value: empty cells are noise, and the
/// curated metadata (address, closure height) is filled in ramp by ramp.
/// Driving hours fall back to the server's day schedule when the ramp has
/// no curated hours of its own.
struct FactsGrid: View {
    let ramp: Ramp
    let selectedCam: String?
    /// The day's driving frame from the outlook schedule ("~8am–6:30pm").
    var scheduleHours: String? = nil
    /// 2 on iPhone; 4 across in the iPad sheet.
    var columns: Int = 2

    private var facts: [(label: String, value: String)] {
        var list: [(String, String)] = []
        if let address = ramp.address, !address.isEmpty { list.append(("Address", address)) }
        if let hours = ramp.drivingHours ?? scheduleHours, !hours.isEmpty { list.append(("Driving hours", hours)) }
        if let ft = ramp.closureHeightFt { list.append(("Closes above", String(format: "%.1f ft tide", ft))) }
        if let selectedCam, !selectedCam.isEmpty { list.append(("Selected cam", selectedCam)) }
        return list.map { (label: $0.0, value: $0.1) }
    }

    var body: some View {
        let rows = stride(from: 0, to: facts.count, by: columns).map { Array(facts[$0..<min($0 + columns, facts.count)]) }
        if !rows.isEmpty {
            Grid(alignment: .topLeading, horizontalSpacing: 24, verticalSpacing: 18) {
                ForEach(rows.indices, id: \.self) { r in
                    GridRow {
                        ForEach(rows[r].indices, id: \.self) { i in
                            fact(rows[r][i].label, rows[r][i].value)
                        }
                    }
                }
            }
        }
    }

    private func fact(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HorizonRule()
            Text(label.uppercased())
                .font(.archivo(10, weight: .bold))
                .tracking(10 * ArchivoTracking.kicker)
                .foregroundStyle(HorizonInk.dim)
            Text(value ?? "—")
                .font(.archivo(15, weight: .semiBold))
                .foregroundStyle(HorizonInk.cream)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
