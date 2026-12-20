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
    let count: HorizonRampCount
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
        HStack(spacing: 28) {
            Image(systemName: overnight ? "road.lanes" : "car")
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(flash ? palette.ink : count.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(verdict.headline)
                    .tv(42, .bold, tracking: -0.025)
                    .accessibilityIdentifier("verdictHeadline")
                HStack(spacing: 16) {
                    if let city { Text(city).tvLabel(21, color: palette.gold) }
                    Text(closure ?? verdict.detail)
                        .tv(27, .regular, tracking: -0.008)
                        .foregroundStyle(closure != nil ? TVInk.closureText : palette.dim)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .lineLimit(1).minimumScaleFactor(0.68)
            HStack(spacing: 10) {
                Image(systemName: "arrow.up").foregroundStyle(palette.gold)
                Text("Outlook · Ask")
                Text("Ramps").padding(.leading, 18)
                Image(systemName: "arrow.down").foregroundStyle(palette.gold)
            }
            .font(.archivo(25, weight: .semiBold))
            .foregroundStyle(palette.dim)
            .fixedSize()
            Rectangle().fill(palette.rule).frame(width: 2, height: 68)
            count
        }
        .padding(.horizontal, 80)
        .padding(.bottom, 8)
        .frame(height: 125)
        .background(LinearGradient(colors: [count.accent.opacity(0.09), .clear, count.accent.opacity(0.12)],
                                   startPoint: .leading, endPoint: .trailing))
        .overlay(alignment: .top) { Rectangle().fill(count.accent.opacity(0.48)).frame(height: 2) }
    }
}
