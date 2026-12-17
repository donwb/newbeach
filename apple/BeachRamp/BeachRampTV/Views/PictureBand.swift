import SwiftUI
import BeachStatus

/// The camera and fallback still share a bottom-aligned crop. Framing
/// changes only the container geometry, never the player or stream URL.
struct PictureBand: View {
    var framing: TVMetrics.Framing = .wide
    let streamURL: URL?
    let rebuildToken: Int
    @Binding var isPlaying: Bool
    /// True when the roster's selected cam has no live video.
    let selectedOffline: Bool
    /// The selected cam's latest lit still, cropped to the panorama band.
    var stillImage: CGImage? = nil
    let onPlaybackFailure: () -> Void
    /// Lit/black picture reads for the cam-switching dark watch.
    var onPictureSample: (Bool) -> Void = { _ in }

    var body: some View {
        Color(boardHex: 0x05080C)
            .overlay(alignment: .center) {
                if let stillImage {
                    Image(decorative: stillImage, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .center) {
                if !selectedOffline, let streamURL {
                    TVVideoPlayerView(
                        url: streamURL,
                        rebuildToken: rebuildToken,
                        isPlaying: $isPlaying,
                        onPlaybackFailure: onPlaybackFailure,
                        onPictureSample: onPictureSample
                    )
                }
            }
            .animation(.easeInOut(duration: 0.6), value: stillImage.map { ObjectIdentifier($0) })
            .frame(width: framing.sourceWidth, height: framing.sourceHeight)
            .frame(width: 1920, height: framing.height, alignment: .bottom)
            .background(Color(boardHex: 0x05080C))
            .clipped()
            .accessibilityIdentifier("pictureBand")
            .accessibilityValue(selectedOffline ? (stillImage == nil ? "dark" : "still") : "live")
    }
}

#if DEBUG
#Preview("Offline", traits: .fixedLayout(width: 1920, height: 340)) {
    @Previewable @State var playing = false
    PictureBand(
        streamURL: nil,
        rebuildToken: 0,
        isPlaying: $playing,
        selectedOffline: true,
        onPlaybackFailure: {}
    )
}

#Preview("Still fallback", traits: .fixedLayout(width: 1920, height: 340)) {
    @Previewable @State var playing = false
    PictureBand(
        streamURL: nil,
        rebuildToken: 0,
        isPlaying: $playing,
        selectedOffline: true,
        stillImage: PreviewFixtures.camStill,
        onPlaybackFailure: {}
    )
}
#endif
