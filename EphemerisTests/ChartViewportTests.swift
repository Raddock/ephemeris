//
//  ChartViewportTests.swift
//  Ephemeris
//
//  Copyright (C) 2026 Andrew Burwell
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program. If not, see <https://www.gnu.org/licenses/>.
//

import Foundation
import Testing
@testable import Ephemeris

@MainActor
struct ChartViewportTests {

    // MARK: - Range arithmetic

    @Test func shiftMovesRangeAndKeepsItsLength() {
        let moved = ChartViewport.shifted(100...200, by: 50, within: 0...1000)
        #expect(moved == 150...250)
    }

    @Test func shiftClampsAtBothEnds() {
        #expect(ChartViewport.shifted(100...200, by: -500, within: 0...1000) == 0...100)
        #expect(ChartViewport.shifted(100...200, by: 5000, within: 0...1000) == 900...1000)
    }

    @Test func rangeAsLongAsTheSessionComesBackAsTheSession() {
        #expect(ChartViewport.shifted(0...2000, by: 10, within: 0...1000) == 0...1000)
    }

    // MARK: - Zoom, pan, and when statistics follow

    @Test func zoomUpdatesChartAndStatisticsTogether() {
        let viewport = ChartViewport()
        #expect(!viewport.isZoomed)
        viewport.zoom(to: 100...200)
        #expect(viewport.visibleDomain == 100...200)
        #expect(viewport.statsDomain == 100...200)
        viewport.reset()
        #expect(viewport.visibleDomain == nil)
        #expect(viewport.statsDomain == nil)
    }

    @Test func panMovesChartAtOnceAndStatisticsAfterItSettles() async throws {
        let viewport = ChartViewport()
        viewport.zoom(to: 100...200)
        viewport.pan(bySeconds: 50, within: 0...1000)
        viewport.pan(bySeconds: 50, within: 0...1000)
        #expect(viewport.visibleDomain == 200...300)
        #expect(viewport.statsDomain == 100...200)   // not yet
        try await Task.sleep(for: ChartViewport.settleDelay * 4)
        #expect(viewport.statsDomain == 200...300)
    }

    @Test func zoomDuringAPanCancelsThePendingSettle() async throws {
        let viewport = ChartViewport()
        viewport.zoom(to: 100...200)
        viewport.pan(bySeconds: 50, within: 0...1000)
        viewport.reset()
        try await Task.sleep(for: ChartViewport.settleDelay * 4)
        #expect(viewport.visibleDomain == nil)
        #expect(viewport.statsDomain == nil)
    }

    @Test func panDoesNothingWhenNotZoomed() {
        let viewport = ChartViewport()
        viewport.pan(bySeconds: 50, within: 0...1000)
        viewport.pan(toStart: 300, within: 0...1000)
        #expect(viewport.visibleDomain == nil)
    }

    @Test func panToStartClamps() {
        let viewport = ChartViewport()
        viewport.zoom(to: 100...200)
        viewport.pan(toStart: 990, within: 0...1000)
        #expect(viewport.visibleDomain == 900...1000)
    }

    // MARK: - Chart data windows

    @Test func paddedWindowAddsOneLengthEachSide() {
        #expect(ChartDataWindow.padded(100...200) == 0...300)
    }

    @Test func aPanInsideThePaddedWindowReusesTheModel() {
        let built = ChartDataWindow.padded(100...200)
        #expect(ChartDataWindow.canDraw(150...250, from: built))
        #expect(ChartDataWindow.canDraw(0...100, from: built))
        #expect(!ChartDataWindow.canDraw(250...350, from: built))   // left the window
    }

    @Test func aModelFarWiderThanTheViewIsRebuilt() {
        // Zooming in further: the old window contains the new range but is too coarse for it.
        #expect(!ChartDataWindow.canDraw(140...150, from: 0...300))
    }

    @Test func wholeSessionModelOnlyServesTheWholeSession() {
        #expect(ChartDataWindow.canDraw(nil, from: nil))
        #expect(!ChartDataWindow.canDraw(100...200, from: nil))
        #expect(!ChartDataWindow.canDraw(nil, from: 0...300))
    }

    // MARK: - Time labels

    @Test func elapsedFormat() {
        #expect(ChartTimeFormat.elapsed(65) == "1:05")
        #expect(ChartTimeFormat.elapsed(3725) == "1:02:05")
        #expect(ChartTimeFormat.elapsedRange(60...3725) == "1:00 to 1:02:05")
    }

    @Test func clockIsNilWithoutASessionStart() {
        #expect(ChartTimeFormat.clock(60, startedAt: nil, showingSeconds: false) == nil)
    }

    @Test func clockAdvancesFromTheSessionStart() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let expected = start.addingTimeInterval(90).formatted(.dateTime.hour().minute().second())
        #expect(ChartTimeFormat.clock(90, startedAt: start, showingSeconds: true) == expected)
    }
}
