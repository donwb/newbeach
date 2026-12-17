import SwiftUI

/// Shared lower panel for the detailed views, below the wide camera.
/// The scaffold owns focus while open via a hidden focusable (the surfaces
/// themselves are read-only), so Back has a home to fire from; the header's
/// outlook button leaves the focus graph while a surface is up.
struct SurfaceScaffold<Content: View>: View {
    /// Accessibility identifier for the whole surface ("surface.outlook") —
    /// exposed as a container so UI tests can see it.
    let identifier: String
    let focus: FocusState<RootFocus?>.Binding
    let onClose: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .topLeading) {
            TVInk.ground
            content
            // Hidden focus owner — keeps the engine anchored down here.
            Color.clear
                .frame(width: 1, height: 1)
                .focusable()
                .focused(focus, equals: .surface)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusSection()
        .onExitCommand(perform: onClose)
        .transition(.opacity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}

/// Shared exit hint for the three surfaces.
struct SurfaceBackHint: View {
    var body: some View {
        Text("Press Back to return")
            .tv(24)
            .foregroundStyle(TVInk.inactive)
    }
}
