@testable import OatcakeCore
import Testing

/// Which recording a notification that's pressed was about.
@Suite struct RecordingNotificationTests {
    @Test func eachFindsItsOwnRecording() {
        let all: [RecordingNotification] = [.started, .pausedBySleep, .readyToCheck]
        let recording = "2026-11-14T10-00-00-000Z"
        for sent in all {
            for asked in all {
                #expect(asked.recording(in: sent.id(recording)) == (asked == sent ? recording : nil))
            }
            // Oatcake's other notifications, which are about no recording or don't say which.
            for other in ["call-ended", "", recording] { #expect(sent.recording(in: other) == nil) }
        }
        // As they've always been: one from the version before is still in Notification Centre after an update.
        #expect(all.map { $0.id("1") } == ["recording-1", "slept-1", "review-1"])
    }
}
