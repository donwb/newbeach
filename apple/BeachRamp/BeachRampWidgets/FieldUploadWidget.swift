import ActivityKit
import BeachStatus
import SwiftUI
import WidgetKit

private let journalURL = URL(string: "beachinfo://field-reports")
private let foam = Color(red: 0.48, green: 0.95, blue: 0.80)
private let sea = Color(red: 0.035, green: 0.17, blue: 0.21)

private struct Display {
    let state: FieldUploadState
    let stale: Bool

    init(_ state: FieldUploadState, stale: Bool = false) {
        self.state = state
        self.stale = stale && state.phase != .archived && state.phase != .paused
    }

    var paused: Bool { stale || state.phase == .paused }
    var title: String { stale ? "Check upload" : state.title }
    var detail: String { stale ? "Tap to check progress" : state.detail }
    var tint: Color { paused ? .orange : foam }
    var symbol: String {
        if paused { return "pause.circle.fill" }
        switch state.phase {
        case .archived: return "checkmark.circle.fill"
        case .verifying: return "checkmark.shield"
        default: return "arrow.up.circle.fill"
        }
    }
    var percentage: String {
        if state.phase == .archived { return "100%" }
        return state.total == 0 ? "…" : "\(state.percent)%"
    }
}

private struct UploadBar: View {
    let display: Display

    var body: some View {
        Capsule().fill(.white.opacity(0.18))
            .overlay(alignment: .leading) {
                GeometryReader { bounds in
                    Capsule().fill(display.tint)
                        .frame(width: bounds.size.width * CGFloat(display.state.percent) / 100)
                }
            }
            .frame(height: 5)
            .accessibilityHidden(true)
    }
}

private struct UploadCard: View {
    let display: Display

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: display.symbol).font(.title2).foregroundStyle(display.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("BEACH INFO").font(.caption2.bold()).tracking(1.3).foregroundStyle(display.tint)
                    Text(display.title).font(.headline).minimumScaleFactor(0.75).lineLimit(1)
                }
                Spacer(minLength: 2)
                Text(display.percentage).font(.title2.bold()).monospacedDigit()
            }
            UploadBar(display: display)
            Text(display.detail).font(.caption).foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }
}

struct FieldUploadWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FieldUploadAttributes.self) { context in
            UploadCard(display: Display(context.state, stale: context.isStale))
                .activityBackgroundTint(sea)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(journalURL)
        } dynamicIsland: { context in
            let display = Display(context.state, stale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(display.title, systemImage: display.symbol)
                        .font(.subheadline.bold()).foregroundStyle(display.tint)
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .dynamicIsland(verticalPlacement: .belowIfTooWide)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(display.percentage).font(.headline.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        UploadBar(display: display)
                        Text(display.detail).font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: display.symbol).foregroundStyle(display.tint)
                    .accessibilityLabel(display.title)
            } compactTrailing: {
                Text(display.percentage).font(.caption.bold().monospacedDigit())
            } minimal: {
                if display.paused || context.state.phase == .archived || context.state.percent == 0 {
                    Image(systemName: display.symbol).foregroundStyle(display.tint)
                        .accessibilityLabel(display.title)
                } else {
                    ZStack {
                        Circle().stroke(.white.opacity(0.18), lineWidth: 3)
                        Circle().trim(from: 0, to: CGFloat(context.state.percent) / 100)
                            .stroke(display.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }.padding(3).accessibilityElement().accessibilityLabel(display.title)
                        .accessibilityValue(display.percentage)
                }
            }
            .widgetURL(journalURL)
            .keylineTint(display.tint)
        }
    }
}

#Preview("Field video", as: .content, using: FieldUploadAttributes()) {
    FieldUploadWidget()
} contentStates: {
    FieldUploadState(.uploading, received: 35_651_584, total: 152_487_823)
    FieldUploadState(.paused, received: 35_651_584, total: 152_487_823)
    FieldUploadState(.archived, received: 152_487_823, total: 152_487_823)
}
