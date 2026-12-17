import SwiftUI
import BeachStatus

/// The channel list briefly replaces the weather when flipping cameras.
/// A single focus owner in HeaderBand remains in place throughout.
struct CamStrip: View {
    let cameras: [Camera]
    let selectedID: String?
    let selectedStillDark: Bool

    var body: some View {
        HStack(spacing: 32) {
            ForEach(cameras) { camera in
                let active = camera.id == selectedID
                let mode = CamMode.of(camera, stillDead: active && selectedStillDark)
                HStack(spacing: 10) {
                    Text(camera.name)
                        .tv(31, active ? .extraBold : .semiBold)
                        .strikethrough(mode == .offline)
                    if mode != .live {
                        Text(mode == .still ? "Still" : "Offline").tv(23, .semiBold)
                    }
                }
                .foregroundStyle(active ? TVInk.sand : TVInk.typeMuted)
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) {
                    if active { Rectangle().fill(TVInk.sand).frame(height: 4) }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.68)
        .padding(.horizontal, TVMetrics.sidePad)
        .frame(height: TVMetrics.header)
        .background(TVSky.veilInk)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
