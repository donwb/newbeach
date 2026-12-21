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

    /// Meteorological bearing (direction the forecast wind comes from).
    public var bearing: Double? {
        let points = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                      "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        return points.firstIndex(of: windDirection?.uppercased() ?? "").map { Double($0) * 22.5 }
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
