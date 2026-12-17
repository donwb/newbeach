import SwiftUI
import BeachStatus

/// The at-rest board. The camera and ramp location are independent.
struct LedgerView: View {
    let framing: TVMetrics.Framing
    let verdict: TVVerdictModel
    let flashToken: Int
    let tideChart: TideChartData?
    let tide: TideInfo?
    let now: Date
    let city: String
    let surf: TVSurfBoxModel
    let closure: String?
    @State private var flash = false

    private var zoom: Bool { framing == .zoom }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                SurfRead(surf: surf, zoom: zoom)
                    .padding(.trailing, 42)
                    .frame(width: 930, alignment: .leading)
                tidePanel
                    .padding(.leading, 52)
                    .overlay(alignment: .leading) { Rectangle().fill(TVInk.rule).frame(width: 2) }
            }
            .frame(maxHeight: .infinity)
            summary
        }
        .padding(.horizontal, TVMetrics.sidePad)
        .foregroundStyle(TVInk.type)
        .onChange(of: flashToken) {
            flash = true
            withAnimation(.easeOut(duration: 0.8).delay(0.15)) { flash = false }
        }
    }

    private var summary: some View {
        HStack(spacing: 25) {
            Text("\(city) ramps").tvLabel(24, color: TVInk.typeMuted)
            Text(verdict.headline)
                .tv(35, .bold, tracking: -0.02)
                .lineLimit(2)
                .accessibilityIdentifier("verdictHeadline")
            Rectangle().fill(flash ? TVInk.type : verdict.barColor).frame(width: 7, height: 36)
            Group {
                if let closure {
                    Text(closure).tv(30, .semiBold).foregroundStyle(TVInk.closureText)
                } else {
                    Text(verdict.detail).tv(28).foregroundStyle(TVInk.typeMuted)
                }
            }
            .lineLimit(2)
            .frame(minWidth: 560, maxWidth: .infinity, alignment: .leading)
            .layoutPriority(-1)
            Spacer(minLength: 0)
            Text("↑ Outlook · Ask").tv(26, .semiBold).foregroundStyle(TVInk.sand)
            Text("Ramps ↓").tv(29, .bold).foregroundStyle(TVInk.sand)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.bottom, 12)
        .frame(height: 119)
        .overlay(alignment: .top) { Rectangle().fill(TVInk.rule).frame(height: 2) }
    }

    private var tidePanel: some View {
        let wave = TVTideWave(chart: tideChart, now: now)
        let turns = (tideChart?.highLow ?? tide?.predictions ?? []) + (tideChart?.tomorrowHighLow ?? [])
        let next = turns.first { $0.time > now }
        let direction = tide?.tideDirection.lowercased()
        return VStack(alignment: .leading, spacing: zoom ? 14 : 36) {
            HStack(spacing: 20) {
                Text(direction == "dropping" ? "Tide falling" : direction.map { "Tide \($0)" } ?? "Tide")
                    .tv(zoom ? 49 : 60, .bold, tracking: -0.03)
                Spacer(minLength: 0)
                if let next {
                    Text("\(next.label) at \(TVTideWave.clock(next.time))")
                        .tv(36, .bold).foregroundStyle(TVInk.sand)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            if wave.points.isEmpty {
                Text("Tide chart unavailable").tv(29).foregroundStyle(TVInk.typeMuted)
            } else {
                TideCurveShapeView(
                    points: wave.points, range: wave.range, height: zoom ? 145 : 190,
                    strokeWidth: 4, strokeColor: Color(boardHex: 0xA4D4DE),
                    fillColor: Color(boardHex: 0x91E2EF).opacity(0.19),
                    nowLineColor: TVInk.sand, now: now,
                    markers: wave.markers, markerFont: .archivo(24, weight: .semiBold),
                    markerLabelColor: TVInk.typeMuted, labelBand: 30
                )
                .accessibilityIdentifier("verdictTideWave")
            }
        }
    }
}
