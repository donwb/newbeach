import SwiftUI
import BeachStatus

/// A light pressed tint for the detail and Ask controls.
struct PressTintButtonStyle: ButtonStyle {
    @Environment(\.ground) private var ground

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? ground.tokens.accent.opacity(0.08) : .clear)
    }
}
