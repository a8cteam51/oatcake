import Foundation
@testable import OatcakeCore
import Testing

/// When the call's screen draws its notices again. SwiftUI hands a timeline's first date to the view at
/// once, whether or not it has come, and never draws its last (both seen in a stand-alone probe on
/// macOS 27.3), so the first has to be now, and a date that never comes has to follow the last change.
@Suite struct CallNoticeTimesTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// The dates as seconds from now, up to `count` of them; nil for the one that never comes.
    private func times(_ count: Int = 10, startedAt: Double? = nil, stoppingAt: Double? = nil, quietSince: [Double] = []) -> [Double?] {
        callNoticeTimes(from: now, startedAt: startedAt.map(now.addingTimeInterval), stoppingAt: stoppingAt.map(now.addingTimeInterval),
                        quietSince: quietSince.map(now.addingTimeInterval)).prefix(count)
            .map { $0 == .distantFuture ? nil : $0.timeIntervalSince(now) }
    }

    @Test func aQuietTrackWaitsItsHalfMinute() {
        // Quiet from just now: nothing to draw again for until the half minute, then each second it says.
        #expect(times(4, quietSince: [0]) == [0, 30, 31, 32])
        // Two seconds in, and 58: each second until the minute, then each minute.
        #expect(times(3, quietSince: [-2]) == [0, 28, 29])
        #expect(times(4, quietSince: [-58]) == [0, 1, 2, 62])
        // Both tracks: whichever is sooner.
        #expect(times(4, quietSince: [-10, -1]) == [0, 20, 21, 22])
    }

    @Test func theMicrophonePromptWaitsSixSeconds() {
        #expect(times(startedAt: 0) == [0, 6, nil])
        #expect(times(startedAt: -2) == [0, 4, nil])
        // Past it, the notice is there already and says nothing about time.
        #expect(times(startedAt: -6) == [0, nil])
    }

    @Test func theCountdownToStoppingGoesDownASecondAtATime() {
        // "4 seconds" now, then 3, 2 and 1, which stays until the recording has stopped.
        #expect(times(stoppingAt: 3.5) == [0, 0.5, 1.5, 2.5, nil])
        #expect(times(stoppingAt: 3) == [0, 1, 2, nil])
        #expect(times(stoppingAt: 0.5) == [0, nil])
        #expect(times(stoppingAt: -1) == [0, nil])
    }

    @Test func nothingThatCountsTimeIsDrawnOnce() {
        #expect(times() == [0, nil])
    }
}
