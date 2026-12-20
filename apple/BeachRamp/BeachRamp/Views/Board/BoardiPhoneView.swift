import SwiftUI
import BeachStatus

/// Native TabView keeps the bar on the side of a closed Duo.
struct BoardiPhoneView: View {
    @Bindable var viewModel: BeachViewModel
    @Environment(\.ground) private var ground
    private enum Page { case today, ramps, outlook, ask }
    @State private var page: Page = .today

    var body: some View {
        let ink = HorizonInk(day: ground.isDay)
        TabView(selection: $page) {
            Tab("Today", systemImage: "sun.horizon", value: Page.today) {
                surface {
                    HorizonCamera(model: viewModel)
                    HorizonSummary(model: viewModel) {
                        viewModel.selectedStatus = nil
                        page = .ramps
                    }
                    HorizonConditions(model: viewModel)
                    HorizonTemperatures(model: viewModel).padding(.vertical, 16)
                    HorizonRule()
                    access
                    HorizonRule()
                    HorizonOutlook(model: viewModel).padding(.horizontal, 20)
                }
            }
            Tab("Ramps", systemImage: "car", value: Page.ramps) {
                surface {
                    HorizonSummary(model: viewModel)
                    HorizonRule()
                    access
                }
            }
            Tab("Outlook", systemImage: "calendar", value: Page.outlook) {
                surface {
                    HorizonOutlook(model: viewModel).padding(.horizontal, 20)
                }
            }
            Tab("Ask", systemImage: "ellipsis.message", value: Page.ask) {
                surface {
                    AskSectionView(session: viewModel.chat, city: viewModel.selectedCity,
                                   listenToken: viewModel.askListenToken,
                                   onConsume: { viewModel.askListenToken = 0 })
                        .padding(20)
                }
            }
        }
        .background(ink.paper.ignoresSafeArea())
        .tint(HorizonInk.gold)
        .environment(\.colorScheme, .dark)
        .onChange(of: viewModel.askListenToken, initial: true) { _, token in
            if token > 0 { page = .ask }
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("--ask-preview") { page = .ask }
        }
        #endif
    }

    private var access: some View {
        VStack(spacing: 12) {
            HorizonAccess(model: viewModel)
            HorizonRule()
            RecentChangesList(entries: viewModel.recentActivity)
        }
        .padding(.horizontal, 20).padding(.bottom, 20)
    }

    private func surface<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let ink = HorizonInk(day: ground.isDay)
        return VStack(spacing: 0) {
            HorizonHeader(model: viewModel)
            ScrollView {
                VStack(spacing: 0) {
                    content()
                    BoardFooterView(updatedAt: viewModel.rampsVerifiedAt).padding(20)
                }
            }
        }
        .foregroundStyle(HorizonInk.cream)
        .background(ink.paper.ignoresSafeArea())
    }
}

#if DEBUG
#Preview { BoardiPhoneView(viewModel: .preview(camMode: .still)) }
#endif
