import Foundation

/// Conservative suggestions only. Never use buoy/forecast values to fill in
/// something the observer didn't say. A correction can clear any attribute.
public struct FieldLabels: Codable, Sendable, Equatable {
    public var size: String?
    public var surface: String?
    public var organization: String?
    public var rides: String?

    public static let sizes = ["Flat", "Ankle", "Knee", "Waist", "Chest", "Shoulder", "Head", "Overhead"]
    public static let surfaces = ["Glassy", "Clean", "Textured", "Choppy", "Blown out"]
    public static let patterns = ["Organized", "Mixed", "Closing out"]
    public static let riding = ["Rides seen", "No rides seen", "Nobody out"]

    public init(suggesting text: String = "") {
        let words = text.lowercased().replacingOccurrences(of: "-", with: " ")
        func has(_ pattern: String) -> Bool {
            words.range(of: #"\b(?:"# + pattern + #")\b"#, options: .regularExpression) != nil
        }
        // Skip ambiguous negatives rather than turning "not clean" into "clean".
        if !has("not|isn.t|wasn.t|hard to tell|can.t tell") {
            if has("flat|lake atlantic") { size = "Flat" }
            else {
                size = Self.sizes.dropFirst().first { label in
                    let word = label.lowercased()
                    return has(label == "Overhead" ? word : word + " (high|to)")
                }
            }
            if has("blown out") { surface = "Blown out" }
            else if has("chop|choppy|messy") { surface = "Choppy" }
            else if has("glassy|glass") { surface = "Glassy" }
            else if has("texture|textured|bumpy") { surface = "Textured" }
            else if has("clean") { surface = "Clean" }
            if has("closing out|closeouts") { organization = "Closing out" }
            else if has("disorganized|mixed up|all over the place") { organization = "Mixed" }
            else if has("organized|clean lines|nice lines|peeling") { organization = "Organized" }
        }
        if has("nobody out|no one out|no surfers") { rides = "Nobody out" }
        else if has("no rides|nobody catching|no one catching") { rides = "No rides seen" }
        else if !has("not|isn.t|wasn.t|no|nobody") && has("catching waves|getting (some )?(good |decent )?rides|riding waves") {
            rides = "Rides seen"
        }
    }
}

public struct FieldEvidence: Codable, Sendable, Equatable {
    public let line: String?
    public let issuedAt: String?
    public let station: String?
    public let waveFt: Double?
    public let periodS: Double?
    public let windMph: Double?
    public let windDir: String?
    public let tideFt: Double?
    public let snapshotAt: String?
}

public struct FieldReport: Codable, Sendable, Identifiable, Equatable {
    public enum Spot: String, Codable, CaseIterable, Sendable {
        case flagler = "Flagler Avenue"
        case inlet = "NSB Inlet"
        case ponce = "Ponce Inlet"
        case south = "South NSB"
        case ormond = "Ormond Beach"
    }
    public enum Source: String, Codable, Sendable { case siri, note, video }
    public let id: UUID
    public let observedAt: Date
    public let original: String
    public let source: Source
    public var spot: Spot
    public var note: String
    public var labels: FieldLabels
    public var confirmed: Bool
    public internal(set) var revision = 1
    public internal(set) var synced = false
    public internal(set) var evidence: FieldEvidence?
    public internal(set) var archived = false
    public var pending: Bool { !synced || (source == .video && !archived) }

    public init(id: UUID = UUID(), observedAt: Date = Date(), text: String, source: Source,
                spot: Spot = .flagler) {
        self.id = id
        self.observedAt = observedAt
        self.original = text
        self.note = text
        self.source = source
        self.spot = spot
        self.labels = FieldLabels(suggesting: text)
        self.confirmed = false
    }

    // Keep local sync state, the prediction and all media out of the API payload.
    public func uploadBody() throws -> Data {
        struct Body: Encodable {
            let observedAt: Date
            let original, note: String
            let source: Source
            let spot: Spot
            let labels: FieldLabels
            let confirmed: Bool
            let revision: Int
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(Body(observedAt: observedAt, original: original, note: note,
                                       source: source, spot: spot, labels: labels,
                                       confirmed: confirmed, revision: revision))
    }
}
