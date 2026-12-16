import Foundation

/// The server's beach open/close prediction from `/api/v2/outlook`: a
/// driving-hours schedule for the day plus a per-ramp tide-closure outlook.
/// Every human-readable string is server-built — clients render them
/// verbatim and never compute their own predictions, so all platforms tell
/// the same story (see CLAUDE.md "Prediction").
public struct Outlook: Codable, Sendable {
    public let generatedAt: Date
    /// "turtle" (May–Oct fixed hours) or "standard" (sunrise to sunset).
    public let season: String
    public let schedule: OutlookSchedule
    public let tide: OutlookTide
    /// The sea state the model saw — present only when a fresh buoy
    /// observation informed the risk calls. Distinct from `surfReport` (the
    /// casual product line): this is the model echo, carrying the raw wave
    /// height and dominant period.
    public let surf: OutlookSurfContext?
    /// The beach-wide casual surf line — optional, older servers (and the
    /// SURF_REPORT_ENABLED kill switch) omit it.
    public let surfReport: OutlookSurfReport?
    public let ramps: [RampOutlook]
    /// Per-city verdict copy (the tvOS resting-screen headline) — optional,
    /// older servers omit it.
    public let cities: [CityVerdict]?

    public init(generatedAt: Date, season: String, schedule: OutlookSchedule,
                tide: OutlookTide, surf: OutlookSurfContext? = nil,
                surfReport: OutlookSurfReport? = nil, ramps: [RampOutlook],
                cities: [CityVerdict]? = nil) {
        self.generatedAt = generatedAt
        self.season = season
        self.schedule = schedule
        self.tide = tide
        self.surf = surf
        self.surfReport = surfReport
        self.ramps = ramps
        self.cities = cities
    }

    /// A cached joke can outlive the status it describes. Only show it
    /// alongside the live verdict, until a ramp changes or the outlook expires.
    public func boardAside(for verdict: CityVerdict, ramps: [Ramp], now: Date = Date()) -> String? {
        guard now.timeIntervalSince(generatedAt) <= 12 * 60,
              ramps.count == verdict.rampCount,
              ramps.allSatisfy({ ($0.statusSince ?? .distantPast) <= generatedAt }) else { return nil }
        return verdict.aside
    }

    /// The outlook for a ramp, keyed by county access id.
    public func ramp(for accessID: String) -> RampOutlook? {
        ramps.first { $0.accessID == accessID }
    }

    /// The verdict for a city, keyed by the raw GIS city string
    /// (e.g. "NEW SMYRNA BEACH") that ramps carry in `city`.
    public func cityVerdict(for city: String) -> CityVerdict? {
        cities?.first { $0.city == city }
    }

    /// The glanceable board hint for a ramp: boards always look forward, so
    /// a tide-closed ramp shows its reopen estimate ("often back open around
    /// 5pm") rather than a since time, a flagged drivable ramp shows its
    /// closure hint, and everything else shows nothing. Non-tide closures
    /// (turtles, capacity) have no prediction and return nil.
    public func boardHint(forAccessID accessID: String, category: StatusCategory) -> String? {
        guard let entry = ramp(for: accessID) else { return nil }
        if entry.risk == "closed_now" {
            return entry.reopen?.label
        }
        guard category != .closed, entry.flagsRisk else { return nil }
        return entry.short
    }

    enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at"
        case season
        case schedule
        case tide
        case surf
        case surfReport = "surf_report"
        case ramps
        case cities
    }
}

/// One city's across-the-room verdict: a big headline, its detail line, and
/// the state that colors the accent bar. Headline and detail are server-built
/// prediction copy — rendered verbatim, never recomputed client-side.
public struct CityVerdict: Codable, Sendable, Equatable {
    /// Raw GIS city key, matching `Ramp.city` ("NEW SMYRNA BEACH").
    public let city: String
    /// Server-built display casing ("New Smyrna Beach").
    public let displayName: String
    /// "all_open", "some_closed", "golden", or "overnight" — kept as a raw
    /// string so new server values degrade gracefully (unknown states get the
    /// muted bar treatment).
    public let state: String
    public let headline: String
    public let detail: String
    public let aside: String?
    public let openCount: Int
    public let rampCount: Int

    public init(city: String, displayName: String, state: String,
                headline: String, detail: String, openCount: Int, rampCount: Int,
                aside: String? = nil) {
        self.city = city
        self.displayName = displayName
        self.state = state
        self.headline = headline
        self.detail = detail
        self.aside = aside
        self.openCount = openCount
        self.rampCount = rampCount
    }

    enum CodingKeys: String, CodingKey {
        case city
        case displayName = "display_name"
        case state
        case headline
        case detail
        case aside
        case openCount = "open_count"
        case rampCount = "ramp_count"
    }
}

/// The wave observation the outlook was computed under — the model echo.
/// Absent when no fresh buoy read informed the risk calls.
public struct OutlookSurfContext: Codable, Sendable {
    public let waveHeightFt: Double
    public let dominantPeriodS: Double?
    public let observedAt: Date
    /// Which learned wave regime applied ("calm"/"neutral"/"rough").
    public let regime: String?

    public init(waveHeightFt: Double, dominantPeriodS: Double? = nil,
                observedAt: Date, regime: String? = nil) {
        self.waveHeightFt = waveHeightFt
        self.dominantPeriodS = dominantPeriodS
        self.observedAt = observedAt
        self.regime = regime
    }

    enum CodingKeys: String, CodingKey {
        case waveHeightFt = "wave_height_ft"
        case dominantPeriodS = "dominant_period_s"
        case observedAt = "observed_at"
        case regime
    }
}

/// The one-line casual surf read ("clean chest-high — worth a paddle").
/// `line` is the product and is rendered verbatim; the other fields exist so
/// a client can branch (icon, color) without parsing prose. Rip current risk
/// is the NWS Surf Zone Forecast's own words, relayed verbatim.
public struct OutlookSurfReport: Codable, Sendable {
    public let line: String
    /// "flat", "blown", "choppy", "clean_small", "good", or "firing" — raw
    /// string so new server values degrade gracefully.
    public let quality: String?
    /// Surfer-terms height ("waist-high"); absent when the buoy is silent.
    public let heightLabel: String?
    /// "Low", "Moderate", or "High", verbatim from the NWS.
    public let ripRisk: String?
    public let observedAt: Date?

    public init(line: String, quality: String? = nil, heightLabel: String? = nil,
                ripRisk: String? = nil, observedAt: Date? = nil) {
        self.line = line
        self.quality = quality
        self.heightLabel = heightLabel
        self.ripRisk = ripRisk
        self.observedAt = observedAt
    }

    enum CodingKeys: String, CodingKey {
        case line
        case quality
        case heightLabel = "height_label"
        case ripRisk = "rip_risk"
        case observedAt = "observed_at"
    }
}

/// The day's driving-hours frame. Labels carry approximate times
/// ("sunset (~5:30pm)") in the off-season.
public struct OutlookSchedule: Codable, Sendable {
    public let opensLabel: String
    public let closesLabel: String
    public let opensAt: Date?
    public let closesAt: Date?

    public init(opensLabel: String, closesLabel: String, opensAt: Date?, closesAt: Date?) {
        self.opensLabel = opensLabel
        self.closesLabel = closesLabel
        self.opensAt = opensAt
        self.closesAt = closesAt
    }

    enum CodingKeys: String, CodingKey {
        case opensLabel = "opens_label"
        case closesLabel = "closes_label"
        case opensAt = "opens_at"
        case closesAt = "closes_at"
    }
}

/// Shared tide backdrop: the next predicted high-tide peak.
public struct OutlookTide: Codable, Sendable {
    public let nextPeakFt: Double?
    public let nextPeakAt: Date?

    public init(nextPeakFt: Double?, nextPeakAt: Date?) {
        self.nextPeakFt = nextPeakFt
        self.nextPeakAt = nextPeakAt
    }

    enum CodingKeys: String, CodingKey {
        case nextPeakFt = "next_peak_ft"
        case nextPeakAt = "next_peak_at"
    }
}

/// One ramp's tide outlook for the rest of the driving day.
public struct RampOutlook: Codable, Sendable {
    /// "none", "possible", "likely", "scheduled", or "closed_now". Kept as
    /// a raw string so new server values degrade gracefully; use `flagsRisk`
    /// for the "worth showing a hint" check. none/possible/likely grade the
    /// tide only; "scheduled" means the closure coming is the driving day
    /// ending, which is not in doubt.
    public let risk: String
    /// Why the predicted closure is coming: "high_tide" or "end_of_day".
    /// Optional — older servers omit it. The copy already names the reason;
    /// this is for clients that want to branch on it (icon, color).
    public let reason: String?
    public let accessID: String
    public let rampID: Int
    /// Raw GIS city key ("NEW SMYRNA BEACH") for grouping against
    /// `Outlook.cities` — optional, older servers omit it.
    public let city: String?
    /// "low", "medium", or "high" — how much history backs this ramp.
    public let confidence: String
    public let headline: String
    public let detail: String?
    /// Compact hint for tight spots ("closure likely ~1:30pm").
    public let short: String?
    public let window: OutlookWindow?
    public let reopen: OutlookReopen?

    public init(risk: String, reason: String? = nil, accessID: String, rampID: Int,
                city: String? = nil, confidence: String, headline: String,
                detail: String?, short: String?,
                window: OutlookWindow?, reopen: OutlookReopen?) {
        self.risk = risk
        self.reason = reason
        self.accessID = accessID
        self.rampID = rampID
        self.city = city
        self.confidence = confidence
        self.headline = headline
        self.detail = detail
        self.short = short
        self.window = window
        self.reopen = reopen
    }

    /// Whether the server predicts a closure worth hinting at: a tide
    /// closure ("possible"/"likely") or the driving day ending
    /// ("scheduled"). False for "none" and for factual "closed_now" states,
    /// where the reopen label tells the story instead.
    public var flagsRisk: Bool {
        risk == "possible" || risk == "likely" || risk == "scheduled"
    }

    enum CodingKeys: String, CodingKey {
        case risk
        case reason
        case accessID = "access_id"
        case rampID = "ramp_id"
        case city
        case confidence
        case headline
        case detail
        case short
        case window
        case reopen
    }
}

/// A coarse predicted closure window, pre-rounded server-side.
public struct OutlookWindow: Codable, Sendable {
    public let label: String
    public let start: Date
    public let end: Date

    public init(label: String, start: Date, end: Date) {
        self.label = label
        self.start = start
        self.end = end
    }
}

/// A reopen estimate — a casual label only, never a promise.
public struct OutlookReopen: Codable, Sendable {
    public let label: String

    public init(label: String) {
        self.label = label
    }
}
