import SwiftUI
import BeachStatus

struct HeaderBand: View {
    let camera: Camera?
    let mode: CamMode
    let palette: HorizonPalette
    let weatherCells: [WeatherCell]
    let time: String
    let staleMinutes: Int?
    let toolsOpen: Bool
    let cameraEnabled: Bool
    let surfaceOpen: Bool
    let focus: FocusState<RootFocus?>.Binding
    let onShowCameras: () -> Void
    let onMove: (MoveCommandDirection) -> Void
    let onOpenOutlook: () -> Void
    let onOpenAsk: () -> Void
    let onReturn: () -> Void

    var body: some View {
        HStack(spacing: 46) {
            cameraButton
            Spacer(minLength: 0)
            if toolsOpen {
                tool("Beach outlook", .outlookButton, action: onOpenOutlook)
                tool("Ask", .askButton, action: onOpenAsk)
                Text("↓ Back to surf").tv(26, .semiBold).foregroundStyle(TVInk.sand)
            } else {
                ForEach(weatherCells) { cell in
                    HStack(spacing: 14) {
                        Image(systemName: cell.label == "Sunset" ? "sunset" : cell.label == "Low" ? "moon.stars" : "sun.max")
                            .font(.system(size: 36, weight: .regular))
                            .foregroundStyle(palette.gold)
                            .accessibilityHidden(true)
                        Text(cell.label).tvLabel(22, color: palette.dim)
                        Text(cell.value).tv(34, .semiBold, tracking: -0.02)
                            .foregroundStyle(palette.ink)
                    }
                }
            }
            VStack(alignment: .trailing, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    let parts = time.split(separator: " ")
                    Text(String(parts.first ?? "")).tv(51, .semiBold, tracking: -0.035).monospacedDigit()
                    if parts.count > 1 { Text(String(parts[1])).tv(29, .semiBold) }
                }
                .foregroundStyle(palette.ink)
                if let staleMinutes {
                    Text("Stale · \(staleMinutes) min").tv(24, .bold)
                        .foregroundStyle(TVInk.sand)
                        .accessibilityIdentifier("staleChip")
                }
            }
            .padding(.leading, 45)
            .overlay(alignment: .leading) { Rectangle().fill(TVInk.rule).frame(width: 2) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .padding(.horizontal, 76)
        .frame(maxWidth: .infinity)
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
        Button(action: onShowCameras) {
            HStack(spacing: 22) {
                HorizonMark(day: palette.day).foregroundStyle(palette.gold)
                Text(camera?.name ?? "Volusia Beach")
                    .tv(43, .bold, tracking: -0.035)
                    .foregroundStyle(palette.ink)
                Image(systemName: "chevron.right")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(palette.dim)
                HStack(spacing: 13) {
                    Circle().frame(width: 13, height: 13)
                    Text(modeLabel).tv(22, .semiBold, tracking: 0.12).textCase(.uppercase)
                        .accessibilityIdentifier("camStrip.watching")
                }
                .foregroundStyle(mode == .live ? palette.aqua : palette.dim)
            }
        }
        .buttonStyle(BareButtonStyle())
        .disabled(!cameraEnabled)
        .focused(focus, equals: .camera)
        .accessibilityIdentifier(camera.map { "camStrip.\($0.id)" } ?? "camera.unavailable")
        .accessibilityLabel("\(camera?.name ?? "Volusia Beach"), \(modeLabel), Wide")
        .accessibilityValue("watching")
        .accessibilityHint("Select to show cameras. Left or right changes camera. Up for outlook and Ask. Down for ramps.")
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
