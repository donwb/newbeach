import SwiftUI
import BeachStatus

struct HorizonSummary: View {
    let model: BeachViewModel
    var action: (() -> Void)?

    var body: some View {
        let verdict = model.verdict()
        let content = HStack(spacing: 12) {
            Image(systemName: "car").font(.system(size: 22)).foregroundStyle(HorizonInk.gold)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.ramps.isEmpty ? "Waiting for ramps" : verdict.headline)
                    .font(.archivo(20, weight: .semiBold)).tracking(-0.5)
                if !model.ramps.isEmpty && !verdict.subline.isEmpty {
                    Text(verdict.subline).font(.archivo(13)).foregroundStyle(HorizonInk.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if action != nil { Image(systemName: "chevron.right").font(.caption) }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 19).padding(.vertical, 12)
        .frame(minHeight: 76).contentShape(Rectangle())
        if let action {
            Button(action: action) { content }.buttonStyle(.plain).accessibilityIdentifier("horizon.summary")
        } else {
            content
        }
    }
}

struct HorizonAccess: View {
    let model: BeachViewModel
    var columns = 1
    var detail: ((Ramp) -> Void)?

    private var freshness: String {
        guard let seconds = model.dataAge() else { return "Waiting for data" }
        if seconds < 60 { return "Updated just now" }
        return "\(model.isStale ? "Last verified" : "Updated") \(Int(seconds / 60))m ago"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Beach access").font(.archivo(detail == nil ? 22 : 24, weight: .semiBold)).tracking(-0.7)
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    Circle().fill(model.isStale ? HorizonInk.gold : HorizonInk.open).frame(width: 6, height: 6)
                    Text(freshness).font(.archivo(12)).foregroundStyle(model.isStale ? HorizonInk.gold : HorizonInk.dim)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 2) {
                filter(nil, model.cityRamps.count)
                filter(.open, model.openCount)
                filter(.limited, model.limitedCount)
                filter(.closed, model.closedCount)
            }
            if model.isLoading && model.ramps.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if model.filteredRamps.isEmpty {
                Text(model.cityRamps.isEmpty ? "Ramp status unavailable." : "No ramps match this filter.")
                    .font(.archivo(15)).padding(.vertical)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28), count: columns), spacing: 0) {
                    ForEach(model.filteredRamps) { ramp in
                        if let detail {
                            Button { detail(ramp) } label: { row(ramp) }
                        } else {
                            NavigationLink(value: ramp) { row(ramp) }
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain).padding(.vertical, 22)
    }

    private func filter(_ category: StatusCategory?, _ count: Int) -> some View {
        let selected = model.selectedStatus == category
        let name = category?.rawValue.capitalized ?? "All"
        return Button {
            model.selectedStatus = category
        } label: {
            HStack(spacing: 5) {
                if let category {
                    Circle().fill(HorizonInk.status(category)).frame(width: 6, height: 6)
                }
                Text("\(name) \(count)").font(.archivo(13, weight: .semiBold))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 9).frame(height: 30)
            .background(selected ? HorizonInk.rule.opacity(0.65) : .clear, in: Capsule())
            .overlay(Capsule().stroke(selected ? HorizonInk.rule : .clear))
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func row(_ ramp: Ramp) -> some View {
        let category = model.boardCategory(ramp)
        let overnight = model.isOvernightClosed(ramp)
        let color = overnight || model.isStale ? HorizonInk.dim : HorizonInk.status(category)
        let status = overnight ? "Overnight" : category.label(for: ramp.accessStatus)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(ramp.rampDisplayName).font(.archivo(17, weight: .semiBold))
                if let note = note(ramp) {
                    Text(note).font(.archivo(12)).foregroundStyle(HorizonInk.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(status).font(.archivo(14, weight: .semiBold)).fixedSize()
            }
            .foregroundStyle(color)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(HorizonInk.dim)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 9).frame(minHeight: 61).contentShape(Rectangle())
        .overlay(alignment: .top) { HorizonRule() }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("horizon.ramp." + ramp.accessID)
    }

    private func note(_ ramp: Ramp) -> String? {
        if model.isStale { return "Last known status" }
        if let hint = model.outlookHint(for: ramp), !hint.isEmpty { return hint }
        if model.isOvernightClosed(ramp) { return model.scheduleHours }
        return ramp.statusSince.map { "Since " + SinceFormatter.string(from: $0) }
    }
}

struct HorizonRule: View {
    var body: some View { Rectangle().fill(HorizonInk.rule).frame(height: 1) }
}

struct HorizonOutlook: View {
    let model: BeachViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.weekend != nil {
                WeekendSectionView(weekend: model.weekend)
                HorizonRule()
            }
            ForecastRow(weather: model.weather)
            HorizonRule()
            if let air = model.weather?.current {
                Text([air.description, air.temperatureF.map { "\(Int($0.rounded()))° air" },
                      air.windGust.map { "Gusts \($0)" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.archivo(14)).foregroundStyle(HorizonInk.dim)
            }
            if let tide = model.tideInfo {
                ForEach(tide.predictions ?? []) { turn in
                    HStack {
                        Text(turn.label + " tide")
                        Spacer()
                        Text(SinceFormatter.clock(turn.time))
                        if let height = turn.height { Text(String(format: "%.1f ft", height)).foregroundStyle(HorizonInk.aqua) }
                    }
                    .font(.archivo(15, weight: .semiBold))
                }
            }
        }
        .padding(.vertical, 20)
    }
}
