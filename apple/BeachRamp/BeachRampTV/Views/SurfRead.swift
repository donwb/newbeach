import SwiftUI
import BeachStatus

/// The week ahead lives in Beach outlook. The idle board shows today's surf.
struct SurfRead: View {
    let surf: TVSurfBoxModel
    let zoom: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: zoom ? 10 : 17) {
            HStack(spacing: 22) {
                Text("Surf").tvLabel(24, color: TVInk.sand)
                if let period = surf.period {
                    Text("\(period) seconds").tvLabel(24, color: TVInk.typeMuted)
                }
                if let risk = surf.risk {
                    Text("\(risk) rip risk").tvLabel(24, color: TVInk.typeMuted)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Text(surf.headline)
                .tv(zoom ? 74 : 84, .extraBold, tracking: -0.035)
                .lineLimit(2)
                .minimumScaleFactor(0.55)
                .accessibilityIdentifier("surfHeadline")
            if let aside = surf.aside {
                Text(aside).tv(zoom ? 34 : 40, .semiBold)
                    .lineLimit(2).minimumScaleFactor(0.75)
            }
            if !zoom && !surf.detail.isEmpty {
                Text(surf.detail).tv(29)
                    .foregroundStyle(TVInk.typeMuted)
                    .padding(.top, 12)
            }
        }
        .foregroundStyle(TVInk.type)
    }
}
