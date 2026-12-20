import SwiftUI

/// City-wide availability. A stale count must never read like live permission
/// to drive, even if the last county snapshot had every ramp open.
public struct HorizonRampCount: View {
    private let total: Int
    private let open: Int?
    private let overnight: Bool

    public init(open: Int, total: Int, stale: Bool, overnight: Bool) {
        self.total = total
        self.open = stale || total == 0 ? nil : (overnight ? 0 : open)
        self.overnight = overnight
    }

    public var accent: Color {
        guard let open, !overnight else { return HorizonInk.dim }
        if open == total { return HorizonInk.open }
        return open == 0 ? HorizonInk.coral : HorizonInk.gold
    }

    var reading: String {
        guard total > 0 else { return "—" }
        return (open.map(String.init) ?? "—") + "/\(total)"
    }

    private var summary: String {
        guard let open else { return "Open ramp count unavailable" }
        return "\(open) of \(total) ramps open"
    }

    public var body: some View {
        #if os(tvOS)
        let size: CGFloat = 48
        #else
        let size: CGFloat = 29
        #endif
        VStack(spacing: 1) {
            Text(reading)
                .font(.archivo(size, weight: .bold)).tracking(-size * 0.04)
                .monospacedDigit().foregroundStyle(accent)
            Text("RAMPS OPEN")
                .font(.archivo(size / 3, weight: .bold)).tracking(size * 0.032)
                .foregroundStyle(HorizonInk.cream)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
        .accessibilityIdentifier("horizon.openCount")
    }
}
