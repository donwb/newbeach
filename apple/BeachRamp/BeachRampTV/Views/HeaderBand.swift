import SwiftUI
import BeachStatus

struct HeaderBand: View {
    let camera: Camera?
    let mode: CamMode
    let framing: TVMetrics.Framing
    let weatherCells: [WeatherCell]
    let time: String
    let staleMinutes: Int?
    let toolsOpen: Bool
    let cameraEnabled: Bool
    let surfaceOpen: Bool
    let focus: FocusState<RootFocus?>.Binding
    let onToggle: () -> Void
    let onMove: (MoveCommandDirection) -> Void
    let onOpenOutlook: () -> Void
    let onOpenAsk: () -> Void
    let onReturn: () -> Void

    var body: some View {
        HStack(spacing: 36) {
            cameraButton
            Spacer(minLength: 0)
            if toolsOpen {
                tool("Beach outlook", .outlookButton, action: onOpenOutlook)
                tool("Ask", .askButton, action: onOpenAsk)
                Text("↓ Back to surf").tv(26, .semiBold).foregroundStyle(TVInk.sand)
            } else {
                ForEach(weatherCells) { cell in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(cell.label).tvLabel(24, color: TVInk.typeMuted)
                        Text(cell.value).tv(34, .bold, tracking: -0.015)
                            .foregroundStyle(TVInk.type)
                    }
                }
            }
            VStack(alignment: .trailing, spacing: 4) {
                Text(time).tv(46, .bold, tracking: -0.03).monospacedDigit()
                    .foregroundStyle(TVInk.type)
                if let staleMinutes {
                    Text("Stale · \(staleMinutes) min").tv(24, .bold)
                        .foregroundStyle(TVInk.sand)
                        .accessibilityIdentifier("staleChip")
                }
            }
            .padding(.leading, 32)
            .overlay(alignment: .leading) { Rectangle().fill(TVInk.rule).frame(width: 2) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .padding(.horizontal, TVMetrics.sidePad)
        .frame(height: TVMetrics.header)
    }

    private var modeLabel: String {
        switch mode {
        case .live: "Live"
        case .still: "Still"
        case .offline: "Offline"
        }
    }

    private var cameraButton: some View {
        Button(action: onToggle) {
            HStack(spacing: 21) {
                Text("‹").tv(42, .bold)
                VStack(alignment: .leading, spacing: 2) {
                    Text(camera?.name ?? "Volusia Beach")
                        .tv(43, .extraBold, tracking: -0.025)
                        .foregroundStyle(TVInk.type)
                    Text(modeLabel).tvLabel(22, color: mode == .live ? TVInk.sand : TVInk.type)
                        .accessibilityIdentifier("camStrip.watching")
                }
                Text("›").tv(42, .bold)
                if cameraEnabled {
                    HStack(spacing: 12) {
                        Image(systemName: framing == .wide ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                            .font(.archivo(24, weight: .bold))
                        Text(framing.action).tv(26, .bold)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .overlay(Rectangle().strokeBorder(TVInk.sand.opacity(0.55), lineWidth: 2))
                }
            }
            .foregroundStyle(TVInk.sand)
        }
        .buttonStyle(BareButtonStyle())
        .disabled(!cameraEnabled)
        .focused(focus, equals: .camera)
        .accessibilityIdentifier(camera.map { "camStrip.\($0.id)" } ?? "camera.unavailable")
        .accessibilityLabel("\(camera?.name ?? "Volusia Beach"), \(modeLabel), \(framing.rawValue)")
        .accessibilityValue("watching")
        .accessibilityHint("Select for \(framing.action). Left or right changes camera. Up for outlook and Ask. Down for ramps.")
        .onMoveCommand(perform: onMove)
    }

    private func tool(_ title: String, _ target: RootFocus, action: @escaping () -> Void) -> some View {
        let selected = focus.wrappedValue == target
        return Button(action: action) {
            Text(title).tv(32, .bold)
                .padding(.horizontal, 24).padding(.vertical, 14)
                .foregroundStyle(selected ? TVInk.onSand : TVInk.type)
                .background(selected ? TVInk.sand : Color.clear)
                .overlay(Rectangle().strokeBorder(TVInk.sand, lineWidth: 2))
        }
        .buttonStyle(BareButtonStyle())
        .disabled(surfaceOpen)
        .focused(focus, equals: target)
        .accessibilityIdentifier(target == .outlookButton ? "outlookButton" : "askButton")
        .onMoveCommand { direction in
            switch direction {
            case .left: focus.wrappedValue = .outlookButton
            case .right: focus.wrappedValue = .askButton
            case .down: onReturn()
            default: break
            }
        }
    }
}
