import SwiftUI
import BeachStatus

/// Keep the surrounding access board visible while comparing nearby ramps.
struct RampDetailSheet: View {
    let viewModel: BeachViewModel
    let ramp: Ramp
    let dismiss: () -> Void

    var body: some View {
        GeometryReader { geo in
            let panel = RoundedRectangle(cornerRadius: 24, style: .continuous)
            ZStack {
                Color.black.opacity(0.57)
                    .ignoresSafeArea()
                    .onTapGesture(perform: dismiss)
                    .accessibilityHidden(true)
                RampDetailView(viewModel: viewModel, ramp: ramp, close: dismiss)
                    .frame(width: max(0, min(780, geo.size.width - 32)),
                           height: max(0, min(810, geo.size.height - 32)))
                    .clipShape(panel)
                    .overlay(panel.strokeBorder(HorizonInk.rule))
                    .shadow(color: .black.opacity(0.32), radius: 28, y: 12)
                    .accessibilityAction(.escape, dismiss)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
