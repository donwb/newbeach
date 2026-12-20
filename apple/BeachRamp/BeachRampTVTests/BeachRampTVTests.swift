//
//  BeachRampTVTests.swift
//  BeachRampTVTests
//
//  Created by Don Browning on 3/11/26.
//

import Foundation
import SwiftUI
import Testing
import BeachStatus
@testable import BeachRampTV

@Test func permitOnlyTVLabel() {
    #expect(tvStatusWord("OPEN - PERMIT HOLDER ONLY") == "Permit only")
    #expect(tvStatusWord("OPEN - ENTRANCE ONLY") == "Entrance only")
}

/// Check both the secondary sky surfaces and the Horizon header.
struct TVSkyVeilTests {

    /// sRGB relative luminance of an (r, g, b) triple in 0…1 units.
    private func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func lin(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// WCAG contrast ratio between a foreground and background luminance.
    private func contrast(_ lighter: Double, _ darker: Double) -> Double {
        (max(lighter, darker) + 0.05) / (min(lighter, darker) + 0.05)
    }

    /// A sky stop seen through the veil ink (0x041A28) at `opacity`.
    private func veiled(_ stop: SkyStop, opacity: Double) -> Double {
        let ink = (r: 0x04.asUnit, g: 0x1A.asUnit, b: 0x28.asUnit)
        return luminance(
            stop.r * (1 - opacity) + ink.r * opacity,
            stop.g * (1 - opacity) + ink.g * opacity,
            stop.b * (1 - opacity) + ink.b * opacity
        )
    }

    private let typeLuminance = { () -> Double in
        let c = 0xF3.asUnit
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c) + 0.7152 * lin(c) + 0.0722 * lin(c)
    }()

    /// The ledger's densest type (24px table rows) sits toward the screen
    /// bottom, where the veil is heaviest and the sky palest — the worst
    /// pairing is the sky's bottom stop under the bottom veil opacity, but
    /// the veil is a gradient, so the top of the region is checked against
    /// the lighter top opacity too (against the mid stop that region shows).
    @Test func ledgerTypeHoldsOnEverySky() {
        for rising in [true, false] {
            var altitude = -25.0
            while altitude <= 55.0 {
                let sky = SkyPalette.forSun(altitude: altitude, isRising: rising)
                let bottom = veiled(sky.bottomStop, opacity: TVSky.ledgerVeilBottomOpacity)
                #expect(contrast(typeLuminance, bottom) >= 3.5,
                        "ledger bottom under-contrast at altitude \(altitude), rising \(rising)")
                let upper = veiled(sky.midStop, opacity: TVSky.ledgerVeilTopOpacity)
                #expect(contrast(typeLuminance, upper) >= 3.0,
                        "ledger top under-contrast at altitude \(altitude), rising \(rising)")
                altitude += 2
            }
        }
    }

    @Test func horizonHeaderContrastThroughTwilight() {
        func brightness(_ color: Color) -> Double {
            let c = color.resolve(in: EnvironmentValues())
            return luminance(Double(c.red), Double(c.green), Double(c.blue))
        }
        for altitude in stride(from: -8.0, through: 12, by: 1) {
            let palette = HorizonPalette(altitude: altitude)
            for color in [palette.ink, palette.dim, palette.gold, palette.aqua] {
                #expect(contrast(brightness(color), brightness(palette.headerEnd)) >= 4.5)
            }
        }
    }
}

private extension Int {
    var asUnit: Double { Double(self) / 255 }
}

struct TVBoardTests {
    @Test func horizonKeepsWidePanorama() {
        #expect(TVMetrics.pictureWidth == 1920)
        #expect(TVMetrics.sourceHeight - TVMetrics.pictureHeight == 65)
        #expect(TVMetrics.pictureHeight + TVMetrics.header + 620 == 1080)
    }

    @Test func windBearingUsesForecastDirection() {
        var model = TVSurfBoxModel(line: "Flat.", period: nil, risk: nil, buoyAge: nil)
        #expect(model.bearing == nil)
        model.windDirection = "NNW"
        #expect(model.bearing == 337.5)
        model.windDirection = "Variable"
        #expect(model.bearing == nil)
    }

    @Test func eveningCurveIncludesNextHighAcrossMidnight() {
        let midnight = TVTideWave.calendar.startOfDay(for: Date())
        func turn(_ minute: Int, _ type: String) -> TidePrediction {
            TidePrediction(time: midnight.addingTimeInterval(Double(minute * 60)),
                           type: type, height: type == "H" ? 4 : 0.5)
        }
        let now = midnight.addingTimeInterval(1335 * 60)
        let today = [turn(109, "H"), turn(497, "L"), turn(849, "H"), turn(1237, "L")]
        let high = turn(1609, "H")
        let chart = TideChartData(currentTime: now, highLow: today, hourly: [], tomorrowHighLow: [high])
        let earlier = TideInfo(tideDirection: "Dropping", tidePercentage: 90)
        let window = HorizonTideWindow(chart: chart, tide: earlier, now: now)
        #expect(window.turns.count == 4)
        #expect(window.next?.time == high.time)
        #expect(window.turns.last?.time == high.time)
        #expect(window.x(high.time) > window.x(now))
        #expect(window.x(high.time) < 1800)
        #expect(window.direction == "Tide rising")
        #expect(!window.points.isEmpty)
        let late = HorizonTideWindow(chart: chart, tide: nil, now: high.time.addingTimeInterval(60))
        #expect(late.points.isEmpty)
        #expect(late.next == nil)
    }

    @Test func tideCaptionClearsNextTurnNearMidpoint() {
        let start = Date()
        let turns = (0..<4).map { i in
            TidePrediction(time: start.addingTimeInterval(Double(i) * 21600),
                           type: i.isMultiple(of: 2) ? "L" : "H", height: i.isMultiple(of: 2) ? 0 : 4)
        }
        let now = turns[2].time.addingTimeInterval(10740)
        let chart = TideChartData(currentTime: now, highLow: turns, hourly: [])
        let window = HorizonTideWindow(chart: chart, tide: nil, now: now)
        let caption = window.caption(at: now)
        #expect(caption.y < 79)
        #expect(window.x(turns[3].time) - caption.x >= 268)
        #expect(abs(window.x(now) - caption.x) < 50)
    }

    @Test func missingChartCanUseTidePredictionsWithoutInventingHeights() {
        let now = Date()
        let high = TidePrediction(time: now.addingTimeInterval(600), type: "H")
        let info = TideInfo(tideDirection: "Rising", tidePercentage: 60, predictions: [high])
        let window = HorizonTideWindow(chart: nil, tide: info, now: now)
        #expect(window.next?.time == high.time)
        #expect(window.points.isEmpty)
    }

    @Test func surfTypographyPreservesServerCopy() {
        for line in ["Flat.", "Flat. Bring the log. Leave the ego.", "No surf read right now"] {
            let model = TVSurfBoxModel(line: line, period: nil, risk: nil, buoyAge: nil)
            #expect([model.headline, model.aside].compactMap { $0 }.joined(separator: " ") == line)
        }
    }
}
