import SwiftUI
import BeachStatus

struct RampActivityFeed: View {
    let entries: [ActivityEntry]?
    let loading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DetailLabel("Last 48 hours")
            if let entries, !entries.isEmpty {
                ForEach(entries) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(timeLabel(entry.recordedAt))
                            .font(.archivo(13)).monospacedDigit()
                            .foregroundStyle(HorizonInk.dim)
                            .frame(width: 106, alignment: .leading)
                        Text(entry.statusDisplay)
                            .font(.archivo(14, weight: .semiBold))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    if entry.id != entries.last?.id { HorizonRule() }
                }
            } else if loading {
                Text("Loading activity…").font(.archivo(13)).foregroundStyle(HorizonInk.dim)
            } else {
                Text(entries == nil ? "Activity unavailable." : "No changes in the last 48 hours.")
                    .font(.archivo(13)).foregroundStyle(HorizonInk.dim)
            }
        }
    }

    private func timeLabel(_ date: Date) -> String {
        let base = SinceFormatter.string(from: date)
        return Calendar.current.isDateInToday(date) ? "Today \(base)" : base
    }
}

/// A scrollable footer keeps the current ramp visible even in larger cities.
struct OtherRampsGrid: View {
    let ramps: [Ramp]
    let currentID: String
    let select: (Ramp) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ramps) { ramp in
                        let current = ramp.accessID == currentID
                        Button { select(ramp) } label: {
                            Text(ramp.shortDisplayName)
                                .font(.archivo(14, weight: .semiBold))
                                .foregroundStyle(current ? HorizonInk.gold : HorizonInk.dim)
                                .padding(.horizontal, 14).frame(height: 33)
                                .background(current ? HorizonInk.gold.opacity(0.1) : .clear, in: Capsule())
                                .overlay(Capsule().strokeBorder(current ? HorizonInk.gold : HorizonInk.rule))
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(current ? .isSelected : [])
                        .accessibilityIdentifier("detail.ramp." + ramp.accessID)
                        .id(ramp.accessID)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 7)
            }
            .onChange(of: currentID, initial: true) { _, id in
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }
}
