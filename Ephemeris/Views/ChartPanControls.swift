//
//  ChartPanControls.swift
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

import AppKit
import SwiftUI

/// Sends scroll-wheel and trackpad scrolling over the view it backs to
/// `onScroll`, as a horizontal distance in points.
///
/// AppKit, because SwiftUI on macOS has no scroll-wheel event outside a
/// `ScrollView`. It watches events with a local monitor instead of sitting on
/// top of the chart, so the chart keeps its own hover and drag handling.
struct ScrollWheelCatcher: NSViewRepresentable {
    /// When false, scroll events pass through untouched.
    var isEnabled: Bool
    /// Scroll distance in points (positive moves the content right) and the
    /// width of the catching view.
    var onScroll: (_ deltaPoints: CGFloat, _ width: CGFloat) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.isEnabled = isEnabled
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.isEnabled = isEnabled
        view.onScroll = onScroll
    }

    static func dismantleNSView(_ view: CatcherView, coordinator: ()) {
        view.removeMonitor()
    }

    final class CatcherView: NSView {
        var isEnabled = false
        var onScroll: ((CGFloat, CGFloat) -> Void)?
        private var monitor: Any?

        /// Points per notch for a classic mouse wheel, which reports lines.
        private static let pointsPerLine: CGFloat = 12

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// Returns nil when the event was used, so nothing else scrolls with it.
        private func handle(_ event: NSEvent) -> NSEvent? {
            guard isEnabled, let window, event.window === window,
                  window.attachedSheet == nil, !isHiddenOrHasHiddenAncestor
            else { return event }
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.contains(point), bounds.width > 0 else { return event }

            // The chart only moves sideways, so a vertical wheel pans it too:
            // whichever direction dominates is the one that counts.
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            var delta = abs(dx) >= abs(dy) ? dx : dy
            if !event.hasPreciseScrollingDeltas { delta *= Self.pointsPerLine }
            if delta != 0 { onScroll?(delta, bounds.width) }
            return nil
        }
    }
}

/// A thin bar under a zoomed chart showing which part of the session is
/// visible. Drag it to pan; click elsewhere on the bar to jump there.
struct ZoomScrubber: View {
    let visibleDomain: ClosedRange<Double>
    let fullDomain: ClosedRange<Double>
    /// Called with the new start of the visible range, in session seconds.
    let onPan: (_ newStart: Double) -> Void
    /// Describes the visible range for VoiceOver.
    let valueDescription: String

    /// Where the visible range started when the current drag began.
    @State private var dragOrigin: Double?

    private static let height: CGFloat = 12
    private static let minimumThumbWidth: CGFloat = 28

    private var fullLength: Double { fullDomain.upperBound - fullDomain.lowerBound }
    private var visibleLength: Double { visibleDomain.upperBound - visibleDomain.lowerBound }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let thumbWidth = max(Self.minimumThumbWidth, width * fraction(visibleLength))
            // The thumb travels over what is left of the track, so it reaches
            // both ends even when the minimum width has made it wider than scale.
            let travel = max(width - thumbWidth, 0)
            let scrollable = max(fullLength - visibleLength, 0)
            let progress = scrollable > 0
                ? (visibleDomain.lowerBound - fullDomain.lowerBound) / scrollable : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(dragOrigin == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                    .frame(width: thumbWidth)
                    .offset(x: travel * min(max(progress, 0), 1))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard travel > 0, scrollable > 0 else { return }
                        let secondsPerPoint = scrollable / travel
                        if dragOrigin == nil {
                            let thumbStart = travel * min(max(progress, 0), 1)
                            let onThumb = (thumbStart...(thumbStart + thumbWidth))
                                .contains(value.startLocation.x)
                            // A press off the thumb centers the thumb there first.
                            dragOrigin = onThumb
                                ? visibleDomain.lowerBound
                                : fullDomain.lowerBound
                                    + (value.startLocation.x - thumbWidth / 2) * secondsPerPoint
                        }
                        guard let origin = dragOrigin else { return }
                        onPan(origin + value.translation.width * secondsPerPoint)
                    }
                    .onEnded { _ in dragOrigin = nil }
            )
        }
        .frame(height: Self.height)
        .accessibilityElement()
        .accessibilityLabel("Visible range")
        .accessibilityValue(valueDescription)
        .accessibilityAdjustableAction { direction in
            let step = visibleLength / 2
            switch direction {
            case .increment: onPan(visibleDomain.lowerBound + step)
            case .decrement: onPan(visibleDomain.lowerBound - step)
            @unknown default: break
            }
        }
        .help("Drag to move along the session. Scrolling over the chart does the same.")
    }

    private func fraction(_ seconds: Double) -> CGFloat {
        guard fullLength > 0 else { return 1 }
        return CGFloat(min(max(seconds / fullLength, 0), 1))
    }
}
