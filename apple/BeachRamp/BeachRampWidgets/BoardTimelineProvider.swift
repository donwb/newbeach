import WidgetKit
import SwiftUI
import BeachStatus

struct BoardEntry: TimelineEntry {
    let date: Date
    let cityName: String
    /// City ramps in board order, already narrowed by the Show mode.
    let ramps: [Ramp]
    /// The one ramp, when the widget is in One Ramp mode.
    let soloRamp: Ramp?
    let tide: TideInfo?
    let tideChart: TideChartData?
    let outlook: Outlook?
    let stale: Bool

    /// Ground state baked per entry — sun math needs no network, so the sky
    /// stays right even when the fetch is skipped.
    var ground: GroundState { GroundState.compute(at: date) }

    var verdict: Verdict {
        if let soloRamp {
            let others = ramps.filter { $0.accessID != soloRamp.accessID && $0.category == .open }
            let solo = VerdictBuilder.build(ramps: [soloRamp], tide: tide, sunset: nil,
                                            now: date, dataAge: stale ? 9999 : nil)
            _ = others
            return solo
        }
        return VerdictBuilder.build(ramps: ramps, tide: tide, sunset: nil,
                                    now: date, dataAge: stale ? 9999 : nil)
    }

    var openCount: Int { ramps.filter { $0.category == .open }.count }

    // MARK: Server prediction hints
    //
    // The widget always looks forward: tide-closed ramps lead with their
    // reopen estimate, then drivable ramps the server flags. Prediction
    // strings are always the server's own; only name prefixes and counts
    // are composed here.

    /// Tide-closed ramps that carry a reopen estimate.
    private var closedOutlooks: [(ramp: Ramp, entry: RampOutlook)] {
        guard let outlook else { return [] }
        return ramps.compactMap { ramp in
            guard let ro = outlook.ramp(for: ramp.accessID),
                  ro.risk == "closed_now", ro.reopen != nil else { return nil }
            return (ramp, ro)
        }
    }

    /// Flagged (possible/likely) drivable ramps with their outlook entries,
    /// most urgent first: likely beats possible, earlier window breaks ties.
    private var flaggedOutlooks: [(ramp: Ramp, entry: RampOutlook)] {
        guard let outlook else { return [] }
        return ramps.compactMap { ramp in
            guard ramp.category != .closed,
                  let ro = outlook.ramp(for: ramp.accessID),
                  ro.flagsRisk, ro.short != nil else { return nil }
            return (ramp, ro)
        }
        .sorted { a, b in
            if (a.entry.risk == "likely") != (b.entry.risk == "likely") {
                return a.entry.risk == "likely"
            }
            return (a.entry.window?.start ?? .distantFuture)
                < (b.entry.window?.start ?? .distantFuture)
        }
    }

    /// The solo ramp's own forward-looking hint.
    private var soloHint: String? {
        guard let soloRamp, let ro = outlook?.ramp(for: soloRamp.accessID) else { return nil }
        if ro.risk == "closed_now" { return ro.reopen?.label }
        guard soloRamp.category != .closed, ro.flagsRisk else { return nil }
        return ro.short
    }

    /// One-line hint for the medium/large families.
    var outlookHintLine: String? {
        if soloRamp != nil { return soloHint }
        if let closed = closedOutlooks.first, let label = closed.entry.reopen?.label {
            if closedOutlooks.count == 1 {
                return "\(closed.ramp.shortDisplayName): \(label)"
            }
            return "\(closedOutlooks.count) closed · \(label)"
        }
        guard let best = flaggedOutlooks.first, let short = best.entry.short else { return nil }
        if flaggedOutlooks.count == 1 {
            return "\(best.ramp.shortDisplayName): \(short)"
        }
        return "Tide risk on \(flaggedOutlooks.count) ramps · \(short)"
    }

    /// Compact hint for the small family and Lock Screen.
    var outlookCompactLine: String? {
        if soloRamp != nil { return soloHint }
        if let closed = closedOutlooks.first, let label = closed.entry.reopen?.label {
            return label
        }
        guard let best = flaggedOutlooks.first, let short = best.entry.short else { return nil }
        return flaggedOutlooks.count == 1 ? short : "tide risk on \(flaggedOutlooks.count) ramps"
    }
}

struct BoardTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BoardEntry {
        BoardEntry(date: .now, cityName: "New Smyrna Beach",
                   ramps: BoardEntry.sampleRamps, soloRamp: nil,
                   tide: nil, tideChart: nil, outlook: nil, stale: false)
    }

    func snapshot(for configuration: RampWidgetIntent, in context: Context) async -> BoardEntry {
        await entry(for: configuration, at: .now, snapshot: WidgetData.snapshot())
    }

    func timeline(for configuration: RampWidgetIntent, in context: Context) async -> Timeline<BoardEntry> {
        let snapshot = await WidgetData.freshSnapshot()
        // Spend WidgetKit's daily refresh budget where a ramp can change:
        // every quarter hour through the driving day (and the evening
        // margin), then one refresh just before the next open. Sky entries
        // fill the gaps so the ground keeps moving between fetches.
        let plan = WidgetRefreshPlan.plan(
            now: Date(),
            opensAt: snapshot?.outlook?.schedule.opensAt,
            closesAt: snapshot?.outlook?.schedule.closesAt
        )
        let entries = plan.entryDates.map { date in
            entry(for: configuration, at: date, snapshot: snapshot)
        }
        return Timeline(entries: entries, policy: .after(plan.nextRefresh))
    }

    private func entry(for configuration: RampWidgetIntent, at date: Date,
                       snapshot: BoardSnapshot?) -> BoardEntry {
        let city = configuration.city?.id ?? "New Smyrna Beach"
        let all = (snapshot?.ramps ?? []).filter { $0.cityDisplay == city }.boardOrdered()

        var ramps = all
        var solo: Ramp?
        switch configuration.show {
        case .allRamps:
            break
        case .favoritesOnly:
            let favorites = WidgetData.favorites()
            let filtered = all.filter { favorites.contains($0.accessID) }
            if !filtered.isEmpty { ramps = filtered }
        case .oneRamp:
            solo = all.first { $0.accessID == configuration.ramp?.id } ?? all.first
        }

        let stale = (snapshot.map { date.timeIntervalSince($0.rampsVerifiedAt) } ?? .infinity) > 30 * 60
        return BoardEntry(date: date, cityName: city, ramps: ramps, soloRamp: solo,
                          tide: snapshot?.tide, tideChart: snapshot?.tideChart,
                          outlook: snapshot?.outlook,
                          stale: stale && snapshot != nil)
    }
}

extension BoardEntry {
    /// Redacted-placeholder data so the gallery shows the real shape.
    static var sampleRamps: [Ramp] {
        let names = ["BEACHWAY AV", "CRAWFORD RD", "FLAGLER AV", "3RD AV", "27TH AV"]
        return names.enumerated().map { index, name in
            Ramp(id: index, rampName: name,
                 accessStatus: index == 0 ? "OPEN - ENTRANCE ONLY" : "OPEN",
                 statusCategory: index == 0 ? "limited" : "open",
                 objectID: index, city: "NEW SMYRNA BEACH", accessID: "NS-\(index)",
                 location: "", lastUpdated: nil, statusSince: nil,
                 sortOrder: index + 1)
        }
    }
}
