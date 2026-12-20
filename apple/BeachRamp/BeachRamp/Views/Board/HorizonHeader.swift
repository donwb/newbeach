import SwiftUI
import BeachStatus

struct HorizonHeader: View {
    let model: BeachViewModel
    var ask: (() -> Void)?
    @Environment(\.ground) private var ground

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Menu {
                    ForEach(model.cities, id: \.self) { city in
                        Button(city) {
                            model.selectedCity = city
                            model.selectedStatus = nil
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: ground.isDay ? "sun.horizon" : "moon.stars")
                            .font(.system(size: 28, weight: .light))
                        Text(model.selectedCity ?? "Volusia Beach Info")
                            .font(.archivo(ask == nil ? 21 : 24, weight: .bold)).tracking(-0.7)
                            .foregroundStyle(HorizonInk.cream).lineLimit(1).minimumScaleFactor(0.68)
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityIdentifier("horizon.city")
                Spacer(minLength: 0)
                if let ask {
                    ViewThatFits(in: .horizontal) {
                        HorizonTemperatures(model: model).fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                    Button(action: ask) {
                        Label("Ask", systemImage: "ellipsis.message")
                            .padding(.horizontal, 13).frame(height: 42)
                            .overlay(Capsule().stroke(HorizonInk.gold.opacity(0.45)))
                    }
                }
                if FieldBook.shared.enrolled {
                    Button { FieldBook.shared.presented = true } label: {
                        HStack {
                            Image(systemName: "waveform").font(.system(size: 19))
                            if ask != nil { Text("Report") }
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .padding(.horizontal, ask == nil ? 0 : 14)
                        .background(Capsule().fill(HorizonInk.rule.opacity(0.48)))
                    }
                    .accessibilityLabel("Field reports")
                }
            }
            .font(.archivo(15, weight: .semiBold)).foregroundStyle(HorizonInk.gold)
            .buttonStyle(.plain).padding(.horizontal, ask == nil ? 18 : 26)
            .frame(minHeight: ask == nil ? 60 : 70)
            if model.isStale {
                Text("Ramp updates delayed · Last verified \(Int((model.dataAge() ?? 0) / 60))m ago")
                    .font(.archivo(13, weight: .semiBold)).foregroundStyle(HorizonInk.gold)
                    .padding(10).frame(maxWidth: .infinity).background(Color(red: 0.32, green: 0.19, blue: 0.13))
            }
        }
    }
}

struct HorizonTemperatures: View {
    let model: BeachViewModel
    @Environment(\.ground) private var ground

    private var sunset: Date? {
        var eastern = Calendar(identifier: .gregorian)
        eastern.timeZone = SinceFormatter.eastern
        return SolarCalculator.newSmyrnaBeach.events(on: ground.date, calendar: eastern).sunset
    }

    var body: some View {
        HStack(spacing: 24) {
            if let period = model.weather?.forecast.first {
                reading(period.isDaytime ? "sun.max" : "moon.stars", period.isDaytime ? "HIGH" : "LOW", "\(period.temperature)°")
            }
            if let sunset {
                reading("sunset", "SUNSET", SinceFormatter.clock(sunset).replacingOccurrences(of: " PM", with: ""))
            }
        }
        .fixedSize()
    }

    private func reading(_ icon: String, _ name: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(HorizonInk.gold)
            Text(name).tracking(1.2).font(.archivo(10, weight: .bold)).foregroundStyle(HorizonInk.dim)
            Text(value).font(.archivo(15, weight: .semiBold)).foregroundStyle(HorizonInk.cream)
        }
        .accessibilityElement(children: .combine)
    }
}

struct HorizonCamera: View {
    let model: BeachViewModel
    var wide = false
    @State private var paused = false

    var body: some View {
        if let camera = model.selectedCamera {
            Color.black.aspectRatio(wide ? 5.8 : 5.25, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    if !model.camPresented {
                        CamSurfaceView(viewModel: model, playing: !paused)
                            .fixedSize(horizontal: false, vertical: true).allowsHitTesting(false)
                    }
                }
                .clipped()
                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.58)], startPoint: .center, endPoint: .bottom))
                .contentShape(Rectangle())
                .onTapGesture { model.camPresented = true }
                .overlay(alignment: .bottom) {
                    HStack(spacing: 0) {
                        Menu {
                            ForEach(model.cameras) { item in
                                Button(item.name) { model.selectCamera(item.id) }
                                    .disabled(CamMode.of(item) == .offline)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(model.camMode == .live && !paused ? HorizonInk.open : .white).frame(width: 7, height: 7)
                                Text(mode).font(.archivo(10, weight: .bold)).tracking(1)
                                if wide || camera.name != model.selectedCity {
                                    Text(camera.name).font(.archivo(wide ? 18 : 13, weight: .bold))
                                        .lineLimit(1).minimumScaleFactor(0.75)
                                }
                                Image(systemName: "chevron.down").font(.caption)
                            }
                            .frame(minHeight: 44)
                        }
                        .accessibilityLabel("\(camera.name) · \(mode) · Choose camera")
                        Spacer(minLength: 2)
                        if model.camMode == .live {
                            control(paused ? "play.fill" : "pause.fill", paused ? "Play" : "Pause") { paused.toggle() }
                        }
                        if wide && model.cameras.count > 1 {
                            control("chevron.left", "Previous camera") { step(-1) }
                            control("chevron.right", "Next camera") { step(1) }
                        }
                        control("arrow.up.left.and.arrow.down.right", "Full screen") { model.camPresented = true }
                    }
                    .buttonStyle(.plain).foregroundStyle(.white)
                    .padding(.horizontal, wide ? 27 : 14).padding(.bottom, wide ? 9 : 0)
                }
                .onChange(of: camera.id) { paused = false }
        }
    }

    private var mode: String {
        switch model.camMode {
        case .live: paused ? "PAUSED" : "LIVE"
        case .still: "STILL"
        case .offline: "OFFLINE"
        }
    }

    private func control(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: wide ? 15 : 13, weight: .semibold))
                .frame(width: wide ? 37 : 30, height: wide ? 37 : 30)
                .background(.black.opacity(0.4), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private func step(_ delta: Int) {
        let cameras = model.cameras.filter { CamMode.of($0) != .offline }
        guard !cameras.isEmpty else { return }
        let current = cameras.firstIndex { $0.id == model.selectedCamera?.id } ?? 0
        model.selectCamera(cameras[(current + cameras.count + delta) % cameras.count].id)
    }
}
