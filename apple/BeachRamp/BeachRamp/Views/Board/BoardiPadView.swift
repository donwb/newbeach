import SwiftUI
import BeachStatus

struct BoardiPadView: View {
    @Bindable var viewModel: BeachViewModel
    @Environment(\.ground) private var ground
    @State private var detailRamp: Ramp?
    @State private var hingeOpen = false
    @State private var ask = false

    var body: some View {
        let ink = HorizonInk(day: ground.isDay)
        GeometryReader { geo in
            let width = geo.size.width
            let wide = width > geo.size.height || ProcessInfo.processInfo.arguments.contains("--force-wide")
            let seam = wide ? FoldSeam.verticalSeam(in: geo, hingeOpen: hingeOpen) : nil
            let split = width >= 810 && wide
            let left = seam ?? width * 0.55
            let gutter: CGFloat = seam == nil ? 28 : 23
            ZStack {
                VStack(spacing: 0) {
                    HorizonHeader(model: viewModel) { ask = true }
                    ScrollView {
                        VStack(spacing: 0) {
                            HorizonCamera(model: viewModel, wide: true)
                            HorizonSummary(model: viewModel, wide: true)
                            if split {
                                HStack(alignment: .top, spacing: 0) {
                                    HorizonConditions(model: viewModel)
                                        .padding(.trailing, seam == nil ? 0 : 20)
                                        .frame(width: left)
                                    HorizonAccess(model: viewModel) { detailRamp = $0 }
                                        .padding(.leading, seam == nil ? gutter : 30)
                                        .padding(.trailing, gutter)
                                }
                            } else {
                                HorizonConditions(model: viewModel, horizontal: width >= 760)
                                HorizonAccess(model: viewModel, columns: width >= 750 ? 2 : 1) { detailRamp = $0 }
                                    .padding(.horizontal, gutter)
                            }
                            HorizonRule()
                            if split {
                                HStack(alignment: .top, spacing: 0) {
                                    HorizonOutlook(model: viewModel).padding(.horizontal, gutter)
                                        .frame(width: left)
                                    secondary.padding(gutter)
                                }
                            } else {
                                HorizonOutlook(model: viewModel).padding(.horizontal, gutter)
                                secondary.padding(gutter)
                            }
                        }
                    }
                }
                .foregroundStyle(HorizonInk.cream)
                .accessibilityHidden(detailRamp != nil)
                if let ramp = detailRamp {
                    RampDetailSheet(viewModel: viewModel, ramp: ramp) { detailRamp = nil }
                }
            }
        }
        .background(ink.paper.ignoresSafeArea())
        .trackingHinge($hingeOpen)
        .onChange(of: viewModel.askListenToken, initial: true) { _, token in
            if token > 0 { ask = true }
        }
        .sheet(isPresented: $ask) {
            NavigationStack {
                ScrollView {
                    AskSectionView(session: viewModel.chat, city: viewModel.selectedCity,
                                   listenToken: viewModel.askListenToken,
                                   onConsume: { viewModel.askListenToken = 0 })
                        .padding(24)
                }
                .background(ink.paper)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { ask = false } }
                }
            }
            .environment(\.colorScheme, .dark)
            .tint(HorizonInk.gold)
        }
    }

    private var secondary: some View {
        VStack(alignment: .leading, spacing: 20) {
            RecentChangesList(entries: viewModel.recentActivity)
            BoardFooterView(updatedAt: viewModel.rampsVerifiedAt)
        }
    }
}

#if DEBUG
#Preview { BoardiPadView(viewModel: .preview(camMode: .offline)) }
#endif
