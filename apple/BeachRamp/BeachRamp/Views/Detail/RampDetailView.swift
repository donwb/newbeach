import SwiftUI
import BeachStatus

/// The same detail fits a pushed phone page and the resizable iPad panel.
struct RampDetailView: View {
    let viewModel: BeachViewModel
    @State var ramp: Ramp
    @State private var finishedID: String?
    var close: (() -> Void)? = nil
    @Environment(\.ground) private var ground
    @Environment(\.dismiss) private var dismiss

    // The navigation value is a snapshot. Keep the selected ramp live on refresh.
    private var current: Ramp {
        viewModel.ramps.first { $0.accessID == ramp.accessID } ?? ramp
    }

    var body: some View {
        let ink = HorizonInk(day: ground.isDay)
        let selected = current
        let loading = finishedID != selected.accessID
        GeometryReader { geo in
            let wide = geo.size.width >= 610
            let pad: CGFloat = wide ? 28 : 20
            VStack(spacing: 0) {
                controls(selected).padding(.horizontal, pad).padding(.vertical, 5)
                HorizonRule()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        DetailStatusBand(model: viewModel, ramp: selected, wide: wide)
                            .padding(.horizontal, pad).padding(.vertical, 22)
                            .background(LinearGradient(colors: [ink.sea, ink.paper],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing))
                        TodayStatusBandView(intervals: viewModel.intervalsByRamp[selected.accessID],
                                            now: ground.date, loading: loading)
                            .padding(.horizontal, pad)
                        FactsGrid(ramp: selected, selectedCam: viewModel.selectedCamera?.name,
                                  scheduleHours: viewModel.scheduleHours, columns: wide ? 4 : 2)
                            .padding(.horizontal, pad)
                        HorizonRule()
                        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 30))
                                          : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
                        layout {
                            tide(selected)
                            if !wide { HorizonRule() }
                            RampActivityFeed(entries: viewModel.activityByRamp[selected.accessID], loading: loading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, pad)
                    }
                    .padding(.bottom, 22)
                }
                .id(selected.accessID)
                HorizonRule()
                OtherRampsGrid(ramps: viewModel.cityRamps, currentID: selected.accessID) { ramp = $0 }
            }
        }
        .foregroundStyle(HorizonInk.cream)
        .background(ink.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task(id: selected.accessID) {
            await viewModel.loadDetail(for: selected)
            if !Task.isCancelled { finishedID = selected.accessID }
        }
    }

    private func controls(_ selected: Ramp) -> some View {
        HStack(spacing: 10) {
            if close == nil {
                Button { dismiss() } label: {
                    Label("All ramps", systemImage: "chevron.left")
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("detail.back")
                Spacer(minLength: 0)
            }
            PinToWidgetButton(isPinned: viewModel.isPinned(selected)) { viewModel.togglePin(selected) }
            if let close {
                Spacer()
                Button(action: close) {
                    Text("Done").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("detail.done")
            }
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .buttonStyle(.plain).font(.archivo(15, weight: .semiBold)).foregroundStyle(HorizonInk.gold)
    }

    private func tide(_ selected: Ramp) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            DetailLabel("Tide at this ramp")
            HorizonCurve(threshold: selected.closureHeightFt, model: viewModel)
            if let feet = selected.closureHeightFt {
                Label(String(format: "Closure threshold · %.1f ft", feet), systemImage: "line.diagonal")
                    .font(.archivo(13)).foregroundStyle(HorizonInk.coral)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
