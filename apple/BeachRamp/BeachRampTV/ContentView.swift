//
//  ContentView.swift
//  BeachRampTV
//
//  Created by Don Browning on 3/11/26.
//

import SwiftUI
import BeachStatus

/// A single player stays mounted while the remote changes the framing or
/// swaps conditions for ramp access, the forecast, or Ask.
struct ContentView: View {
    @State private var viewModel = TVViewModel()
    @FocusState private var focus: RootFocus?
    /// A detailed view on top of the current navigation panel.
    @State private var activeSurface: TVSurface?
    /// Where focus was when a surface opened — restored on close.
    @State private var focusBeforeSurface: RootFocus?
    private enum Panel { case surf, tools, ramps }
    @State private var panel: Panel = .surf
    @State private var rampPage = 0
    @State private var showingChannels = false
    @State private var channelDismissal: Task<Void, Never>?
    @AppStorage("tv.cameraFraming") private var framing: TVMetrics.Framing = .wide
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var displayFraming: TVMetrics.Framing {
        activeSurface == nil ? framing : .wide
    }

    /// Bumped when the verdict headline changes in place — the bar flashes
    /// once. A status change never opens a surface or steals focus.
    @State private var verdictFlashToken = 0
    /// Last remote interaction we can observe — drives the 10-minute idle
    /// reset back to the same camera and framing.
    @State private var lastRemoteActivity = Date()
    @State private var currentTime = ""
    /// The board clock, refreshed by tick() — passed down wherever a view
    /// draws "now" (the verdict tide wave), so the 30s tick actually
    /// re-renders it. Honors --sky-minutes like the rest of the clock work.
    @State private var boardNow = Date()
    @State private var sunAltitude: Double = 30
    @State private var sunRising = true
    @State private var timeTimer: Timer?

    private let solar = SolarCalculator.newSmyrnaBeach

    private static let easternZone = TimeZone(identifier: "America/New_York")!
    private static var easternCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = easternZone
        return cal
    }

    private var sky: SkyPalette { SkyPalette.forSun(altitude: sunAltitude, isRising: sunRising) }

    /// Idle remote time before surfaces close and focus clears.
    private static let idleReset: TimeInterval = 10 * 60

    #if DEBUG
    /// QA hooks (screenshot verification, DEBUG only): --surface-outlook /
    /// --surface-ramp-detail[=ACCESS_ID] / --surface-chat[=ACCESS_ID] open a
    /// pull surface once data has loaded; --ask-preview opens Ask with a
    /// canned answer (no model call); --chat-key <k> seeds the chat key; --sky-minutes N renders at that wall-clock minute;
    /// --surface-ramps[=City] opens the city picker and ramp list.
    /// --simulate-stale backdates the last refresh.
    private static let launchArgs = ProcessInfo.processInfo.arguments
    private static let skyMinutesOverride: Int? = launchArgs
        .firstIndex(of: "--sky-minutes")
        .flatMap { idx in launchArgs.indices.contains(idx + 1) ? Int(launchArgs[idx + 1]) : nil }
    private static let simulateStale = launchArgs.contains("--simulate-stale")
    private static let surfaceOutlookArg = launchArgs.contains("--surface-outlook")
    private static let surfaceRampArg: String?? = launchArgs
        .first { $0.hasPrefix("--surface-ramp-detail") }
        .map { arg in
            let parts = arg.split(separator: "=", maxSplits: 1)
            return parts.count == 2 ? String(parts[1]) : nil
        }
    /// --surface-chat[=ACCESS_ID]: open the Ask surface, about that ramp.
    private static let surfaceChatArg: String?? = launchArgs
        .first { $0.hasPrefix("--surface-chat") }
        .map { arg in
            let parts = arg.split(separator: "=", maxSplits: 1)
            return parts.count == 2 ? String(parts[1]) : nil
        }
    /// --chat-key <key>: seed the chat key for QA without typing it.
    private static let chatKeyArg: String? = launchArgs
        .firstIndex(of: "--chat-key")
        .flatMap { idx in launchArgs.indices.contains(idx + 1) ? launchArgs[idx + 1] : nil }
    /// --stream-url <url>: force the picture band's stream (player-path QA).
    private static let streamOverride: URL? = launchArgs
        .firstIndex(of: "--stream-url")
        .flatMap { idx in launchArgs.indices.contains(idx + 1) ? URL(string: launchArgs[idx + 1]) : nil }
    /// --idle-seconds N: shorten the idle reset so a UI test can reach it
    /// without waiting out the real ten minutes.
    private static let idleSecondsOverride: TimeInterval? = launchArgs
        .firstIndex(of: "--idle-seconds")
        .flatMap { idx in launchArgs.indices.contains(idx + 1) ? TimeInterval(launchArgs[idx + 1]) : nil }
    #endif

    /// The idle window actually applied — the constant, or a DEBUG override.
    private var idleWindow: TimeInterval {
        #if DEBUG
        return Self.idleSecondsOverride ?? Self.idleReset
        #else
        return Self.idleReset
        #endif
    }

    var body: some View {
        ZStack {
            sky.gradient
                .ignoresSafeArea()

            if viewModel.isLoading && viewModel.ramps.isEmpty {
                ProgressView("Loading Beach Status…")
                    .font(.archivo(28, weight: .semiBold))
                    .foregroundStyle(TVInk.type)
            } else {
                boardContent
            }
        }
        .environment(\.skyPalette, sky)
        .animation(.easeInOut(duration: 2.0), value: sunAltitude)
        .onExitCommand(perform: menuAction)
        .task {
            await viewModel.loadAll()
            viewModel.startAutoRefresh()
            startClock()
            #if DEBUG
            if Self.simulateStale {
                viewModel.stopAutoRefresh()
                viewModel.rampsVerifiedAt = Date().addingTimeInterval(-14 * 60)
            }
            applyLaunchSurface()
            if let url = Self.streamOverride { viewModel.videoStreamURL = url }
            #endif
        }
        .onChange(of: focus) { _, _ in noteActivity() }
        .onDisappear {
            channelDismissal?.cancel()
            timeTimer?.invalidate()
            viewModel.stopAutoRefresh()
        }
        .onChange(of: verdictModel.headline) { old, new in
            if old != new { verdictFlashToken &+= 1 }
        }
    }

    // MARK: - Composition

    private var boardContent: some View {
        VStack(spacing: 0) {
            HeaderBand(
                camera: viewModel.selectedCamera,
                mode: CamMode.of(viewModel.selectedCamera, stillDead: viewModel.camStill.isDark),
                framing: framing,
                weatherCells: weatherCells,
                time: currentTime,
                staleMinutes: staleMinutes,
                toolsOpen: panel == .tools && activeSurface == nil,
                cameraEnabled: panel == .surf && activeSurface == nil,
                surfaceOpen: activeSurface != nil,
                focus: $focus,
                onToggle: toggleFraming,
                onMove: moveCamera,
                onOpenOutlook: { openSurface(.outlook) },
                onOpenAsk: { openSurface(.chat(focusedRamp)) },
                onReturn: returnToSurf
            )
            .background(TVSky.headerVeil)
            .overlay {
                if showingChannels && panel == .surf {
                    CamStrip(cameras: viewModel.cameras, selectedID: viewModel.selectedCamera?.id,
                             selectedStillDark: viewModel.camStill.isDark)
                }
            }

            PictureBand(
                framing: displayFraming,
                streamURL: viewModel.videoStreamURL,
                rebuildToken: viewModel.videoStreamGeneration,
                isPlaying: $viewModel.isVideoPlaying,
                selectedOffline: selectedCamOffline,
                stillImage: viewModel.camStill.image,
                onPlaybackFailure: { viewModel.refreshVideoStream() },
                onPictureSample: { viewModel.notePicture(lit: $0) }
            )

            bottomArea
                .background(TVSky.ledgerVeil)
        }
        .ignoresSafeArea()
    }

    /// Detailed surfaces need the full lower area. Only the temporary
    /// framing changes while one is open. The stored preference is untouched.
    @ViewBuilder private var bottomArea: some View {
        switch activeSurface {
        case .outlook:
            SurfaceScaffold(identifier: "surface.outlook", focus: $focus, onClose: closeSurface) {
                BeachOutlookSurface(city: viewModel.currentCity, rows: outlookRows)
            }
        case .rampDetail(let ramp):
            SurfaceScaffold(identifier: "surface.rampDetail", focus: $focus, onClose: closeSurface) {
                RampDetailSurface(
                    ramp: liveRamp(for: ramp),
                    kicker: detailKicker(for: ramp),
                    surfSentence: viewModel.outlook?.surfReport?.line,
                    prediction: viewModel.outlook?.ramp(for: ramp.accessID)?.headline,
                    intervals: viewModel.rampIntervals?.ramp.accessID == ramp.accessID
                        ? viewModel.rampIntervals : nil,
                    tideDirection: viewModel.tideInfo?.tideDirection,
                    tideChart: viewModel.tideChart,
                    now: Date()
                )
            }
        case .chat:
            SurfaceScaffold(identifier: "surface.chat", focus: $focus, onClose: closeSurface) {
                ChatSurface(session: viewModel.chat, focus: $focus)
            }
        case nil:
            if panel == .ramps {
                RampsBox(
                    city: viewModel.currentCity, rows: rampRows, verdict: verdictModel,
                    zoom: framing == .zoom, page: $rampPage, focus: $focus,
                    onCycleCity: cycleCity,
                    onSelect: { row in
                        if let ramp = viewModel.sortedLedgerRamps.first(where: { $0.accessID == row.id }) {
                            openSurface(.rampDetail(ramp))
                        }
                    },
                    onReturn: returnToSurf
                )
            } else {
                LedgerView(
                    framing: framing, verdict: verdictModel, flashToken: verdictFlashToken,
                    tideChart: viewModel.tideChart, tide: viewModel.tideInfo, now: boardNow,
                    city: viewModel.currentCity, surf: surfBox, closure: closureSummary
                )
            }
        }
    }

    private func toggleFraming() {
        noteActivity()
        showingChannels = false
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.32)) {
            framing = framing.next
        }
    }

    private func moveCamera(_ direction: MoveCommandDirection) {
        guard activeSurface == nil, panel == .surf else { return }
        noteActivity()
        showingChannels = false
        switch direction {
        case .left, .right:
            let cameras = viewModel.cameras
            guard let index = cameras.firstIndex(where: { $0.id == viewModel.selectedCamera?.id }) else { return }
            let offset = direction == .right ? 1 : -1
            viewModel.selectCamera(cameras[(index + offset + cameras.count) % cameras.count].id)
            channelDismissal?.cancel()
            showingChannels = true
            channelDismissal = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(2.6)) } catch { return }
                withAnimation(.easeOut(duration: 0.16)) { showingChannels = false }
            }
        case .up:
            panel = .tools
            DispatchQueue.main.async { focus = .outlookButton }
        case .down:
            rampPage = 0
            panel = .ramps
            DispatchQueue.main.async { focus = .rampsHeader }
        @unknown default: break
        }
    }

    private func returnToSurf() {
        noteActivity()
        panel = .surf
        showingChannels = false
        DispatchQueue.main.async { focus = .camera }
    }

    // MARK: - Surfaces

    private func openSurface(_ surface: TVSurface) {
        noteActivity()
        focusBeforeSurface = focus
        withAnimation(.easeOut(duration: TVMetrics.surfaceTransition)) {
            activeSurface = surface
        }
        switch surface {
        case .chat(let ramp):
            // The chat surface is interactive, so focus lands on something a
            // person can use — the key field when the server wants a key,
            // the first suggested question otherwise — never the hidden
            // anchor the read-only surfaces park on.
            viewModel.chat.contextCity = viewModel.currentCity
            viewModel.chat.contextRamp = ramp
            let target: RootFocus = viewModel.chat.needsKey ? .chatKeyField : .chatSuggestion(0)
            DispatchQueue.main.async { focus = target }
        case .rampDetail(let ramp):
            DispatchQueue.main.async { focus = .surface }
            Task { await viewModel.loadIntervals(for: ramp) }
        case .outlook:
            DispatchQueue.main.async { focus = .surface }
        }
    }

    /// The ramp under focus, if a ramp row has it — the Ask surface opens
    /// about that ramp.
    private var focusedRamp: Ramp? {
        guard case .ramp(let id) = focus else { return nil }
        return viewModel.sortedLedgerRamps.first { $0.accessID == id }
    }

    private func closeSurface() {
        guard activeSurface != nil else { return }
        noteActivity()
        withAnimation(.easeOut(duration: TVMetrics.surfaceTransition)) {
            activeSurface = nil
        }
        // Restore focus where it was, one runloop later so the ledger is
        // back in the hierarchy. A row that left the window (sorting moved
        // it) clamps to the ramps header.
        let stashed = focusBeforeSurface
        focusBeforeSurface = nil
        DispatchQueue.main.async {
            if case .ramp(let id) = stashed,
               !visibleRowIDs.contains(id) {
                focus = .rampsHeader
                return
            }
            focus = stashed ?? .camera
        }
    }

    private var menuAction: (() -> Void)? {
        if activeSurface != nil { return closeSurface }
        if panel != .surf { return returnToSurf }
        return nil
    }

    private var visibleRowIDs: [String] {
        rampRows.dropFirst(rampPage * RampsBox.pageSize).prefix(RampsBox.pageSize).map(\.id)
    }

    private var closureSummary: String? {
        guard !viewModel.isStale, !viewModel.isOvernight, viewModel.closedCount == 1,
              viewModel.currentCityVerdict?.state != "overnight",
              let ramp = viewModel.sortedLedgerRamps.first(where: { $0.category == .closed }) else { return nil }
        return "\(ramp.rampDisplayName) \(tvStatusWord(ramp.accessStatus).lowercased())"
    }

    private func cycleCity(_ direction: Int) {
        if direction > 0 { viewModel.nextCity() } else { viewModel.previousCity() }
        rampPage = 0
    }

    private func noteActivity() {
        lastRemoteActivity = Date()
    }

    // MARK: - Display models

    private var selectedCamOffline: Bool {
        viewModel.selectedCamera.map { !$0.hasLiveVideo } ?? false
    }

    private var staleMinutes: Int? {
        guard viewModel.isStale, let age = viewModel.dataAge else { return nil }
        return max(1, Int((age / 60).rounded()))
    }

    /// The verdict: server-built city copy rendered verbatim when the server
    /// provides it and the data is live; VerdictBuilder otherwise (older
    /// server, stale board — the builder carries the stale voice). The bar
    /// color stays a client fact: red only when a ramp is actually closed.
    private var verdictModel: TVVerdictModel {
        if !viewModel.isStale, let cv = viewModel.currentCityVerdict {
            return TVVerdictModel(
                headline: cv.headline,
                detail: cv.detail,
                barColor: barColor(for: cv.state),
                aside: viewModel.outlook?.boardAside(for: cv, ramps: viewModel.displayedRamps)
            )
        }
        if !viewModel.isStale, let overnight = viewModel.overnightOutlook {
            return TVVerdictModel(
                headline: "Driving is done for today",
                detail: overnight.detail ?? overnight.headline,
                barColor: TVInk.barMuted
            )
        }
        let verdict = viewModel.verdict
        let bar: Color = viewModel.closedCount > 0 ? TVInk.closed : TVInk.sand
        return TVVerdictModel(headline: verdict.headline, detail: verdict.subline, barColor: bar)
    }

    private func barColor(for state: String) -> Color {
        switch state {
        case "all_open", "golden": TVInk.sand
        case "some_closed": viewModel.closedCount > 0 ? TVInk.closed : TVInk.sand
        case "overnight": TVInk.barMuted
        default: TVInk.barMuted
        }
    }

    /// The ledger rows: closures on top, Now factual, Next the server's own
    /// prediction strings verbatim ("Clear all day" is the one fixed label,
    /// mapped from the typed `risk == none` field the way pills map colors).
    private var rampRows: [TVRampRowModel] {
        viewModel.sortedLedgerRamps.map { ramp in
            let entry = viewModel.outlook?.ramp(for: ramp.accessID)
            let next: String?
            switch entry?.risk {
            case "none": next = "Clear all day"
            case "closed_now": next = entry?.reopen?.label
            default: next = entry?.short ?? entry?.reopen?.label
            }
            // Overnight the outlook is authoritative: the county feed may
            // still read OPEN after the turtle-season close, and a row that
            // says Open next to "opens around 8am" contradicts itself.
            let overnight = entry?.risk == "closed_now" && entry?.reason == "overnight"
            return TVRampRowModel(
                id: ramp.accessID,
                name: ramp.rampDisplayName,
                nowLabel: overnight ? "Closed" : tvStatusWord(ramp.accessStatus),
                isClosed: overnight || ramp.category == .closed,
                nextLabel: viewModel.isStale ? nil : next
            )
        }
    }

    private var weatherCells: [WeatherCell] {
        let period = viewModel.weather?.forecast.first
        let wind = [period?.windDirection, period?.windSpeed].compactMap { $0 }
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " to ", with: "–")
        let sun = solar.events(on: boardNow, calendar: Self.easternCalendar)
        return [
            WeatherCell(label: "Water", value: viewModel.tideInfo?.waterTempAvg.map { "\(Int($0.rounded()))°" } ?? "—"),
            WeatherCell(label: period?.isDaytime == false ? "Low" : "High",
                        value: period.map { "\($0.temperature)°" } ?? "—"),
            WeatherCell(label: "Wind forecast", value: wind.isEmpty ? "—" : wind),
            WeatherCell(label: "Sunset", value: sun.sunset.map { Self.sunClock($0) } ?? "—"),
        ]
    }

    private static func sunClock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = easternZone
        formatter.dateFormat = "h:mm"
        return formatter.string(from: date)
    }

    private var surfBox: TVSurfBoxModel {
        let context = viewModel.outlook?.surf
        let report = viewModel.outlook?.surfReport
        var details: [String] = []
        if let height = context?.waveHeightFt {
            details.append(String(format: "%.1f ft offshore", height))
        }
        if let at = report?.observedAt ?? context?.observedAt {
            details.append("Buoy read \(agoText(at))")
        }
        return TVSurfBoxModel(
            line: report?.line ?? "No surf read right now",
            period: context?.dominantPeriodS.map { Int($0.rounded()) },
            risk: report?.ripRisk,
            detail: details.joined(separator: " · ")
        )
    }

    /// The outlook table rows. "Any time" / "No real window" are fixed
    /// labels mapped from typed fields (window absence + the risk label),
    /// same contract as pill colors.
    private var outlookRows: [TVOutlookDayRow] {
        guard let weekend = viewModel.weekend else { return [] }
        let today = Self.todayDateLabel()
        return weekend.days.map { day in
            let worst = day.closureRiskLabel == "All-day close risk"
            let window: String
            if let label = day.bestWindow?.label {
                window = label
            } else {
                window = worst ? "No real window" : "Any time"
            }
            return TVOutlookDayRow(
                id: day.date,
                day: day.date == today ? "Today" : day.weekday,
                high: day.highTempF.map { "\(Int($0.rounded()))°" } ?? "—",
                rain: day.rainChancePct.map { "\(Int($0.rounded()))%" } ?? "—",
                surf: day.surfLabel ?? "—",
                bestWindow: window,
                closureRisk: day.closureRiskLabel ?? "—",
                isToday: day.date == today,
                isWorstRisk: worst
            )
        }
    }

    /// The detail surface re-reads the live ramp each render so a status
    /// change updates the open surface in place.
    private func liveRamp(for ramp: Ramp) -> Ramp {
        viewModel.ramps.first { $0.accessID == ramp.accessID } ?? ramp
    }

    private func detailKicker(for ramp: Ramp) -> String {
        let index = viewModel.displayedRamps.firstIndex { $0.accessID == ramp.accessID }
        let number = index.map { String(format: "%02d", $0 + 1) } ?? "—"
        return "Ramp \(number) · \(ramp.cityDisplay)"
    }

    private static func todayDateLabel() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = easternZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private func agoText(_ date: Date) -> String {
        let minutes = max(0, Int(Date().timeIntervalSince(date) / 60))
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = minutes / 60
        return "\(hours) hour\(hours == 1 ? "" : "s") ago"
    }

    // MARK: - Clock & sun

    private func startClock() {
        tick()
        timeTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            tick()
        }
    }

    /// Updates the clock, moves the sun (the ground follows it), and runs
    /// the idle reset. Real wall clock for idleness on purpose —
    /// --sky-minutes scrubs `now` for screenshots and must not fake it.
    private func tick() {
        var now = Date()
        let calendar = Self.easternCalendar
        #if DEBUG
        if let minutes = Self.skyMinutesOverride {
            now = calendar.startOfDay(for: now).addingTimeInterval(TimeInterval(minutes * 60))
        }
        #endif

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = Self.easternZone
        let weekday = calendar.component(.weekday, from: now)
        formatter.dateFormat = (weekday == 1 || weekday == 7) ? "EEE h:mm a" : "h:mm a"
        currentTime = formatter.string(from: now)
        boardNow = now

        withAnimation(.easeInOut(duration: 2.0)) {
            sunAltitude = solar.altitude(at: now)
            sunRising = solar.isRising(at: now)
        }

        // Leave the channel and framing alone when returning to the idle board.
        if Date().timeIntervalSince(lastRemoteActivity) > idleWindow,
           activeSurface != nil || panel != .surf {
            activeSurface = nil
            focusBeforeSurface = nil
            returnToSurf()
        }
    }

    #if DEBUG
    /// Launch-arg surfaces, applied once data is loaded (the ramp object has
    /// to exist). Tolerates a failed fetch — no data, no surface.
    private func applyLaunchSurface() {
        if let key = Self.chatKeyArg { viewModel.chat.saveKey(key) }
        if let arg = Self.launchArgs.first(where: { $0.hasPrefix("--surface-ramps") }) {
            if let name = arg.split(separator: "=").dropFirst().first,
               let city = viewModel.cities.first(where: { $0 == String(name) }) {
                viewModel.selectedCity = city
            }
            moveCamera(.down)
            return
        }
        if Self.surfaceOutlookArg {
            openSurface(.outlook)
            return
        }
        if Self.launchArgs.contains("--ask-preview") {
            viewModel.chat.load(turns: PreviewFixtures.chatTurns, sources: PreviewFixtures.chatSources)
            openSurface(.chat(nil))
            return
        }
        if let idArg = Self.surfaceChatArg {
            let ramp = idArg.flatMap { id in viewModel.ramps.first { $0.accessID == id } }
            openSurface(.chat(ramp))
            return
        }
        if let idArg = Self.surfaceRampArg {
            let ramp: Ramp?
            if let id = idArg {
                ramp = viewModel.ramps.first { $0.accessID == id }
            } else {
                ramp = viewModel.displayedRamps.first
            }
            if let ramp { openSurface(.rampDetail(ramp)) }
        }
    }
    #endif
}

#Preview {
    ContentView()
}
