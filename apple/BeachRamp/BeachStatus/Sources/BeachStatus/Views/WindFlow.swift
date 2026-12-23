import SwiftUI

/// A fixed downwind arrow remains readable between gusts and with Reduce Motion.
public struct WindFlow: View {
    private let bearing: Double?
    private let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    public init(bearing: Double?, size: CGFloat) {
        self.bearing = bearing
        self.size = size
    }

    public var body: some View {
        if let bearing {
            let still = reduceMotion || scenePhase != .active
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: still)) { tick in
                let phase = tick.date.timeIntervalSinceReferenceDate / 1.6
                Canvas { context, _ in
                    context.scaleBy(x: size / 48, y: size / 48)
                    let stroke = StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round)
                    var arrow = Path()
                    arrow.move(to: CGPoint(x: 24, y: 42))
                    arrow.addLine(to: CGPoint(x: 24, y: 5))
                    arrow.move(to: CGPoint(x: 12, y: 17))
                    arrow.addLine(to: CGPoint(x: 24, y: 5))
                    arrow.addLine(to: CGPoint(x: 36, y: 17))
                    context.stroke(arrow, with: .foreground, style: stroke)

                    for (x, delay) in [(7.0, 0.0), (41.0, 0.5)] {
                        let t = still ? 0.4 + delay * 0.4 : (phase + delay).truncatingRemainder(dividingBy: 1)
                        let y = 44 - 30 * t
                        var gust = Path()
                        gust.move(to: CGPoint(x: x, y: y))
                        gust.addLine(to: CGPoint(x: x, y: y - 10))
                        context.opacity = still ? 0.7 : sin(.pi * t)
                        context.stroke(gust, with: .foreground, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    }
                }
            }
            .frame(width: size, height: size)
            .rotationEffect(.degrees(bearing))
        } else {
            Image(systemName: "wind").font(.system(size: size * 0.78, weight: .light))
        }
    }
}
