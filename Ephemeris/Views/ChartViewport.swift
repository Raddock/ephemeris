//
//  ChartViewport.swift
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
import Observation

/// The time range a session's charts are showing, owned once per document
/// window and shared by the chart, the stats strip, and the inspector.
///
/// Two values, on purpose. `visibleDomain` moves with every scroll event while
/// the user pans, and only the charts read it. `statsDomain` is the range the
/// statistics describe: it follows a zoom or a reset at once, but during a pan
/// it waits until the pan pauses, so a full-session statistics pass never runs
/// per scroll event. Views that show numbers read `statsDomain` only, which
/// also keeps them from re-rendering while the chart is moving.
@Observable
@MainActor
final class ChartViewport {
    /// The zoomed range in session seconds, or nil when the whole session shows.
    private(set) var visibleDomain: ClosedRange<Double>?
    /// The range statistics are computed over; nil means the whole session.
    private(set) var statsDomain: ClosedRange<Double>?

    /// How long a pan must pause before the statistics catch up.
    nonisolated static var settleDelay: Duration { ChartDataWindow.settleDelay }

    @ObservationIgnored private var settleTask: Task<Void, Never>?

    var isZoomed: Bool { visibleDomain != nil }

    /// Show `domain` (nil for the whole session) and update statistics at once.
    func zoom(to domain: ClosedRange<Double>?) {
        settleTask?.cancel()
        settleTask = nil
        visibleDomain = domain
        statsDomain = domain
    }

    func reset() { zoom(to: nil) }

    /// Slide the zoomed range by `seconds`, keeping its length and staying
    /// inside `fullDomain`. Does nothing when not zoomed.
    func pan(bySeconds seconds: Double, within fullDomain: ClosedRange<Double>) {
        guard let current = visibleDomain, seconds.isFinite else { return }
        let moved = Self.shifted(current, by: seconds, within: fullDomain)
        guard moved != current else { return }
        visibleDomain = moved
        scheduleSettle()
    }

    /// Move the zoomed range so it starts at `start` (clamped), keeping its length.
    func pan(toStart start: Double, within fullDomain: ClosedRange<Double>) {
        guard let current = visibleDomain else { return }
        pan(bySeconds: start - current.lowerBound, within: fullDomain)
    }

    private func scheduleSettle() {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled, let self else { return }
            self.statsDomain = self.visibleDomain
        }
    }

    /// `range` moved by `seconds` and clamped so it stays inside `full`. A range
    /// at least as long as `full` comes back as `full`.
    nonisolated static func shifted(_ range: ClosedRange<Double>,
                                    by seconds: Double,
                                    within full: ClosedRange<Double>) -> ClosedRange<Double> {
        let length = range.upperBound - range.lowerBound
        let fullLength = full.upperBound - full.lowerBound
        guard length < fullLength else { return full }
        let lo = min(max(range.lowerBound + seconds, full.lowerBound), full.upperBound - length)
        return lo...(lo + length)
    }
}

/// How the charts keep a pan cheap. Building a chart model scans the whole
/// session, so it must not happen on every scroll event. While the user pans,
/// a chart draws from a model built for a wider window around the visible
/// range and only rebuilds when the visible range leaves that window; once the
/// pan pauses it rebuilds for exactly what is visible, at full detail.
nonisolated enum ChartDataWindow {
    /// How long the visible range must hold still before the exact rebuild.
    static let settleDelay: Duration = .milliseconds(180)

    /// The visible range widened by its own length on each side.
    static func padded(_ visible: ClosedRange<Double>) -> ClosedRange<Double> {
        let length = visible.upperBound - visible.lowerBound
        return (visible.lowerBound - length)...(visible.upperBound + length)
    }

    /// Whether a model built for `built` (nil meaning the whole session) can
    /// keep drawing `visible`: it must contain it, and must not be so much
    /// wider that its decimation is too coarse for this zoom level.
    static func canDraw(_ visible: ClosedRange<Double>?, from built: ClosedRange<Double>?) -> Bool {
        switch (visible, built) {
        case (nil, nil):
            return true
        case let (visible?, built?):
            let visibleLength = visible.upperBound - visible.lowerBound
            let builtLength = built.upperBound - built.lowerBound
            return built.lowerBound <= visible.lowerBound
                && built.upperBound >= visible.upperBound
                && builtLength <= visibleLength * 3.5
        default:
            return false
        }
    }
}

/// Time labels for the session charts: elapsed time since the session began,
/// and the wall-clock time that corresponds to it.
nonisolated enum ChartTimeFormat {
    /// Elapsed session time as `m:ss` or `h:mm:ss`.
    static func elapsed(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    /// Clock time `seconds` into a session that began at `startedAt`, in the
    /// user's own 12 or 24 hour style. Nil when the log gave no start time.
    static func clock(_ seconds: Double, startedAt: Date?, showingSeconds: Bool) -> String? {
        guard let startedAt, seconds.isFinite else { return nil }
        let date = startedAt.addingTimeInterval(seconds)
        return showingSeconds
            ? date.formatted(.dateTime.hour().minute().second())
            : date.formatted(.dateTime.hour().minute())
    }

    /// An elapsed-time range, for example "0:12:00 to 0:20:00".
    static func elapsedRange(_ range: ClosedRange<Double>) -> String {
        "\(elapsed(range.lowerBound)) to \(elapsed(range.upperBound))"
    }
}
