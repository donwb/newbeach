import SwiftUI
import BeachStatus

/// Horizon occupies the 620 points below the uninterrupted panorama.
struct LedgerView: View {
    let palette: HorizonPalette
    let verdict: TVVerdictModel
    let flashToken: Int
    let tideChart: TideChartData?
    let tide: TideInfo?
    let now: Date
    let city: String?
    let surf: TVSurfBoxModel
    let closure: String?
    let overnight: Bool
    @State private var flash = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                SurfRead(surf: surf, palette: palette)
                HorizonTide(window: HorizonTideWindow(chart: tideChart, tide: tide, now: now),
                            now: now, palette: palette)
            }
            .background(palette.panel.animation(.easeInOut(duration: 2), value: palette.altitude))
            summary
        }
        .foregroundStyle(palette.ink)
        .onChange(of: flashToken) {
            flash = true
            withAnimation(.easeOut(duration: 0.8).delay(0.15)) { flash = false }
        }
    }

    private var summary: some View {
        HStack(spacing: 24) {
            Image(systemName: overnight ? "road.lanes" : "car")
                .font(.system(size: 37, weight: .regular))
                .foregroundStyle(flash ? palette.ink : palette.gold)
                .accessibilityHidden(true)
            if let city {
                Text(city).tvLabel(22, color: palette.dim).lineLimit(2)
            }
            Text(verdict.headline)
                .tv(34, .semiBold, tracking: -0.018)
                .lineLimit(2)
                .accessibilityIdentifier("verdictHeadline")
            Circle().fill(palette.dim.opacity(0.72)).frame(width: 6, height: 6)
            Text(closure ?? verdict.detail)
                .tv(29, .regular, tracking: -0.008)
                .foregroundStyle(closure != nil ? TVInk.closureText : palette.dim)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(-1)
            HStack(spacing: 10) {
                Image(systemName: "arrow.up").foregroundStyle(palette.gold)
                Text("Outlook · Ask")
                Text("Ramps").padding(.leading, 23)
                Image(systemName: "arrow.down").foregroundStyle(palette.gold)
            }
            .font(.archivo(27, weight: .semiBold))
            .fixedSize()
        }
        .minimumScaleFactor(0.73)
        .padding(.bottom, 12)
        .frame(height: 125)
        .overlay(alignment: .top) { Rectangle().fill(palette.rule).frame(height: 2) }
        .padding(.horizontal, 80)
    }
}
