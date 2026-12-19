import SwiftUI
import BeachStatus

// MARK: - Video-first design tokens
// From the "tvOS Video First — Final" handoff (2026-08-20). Radius is zero
// everywhere; structure is carried by 2pt rules, not rounding or materials.
// Two rules carry the palette: red means closed and nothing else, and every
// interactive accent (focus, active cam, scroll thumb, the outlook button)
// is dry sand — which holds on every ground because the type never sits on
// the bare sky: the ground is the shared full-brightness SkyPalette (Don's
// call, 2026-08-20 — the dark TVSkyGround re-voicing was reverted), and the
// header and ledger regions lay a translucent ink veil (TVSky) over it so
// the sky's sixteen phases glow through while type keeps its contrast.

enum TVInk {
    /// Base frame under the day-part gradient.
    static let ground = Color(boardHex: 0x100F0E)
    /// All primary type; "Open" status.
    static let type = Color(boardHex: 0xF3F2F2)
    /// CLOSED ONLY: closed status, closed timeline segments, the verdict bar
    /// when a ramp is shut, the worst closure risk in the outlook.
    static let closed = Color(boardHex: 0xEC3013)
    static let closureText = Color(boardHex: 0xFF9179)
    /// Focus, scroll thumb, active-cam underline, outlook button, all-open
    /// verdict bar, today marker, detail kickers.
    static let sand = Color(boardHex: 0xF0DDB4)

    static let typeMuted = type.opacity(0.72)
    static let typeDim = type.opacity(0.62)
    static let label = type.opacity(0.55)
    static let inactive = type.opacity(0.50)
    /// 2px structural rules.
    static let rule = type.opacity(0.30)
    /// 1px row rules.
    static let ruleHair = type.opacity(0.18)
    /// Scroll track, timeline track.
    static let track = type.opacity(0.16)
    /// The verdict bar overnight — neither alarm nor all-clear.
    static let barMuted = type.opacity(0.40)
    /// Ink on a sand fill (focused outlook button).
    static let onSand = Color(boardHex: 0x100F0E)
}

/// The sun-following ground and its legibility veils. The sky itself is the
/// shared sixteen-phase SkyPalette — bright midday blues, amber golden hours
/// — rendered at full strength; the veils are what let #F3F2F2 type and sand
/// accents sit on it. The ledger's veil runs heavier toward the screen
/// bottom, countering the sky gradient's pale bottom stops; the picture band
/// is never veiled.
enum TVSky {
    /// Veil ink — the v3 board's panel-field hue.
    static let veilInk = Color(boardHex: 0x041A28)
    static let headerVeilOpacity = 0.50
    static let ledgerVeilTopOpacity = 0.68
    static let ledgerVeilBottomOpacity = 0.78

    static var headerVeil: some View {
        veilInk.opacity(headerVeilOpacity)
    }

    static var ledgerVeil: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: veilInk.opacity(ledgerVeilTopOpacity), location: 0),
                .init(color: veilInk.opacity(ledgerVeilBottomOpacity), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
    }

    // Preview grounds — the shared palette's noon and deep night.
    static var previewNoon: LinearGradient {
        SkyPalette.forSun(altitude: 48, isRising: true).gradient
    }
    static var previewNight: LinearGradient {
        SkyPalette.forSun(altitude: -30, isRising: false).gradient
    }
}

enum TVMetrics {
    static let header: CGFloat = 122
    static let sidePad: CGFloat = 64
    static let surfaceTransition: TimeInterval = 0.24

    /// A 1280×270 source. Wide trims the 65pt badge strip at the top.
    /// Zoom keeps the full height and trims one eighth off each side.
    enum Framing: String {
        case wide, zoom
        var height: CGFloat { self == .wide ? 340 : 540 }
        var sourceWidth: CGFloat { self == .wide ? 1920 : 2560 }
        var sourceHeight: CGFloat { sourceWidth * 270 / 1280 }
        var next: Self { self == .wide ? .zoom : .wide }
        var action: String { self == .wide ? "Zoom" : "Wide" }
    }
}

extension Color {
    init(boardHex hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

// MARK: - Type helpers
// All type in the target goes through these — Archivo via the shared
// package's registered faces, no .system fonts anywhere.

extension Text {
    /// Archivo at `size`/`weight` with em-tracking (e.g. -0.025).
    func tv(_ size: CGFloat, _ weight: BeachFont.Weight = .regular, tracking em: CGFloat = 0) -> Text {
        self.font(.archivo(size, weight: weight)).tracking(size * em)
    }

    /// The 24px label floor: semibold uppercase, 0.1em tracking.
    func tvLabel(_ size: CGFloat = 24, color: Color = TVInk.label) -> some View {
        self.tv(size, .semiBold, tracking: 0.1)
            .foregroundStyle(color)
            .textCase(.uppercase)
    }
}

// MARK: - Status wording

/// Compact display words for the county's raw status strings, used by the
/// ledger's Now column and the detail surface's event log. Factual states,
/// not predictions — safe to word client-side.
func tvStatusWord(_ raw: String) -> String {
    if let restriction = StatusCategory.compactRestriction(for: raw) { return restriction }
    return switch raw.uppercased().trimmingCharacters(in: .whitespaces) {
    case "OPEN": "Open"
    case "CLOSED": "Closed"
    case "CLOSED FOR HIGH TIDE": "Closed — high tide"
    case "CLOSED - CLEARED FOR TURTLES": "Closed — turtles"
    case "CLOSED - AT CAPACITY": "Closed — at capacity"
    case "4X4 ONLY": "4x4 only"
    case "OPEN - ENTRANCE ONLY": "Entrance only"
    case "CLOSING IN PROGRESS": "Closing"
    default: raw.titleCased
    }
}

// MARK: - Tide wave

/// Today's Eastern day plus what the tvOS tide waves draw on it: today's
/// curve, tomorrow's dashed on the same axis, and today's turns as markers.
struct TVTideWave {
    static let eastern = TimeZone(identifier: "America/New_York")!
    static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = eastern
        return cal
    }

    let range: ClosedRange<Date>
    let points: [TideCurve.Point]
    let tomorrow: [TideCurve.Point]
    let markers: [TideCurveMarker]

    /// `labeled: false` keeps the dots but drops the time captions — for a
    /// surface that already lists the turns beneath the curve.
    init(chart: TideChartData?, now: Date, labeled: Bool = true) {
        let cal = Self.calendar
        let start = cal.startOfDay(for: now)
        range = start...cal.date(byAdding: .day, value: 1, to: start)!
        let today = chart?.highLow ?? []
        points = TideCurve.points(extremes: today, in: range)
        tomorrow = TideCurve.tomorrowOverlay(today: today,
                                             tomorrow: chart?.tomorrowHighLow ?? [],
                                             in: range, calendar: cal)
        let range = range
        markers = today.compactMap { p in
            guard let h = p.height, range.contains(p.time) else { return nil }
            return TideCurveMarker(time: p.time, height: h, isHigh: p.type == "H",
                                   label: labeled ? Self.clock(p.time) : nil)
        }
    }

    /// "9:05am" — compact enough to sit over a peak.
    static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = eastern
        formatter.dateFormat = "h:mma"
        formatter.amSymbol = "am"
        formatter.pmSymbol = "pm"
        return formatter.string(from: date)
    }
}

// MARK: - Button styles

/// Contributes no focus chrome of its own — the label draws all focus and
/// selection state. `.plain` still paints the system's frosted bulge on
/// tvOS; a custom ButtonStyle fully replaces it.
struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
