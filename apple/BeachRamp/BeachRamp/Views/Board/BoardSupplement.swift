import SwiftUI
import BeachStatus

/// Four-up forecast strip from the NWS daytime periods.
struct ForecastRow: View {
    let weather: WeatherInfo?

    var body: some View {
        let t = TokenSet.night
        VStack(alignment: .leading, spacing: 10) {
            Text("Forecast".uppercased())
                .font(.archivo(10, weight: .bold))
                .tracking(10 * ArchivoTracking.kicker)
                .foregroundStyle(t.ink2)
            HStack(alignment: .top, spacing: 0) {
                ForEach(periods, id: \.name) { period in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shortName(period.name).uppercased())
                            .font(.archivo(10, weight: .bold))
                            .tracking(10 * ArchivoTracking.kicker)
                            .foregroundStyle(t.ink2)
                        Text("\(period.temperature)°")
                            .font(.archivo(22, weight: .extraBold))
                            .monospacedDigit()
                            .foregroundStyle(t.ink)
                        Text(condensed(period.shortDescription))
                            .font(.archivo(11))
                            .foregroundStyle(t.ink2)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var periods: [ForecastPeriod] {
        (weather?.forecast ?? []).filter(\.isDaytime).prefix(4).map { $0 }
    }

    private func shortName(_ name: String) -> String {
        if name.lowercased() == "today" || name.lowercased() == "this afternoon" { return "Today" }
        return String(name.prefix(3))
    }

    private func condensed(_ description: String) -> String {
        // "Slight Chance Showers And Thunderstorms" → "Storms"; otherwise the
        // first two words ("Mostly Sunny") carry the gist.
        let lower = description.lowercased()
        if lower.contains("thunderstorm") { return "Storms" }
        if lower.contains("shower") || lower.contains("rain") { return "Showers" }
        return description.split(separator: " ").prefix(2).joined(separator: " ")
    }
}

/// The city-wide activity feed under the ramp grid.
struct RecentChangesList: View {
    let entries: [ActivityEntry]

    var body: some View {
        let t = TokenSet.night
        VStack(alignment: .leading, spacing: 10) {
            Text("Recent changes".uppercased())
                .font(.archivo(10, weight: .bold))
                .tracking(10 * ArchivoTracking.kicker)
                .foregroundStyle(t.ink2)
            if entries.isEmpty {
                Text("No changes yet today.")
                    .font(.archivo(12))
                    .foregroundStyle(t.ink2)
            } else {
                VStack(spacing: 0) {
                    ForEach(entries.prefix(6)) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(SinceFormatter.string(from: entry.recordedAt))
                                .font(.archivo(13))
                                .monospacedDigit()
                                .foregroundStyle(t.ink2)
                                .frame(width: 85, alignment: .leading)
                            Text(entry.rampDisplayName ?? entry.accessID)
                                .font(.archivo(13, weight: .extraBold))
                                .foregroundStyle(t.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(entry.statusDisplay)
                                .font(.archivo(13))
                                .foregroundStyle(t.ink)
                                .multilineTextAlignment(.trailing)
                        }
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(t.rule2).frame(height: 1)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// The board's footer: sources and the feed timestamp.
struct BoardFooterView: View {
    let updatedAt: Date?

    var body: some View {
        let t = TokenSet.night
        VStack(alignment: .leading, spacing: 2) {
            Text("NOAA · Volusia County Beach Safety")
                .font(.archivo(11))
                .foregroundStyle(t.ink2)
            if let updatedAt {
                Text("Updated \(SinceFormatter.clock(updatedAt))")
                    .font(.archivo(11))
                    .monospacedDigit()
                    .foregroundStyle(t.ink2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
