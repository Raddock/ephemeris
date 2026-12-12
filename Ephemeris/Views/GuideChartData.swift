//
//  GuideChartData.swift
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

/// Downsampled, precomputed model for the guide charts.
///
/// A full night of guiding is 50k–200k frames while the plot area is one to two
/// thousand points wide. Swift Charts degrades badly past a few thousand marks,
/// so the views never plot raw entries: they plot this model, rebuilt only when
/// the session, axis mode, or zoom domain changes — never per hover tick.
///
/// Decimation is per-bucket first/min/max/last (the standard line-chart
/// reduction): extremes always survive, so spikes a user must see are never
/// smoothed away, and the cached magnitudes make the y-domain O(1). Unit
/// conversion (px → arcsec) is a positive linear scale, so it happens at mark
/// time without affecting which points are extremes.
nonisolated struct GuideChartData {

    /// Identity of a computed model. Views cache one model and rebuild when
    /// this key changes; hover state is deliberately not part of the key.
    struct Key: Equatable, Sendable {
        let sessionID: UUID
        let axisMode: ChartViewState.AxisMode
        let domainLo: Double?
        let domainHi: Double?
    }

    struct SeriesPoint: Identifiable, Sendable {
        let id: Int
        let time: Double
        /// Value in pixels. NaN marks a gap sentinel: Swift Charts breaks the
        /// line there, exactly as it did when plotting raw entries.
        let valuePx: Double
    }

    struct EventMarkerData: Identifiable, Sendable {
        let id: Int
        let time: Double
        let kind: InfoKind
    }

    struct SettlingBandData: Identifiable, Sendable {
        let id: Int
        let startTime: Double
        let endTime: Double
        let succeeded: Bool
    }

    /// Target bucket count. Up to 4 emitted points per bucket keeps each series
    /// under ~3k marks, comfortably inside Swift Charts' budget.
    static let defaultBucketCount = 700

    let key: Key
    let raPoints: [SeriesPoint]
    let decPoints: [SeriesPoint]
    let raCorrections: [SeriesPoint]
    let decCorrections: [SeriesPoint]
    /// Largest |value| in px among included entries inside the domain.
    let maxSeriesMagnitudePx: Double
    let maxCorrectionMagnitudePx: Double
    let eventMarkers: [EventMarkerData]
    let settlingBands: [SettlingBandData]

    private let entries: [GuideEntry]
    private let index: SessionIndex

    /// Everything about a session's chart that does not depend on the zoom
    /// range or axis mode: the hover lookup arrays, the event markers, and the
    /// settling bands. Each takes a pass over the whole session, so a view
    /// builds this once per session and hands it to every model it makes;
    /// rebuilding for a new range then only touches the frames in that range.
    struct SessionIndex: Sendable {
        let sessionID: UUID
        /// Times of real (non-sentinel) entries, ascending, for O(log n) hover lookup.
        let realTimes: [Double]
        let realIndices: [Int]
        let eventMarkers: [EventMarkerData]
        let settlingBands: [SettlingBandData]
        /// True when entry times never decrease, which lets a range be found
        /// by binary search. False (a damaged log) falls back to a full scan.
        let timesSorted: Bool

        init(session: GuideSession) {
            sessionID = session.id
            var realTimes: [Double] = []
            var realIndices: [Int] = []
            realTimes.reserveCapacity(session.entries.count)
            realIndices.reserveCapacity(session.entries.count)
            var sorted = true
            var previous = -Double.infinity
            for (i, e) in session.entries.enumerated() {
                if !e.raRawDistance.isNaN {
                    realTimes.append(e.time)
                    realIndices.append(i)
                }
                // A NaN time fails this comparison too, as it should.
                if !(e.time >= previous) { sorted = false }
                previous = e.time
            }
            self.realTimes = realTimes
            self.realIndices = realIndices
            self.timesSorted = sorted

            // Events and settling bands: small, but the frame→time lookup used to
            // re-filter the whole entry array per info line. Filter once here.
            var realFrames: [(frame: Int, time: Double)] = []
            realFrames.reserveCapacity(realIndices.count)
            for i in realIndices {
                realFrames.append((session.entries[i].frame, session.entries[i].time))
            }
            func entryTime(forFrame frame: Int) -> Double? {
                guard !realFrames.isEmpty else { return nil }
                if frame <= 0 { return realFrames.first?.time }
                if let hit = realFrames.first(where: { $0.frame >= frame }) { return hit.time }
                return realFrames.last?.time
            }

            var markers: [EventMarkerData] = []
            var seenFrames = Set<Int>()
            var bands: [SettlingBandData] = []
            var pendingStartFrame: Int?
            var bandID = 0
            for info in session.infos {
                let kind = info.kind
                switch kind {
                case .settlingStarted:
                    pendingStartFrame = info.frame
                    continue
                case .settlingComplete, .settlingFailed:
                    if let startFrame = pendingStartFrame,
                       let start = entryTime(forFrame: startFrame),
                       let end = entryTime(forFrame: info.frame) {
                        bands.append(SettlingBandData(
                            id: bandID,
                            startTime: start,
                            endTime: max(end, start + 0.001),
                            succeeded: kind == .settlingComplete
                        ))
                        bandID += 1
                        pendingStartFrame = nil
                    }
                    continue
                default:
                    break
                }
                guard !seenFrames.contains(info.frame) else { continue }
                seenFrames.insert(info.frame)
                guard let t = entryTime(forFrame: info.frame) else { continue }
                markers.append(EventMarkerData(id: info.frame, time: t, kind: kind))
            }
            self.eventMarkers = markers
            self.settlingBands = bands
        }
    }

    /// `index` is the session's precomputed index; pass the cached one when
    /// rebuilding for a new range. Omitted (or for another session), it is built here.
    init(session: GuideSession, key: Key, bucketCount: Int = GuideChartData.defaultBucketCount,
         index: SessionIndex? = nil) {
        self.key = key
        self.entries = session.entries
        let index = index.flatMap { $0.sessionID == session.id ? $0 : nil } ?? SessionIndex(session: session)
        self.index = index
        self.eventMarkers = index.eventMarkers
        self.settlingBands = index.settlingBands

        let domain: ClosedRange<Double>?
        if let lo = key.domainLo, let hi = key.domainHi, lo < hi {
            domain = lo...hi
        } else {
            domain = nil
        }

        let raDec = (key.axisMode == .raDec)
        func rawX(_ e: GuideEntry) -> Double { raDec ? e.raRawDistance : e.dx }
        func rawY(_ e: GuideEntry) -> Double { raDec ? e.decRawDistance : e.dy }
        func device(_ e: GuideEntry) -> GuideDevice {
            e.deviceKind == .ao ? (session.ao ?? session.mount) : session.mount
        }
        func corrRA(_ e: GuideEntry) -> Double { Double(e.raDuration) / 1000.0 * device(e).xRate }
        func corrDec(_ e: GuideEntry) -> Double { Double(e.decDuration) / 1000.0 * device(e).yRate }

        // The frames this model draws: found once, shared by every series.
        let candidates = Self.candidateIndices(session.entries, domain: domain,
                                               timesSorted: index.timesSorted)

        // Y-domain magnitudes, over included frames inside the domain.
        var maxSeries = 0.0
        var maxCorrection = 0.0
        for i in candidates {
            let e = session.entries[i]
            guard e.included else { continue }
            if let domain, !domain.contains(e.time) { continue }
            maxSeries = max(maxSeries, abs(rawX(e)), abs(rawY(e)))
            if e.raDuration != 0 { maxCorrection = max(maxCorrection, abs(corrRA(e))) }
            if e.decDuration != 0 { maxCorrection = max(maxCorrection, abs(corrDec(e))) }
        }
        self.maxSeriesMagnitudePx = maxSeries
        self.maxCorrectionMagnitudePx = maxCorrection

        self.raPoints = Self.decimate(session.entries, candidates: candidates,
                                      bucketCount: bucketCount, value: rawX)
        self.decPoints = Self.decimate(session.entries, candidates: candidates,
                                       bucketCount: bucketCount, value: rawY)
        self.raCorrections = Self.decimateCorrections(session.entries, candidates: candidates,
                                                      bucketCount: bucketCount, value: corrRA,
                                                      hasValue: { $0.raDuration != 0 })
        self.decCorrections = Self.decimateCorrections(session.entries, candidates: candidates,
                                                       bucketCount: bucketCount, value: corrDec,
                                                       hasValue: { $0.decDuration != 0 })
    }

    /// Nearest real (non-sentinel) entry to a hover time. Binary search; the old
    /// per-hover full scan re-ran on every mouse-move event.
    func nearestRealEntry(to t: Double) -> GuideEntry? {
        let realTimes = index.realTimes
        let realIndices = index.realIndices
        guard !realTimes.isEmpty else { return nil }
        var lo = 0
        var hi = realTimes.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if realTimes[mid] < t { lo = mid + 1 } else { hi = mid }
        }
        var best = lo
        if lo > 0, abs(realTimes[lo - 1] - t) <= abs(realTimes[lo] - t) {
            best = lo - 1
        }
        return entries[realIndices[best]]
    }

    // MARK: - Decimation

    /// First/min/max/last per time bucket. Gap sentinels (NaN values) are
    /// emitted verbatim so line breaks survive. Series already inside the
    /// budget are passed through unchanged.
    static func decimate(_ entries: [GuideEntry],
                         domain: ClosedRange<Double>?,
                         bucketCount: Int,
                         value: (GuideEntry) -> Double) -> [SeriesPoint] {
        decimate(entries, candidates: candidateIndices(entries, domain: domain, timesSorted: false),
                 bucketCount: bucketCount, value: value)
    }

    /// As above, over candidate indices already found for the domain.
    static func decimate(_ entries: [GuideEntry],
                         candidates: [Int],
                         bucketCount: Int,
                         value: (GuideEntry) -> Double) -> [SeriesPoint] {
        guard candidates.count > bucketCount * 4 else {
            return candidates.map { i in
                SeriesPoint(id: i, time: entries[i].time, valuePx: value(entries[i]))
            }
        }

        let lo = entries[candidates.first!].time
        let hi = entries[candidates.last!].time
        let width = (hi - lo) / Double(bucketCount)
        guard width > 0 else {
            return candidates.map { i in
                SeriesPoint(id: i, time: entries[i].time, valuePx: value(entries[i]))
            }
        }

        var out: [SeriesPoint] = []
        out.reserveCapacity(bucketCount * 4 + 8)
        var currentBucket = -1
        var first = -1, last = -1, minIdx = -1, maxIdx = -1
        var minV = Double.infinity, maxV = -Double.infinity

        func flush() {
            guard first >= 0 else { return }
            var picks = [first, minIdx, maxIdx, last].filter { $0 >= 0 }
            picks = Array(Set(picks)).sorted()
            for i in picks {
                out.append(SeriesPoint(id: i, time: entries[i].time, valuePx: value(entries[i])))
            }
            first = -1; last = -1; minIdx = -1; maxIdx = -1
            minV = .infinity; maxV = -.infinity
        }

        for i in candidates {
            let v = value(entries[i])
            if v.isNaN {
                // Gap sentinel: close the current bucket and emit the break.
                flush()
                out.append(SeriesPoint(id: i, time: entries[i].time, valuePx: .nan))
                currentBucket = -1
                continue
            }
            let bucket = min(bucketCount - 1, max(0, Int((entries[i].time - lo) / width)))
            if bucket != currentBucket {
                flush()
                currentBucket = bucket
            }
            if first < 0 { first = i }
            last = i
            if v < minV { minV = v; minIdx = i }
            if v > maxV { maxV = v; maxIdx = i }
        }
        flush()
        return out
    }

    /// Correction bars: keep the worst (largest-magnitude) correction per bucket
    /// and direction. At zoomed-out scale individual 20 ms pulses are invisible;
    /// what must survive is the biggest correction the mount made.
    static func decimateCorrections(_ entries: [GuideEntry],
                                    candidates allCandidates: [Int],
                                    bucketCount: Int,
                                    value: (GuideEntry) -> Double,
                                    hasValue: (GuideEntry) -> Bool) -> [SeriesPoint] {
        let candidates = allCandidates.filter {
            entries[$0].included && hasValue(entries[$0])
        }
        guard candidates.count > bucketCount * 2 else {
            return candidates.map { i in
                SeriesPoint(id: i, time: entries[i].time, valuePx: value(entries[i]))
            }
        }

        let lo = entries[candidates.first!].time
        let hi = entries[candidates.last!].time
        let width = (hi - lo) / Double(bucketCount)
        guard width > 0 else {
            return candidates.map { i in
                SeriesPoint(id: i, time: entries[i].time, valuePx: value(entries[i]))
            }
        }

        var out: [SeriesPoint] = []
        out.reserveCapacity(bucketCount + 4)
        var currentBucket = -1
        var bestIdx = -1
        var bestMag = -Double.infinity

        func flush() {
            guard bestIdx >= 0 else { return }
            out.append(SeriesPoint(id: bestIdx, time: entries[bestIdx].time,
                                   valuePx: value(entries[bestIdx])))
            bestIdx = -1
            bestMag = -.infinity
        }

        for i in candidates {
            let v = value(entries[i])
            guard !v.isNaN else { continue }
            let bucket = min(bucketCount - 1, max(0, Int((entries[i].time - lo) / width)))
            if bucket != currentBucket {
                flush()
                currentBucket = bucket
            }
            if abs(v) > bestMag {
                bestMag = abs(v)
                bestIdx = i
            }
        }
        flush()
        return out
    }

    /// Indices inside the domain, plus one neighbor on each side so a zoomed
    /// line enters and exits the plot instead of stopping at the first inside
    /// point. Nil domain means everything.
    ///
    /// With `timesSorted` (entry times never decrease) the range is found by
    /// binary search, so the cost follows the size of the range and not the
    /// length of the session. The result is the same either way.
    static func candidateIndices(_ entries: [GuideEntry],
                                 domain: ClosedRange<Double>?,
                                 timesSorted: Bool) -> [Int] {
        guard let domain else { return Array(entries.indices) }
        if timesSorted {
            // First index at or after the lower bound, and first index past the upper bound.
            func firstIndex(where pastTarget: (Double) -> Bool) -> Int {
                var lo = 0, hi = entries.count
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if pastTarget(entries[mid].time) { hi = mid } else { lo = mid + 1 }
                }
                return lo
            }
            let first = firstIndex { $0 >= domain.lowerBound }
            let end = firstIndex { $0 > domain.upperBound }
            guard first < end else {
                // Nothing inside: only the first frame after the range, if any.
                return end < entries.count ? [end] : []
            }
            return Array(max(first - 1, 0)..<min(end + 1, entries.count))
        }
        var out: [Int] = []
        var lastBefore: Int?
        var firstAfterTaken = false
        for i in entries.indices {
            let t = entries[i].time
            if t < domain.lowerBound {
                lastBefore = i
            } else if t > domain.upperBound {
                if !firstAfterTaken {
                    out.append(i)
                    firstAfterTaken = true
                }
            } else {
                if let b = lastBefore {
                    out.append(b)
                    lastBefore = nil
                }
                out.append(i)
            }
        }
        return out
    }
}

/// Decimated single-value series for the diagnostic strips (star mass / SNR).
/// Same caching contract as `GuideChartData`, without the correction/event extras.
nonisolated struct DiagnosticChartData {
    struct Key: Equatable, Sendable {
        let sessionID: UUID
        let kind: String
        let domainLo: Double
        let domainHi: Double
    }

    let key: Key
    let points: [GuideChartData.SeriesPoint]
    private let real: [GuideEntry]
    private let realTimes: [Double]
    private let realValues: [Double]
    private let realFrames: [Int]
    private let timesSorted: Bool

    /// `reusing` is an earlier model of the same session and series: its
    /// per-session arrays are taken over as they are, so rebuilding for a new
    /// range only touches the frames in that range.
    init(session: GuideSession, key: Key, value: (GuideEntry) -> Double,
         bucketCount: Int = GuideChartData.defaultBucketCount,
         reusing base: DiagnosticChartData? = nil) {
        self.key = key
        if let base, base.key.sessionID == key.sessionID, base.key.kind == key.kind {
            self.real = base.real
            self.realTimes = base.realTimes
            self.realValues = base.realValues
            self.realFrames = base.realFrames
            self.timesSorted = base.timesSorted
        } else {
            // Sentinels carry zero star mass / SNR (not NaN) and would draw V-dips,
            // so they are dropped entirely rather than kept as breaks.
            let real = session.entries.filter { !$0.raRawDistance.isNaN }
            self.real = real
            self.realTimes = real.map(\.time)
            self.realValues = real.map(value)
            self.realFrames = real.map(\.frame)
            var sorted = true
            var previous = -Double.infinity
            for e in real {
                if !(e.time >= previous) { sorted = false }
                previous = e.time
            }
            self.timesSorted = sorted
        }
        let domain = key.domainLo < key.domainHi ? key.domainLo...key.domainHi : nil
        self.points = GuideChartData.decimate(
            real,
            candidates: GuideChartData.candidateIndices(real, domain: domain, timesSorted: timesSorted),
            bucketCount: bucketCount, value: value)
    }

    /// Nearest (time, value, frame) to a hover time, by binary search.
    func nearestValue(to t: Double) -> (time: Double, value: Double, frame: Int)? {
        guard !realTimes.isEmpty else { return nil }
        var lo = 0
        var hi = realTimes.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if realTimes[mid] < t { lo = mid + 1 } else { hi = mid }
        }
        var best = lo
        if lo > 0, abs(realTimes[lo - 1] - t) <= abs(realTimes[lo] - t) {
            best = lo - 1
        }
        return (realTimes[best], realValues[best], realFrames[best])
    }
}
