import SwiftUI
import WidgetKit
import BeachStatus

/// The system supplies margins and the rounded container. In tinted and
/// transparent modes the copy carries the status independently of color.
struct HorizonWidget: View {
    let entry: BoardEntry
    let family: WidgetFamily
    @Environment(\.widgetRenderingMode) private var rendering
    @Environment(\.showsWidgetContainerBackground) private var background

    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }
    private var fullColor: Bool { rendering == .fullColor && background }
    private var gold: Color { fullColor ? HorizonInk.gold : .primary }
    private var dim: Color { fullColor ? HorizonInk.dim : .primary.opacity(0.8) }
    private var ink: Color { fullColor ? HorizonInk.cream : .primary }
    private var aqua: Color { fullColor ? HorizonInk.aqua : .primary }

    private func color(_ ramp: Ramp) -> Color {
        if entry.overnight(ramp) || entry.stale { return dim }
        return fullColor ? HorizonInk.status(ramp.category) : .primary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 6 : 8) {
            header
            if large {
                headline
                if entry.ramps.count > 10 {
                    strip
                } else {
                    list
                }
                rule
                tide
            } else if small {
                strip
                Spacer(minLength: 0)
                headline
                Spacer(minLength: 0)
                timestamp
            } else {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        strip
                        headline
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Rectangle().fill(dim.opacity(0.22)).frame(width: 1)
                    tide.frame(width: 108)
                }
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "sun.horizon")
                .font(.system(size: small ? 13 : 17, weight: .medium)).accessibilityHidden(true)
            Text(entry.cityName.uppercased())
                .font(.archivo(small ? 10 : 11, weight: .bold)).tracking(small ? 0.65 : 1.1)
                .lineLimit(1).minimumScaleFactor(0.72)
            if !small {
                Spacer(minLength: 0)
                timestamp
                Link(destination: URL(string: "beachinfo://ask?listen=1")!) {
                    Image(systemName: "mic.fill").font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .overlay(Circle().strokeBorder(gold.opacity(0.5)))
                }
                .accessibilityLabel("Ask about the beach")
            }
        }
        .foregroundStyle(gold)
    }

    private var timestamp: some View {
        Text(entry.stale ? "Updates delayed" : SinceFormatter.clock(entry.date))
            .font(.archivo(11, weight: .semiBold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(entry.stale ? gold : dim)
    }

    private var strip: some View {
        HStack(spacing: 3) {
            ForEach(entry.displayedRamps) { ramp in
                Capsule().fill(color(ramp)).frame(height: 5)
                    .accessibilityLabel(ramp.shortDisplayName + " " + entry.status(ramp))
            }
        }
    }

    private var headline: some View {
        let size: CGFloat = small ? 29 : large ? 32 : 26
        return VStack(alignment: .leading, spacing: 4) {
            if let solo = entry.soloRamp {
                Text(solo.shortDisplayName).font(.archivo(14, weight: .semiBold))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            Text(entry.headline)
                .font(.custom("Georgia", fixedSize: size)).tracking(-0.8)
                .foregroundStyle(entry.stale ? gold : ink)
                .lineLimit(2).minimumScaleFactor(0.65)
                .layoutPriority(1)
            Text(hint)
                .font(.archivo(small ? 12 : 13, weight: .semiBold))
                .foregroundStyle(entry.stale ? gold : dim)
                .lineLimit(large ? 1 : 2).minimumScaleFactor(0.8)
        }
    }

    private var hint: String {
        if entry.stale { return entry.summary }
        if !small, let hint = entry.outlookHintLine { return hint }
        return entry.summary
    }

    private var rule: some View {
        Rectangle().fill(dim.opacity(0.22)).frame(height: 1)
    }

    private var list: some View {
        let paired = entry.ramps.count > 5
        let columns = Array(repeating: GridItem(.flexible(), spacing: 15), count: paired ? 2 : 1)
        let rows = max(1, (entry.ramps.count + columns.count - 1) / columns.count)
        return GeometryReader { geo in
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(entry.ramps) { ramp in
                    VStack(spacing: 0) {
                        rule
                        HStack(spacing: paired ? 4 : 7) {
                            Text(ramp.shortDisplayName)
                                .font(.archivo(paired ? 12 : 15, weight: .semiBold))
                                .foregroundStyle(ramp.accessID == entry.soloRamp?.accessID ? gold : ink)
                            Spacer(minLength: 0)
                            Circle().fill(color(ramp)).frame(width: 6, height: 6)
                            Text(entry.status(ramp)).font(.archivo(paired ? 11 : 13, weight: .semiBold))
                                .foregroundStyle(color(ramp)).layoutPriority(1)
                        }
                        .lineLimit(2).minimumScaleFactor(0.75)
                        .frame(height: max(0, geo.size.height / CGFloat(rows) - 1))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var tide: some View {
        let window = HorizonTideWindow(chart: entry.tideChart, tide: entry.tide, now: entry.date, count: 2)
        let layout = large ? AnyLayout(HStackLayout(spacing: 15))
                           : AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
        let current = window.points.min { abs($0.time.timeIntervalSince(entry.date)) < abs($1.time.timeIntervalSince(entry.date)) }
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(window.direction.uppercased()).font(.archivo(10, weight: .bold))
                    .tracking(0.9).foregroundStyle(aqua)
                if let current {
                    Text(String(format: "%.1f ft", current.height)).font(.archivo(20, weight: .semiBold))
                } else if window.next == nil {
                    Text("Unavailable").font(.archivo(12)).foregroundStyle(dim)
                }
            }
            if window.points.count > 1 {
                TideCurveShapeView(points: window.points, range: window.range, height: large ? 35 : 25,
                                   strokeColor: aqua, fillColor: aqua.opacity(0.16), nowLineColor: gold, now: entry.date)
                    .accessibilityHidden(true)
            }
            if let next = window.next {
                Text(next.label + " " + SinceFormatter.clock(next.time))
                    .font(.archivo(large ? 13 : 12, weight: .semiBold)).foregroundStyle(gold)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }
}

struct AccessoryCircularView: View {
    let entry: BoardEntry

    var body: some View {
        let unknown = entry.stale || entry.displayedRamps.isEmpty
        Gauge(value: unknown ? 0 : Double(entry.openCount), in: 0...Double(max(entry.displayedRamps.count, 1))) {
            Text("Open")
        } currentValueLabel: {
            if unknown {
                Image(systemName: "clock")
            } else {
                VStack(spacing: -1) {
                    Text("\(entry.openCount)/\(entry.displayedRamps.count)")
                        .font(.custom("Georgia", fixedSize: 17))
                    Text("OPEN").font(.archivo(8, weight: .bold)).tracking(0.8)
                }
            }
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .containerBackground(for: .widget) { Color.clear }
        .accessibilityLabel(entry.stale ? "Ramp updates delayed" : entry.headline)
    }
}

struct AccessoryRectangularView: View {
    let entry: BoardEntry

    private var accessoryHint: String {
        if entry.stale { return "Last known · " + entry.headline }
        if let hint = entry.outlookCompactLine { return hint }
        let window = HorizonTideWindow(chart: entry.tideChart, tide: entry.tide, now: entry.date, count: 2)
        if let next = window.next { return next.label + " " + SinceFormatter.clock(next.time) }
        return entry.summary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(entry.soloRamp?.shortDisplayName ?? entry.cityName, systemImage: "sun.horizon")
                .font(.archivo(11, weight: .semiBold))
            Text(entry.stale ? "Updates delayed" : entry.headline).font(.custom("Georgia", fixedSize: 17))
            Text(accessoryHint).font(.archivo(11)).opacity(0.8)
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
    }
}

struct AccessoryInlineView: View {
    let entry: BoardEntry

    var body: some View {
        Text((entry.soloRamp.map { $0.shortDisplayName + " · " } ?? "") +
             (entry.stale ? "Updates delayed" : entry.headline))
            .containerBackground(for: .widget) { Color.clear }
    }
}
