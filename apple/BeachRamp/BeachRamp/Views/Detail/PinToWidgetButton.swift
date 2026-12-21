import SwiftUI
import BeachStatus

/// "Pin to widget": the only thing a pin does is put the ramp in the
/// widget's "Pinned ramps" view on this device. Labelled as such so nobody
/// expects it to filter the board or follow them to the web or the TV.
struct PinToWidgetButton: View {
    let isPinned: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 13, weight: .semibold))
                Text(isPinned ? "Pinned to widget" : "Pin to widget")
                    .font(.archivo(12, weight: .semiBold))
            }
            .foregroundStyle(isPinned ? HorizonInk.gold : HorizonInk.cream)
            .padding(.horizontal, 12).frame(height: 32)
            .background(HorizonInk.rule.opacity(0.55), in: Capsule())
            .overlay(Capsule().strokeBorder(isPinned ? HorizonInk.gold : HorizonInk.rule))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("detail.pin")
        .accessibilityLabel(isPinned ? "Unpin from widget" : "Pin to widget")
    }
}
