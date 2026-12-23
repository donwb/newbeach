import Foundation

/// Typography only. Preserve the server line, including any further sentences.
public struct HorizonSurf: Equatable, Sendable {
    public let line: String
    public let period: Int?
    public let risk: String?
    public let buoyAge: String?
    public var height: Double?
    public var windDirection: String?
    public var windSpeed: String?
    public var water: Double?

    public init(line: String, period: Int?, risk: String?, buoyAge: String?,
                height: Double? = nil, windDirection: String? = nil,
                windSpeed: String? = nil, water: Double? = nil) {
        self.line = line
        self.period = period
        self.risk = risk
        self.buoyAge = buoyAge
        self.height = height
        self.windDirection = windDirection
        self.windSpeed = windSpeed
        self.water = water
    }

    private static let points = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                                 "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
    private static let spoken = ["north", "north northeast", "northeast", "east northeast",
                                 "east", "east southeast", "southeast", "south southeast",
                                 "south", "south southwest", "southwest", "west southwest",
                                 "west", "west northwest", "northwest", "north northwest"]

    private var source: Int? {
        Self.points.firstIndex(of: windDirection?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? "")
    }

    /// Meteorological bearing (direction the forecast wind comes from).
    public var bearing: Double? {
        source.map { Double($0) * 22.5 }
    }

    private var speed: String {
        windSpeed?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var calm: Bool {
        ["calm", "0 mph", "0", "0 to 0 mph"].contains(speed.lowercased()) || windDirection?.lowercased() == "calm"
    }

    /// North is up. A forecast from the east travels west.
    private var destination: Int? {
        guard !calm, !speed.isEmpty, let source else { return nil }
        return (source + 8) % 16
    }

    public var flowBearing: Double? { destination.map { Double($0) * 22.5 } }
    private var variable: Bool {
        !calm && !speed.isEmpty && ["vrb", "variable"].contains(windDirection?.lowercased() ?? "")
    }

    public var windLabel: String {
        if variable { return "Wind varies" }
        return destination.map { "Wind to " + Self.points[$0] } ?? "Wind"
    }

    public var windValue: String {
        if calm { return "Calm" }
        if speed.isEmpty { return "—" }
        return speed.replacingOccurrences(of: " to ", with: "–")
    }

    public var windDescription: String {
        guard let source, let destination else {
            return "Wind forecast, " + (variable ? "variable, " : "") + windValue
        }
        return "Wind forecast from " + Self.spoken[source] + " toward " + Self.spoken[destination] + ", " + speed
    }

    public var headline: String {
        guard let split = line.range(of: ". ") else { return line }
        return String(line[...split.lowerBound])
    }

    public var aside: String? {
        guard let split = line.range(of: ". ") else { return nil }
        return String(line[split.upperBound...])
    }
}
