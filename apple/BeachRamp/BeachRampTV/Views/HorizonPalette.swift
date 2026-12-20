import SwiftUI

/// Match the deep night and daylight studies, blending through local twilight.
struct HorizonPalette {
    let altitude: Double
    var day: Bool { altitude >= 0 }
    private var light: Double { min(1, max(0, (altitude + 7) / 17)) }

    private func tint(_ night: UInt32, _ day: UInt32) -> Color {
        func channel(_ shift: Int) -> Double {
            let a = Double((night >> shift) & 255)
            let b = Double((day >> shift) & 255)
            return (a + (b - a) * light) / 255
        }
        return Color(red: channel(16), green: channel(8), blue: channel(0))
    }

    var base: Color { tint(0x071822, 0x102D38) }
    var dim: Color { tint(0xB2C7CF, 0xCDDEE0) }
    var aqua: Color { tint(0x8ADDD2, 0x94E4DA) }
    var ink: Color { Color(boardHex: 0xF9F5EA) }
    var gold: Color { Color(boardHex: 0xFFDA9B) }
    var rule: Color { Color(boardHex: 0xD1F4FF).opacity(0.20) }
    var headerEnd: Color { tint(0x0E212B, 0x163642) }
    var header: LinearGradient {
        LinearGradient(colors: [base, headerEnd], startPoint: .leading, endPoint: .trailing)
    }
    var panel: LinearGradient {
        LinearGradient(colors: [tint(0x0E2A35, 0x184554), tint(0x0A202D, 0x153A45)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct HorizonMark: View {
    let day: Bool
    var body: some View {
        Canvas { context, _ in
            var path = Path()
            if day {
                path.addArc(center: CGPoint(x: 39, y: 34), radius: 21,
                            startAngle: .degrees(180), endAngle: .zero, clockwise: false)
            } else {
                path.move(to: CGPoint(x: 21, y: 30))
                path.addQuadCurve(to: CGPoint(x: 36, y: 8), control: CGPoint(x: 18, y: 13))
                path.addQuadCurve(to: CGPoint(x: 58, y: 31), control: CGPoint(x: 29, y: 36))
                path.move(to: CGPoint(x: 54, y: 4))
                path.addLine(to: CGPoint(x: 54, y: 16))
                path.move(to: CGPoint(x: 48, y: 10))
                path.addLine(to: CGPoint(x: 60, y: 10))
            }
            for (row, inset) in [3, 8, 20].enumerated() {
                for i in inset...(78 - inset) {
                    let offset = sin(Double(i - 3) * .pi / 18) * 3.3
                    let p = CGPoint(x: Double(i), y: Double(40 + row * 11) - offset)
                    if i == inset { path.move(to: p) } else { path.addLine(to: p) }
                }
            }
            context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
        }
        .frame(width: 78, height: 72)
        .accessibilityHidden(true)
    }
}
