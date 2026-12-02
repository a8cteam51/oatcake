import Foundation
@testable import OatcakeCore
import Testing

@Suite struct MicFilterTests {
    @Test func readsMuteLabels() {
        // A button offers what it would do: "Unmute" means you're muted.
        #expect(MuteLabels.state("Unmute audio") == .muted)
        #expect(MuteLabels.state("Mute audio") == .unmuted)
        #expect(MuteLabels.state("Turn on microphone (⌘ + d)") == .muted)
        #expect(MuteLabels.state("Turn off microphone (⌘ + d)") == .unmuted)
        #expect(MuteLabels.state("Unmute mic") == .muted)
        // Bare Mute and Unmute only as the toolbar's, with its shortcut: a participant's row says nothing.
        #expect(MuteLabels.state("Unmute (⌘+Shift+M)") == .muted)
        #expect(MuteLabels.state("Mute (Ctrl+Shift+M)") == .unmuted)
        #expect(MuteLabels.state("Unmute") == nil)
        #expect(MuteLabels.state("Mute") == nil)
        #expect(MuteLabels.state("Mute video") == nil)
        #expect(MuteLabels.state("Mute all") == nil)
        #expect(MuteLabels.state("Mute site") == nil)
    }

    @Test func combinesApps() {
        #expect(MuteLabels.combined([]) == nil)
        #expect(MuteLabels.combined([nil, nil]) == nil)
        #expect(MuteLabels.combined([nil, .muted]) == .muted)
        // Open anywhere is open.
        #expect(MuteLabels.combined([.muted, .unmuted]) == .unmuted)
    }

    @Test func tracksMutedStretches() {
        var tracker = MuteTracker()
        #expect(tracker.observe(.unmuted, at: 1) == .none)
        #expect(tracker.observe(.muted, at: 2) == .opened)
        #expect(tracker.observe(.muted, at: 2.5) == .extended)
        #expect(tracker.observe(.muted, at: 3) == .extended)
        // Ends at the last look that saw you muted, not the one that saw you unmuted.
        #expect(tracker.observe(.unmuted, at: 3.5) == .closed)
        #expect(tracker.spans == [MutedSpan(start: 2, end: 3)])
        // A look that can't tell ends a stretch too, and a pause does.
        _ = tracker.observe(.muted, at: 10)
        #expect(tracker.observe(nil, at: 10.5) == .closed)
        _ = tracker.observe(.muted, at: 20)
        #expect(tracker.stop() == .closed)
        #expect(tracker.stop() == .none)
        #expect(tracker.spans.count == 3)
    }

    @Test func keepsMutedStretchesInTheRecording() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(MuteLog.load(dir).isEmpty)
        try MuteLog.save([MutedSpan(start: 1, end: 5)], in: dir)
        #expect(MuteLog.load(dir) == [MutedSpan(start: 1, end: 5)])
    }

    @Test func leavesOutWhatWasSaidWhileMuted() {
        let spans = [MutedSpan(start: 10, end: 20)]
        #expect(saidWhileMuted(12, 15, spans))
        // Mostly said after unmuting: kept.
        #expect(!saidWhileMuted(18, 25, spans))
        #expect(saidWhileMuted(8, 18, spans))
        #expect(!saidWhileMuted(30, 32, spans))
        #expect(!saidWhileMuted(12, 15, []))
    }

    @Test func keepsOnlyMyVoice() {
        let mine: [Float] = [1, 0, 0]
        let theirs: [Float] = [0, 1, 0]
        let turns = [Turn(start: 0, end: 20, speaker: "S1"), Turn(start: 20, end: 24, speaker: "S2"), Turn(start: 24, end: 40, speaker: "S1")]
        let lines = [
            Line(speaker: me, start: 1, end: 10, text: "Here's where the release is."),
            Line(speaker: me, start: 20.5, end: 23.5, text: "Are you coming to lunch?"),
            Line(speaker: me, start: 25, end: 35, text: "So the next step is the beta."),
        ]
        let (kept, others) = myVoiceLines(lines, turns: turns, prints: ["S1": mine, "S2": theirs])
        #expect(kept.map(\.text) == ["Here's where the release is.", "So the next step is the beta."])
        #expect(others == 1)

        // A second voice that sounds like yours (a different mic, a raised voice) isn't left out.
        let close: [Float] = normalise([1, 0.3, 0])
        #expect(myVoiceLines(lines, turns: turns, prints: ["S1": mine, "S2": close]).others == 0)
        // Nor one with no fingerprint, nor any line when the microphone's voices weren't told apart.
        #expect(myVoiceLines(lines, turns: turns, prints: ["S1": mine]).others == 0)
        #expect(myVoiceLines(lines, turns: [], prints: [:]).kept == lines)
        // A line shared between voices (3 s of each here) stays.
        let shared = [Line(speaker: me, start: 17, end: 23, text: "Yes, and lunch?")]
        #expect(myVoiceLines(lines + shared, turns: turns, prints: ["S1": mine, "S2": theirs]).others == 1)
    }

    @Test func oldAnalysesStillOpen() throws {
        let json = #"{"title":"Call","startedAt":"x","endedAt":"y","lines":[],"speakers":[],"echoLinesRemoved":0,"warnings":[]}"#
        let analysis = try JSONDecoder().decode(Analysis.self, from: Data(json.utf8))
        #expect(analysis.mutedLinesRemoved == nil && analysis.otherVoiceLinesRemoved == nil)
    }

    @Test func settingsDefaultOn() throws {
        let config = try JSONDecoder().decode(Config.self, from: Data("{}".utf8))
        #expect(config.skipMutedMic && config.onlyMyVoice)
        var off = config
        off.onlyMyVoice = false
        let again = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(off))
        #expect(!again.onlyMyVoice && again.skipMutedMic)
    }
}
