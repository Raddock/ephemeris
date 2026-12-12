//
//  DiagnosticGraphView.swift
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

import Charts
import SwiftUI

struct DiagnosticGraphView: View {
    enum Kind {
        case starMass, snr

        var label: String {
            switch self {
            case .starMass: return "Star mass"
            case .snr:      return "SNR"
            }
        }

        var color: Color {
            switch self {
            case .starMass: return Color(nsColor: .systemYellow)
            case .snr:      return Color(nsColor: .systemGreen)
            }
        }
    }

    let session: GuideSession
    let kind: Kind
    @Binding var hoverTime: Double?
    let activeTime: Double?
    let visibleDomain: ClosedRange<Double>

    @State private var seriesCache: DiagnosticChartData?

    private var seriesKey: DiagnosticChartData.Key {
        DiagnosticChartData.Key(sessionID: session.id,
                                kind: kind.label,
                                domainLo: visibleDomain.lowerBound,
                                domainHi: visibleDomain.upperBound)
    }

    /// Decimated series (sentinel entries dropped inside the model, so the line
    /// doesn't V-dip to zero at session boundaries). Rebuilt only when the
    /// session or zoom changes, never per hover tick.
    private var currentData: DiagnosticChartData? {
        // Same session and series at another zoom range is still drawn until
        // its replacement arrives, so a pan does not blank the line each step.
        guard let cache = seriesCache,
              cache.key.sessionID == seriesKey.sessionID,
              cache.key.kind == seriesKey.kind
        else { return nil }
        return cache
    }

    private func makeData(_ key: DiagnosticChartData.Key) -> DiagnosticChartData {
        let kind = kind
        // Hands over the cached model so its per-session arrays are reused.
        return DiagnosticChartData(session: session, key: key, value: { entry in
            switch kind {
            case .starMass: return Double(entry.starMass)
            case .snr:      return entry.snr
            }
        }, reusing: seriesCache)
    }

    var body: some View {
        Chart {
            if let data = currentData {
                ForEach(data.points) { point in
                    LineMark(
                        x: .value("Time", point.time),
                        y: .value(kind.label, point.valuePx)
                    )
                    .foregroundStyle(kind.color)
                    .lineStyle(StrokeStyle(lineWidth: 1.6))
                }
            }

            if let t = activeTime {
                RuleMark(x: .value("Active", t))
                    .foregroundStyle(.primary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
        }
        .task(id: seriesKey) {
            // Same scheme as the guide chart: a wider window while panning,
            // the exact range once it holds still. See ChartDataWindow.
            let exact = seriesKey
            let built = currentData.map { $0.key.domainLo...$0.key.domainHi }
            if built == nil || !ChartDataWindow.canDraw(visibleDomain, from: built) {
                let window = ChartDataWindow.padded(visibleDomain)
                seriesCache = makeData(DiagnosticChartData.Key(
                    sessionID: exact.sessionID, kind: exact.kind,
                    domainLo: window.lowerBound, domainHi: window.upperBound))
            }
            guard seriesCache?.key != exact else { return }
            try? await Task.sleep(for: ChartDataWindow.settleDelay)
            guard !Task.isCancelled else { return }
            seriesCache = makeData(exact)
        }
        .chartXScale(domain: visibleDomain)
        // The model can cover more than the visible range while panning.
        .chartPlotStyle { $0.clipped() }
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(.secondary.opacity(0.35))
                AxisTick().foregroundStyle(.secondary.opacity(0.55))
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(yLabel(v)).font(.caption2)
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .accessibilityLabel("\(kind.label) over time")
        .chartXSelection(value: $hoverTime)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                Circle().fill(kind.color).frame(width: 6, height: 6)
                Text(label)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 22)
            .padding(.top, 4)
        }
    }

    private var label: String {
        if let t = activeTime, let hit = currentData?.nearestValue(to: t) {
            return "\(kind.label): \(formattedValue(hit.value))"
        }
        return kind.label
    }

    private func yLabel(_ v: Double) -> String {
        switch kind {
        case .starMass:
            if abs(v) >= 10_000 { return String(format: "%.0fk", v / 1000) }
            return String(format: "%.0f", v)
        case .snr:
            return String(format: "%.0f", v)
        }
    }

    private func formattedValue(_ v: Double) -> String {
        switch kind {
        case .starMass:
            if abs(v) >= 10_000 { return String(format: "%.1fk", v / 1000) }
            return String(format: "%.0f", v)
        case .snr:
            return String(format: "%.1f", v)
        }
    }

}
