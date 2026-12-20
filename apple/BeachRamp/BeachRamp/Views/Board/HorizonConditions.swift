import SwiftUI
import BeachStatus

struct HorizonInk {
    let day: Bool
    var paper: Color { day ? Color(red: 0.063, green: 0.18, blue: 0.224) : Color(red: 0.027, green: 0.094, blue: 0.133) }
    var sea: Color { day ? Color(red: 0.09, green: 0.28, blue: 0.34) : Color(red: 0.055, green: 0.15, blue: 0.2) }
    static let cream = Color(red: 0.98, green: 0.965, blue: 0.92)
    static let gold = Color(red: 1, green: 0.855, blue: 0.61)
    static let aqua = Color(red: 0.58, green: 0.9, blue: 0.86)
    static let dim = Color(red: 0.75, green: 0.84, blue: 0.87)
    static let rule = dim.opacity(0.22)
    static let coral = Color(red: 1, green: 0.65, blue: 0.56)
    static let open = Color(red: 0.53, green: 0.9, blue: 0.72)

    static func status(_ category: StatusCategory) -> Color {
        switch category {
        case .open: open
        case .limited: gold
        case .closed: coral
        }
    }
}

extension BeachViewModel {
    var horizonSurf: HorizonSurf {
        let report = outlook?.surfReport
        let context = outlook?.surf
        let forecast = weather?.forecast.first
        let observation = report?.observedAt ?? context?.observedAt
        return HorizonSurf(
            line: surfReportLine ?? "No surf read right now.",
            period: context?.dominantPeriodS.map { Int($0.rounded()) },
            risk: report?.ripRisk,
            buoyAge: observation.map { SinceFormatter.string(from: $0) },
            height: context?.waveHeightFt,
            windDirection: forecast?.windDirection,
            windSpeed: forecast?.windSpeed,
            water: tideInfo?.waterTempAvg
        )
    }
}

struct HorizonConditions: View {
    let model: BeachViewModel
    var horizontal = false
    @Environment(\.ground) private var ground

    var body: some View {
        let ink = HorizonInk(day: ground.isDay)
        VStack(spacing: 0) {
            if horizontal {
                HStack(spacing: 14) {
                    call(model.horizonSurf, size: 43)
                        .containerRelativeFrame(.horizontal) { length, _ in length * 0.39 }
                    metrics(model.horizonSurf, large: true)
                }
                .padding(.horizontal, 28).padding(.vertical, 24)
            } else {
                ViewThatFits(in: .horizontal) {
                    vertical(large: true).frame(minWidth: 530)
                    vertical(large: false)
                }
            }
            HorizonCurve(model: model)
        }
        .background(LinearGradient(colors: [ink.sea, ink.sea.opacity(0.74)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func vertical(large: Bool) -> some View {
        VStack(alignment: .leading, spacing: large ? 32 : 22) {
            call(model.horizonSurf, size: large ? 61 : 44)
            metrics(model.horizonSurf, large: large)
                .padding(.horizontal, -10)
        }
        .padding(.horizontal, large ? 32 : 20)
        .padding(.top, large ? 36 : 22)
        .padding(.bottom, large ? 22 : 9)
    }

    private func call(_ surf: HorizonSurf, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("SURF REPORT").font(.archivo(11, weight: .bold)).tracking(1.6)
                    .foregroundStyle(HorizonInk.gold)
                if let at = surf.buoyAge {
                    Text("·  Buoy read at \(at)").font(.archivo(12)).foregroundStyle(HorizonInk.dim)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            let stop = surf.headline.hasSuffix(".")
            let words = stop ? String(surf.headline.dropLast()) : surf.headline
            Text("\(words)\(Text(stop ? "." : "").foregroundColor(HorizonInk.gold))")
                .font(.custom("Georgia", size: size, relativeTo: .largeTitle))
                .tracking(-size * 0.045)
                .lineLimit(2).minimumScaleFactor(0.65)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("surfHeadline")
            if let aside = surf.aside {
                Text(aside).font(.archivo(size > 50 ? 21 : 17))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metrics(_ surf: HorizonSurf, large: Bool) -> some View {
        let offshore = [surf.height.map { String(format: "%.1f ft", $0) }, surf.period.map { "\($0) s" }]
            .compactMap { $0 }.joined(separator: " · ")
        let wind = [surf.windDirection, surf.windSpeed].compactMap { $0 }
            .joined(separator: " ").replacingOccurrences(of: " to ", with: "–")
        let risk: Color? = switch surf.risk?.lowercased() {
        case "high": HorizonInk.coral
        case "moderate": HorizonInk.gold
        default: nil
        }
        return HStack(spacing: 0) {
            metric("Offshore", offshore, "water.waves", large)
            divider
            metric("Wind", wind, surf.bearing == nil ? "wind" : "location.north.circle", large, angle: surf.bearing ?? 0)
                .accessibilityHint("Forecast wind")
            divider
            metric("Water", surf.water.map { "\(Int($0.rounded()))°" } ?? "—", "thermometer.medium", large)
            divider
            metric("Rip risk", surf.risk ?? "—", "flag", large, color: risk)
        }
    }

    private var divider: some View {
        Rectangle().fill(HorizonInk.rule).frame(width: 1, height: 50)
    }

    private func metric(_ label: String, _ value: String, _ symbol: String,
                        _ large: Bool, color: Color? = nil, angle: Double = 0) -> some View {
        VStack(spacing: large ? 8 : 5) {
            Image(systemName: symbol).font(.system(size: large ? 29 : 24, weight: .light))
                .rotationEffect(.degrees(angle)).foregroundStyle(color ?? HorizonInk.aqua)
                .frame(height: large ? 35 : 29).accessibilityHidden(true)
            Text(label.uppercased()).font(.archivo(large ? 11 : 9, weight: .bold))
                .tracking(1.15).foregroundStyle(HorizonInk.dim)
            Text(value.isEmpty ? "—" : value).font(.archivo(large ? 21 : 16, weight: .semiBold))
                .tracking(-0.35).foregroundStyle(color ?? HorizonInk.cream)
                .lineLimit(1).minimumScaleFactor(0.68).padding(.horizontal, 5)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Draw only the real turns as labels. Interpolated points are for the curve.
private struct HorizonCurve: View {
    let model: BeachViewModel
    @Environment(\.ground) private var ground

    var body: some View {
        GeometryReader { geo in
            let count = geo.size.width < 510 ? 2 : geo.size.width < 740 ? 3 : 4
            let window = HorizonTideWindow(chart: model.tideChart, tide: model.tideInfo, now: ground.date, count: count)
            let summary = window.direction + (window.next.map { " · Next " + label($0) } ?? "")
            if let low = window.points.map(\.height).min(),
               let high = window.points.map(\.height).max(), high > low {
                Canvas { context, size in
                    draw(&context, size, window, now: ground.date, low: low, high: high)
                }
                .accessibilityElement().accessibilityLabel(summary)
            } else {
                VStack(spacing: 8) {
                    Text(summary).font(.archivo(16, weight: .semiBold)).foregroundStyle(HorizonInk.gold)
                    Text("Tide chart unavailable").font(.archivo(13)).foregroundStyle(HorizonInk.dim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: 135)
    }

    private func label(_ turn: TidePrediction) -> String {
        turn.label + " " + SinceFormatter.clock(turn.time)
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ window: HorizonTideWindow,
                      now: Date, low: Double, high: Double) {
        let w = size.width, h = size.height
        let span = window.range.upperBound.timeIntervalSince(window.range.lowerBound)
        func x(_ time: Date) -> CGFloat { time.timeIntervalSince(window.range.lowerBound) / span * w }
        func y(_ level: Double) -> CGFloat { 38 + (high - level) / (high - low) * (h - 76) }
        var path = Path()
        for (i, p) in window.points.enumerated() {
            let point = CGPoint(x: x(p.time), y: y(p.height))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        var fill = path
        fill.addLine(to: CGPoint(x: w, y: h))
        fill.addLine(to: CGPoint(x: 0, y: h))
        fill.closeSubpath()
        let mint = HorizonInk.aqua, gold = HorizonInk.gold
        ctx.fill(fill, with: .linearGradient(Gradient(colors: [mint.opacity(0.27), mint.opacity(0.02)]),
                                           startPoint: CGPoint(x: 0, y: 38), endPoint: CGPoint(x: 0, y: h)))
        for i in 1...7 {
            ctx.stroke(path.offsetBy(dx: 0, dy: CGFloat(i * 3)), with: .color(mint.opacity(0.1 - Double(i) * 0.012)))
        }
        ctx.stroke(path, with: .color(mint), lineWidth: 2)
        let font = Font.archivo(w < 510 ? 12 : 14, weight: .semiBold)
        guard let current = window.points.min(by: { abs($0.time.timeIntervalSince(now)) < abs($1.time.timeIntervalSince(now)) }) else { return }
        let point = CGPoint(x: x(now), y: y(current.height))
        let closest = window.turns.min { abs(x($0.time) - point.x) < abs(x($1.time) - point.x) }
        let above = closest?.type == "L"
        let captionY: CGFloat = above ? 18 : h - 18
        var captionX = min(w - 48, max(48, point.x))
        for turn in window.turns {
            guard let height = turn.height else { continue }
            let cx = x(turn.time), cy = y(height)
            let next = turn.time == window.next?.time
            let top = turn.type == "H"
            let title = (next && w >= 510 ? "Next " : "") + label(turn)
            let text = ctx.resolve(Text(title).font(font).foregroundColor(next ? gold : HorizonInk.cream))
            let half = text.measure(in: size).width / 2
            let labelX = min(w - half - 3, max(half + 3, cx))
            ctx.draw(text, at: CGPoint(x: labelX, y: top ? 18 : h - 18))
            ctx.fill(Path(ellipseIn: CGRect(x: cx-3, y: cy-3, width: 6, height: 6)), with: .color(next ? gold : mint))
            if top == above && abs(labelX - captionX) < half + 50 {
                captionX = labelX + (point.x < labelX ? -1 : 1) * (half + 50)
            }
        }
        let caption = window.direction + (window.next?.type == "H" ? " ↗︎" : " ↘︎")
        ctx.draw(Text(caption).font(font).foregroundColor(gold),
                 at: CGPoint(x: min(w - 48, max(48, captionX)), y: captionY))
        var line = Path()
        line.move(to: point)
        line.addLine(to: CGPoint(x: point.x, y: above ? 32 : h - 32))
        ctx.stroke(line, with: .color(gold), style: StrokeStyle(lineWidth: 1.5, dash: [3,3]))
        ctx.fill(Path(ellipseIn: CGRect(x: point.x-9, y: point.y-9, width: 18, height: 18)), with: .color(gold.opacity(0.32)))
        ctx.fill(Path(ellipseIn: CGRect(x: point.x-5, y: point.y-5, width: 10, height: 10)), with: .color(gold))
    }
}
