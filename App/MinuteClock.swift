import Foundation
import Observation
import SwiftUI

/// A tick once a minute, only while an age shows, that redraws the ages in Stow's windows.
@MainActor @Observable
final class MinuteClock {
    /// The clock every profile's windows share.
    static let shared = MinuteClock()
    /// When the last tick came.
    private(set) var now = Date.now
    /// How many ages show now.
    @ObservationIgnored private(set) var viewers = 0
    @ObservationIgnored private var ticks: Task<Void, Never>?
    @ObservationIgnored private let interval: Duration

    init(interval: Duration = .seconds(60)) { self.interval = interval }

    func addViewer() {
        viewers += 1
        guard ticks == nil else { return }
        now = .now
        ticks = Task { [weak self, interval = self.interval] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                now = .now
            }
        }
    }

    func removeViewer() {
        viewers = max(viewers - 1, 0)
        guard viewers == 0 else { return }
        ticks?.cancel()
        ticks = nil
    }

    /// One age among the clock's viewers, counted at most once however often SwiftUI says it appears or disappears.
    @MainActor final class Viewer {
        private let clock: MinuteClock
        private var counted = false

        init(clock: MinuteClock) { self.clock = clock }

        func appear() {
            guard !counted else { return }
            counted = true
            clock.addViewer()
        }

        func disappear() {
            guard counted else { return }
            counted = false
            clock.removeViewer()
        }
    }
}

/// Ages that move on with `clock`, in place of a timer for each view. Only this view redraws on a tick.
struct MinuteAge<Content: View>: View {
    let clock: MinuteClock
    @ViewBuilder var content: (Date) -> Content
    @State private var viewer: MinuteClock.Viewer?

    var body: some View {
        // Redraws on each tick and shows the current time.
        let _ = clock.now
        content(.now)
            .onAppear {
                let viewer = viewer ?? MinuteClock.Viewer(clock: clock)
                self.viewer = viewer
                viewer.appear()
            }
            .onDisappear { viewer?.disappear() }
    }
}
