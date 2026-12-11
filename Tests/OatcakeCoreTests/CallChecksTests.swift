import Foundation
@testable import OatcakeCore
import Testing

/// The looks Oatcake takes every couple of seconds while a call is live (RecorderCheck, CallCheck),
/// on a made-up clock.
@Suite struct CallChecksTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    // MARK: - The recorder

    /// The recorder as a look at its folder finds it: not running, still starting, unless it says otherwise.
    func recorder(running: Bool = false, _ state: RecorderStatus.State = .starting, error: String? = nil,
                  finished: Bool = false, audio: Bool = false) -> RecorderCheck.Seen {
        RecorderCheck.Seen(running: running, status: RecorderStatus(state: state, error: error), finished: finished, hasAudio: audio)
    }

    static let states: [RecorderStatus.State] = [.starting, .recording, .stopped, .error]

    /// A recorder that's running is left alone, whatever its status says. One that has gone, having
    /// written meta.json, stopped by itself; one that went without, leaving audio, stopped part-way.
    /// Either way in its own words if its status gives any, and straight away: the quarter of a
    /// minute a recorder has to start is only for one that has recorded nothing.
    @Test func recorderThatStops() {
        func look(_ seen: RecorderCheck.Seen, launched: Date? = nil) -> RecorderCheck.Step? {
            RecorderCheck.look(failure: .none, launchedAt: launched ?? start, seen: seen, at: start)
        }
        for state in Self.states {
            #expect(look(recorder(running: true, state, error: "The disk is full.", finished: true, audio: true), launched: at(-3600)) == nil)
        }
        let full = "Recording stopped because the disk is almost full."
        #expect(look(recorder(.error, error: full, finished: true, audio: true)) == .stoppedByItself(reason: full))
        #expect(look(recorder(.stopped, finished: true, audio: true)) == .stoppedByItself(reason: nil))
        // Finished counts whether or not anything was recorded, and whatever the status left says.
        #expect(look(recorder(.starting, finished: true)) == .stoppedByItself(reason: nil))
        #expect(look(recorder(.recording, finished: true)) == .stoppedByItself(reason: nil))
        // Gone without finishing: stopped part-way, whatever its status says, in the words it left.
        for state in Self.states {
            #expect(look(recorder(state, error: full, audio: true)) == .stoppedPartWay(reason: full))
        }
        #expect(look(recorder(.recording, audio: true)) == .stoppedPartWay(reason: nil))
    }

    /// Nothing recorded, and no recorder: one still starting has a quarter of a minute from when
    /// Oatcake began launching it, however long `open` takes over that (a launch that hangs ends as a
    /// recorder that never answers does, and one that gets there late is recording after all:
    /// recorderThatTurnsUpLate). A status that has moved on means it isn't going to start, straight
    /// away: in the recorder's words when it failed and said why. A status left saying it's
    /// recording, by a recorder that has gone without recording anything, counts as moved on.
    @Test func recorderThatDoesNotStart() {
        func look(_ seen: RecorderCheck.Seen, launched: Double = 0, at now: Double) -> RecorderCheck.Step? {
            RecorderCheck.look(failure: .none, launchedAt: at(launched), seen: seen, at: at(now))
        }
        #expect(look(recorder(.starting), at: 2) == nil)
        #expect(look(recorder(.starting), at: 15) == nil)
        #expect(look(recorder(.starting), at: 15.001) == .didNotStart(reason: nil, final: false))
        #expect(look(recorder(.starting), at: 3600) == .didNotStart(reason: nil, final: false))
        #expect(look(recorder(.starting), launched: 3590, at: 3600) == nil)
        let denied = "Oatcake isn’t allowed to use the microphone."
        #expect(look(recorder(.error, error: denied), at: 0) == .didNotStart(reason: denied, final: true))
        #expect(look(recorder(.error), at: 0) == .didNotStart(reason: nil, final: true))
        #expect(look(recorder(.stopped, error: denied), at: 0) == .didNotStart(reason: nil, final: true))
        #expect(look(recorder(.recording), at: 0) == .didNotStart(reason: nil, final: true))
    }

    /// A call taken for one whose recorder didn't start only because nothing had been heard from it:
    /// a recorder that turns up is recording after all, whatever its status says; one still not there
    /// that says why it failed has had the last word. After that, or after a recorder that said so
    /// itself, nothing changes it, a recorder turning up included.
    @Test func recorderThatTurnsUpLate() {
        func look(_ failure: RecorderCheck.Failure, _ seen: RecorderCheck.Seen) -> RecorderCheck.Step? {
            RecorderCheck.look(failure: failure, launchedAt: at(0), seen: seen, at: at(60))
        }
        for state in Self.states {
            #expect(look(.unheard, recorder(running: true, state, error: "No microphone.")) == .startedAfterAll)
        }
        #expect(look(.unheard, recorder(.error, error: "No microphone.")) == .failedAfterAll(reason: "No microphone."))
        #expect(look(.unheard, recorder(.error)) == .failedAfterAll(reason: nil))
        for state in [RecorderStatus.State.starting, .recording, .stopped] {
            #expect(look(.unheard, recorder(state, error: "No microphone.")) == nil)
        }
        for state in Self.states {
            #expect(look(.final, recorder(running: true, state, finished: true, audio: true)) == nil)
            #expect(look(.final, recorder(state, error: "No microphone.", finished: true, audio: true)) == nil)
        }
    }

    /// While a call is taken for one whose recorder didn't start (nothing heard from it), a recorder
    /// that turns up late, records and goes again between two looks is noticed by what it left: a
    /// meta.json, it stopped by itself; audio without one, it stopped part-way; either way in its
    /// own words if its status gives any, and what it recorded is processed rather than thrown away
    /// with the call's folder when it's closed. Only one that left nothing and says it failed has
    /// had the last word.
    @Test func lateRecorderThatComesAndGoesIsNoticed() {
        func look(_ seen: RecorderCheck.Seen) -> RecorderCheck.Step? {
            RecorderCheck.look(failure: .unheard, launchedAt: at(0), seen: seen, at: at(60))
        }
        let full = "The disk is full."
        #expect(look(recorder(.recording, audio: true)) == .stoppedPartWay(reason: nil))
        #expect(look(recorder(.error, error: full, audio: true)) == .stoppedPartWay(reason: full))
        #expect(look(recorder(.stopped, finished: true, audio: true)) == .stoppedByItself(reason: nil))
        #expect(look(recorder(.error, error: full, finished: true, audio: true)) == .stoppedByItself(reason: full))
        #expect(look(recorder(.stopped, finished: true)) == .stoppedByItself(reason: nil))
        #expect(look(recorder(.error, error: full)) == .failedAfterAll(reason: full))
    }

    /// What a look at the recording's folder reads: no status.json yet, or one caught mid-write, is
    /// starting; a status left by a recorder that has gone says what it said last; a recorder.pid that
    /// names a process other than the recorder (a crashed recorder's, given out again) isn't a
    /// running recorder; an empty track isn't audio.
    @Test func lookInTheRecordingsFolder() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("oatcake-recorder-check-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        func file(_ name: String) -> URL { dir.appendingPathComponent(name) }
        let rec = Recording(id: "2026-11-05-1400", dir: dir, title: "Weekly sync", folder: "", startedAt: start, state: .recording)
        func look() -> RecorderCheck.Step? { RecorderCheck.look(failure: .none, launchedAt: start, seen: RecorderCheck.Seen(rec), at: start) }

        #expect(RecorderCheck.Seen(rec) == recorder())
        try writeAtomic(file(RecorderFile.status), "{\"state\":\"recor")
        #expect(RecorderCheck.Seen(rec) == recorder())
        try writeAtomic(file(RecorderFile.status), encodeJSON(RecorderStatus(state: .recording, elapsed: 12)))
        try writeAtomic(file(RecorderFile.pid), String(getpid()))
        try writeAtomic(file(RecorderFile.micTrack), "")
        #expect(RecorderCheck.Seen(rec) == RecorderCheck.Seen(running: false, status: RecorderStatus(state: .recording, elapsed: 12), finished: false, hasAudio: false))
        #expect(look() == .didNotStart(reason: nil, final: true))
        try writeAtomic(file(RecorderFile.systemTrack), Data([0, 0]))
        #expect(RecorderCheck.Seen(rec).hasAudio)
        #expect(look() == .stoppedPartWay(reason: nil))
        try writeAtomic(file(RecorderFile.meta), "{}")
        #expect(RecorderCheck.Seen(rec).finished)
        #expect(look() == .stoppedByItself(reason: nil))
    }

    // MARK: - The call

    /// A look as a recorded call usually finds things: recording, the recorder going, not paused,
    /// no call audio, Stop recording when the call ends on, and no calling app unless one is named.
    func call(_ apps: [String] = [], recording: Bool = true, recorder: RecorderStatus.State = .recording, failed: Bool = false,
              paused: Bool = false, quiet: Bool = true, autoStop: Bool = true, keeps: Bool = false) -> CallCheck.Seen {
        CallCheck.Seen(apps: apps, recording: recording, recorder: recorder, recorderFailed: failed, paused: paused,
                       callAudioQuiet: quiet, autoStop: autoStop, keepsRecording: keeps)
    }

    /// A look every two seconds from `from` to `to`, as Oatcake's timer takes them: what each look
    /// that did anything did, by its second. Taking back "On a call?" is left out: it's said at every
    /// look once no calling app has had the microphone for a quarter of a minute
    /// (offerGoesOnceTheCallIsOver), and the app only acts on it while the offer is up.
    func looks(_ check: inout CallCheck, _ seen: CallCheck.Seen, _ from: Double, _ to: Double) -> [Double: [CallCheck.Effect]] {
        var did: [Double: [CallCheck.Effect]] = [:]
        for second in stride(from: from, through: to, by: 2) {
            let effects = check.look(seen, at: at(second)).filter { $0 != .withdrawOffer }
            if !effects.isEmpty { did[second] = effects }
        }
        return did
    }

    /// A recorded call that ends: once the calling app has let go and the call audio has been quiet
    /// for a quarter of a minute, the warning; half a minute after the warning, the recording stops,
    /// at the first look from then. With a look every two seconds and the first quiet look at 100,
    /// that's the warning at 116 and the stop at 146.
    @Test func recordedCallThatEndsStops() {
        var check = CallCheck()
        #expect(looks(&check, call(["Zoom"]), 0, 98).isEmpty)
        #expect(check.callSeen && check.overSince == nil && check.stoppingAt == nil)
        #expect(looks(&check, call(), 100, 114).isEmpty)
        #expect(check.overSince == at(100) && check.stoppingAt == nil)
        #expect(looks(&check, call(), 116, 144) == [116: [.warnOfStop]])
        #expect(check.overSince == at(100) && check.stoppingAt == at(146))
        #expect(looks(&check, call(), 146, 146) == [146: [.withdrawStopWarning, .stop]])
        #expect(check.overSince == nil && check.stoppingAt == nil)
    }

    /// Exactly at each line: the warning at a quarter of a minute of the call seeming over, not
    /// before; the stop at the time the warning gave, not before.
    @Test func stopIsExactlyOnTime() {
        var check = CallCheck(callSeen: true)
        func look(_ second: Double) -> [CallCheck.Effect] { check.look(call(), at: at(second)).filter { $0 != .withdrawOffer } }
        #expect(look(0).isEmpty && check.overSince == at(0))
        #expect(look(14.999).isEmpty && check.stoppingAt == nil)
        #expect(look(15) == [.warnOfStop] && check.stoppingAt == at(45))
        #expect(look(44.999).isEmpty)
        #expect(look(45) == [.withdrawStopWarning, .stop])
    }

    /// Each thing that keeps a recording going after the calling app has let go, on its own: a
    /// warning that was showing is taken back and the quarter of a minute starts again, and for as
    /// long as it lasts there's no warning at all.
    @Test func whatKeepsARecordingGoing() {
        let keeps: [(String, CallCheck.Seen)] = [
            ("nothing is being recorded", call(recording: false)),
            ("Stop recording when the call ends is off", call(autoStop: false)),
            ("Keep recording was chosen", call(keeps: true)),
            ("the recorder didn't start", call(failed: true)),
            ("the recorder is still starting", call(recorder: .starting)),
            ("the recorder has stopped", call(recorder: .stopped)),
            ("the recorder has failed", call(recorder: .error)),
            ("the recording is paused", call(paused: true)),
            ("there's call audio: music still playing, say", call(quiet: false)),
        ]
        for (why, seen) in keeps {
            var check = CallCheck(callSeen: true, overSince: at(0), stoppingAt: at(45))
            #expect(looks(&check, seen, 20, 20) == [20: [.withdrawStopWarning]], "\(why)")
            #expect(check.overSince == nil && check.stoppingAt == nil, "\(why)")
            check = CallCheck(callSeen: true)
            #expect(looks(&check, seen, 0, 600).isEmpty, "\(why)")
            #expect(check.overSince == nil, "\(why)")
        }
        // A recording that has never had a calling app on the microphone (Record a call, dictating
        // notes on your own) doesn't stop by itself either.
        var check = CallCheck(callSeen: false, overSince: at(0), stoppingAt: at(45))
        #expect(looks(&check, call(), 20, 20) == [20: [.withdrawStopWarning]])
        #expect(looks(&check, call(), 22, 3600).isEmpty && !check.callSeen)
    }

    /// A call that goes quiet and comes back. The calling app taking the microphone again, before the
    /// warning or during it, or call audio coming back with the app still gone, takes the warning
    /// back; the quarter of a minute starts again from the next look that finds the call over.
    @Test func callThatComesBack() {
        var check = CallCheck()
        #expect(looks(&check, call(["Google Chrome"]), 0, 20).isEmpty)
        // Quiet for ten seconds, then back: nothing said, and it starts again.
        #expect(looks(&check, call(), 22, 32).isEmpty)
        #expect(looks(&check, call(["Google Chrome"]), 34, 40).isEmpty && check.overSince == nil)
        #expect(looks(&check, call(), 42, 70) == [58: [.warnOfStop]])
        // Back during the warning.
        #expect(looks(&check, call(["Google Chrome"]), 72, 72) == [72: [.withdrawStopWarning]])
        #expect(check.overSince == nil && check.stoppingAt == nil)
        #expect(looks(&check, call(), 74, 94) == [90: [.warnOfStop]])
        // Someone talking again, with the app still gone.
        #expect(looks(&check, call(quiet: false), 96, 96) == [96: [.withdrawStopWarning]])
        #expect(looks(&check, call(), 98, 150) == [114: [.warnOfStop], 144: [.withdrawStopWarning, .stop]])
    }

    /// A pause in between: a paused recording isn't stopped for being quiet, however long that lasts;
    /// a warning showing when it's paused is taken back; and the quarter of a minute starts again
    /// from the first look after Resume. A call made while paused isn't one the recording has had.
    @Test func pauseInBetween() {
        var check = CallCheck()
        #expect(looks(&check, call(["Zoom"]), 0, 20).isEmpty)
        #expect(looks(&check, call(), 22, 40) == [38: [.warnOfStop]])
        #expect(looks(&check, call(paused: true), 42, 42) == [42: [.withdrawStopWarning]])
        #expect(looks(&check, call(paused: true), 44, 3600).isEmpty && check.overSince == nil)
        #expect(looks(&check, call(), 3602, 3650) == [3618: [.warnOfStop], 3648: [.withdrawStopWarning, .stop]])

        check = CallCheck()
        #expect(looks(&check, call(["Zoom"], paused: true), 0, 60).isEmpty && !check.callSeen)
        #expect(looks(&check, call(), 62, 600).isEmpty)
        // The call carries on after Resume: now the recording has had it.
        #expect(looks(&check, call(["Zoom"]), 602, 602).isEmpty && check.callSeen)
    }

    /// A call you're only muted on, with the calling app holding the microphone however quiet it is,
    /// keeps the recording going for as long as it lasts.
    @Test func mutedCallKeepsRecording() {
        var check = CallCheck()
        #expect(looks(&check, call(["Microsoft Teams"]), 0, 3600).isEmpty)
        #expect(check.callSeen && check.overSince == nil && check.stoppingAt == nil)
    }

    /// A call noticed while nothing is being recorded is answered once its calling app has had the
    /// microphone for a few seconds (NoticedCall), for the first app found. Counted down to, it's
    /// recorded at the first look once the countdown is up, its notification going first; the app
    /// letting go first, or a recording started another way, calls the countdown off.
    @Test func noticedCallIsAnsweredAndRecorded() {
        var check = CallCheck()
        #expect(looks(&check, call(["Slack", "Google Chrome"], recording: false), 0, 4) == [4: [.answer(app: "Slack")]])
        check.noticed.countDown(at: at(4))
        #expect(looks(&check, call(["Google Chrome"], recording: false), 6, 14) == [14: [.withdrawCountdown, .record(app: "Google Chrome")]])
        // The app lets go during the countdown.
        check = CallCheck()
        _ = looks(&check, call(["Slack"], recording: false), 0, 4)
        check.noticed.countDown(at: at(4))
        #expect(looks(&check, call(recording: false), 6, 6) == [6: [.withdrawCountdown]])
        // A recording started some other way during the countdown: it's a recording of this call.
        check = CallCheck()
        _ = looks(&check, call(["Slack"], recording: false), 0, 4)
        check.noticed.countDown(at: at(4))
        #expect(looks(&check, call(["Slack"]), 6, 600) == [6: [.withdrawCountdown]] && check.callSeen)
    }

    /// A call whose recorder didn't start, still on its screen, isn't being recorded: it holds up
    /// nothing. A call noticed meanwhile is answered and, counted down to, recorded (the new recording
    /// takes its place), and the failed call isn't taken for a recording that has had the calling app.
    /// Its recorder turning up after all makes it a recording like any other: that calls a countdown off.
    @Test func callWhoseRecorderDidNotStartHoldsNothingUp() {
        var check = CallCheck()
        #expect(looks(&check, call(["Zoom"], failed: true), 0, 4) == [4: [.answer(app: "Zoom")]])
        check.noticed.countDown(at: at(4))
        #expect(looks(&check, call(["Zoom"], failed: true), 6, 14) == [14: [.withdrawCountdown, .record(app: "Zoom")]])
        // Not counted as a recording that has had the call, either.
        #expect(!check.callSeen)
        check = CallCheck()
        _ = looks(&check, call(["Zoom"], failed: true), 0, 4)
        check.noticed.countDown(at: at(4))
        #expect(looks(&check, call(["Zoom"]), 6, 600) == [6: [.withdrawCountdown]] && check.callSeen)
    }

    /// "On a call?" goes once no calling app has had the microphone for a quarter of a minute, and
    /// before one ever has: at every look from then on, before anything else that look does.
    @Test func offerGoesOnceTheCallIsOver() {
        var check = CallCheck()
        #expect(check.look(call(recording: false), at: at(0)) == [.withdrawOffer])
        for second in stride(from: 2.0, through: 10, by: 2) { _ = check.look(call(["FaceTime"], recording: false), at: at(second)) }
        #expect(stride(from: 12.0, through: 30, by: 2).map { check.look(call(recording: false), at: at($0)) }
                == [[], [], [], [], [], [], [], [.withdrawOffer], [.withdrawOffer], [.withdrawOffer]])
        // Everything one look can do with no calling app, in order: the countdown called off (the
        // app let go), the offer taken back (a quarter of a minute since), and a stop that was due.
        // Made up: a countdown isn't under way while a call is being recorded.
        check = CallCheck()
        _ = check.look(call(["FaceTime"], recording: false), at: at(0))
        #expect(check.look(call(["FaceTime"], recording: false), at: at(4)) == [.answer(app: "FaceTime")])
        check.noticed.countDown(at: at(4))
        check.callSeen = true
        check.overSince = at(0)
        check.stoppingAt = at(30)
        #expect(check.look(call(), at: at(30)) == [.withdrawCountdown, .withdrawOffer, .withdrawStopWarning, .stop])
    }
}
