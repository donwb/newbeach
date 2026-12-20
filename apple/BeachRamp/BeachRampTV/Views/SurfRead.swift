import SwiftUI
import BeachStatus

/// Keep the county buoy reading separate from the server's local surf call.
struct SurfRead: View {
    let surf: TVSurfBoxModel
    let palette: HorizonPalette

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 18) {
                    Text("Surf report").tvLabel(23, color: palette.gold)
                    if let age = surf.buoyAge {
                        Circle().fill(palette.dim).frame(width: 5, height: 5)
                        Text("Buoy read \(age)").tv(25).foregroundStyle(palette.dim)
                    }
                }
                .lineLimit(1)
                title
                    .font(.custom("Georgia", fixedSize: 98))
                    .tracking(-4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.43)
                    .accessibilityIdentifier("surfHeadline")
                if let aside = surf.aside {
                    Text(aside).tv(37, tracking: -0.018)
                        .lineLimit(2).minimumScaleFactor(0.72)
                }
            }
            .frame(width: 790, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                metric("Offshore", value: offshore, width: 245) {
                    BreakingWave().stroke(style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 64, height: 54)
                }
                separator
                metric("Wind forecast", value: wind, width: 276) {
                    if let bearing = surf.bearing {
                        Image(systemName: "location.north.circle")
                            .font(.system(size: 52, weight: .light))
                            .rotationEffect(.degrees(bearing))
                    } else {
                        Image(systemName: "wind").font(.system(size: 44))
                    }
                }
                separator
                metric("Water", value: Text(surf.water.map { "\(Int($0.rounded()))°" } ?? "—"), width: 186) {
                    Image(systemName: "thermometer.medium").font(.system(size: 49))
                }
                separator
                metric("Rip risk", value: Text(surf.risk ?? "—"), width: 214, tint: riskColor) {
                    Image(systemName: "flag").font(.system(size: 43, weight: .regular))
                }
            }
        }
        .padding(.leading, 80).padding(.trailing, 54).padding(.top, 25)
        .frame(height: 260)
    }

    private var title: Text {
        guard surf.headline.hasSuffix(".") else { return Text(surf.headline) }
        let words = Text(String(surf.headline.dropLast()))
        let stop = Text(".").foregroundColor(palette.gold)
        return Text("\(words)\(stop)")
    }

    private var separator: some View {
        Rectangle().fill(palette.rule).frame(width: 2, height: 106)
    }

    private var riskColor: Color? {
        switch surf.risk?.lowercased() {
        case "high": TVInk.closureText
        case "moderate": palette.gold
        default: nil
        }
    }

    private var offshore: Text {
        let ft = Text("ft").tv(29)
        let sec = Text("s").tv(29)
        if let height = surf.height {
            let number = String(format: "%.1f", height)
            if let period = surf.period { return Text("\(number) \(ft) · \(period) \(sec)") }
            return Text("\(number) \(ft)")
        }
        if let period = surf.period { return Text("\(period) \(sec)") }
        return Text("—")
    }

    private var wind: Text {
        let speed = surf.windSpeed?.replacingOccurrences(of: " to ", with: "–") ?? ""
        let value = [surf.windDirection ?? "", speed].filter { !$0.isEmpty }.joined(separator: " ")
        if value.hasSuffix(" mph") {
            let unit = Text("mph").tv(29)
            return Text("\(String(value.dropLast(4))) \(unit)")
        }
        return Text(value.isEmpty ? "—" : value)
    }

    private func metric<Glyph: View>(_ label: String, value: Text, width: CGFloat,
                                    tint: Color? = nil, @ViewBuilder glyph: () -> Glyph) -> some View {
        VStack(spacing: 14) {
            glyph().frame(height: 58).foregroundStyle(tint ?? palette.aqua).accessibilityHidden(true)
            Text(label).tvLabel(22, color: palette.dim)
            value.tv(41, .semiBold, tracking: -0.025)
                .foregroundStyle(tint ?? palette.ink)
                .frame(height: 48)
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .padding(.horizontal, 10)
        .frame(width: width)
        .accessibilityElement(children: .combine)
    }
}

private struct BreakingWave: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 3, y: 34))
        path.addCurve(to: CGPoint(x: 61, y: 16), control1: CGPoint(x: 27, y: 34),
                      control2: CGPoint(x: 30, y: -14))
        path.addCurve(to: CGPoint(x: 57, y: 34), control1: CGPoint(x: 42, y: 9),
                      control2: CGPoint(x: 39, y: 34))
        path.addLine(to: CGPoint(x: 61, y: 34))
        path.move(to: CGPoint(x: 3, y: 45))
        for i in 0..<4 {
            path.addQuadCurve(to: CGPoint(x: 3 + 15 * (i + 1), y: 45),
                              control: CGPoint(x: 10 + 15 * i, y: i.isMultiple(of: 2) ? 51 : 39))
        }
        return path
    }
}
