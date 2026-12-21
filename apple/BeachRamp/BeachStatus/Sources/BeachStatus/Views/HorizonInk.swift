import SwiftUI

public struct HorizonInk {
    public init(day: Bool) { self.day = day }
    let day: Bool
    public var paper: Color { day ? Color(red: 0.063, green: 0.18, blue: 0.224) : Color(red: 0.027, green: 0.094, blue: 0.133) }
    public var sea: Color { day ? Color(red: 0.09, green: 0.28, blue: 0.34) : Color(red: 0.055, green: 0.15, blue: 0.2) }
    public static let cream = Color(red: 0.98, green: 0.965, blue: 0.92)
    public static let gold = Color(red: 1, green: 0.855, blue: 0.61)
    public static let aqua = Color(red: 0.58, green: 0.9, blue: 0.86)
    public static let dim = Color(red: 0.75, green: 0.84, blue: 0.87)
    public static let rule = dim.opacity(0.22)
    public static let coral = Color(red: 1, green: 0.65, blue: 0.56)
    public static let open = Color(red: 0.53, green: 0.9, blue: 0.72)

    public static func status(_ category: StatusCategory) -> Color {
        switch category {
        case .open: open
        case .limited: gold
        case .closed: coral
        }
    }
}
