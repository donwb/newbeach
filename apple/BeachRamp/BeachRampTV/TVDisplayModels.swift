import SwiftUI
import BeachStatus

// Plain display structs assembled in ContentView so the band views stay dumb
// and previews stay trivial. Every prediction string in here is server copy
// rendered verbatim.

/// Focus identity for the whole screen — one enum instead of scattered
/// FocusStates, so surface open/close can stash and restore a single value.
nonisolated enum RootFocus: Hashable {
    case outlookButton
    case camera
    case rampsHeader     // "RAMPS ‹ City ›"
    case ramp(String)    // ramp accessID
    case surface         // the open pull surface's hidden focus owner
    case askButton       // header "Ask ›"
    case chatSuggestion(Int)
    case chatInput
    case chatKeyField
    case chatKeySave
}

/// Full detail surfaces temporarily use the wide camera crop.
enum TVSurface: Equatable {
    case outlook
    case rampDetail(Ramp)
    /// "Ask": the chat surface, about a ramp when one was focused.
    case chat(Ramp?)

    static func == (lhs: TVSurface, rhs: TVSurface) -> Bool {
        switch (lhs, rhs) {
        case (.outlook, .outlook): true
        case let (.rampDetail(a), .rampDetail(b)): a.accessID == b.accessID
        case let (.chat(a), .chat(b)): a?.accessID == b?.accessID
        default: false
        }
    }
}

/// One weather reading in the camera header.
struct WeatherCell: Identifiable, Equatable {
    let label: String
    let value: String
    var id: String { label }
}

/// Server copy for the ramp summary and city list.
struct TVVerdictModel: Equatable {
    let headline: String
    let detail: String
    var aside: String?
}

/// One ramp row in the ledger: Ramp / Now / Next.
struct TVRampRowModel: Identifiable, Equatable {
    let id: String       // accessID
    let name: String
    let nowLabel: String
    let isClosed: Bool
    /// The ramp's own predicted change — `RampOutlook.short` or the reopen
    /// label, verbatim. Nil renders an em dash.
    let nextLabel: String?
}

/// Typography only. Preserve the server line, including any further sentences.
struct TVSurfBoxModel: Equatable {
    let line: String
    let period: Int?
    let risk: String?
    let buoyAge: String?
    var height: Double?
    var windDirection: String?
    var windSpeed: String?
    var water: Double?

    /// Meteorological bearing (direction the forecast wind comes from).
    var bearing: Double? {
        let points = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                      "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        return points.firstIndex(of: windDirection?.uppercased() ?? "").map { Double($0) * 22.5 }
    }

    var headline: String {
        guard let split = line.range(of: ". ") else { return line }
        return String(line[...split.lowerBound])
    }

    var aside: String? {
        guard let split = line.range(of: ". ") else { return nil }
        return String(line[split.upperBound...])
    }
}

/// One row of the Beach outlook table.
struct TVOutlookDayRow: Identifiable, Equatable {
    let id: String       // server date label
    let day: String
    let high: String
    let rain: String
    let surf: String
    let bestWindow: String
    let closureRisk: String
    let isToday: Bool
    let isWorstRisk: Bool
}
