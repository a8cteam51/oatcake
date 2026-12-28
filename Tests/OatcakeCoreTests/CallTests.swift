import AVFoundation
import FluidAudio
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct CallTests {
    @Test func callingApps() {
        #expect(CallDetector.callingApp("com.google.Chrome.helper") == "Google Chrome")
        #expect(CallDetector.callingApp("us.zoom.xos") == "Zoom")
        #expect(CallDetector.callingApp("com.apple.WebKit.GPU") == "Safari")
        #expect(CallDetector.callingApp("com.apple.CoreSpeech") == nil)
        #expect(CallDetector.callingApp("local.oatcake.recorder") == nil)
        #expect(CallDetector.callingApp("com.google.Chromecast") == nil)
        // A later edition of an app, and its helpers.
        #expect(CallDetector.callingApp("com.microsoft.teams2") == "Microsoft Teams" && CallDetector.callingApp("com.microsoft.teams2.helper") == "Microsoft Teams")
    }

    /// A call is answered (offered, or counted down to) once a calling app has had the
    /// microphone for four seconds while nothing is being recorded, and only once: not again after a
    /// recording of it is stopped part-way, nor when the app lets go for a moment.
    @Test func noticedCallIsAnsweredOnce() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var call = NoticedCall()
        /// A look every two seconds from `from` to `to`, a calling app on the microphone or not: the
        /// seconds at which the call was to be answered.
        func looks(_ onMic: Bool, recording: Bool = false, _ from: Double, _ to: Double) -> [Double] {
            stride(from: from, through: to, by: 2).filter { call.look(onMic: onMic, recording: recording, at: start.addingTimeInterval($0)) == .answer }
        }
        // An app that takes the microphone for a moment isn't on a call, and taking it again a few
        // seconds later is counted from then. Then it's answered once, however long the call goes on.
        #expect(looks(true, 0, 2).isEmpty && looks(false, 4, 4).isEmpty)
        #expect(looks(true, 6, 600) == [10])
        // Recorded, then stopped part-way through the call: not answered again.
        #expect(looks(true, recording: true, 602, 700).isEmpty && looks(true, 702, 800).isEmpty)
        // Nor when the app lets go for less than a quarter of a minute (a change of microphone).
        #expect(looks(false, 802, 812).isEmpty && looks(true, 814, 900).isEmpty)
        // A quarter of a minute without one, and the next is a new call.
        #expect(looks(false, 902, 914).isEmpty && looks(true, 916, 930) == [920])
        // As it is after a quarter of a minute without a look.
        #expect(looks(true, 960, 970) == [964])
        // A recording that was going before the call (Record a call, then join) is its answer.
        call = NoticedCall()
        #expect(looks(true, recording: true, 0, 10).isEmpty && looks(true, 12, 60).isEmpty)
    }

    /// The call that was offered is over once no calling app has had the microphone for a quarter of
    /// a minute, as for answering the next call, and before one ever has: the offer to record it goes
    /// then, and a press on it that arrives later records nothing.
    @Test func noticedCallIsOver() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        var call = NoticedCall()
        // Oatcake has only just opened (a press from Notification Centre can open it): no call yet.
        #expect(call.isOver(at: start))
        for second in stride(from: 0.0, through: 20, by: 2) { _ = call.look(onMic: true, recording: false, at: at(second)) }
        #expect(!call.isOver(at: at(21)))
        // A moment without the calling app (a change of microphone, a call's page taking it again as you join) isn't the end.
        for second in stride(from: 22.0, through: 32, by: 2) { _ = call.look(onMic: false, recording: false, at: at(second)) }
        #expect(!call.isOver(at: at(32)))
        #expect(call.isOver(at: at(35)))
        // Nor is a quarter of a minute without a look any different: Oatcake doesn't look while When a call starts is off.
        _ = call.look(onMic: true, recording: false, at: at(40))
        #expect(!call.isOver(at: at(54)) && call.isOver(at: at(3600)))
    }

    /// Record unless I say no: once the countdown is up, the call is recorded at the first look from
    /// then that still finds the calling app on the microphone, never sooner. The app letting go, a
    /// recording started some other way, or Don't record calls it off; only after the first is the
    /// call answered again.
    @Test func countdownToRecording() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        var call = NoticedCall()
        /// A look every two seconds from `from` to `to`: what each one said, by its second.
        func looks(_ onMic: Bool, recording: Bool = false, _ from: Double, _ to: Double) -> [Double: NoticedCall.Step] {
            var said: [Double: NoticedCall.Step] = [:]
            for second in stride(from: from, through: to, by: 2) {
                if let step = call.look(onMic: onMic, recording: recording, at: at(second)) { said[second] = step }
            }
            return said
        }
        /// A new call, answered at four seconds, its countdown starting at `counted`.
        func countingDown(from counted: Double = 4) {
            call = NoticedCall()
            #expect(looks(true, 0, 4) == [4: .answer])
            call.countDown(at: at(counted))
            #expect(call.countingDown)
        }

        // Ten seconds on, at the first look from then, and only once.
        countingDown()
        #expect(looks(true, 6, 12).isEmpty && looks(true, 14, 14) == [14: .start] && !call.countingDown)
        #expect(looks(true, recording: true, 16, 100).isEmpty)
        countingDown(from: 5)
        #expect(looks(true, 6, 14).isEmpty && looks(true, 16, 16) == [16: .start])
        // The calling app lets go: called off, and answered again if it takes the microphone again.
        countingDown()
        #expect(looks(false, 6, 6) == [6: .cancel] && !call.countingDown)
        #expect(looks(true, 8, 20) == [12: .answer])
        // A recording started some other way (Record a call, a reminder): called off, and that's the answer.
        countingDown()
        #expect(looks(true, recording: true, 6, 6) == [6: .cancel] && looks(true, 8, 60).isEmpty)
        // Don't record: nothing starts, and the call isn't answered again, through a moment's gap too.
        countingDown()
        call.callOff()
        #expect(!call.countingDown && looks(true, 6, 600).isEmpty)
        #expect(looks(false, 602, 612).isEmpty && looks(true, 614, 700).isEmpty)
        // A quarter of a minute without one, and the next is a new call.
        #expect(looks(false, 702, 716).isEmpty && looks(true, 718, 730) == [722: .answer])
        // A countdown outlasted by a quarter of a minute without a look was for another call.
        countingDown()
        #expect(looks(true, 30, 30) == [30: .cancel] && looks(true, 32, 34) == [34: .answer])
    }

    /// Record unless I say no: never counted down to during a calendar event you've ignored, by itself
    /// or by its title, nor during one recorded already. Those are offered instead.
    @Test func callsRecordedUnlessYouSayNo() throws {
        func event(_ id: String, _ title: String, _ start: String, _ end: String, series: String? = nil) -> CalendarEvent {
            CalendarEvent(id: id, seriesId: series, title: title, start: "2026-11-18T\(start)Z", end: "2026-11-18T\(end)Z", allDay: false, attendees: [])
        }
        func at(_ time: String) -> Date { parseISO("2026-11-18T\(time)Z")! }
        let conference = event("conference", "Conference", "09:00:00", "17:00:00")
        let oneToOne = event("one-to-one@14", "1:1 with Jane Smith", "14:00:00", "14:30:00", series: "one-to-one")
        let focus = event("focus", "Focus time", "15:00:00", "16:00:00")
        let doctor = event("doctor", "Doctor (Oatcake ignore)", "16:00:00", "16:30:00")
        let events = [conference, oneToOne, focus, doctor]
        var config = with(Config.defaults()) { $0.callStart = .record }
        func answer(_ time: String, recorded: Set<String> = []) -> CallStart { config.answer(toCallAt: at(time), events: events, recorded: recorded) }

        // Any call is recorded: with no event, during one, and during one inside a longer one.
        #expect(answer("08:00:00") == .record && answer("10:00:00") == .record && answer("14:05:00") == .record)
        // An event left out by its title is offered, whether by the list or by "Oatcake ignore".
        #expect(answer("15:05:00") == .offer && answer("16:05:00") == .offer)
        // An occurrence or a series ignored from Upcoming is offered, though the day's block around it isn't ignored.
        config.ignoredCalendarEvents = [.occurrence(oneToOne)]
        #expect(answer("14:05:00") == .offer && answer("14:35:00") == .record)
        config.ignoredCalendarEvents = [try #require(IgnoredEvent.series(of: oneToOne))]
        #expect(answer("14:05:00") == .offer)
        // Joined a few minutes early, it's the event that's about to start, as for the event a recording is filed under.
        #expect(config.answer(toCallAt: at("13:55:00"), events: [oneToOne], recorded: []) == .offer)
        config.ignoredCalendarEvents = []
        // Recorded already: maybe the call you've just stopped, joined again.
        #expect(answer("14:05:00", recorded: ["one-to-one@14"]) == .offer && answer("14:05:00", recorded: ["conference"]) == .record)
        // The other choices are as they are, ignored event or not.
        for choice in [CallStart.off, .offer] {
            config.callStart = choice
            #expect(answer("08:00:00") == choice && answer("15:05:00") == choice)
        }
    }

    /// Just after Oatcake opens, a call is noticed while a calendar saved too long ago is still being
    /// fetched: what's saved may name an event that has moved. An offer waits for the fetch, for four
    /// seconds at most. A call to be recorded is counted down to at once, so it's recorded no later;
    /// but not from a saved calendar that says it's one to offer, which waits as an offer does.
    @Test func aNoticedCallWaitsForTheCalendar() {
        let start = parseISO("2026-11-18T14:05:00Z")!
        func event(_ title: String) -> CalendarEvent {
            CalendarEvent(id: title, title: title, start: "2026-11-18T14:00:00Z", end: "2026-11-18T14:30:00Z", allDay: false, attendees: [])
        }
        /// A call from the first second, looked at every two, whose calendar's fetch is in at `fetched`
        /// (nil: not until long after): when it was answered, how, and whether the event was known by then.
        func answered(_ choice: CallStart, saved: [CalendarEvent], fetchedAt fetched: Double?, fresh: [CalendarEvent] = []) -> (at: Double, CallStart, waiting: Bool)? {
            let config = with(Config.defaults()) { $0.callStart = choice }
            var call = NoticedCall()
            for second in stride(from: 0.0, through: 60, by: 2) {
                let now = start.addingTimeInterval(second), due = second < fetched ?? .infinity
                guard call.look(onMic: true, recording: false, at: now) == .answer else { continue }
                let waiting = call.waits(forCalendar: due, at: now)
                if let answer = config.answer(toCallAt: now, events: due ? saved : fresh, recorded: [], waiting: waiting) { return (second, answer, waiting) }
                call.answerLater()
            }
            return nil
        }
        let sync = event("Weekly sync"), focus = event("Focus time")

        // Offered: at four seconds when no calendar is due a fetch, or its fetch is in; as soon as it is
        // in after that; and at eight from what's saved, if it still isn't.
        #expect(answered(.offer, saved: [sync], fetchedAt: 0)! == (4, .offer, false))
        #expect(answered(.offer, saved: [sync], fetchedAt: 5)! == (6, .offer, false))
        #expect(answered(.offer, saved: [sync], fetchedAt: nil)! == (8, .offer, false))
        // Counted down to: at four seconds, fetched or not, though its event isn't known yet.
        #expect(answered(.record, saved: [sync], fetchedAt: 0, fresh: [sync])! == (4, .record, false))
        #expect(answered(.record, saved: [sync], fetchedAt: nil)! == (4, .record, true))
        #expect(answered(.record, saved: [], fetchedAt: nil)! == (4, .record, true))
        // An event left out, as saved: offered if the fetch says so too or doesn't come, counted down to if it has gone.
        #expect(answered(.record, saved: [focus], fetchedAt: 5, fresh: [focus])! == (6, .offer, false))
        #expect(answered(.record, saved: [focus], fetchedAt: nil)! == (8, .offer, false))
        #expect(answered(.record, saved: [focus], fetchedAt: 5, fresh: [])! == (6, .record, false))

        // The app letting go, or a recording started by hand, during the wait: there's nothing left to answer.
        var call = NoticedCall()
        for second in [0.0, 2, 4] { _ = call.look(onMic: true, recording: false, at: start.addingTimeInterval(second)) }
        call.answerLater()
        #expect(call.look(onMic: true, recording: true, at: start.addingTimeInterval(6)) == nil)
        #expect(call.look(onMic: true, recording: false, at: start.addingTimeInterval(8)) == nil)
        #expect(!NoticedCall().waits(forCalendar: true, at: start))
    }

    /// The silent-microphone notification: once a recording, and once more for each change of microphone.
    @Test func micSilenceIsSaidOnce() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var silence = MicSilence()
        /// One look at the microphone, `seconds` into the recording: whether the notification is due.
        func look(_ device: String?, quiet: Bool, _ seconds: Double) -> Bool {
            silence.look(device: device, quiet: quiet, at: start.addingTimeInterval(seconds))
        }
        func since() -> Double? { silence.since?.timeIntervalSince(start) }

        #expect(!look("headset", quiet: true, 0))
        #expect(!look("headset", quiet: true, 29))
        #expect(look("headset", quiet: true, 30))
        #expect(!look("headset", quiet: true, 31))
        #expect(since() == 0)
        // You speak, then listen for a long while: the live screen says so again, the notification doesn't.
        #expect(!look("headset", quiet: false, 40))
        #expect(since() == nil)
        #expect(!look("headset", quiet: true, 41))
        #expect(!look("headset", quiet: true, 120))
        #expect(since() == 41)
        // Another microphone gets its own half minute and its own notification, and so does going back.
        #expect(!look("built-in", quiet: true, 121))
        #expect(since() == 121)
        #expect(!look("built-in", quiet: true, 150))
        #expect(look("built-in", quiet: true, 151))
        #expect(!look("headset", quiet: true, 152))
        #expect(look("headset", quiet: true, 182))
        // No microphone at all isn't a silent one.
        #expect(!look(nil, quiet: true, 300))
        #expect(since() == nil)

        // A microphone that's never quiet for half a minute at a time says nothing.
        silence = MicSilence()
        for second in stride(from: 0.0, to: 600, by: 20) {
            let said = look("headset", quiet: second.truncatingRemainder(dividingBy: 40) != 0, second)
            #expect(!said)
        }
    }

    /// A paused recording hears nothing, which isn't silence: nothing is said about the microphone or
    /// the call audio while it's paused, and the half minute starts again at Resume.
    @Test func pausedIsNotSilent() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        var mic = MicSilence()
        var call = CallSilence()
        /// One look at both, `seconds` in: whether each notification is due.
        func look(quiet: Bool = true, paused: Bool = false, callOnMic: Bool = true, _ seconds: Double) -> (mic: Bool, call: Bool) {
            (mic.look(device: "headset", quiet: quiet, paused: paused, at: at(seconds)),
             call.look(quiet: quiet, paused: paused, callOnMic: callOnMic, at: at(seconds)))
        }
        // Quiet for twenty seconds, then paused for ten minutes, the recorder giving levels of nothing throughout.
        #expect(look(0) == (false, false) && look(20) == (false, false))
        for second in stride(from: 21.0, to: 620, by: 0.5) { #expect(look(paused: true, second) == (false, false)) }
        #expect(mic.since == nil && call.since == nil)
        // Resumed, and still quiet: not said on the strength of the pause, nor of the twenty seconds
        // before it, but half a minute after Resume.
        #expect(look(620) == (false, false) && mic.since == at(620) && call.since == at(620))
        #expect(look(649.5) == (false, false))
        #expect(look(650) == (true, true))
        #expect(look(651) == (false, false))

        // The microphone's notification comes once a recording, pause or no pause; the call audio's
        // once for each quiet spell, and a pause ends one.
        #expect(look(paused: true, 700) == (false, false))
        #expect(look(701) == (false, false) && look(731) == (false, true))
        // Sound ends a spell too. With no calling app on the microphone there's no call audio to miss.
        #expect(look(quiet: false, 740) == (false, false) && call.since == nil)
        #expect(look(callOnMic: false, 741) == (false, false) && look(callOnMic: false, 771) == (false, false))
        #expect(call.since == at(741) && look(772) == (false, true))
    }

    /// The live transcript reads a track only as far as the next place it was paused, so what was said
    /// before a pause and what was said after it are never one line.
    @Test func liveTranscriptStopsAtAPause() {
        let second = sampleRate
        #expect(nextPause(after: 0, in: []) == nil)
        #expect(nextPause(after: 0, in: [40, 89.7]) == 40 * second)
        // Up to the pause is done: the next read goes on to the one after it.
        #expect(nextPause(after: 40 * second, in: [40, 89.7]) == 1_435_200)
        #expect(nextPause(after: 39 * second + 1, in: [89.7, 40]) == 40 * second)
        #expect(nextPause(after: 1_435_200, in: [40, 89.7]) == nil)
        // A position that isn't a round number of seconds comes back as the sample it was.
        #expect(nextPause(after: 0, in: [Double(123_457) / Double(second)]) == 123_457)
    }

    /// The live transcript drops a microphone line that only repeats the call audio, and reads in time order.
    @Test func liveLines() {
        let lines = [
            LiveTranscriptLine(track: .mic, start: 12.4, end: 15, text: "I think that's fine, do you agree?"),
            LiveTranscriptLine(track: .system, start: 12, end: 15, text: "I think that's fine, do you agree?"),
            LiveTranscriptLine(track: .mic, start: 16, end: 17, text: "Yes, sounds good to me."),
            LiveTranscriptLine(track: .system, start: 2, end: 4, text: "Morning everyone."),
        ]
        #expect(liveShown(lines).map(\.text) == ["Morning everyone.", "I think that's fine, do you agree?", "Yes, sounds good to me."])
        // Each line on the call side gets a made-up name of its own: kept for that line, and never the one before it.
        let names = [4.1, 12.4, 25.0, 33.1, 48.0, 56.2].map { callPlaceholder(for: "a", lineAt: $0) }
        #expect(names.allSatisfy(callPlaceholders.contains))
        #expect(zip(names, names.dropFirst()).allSatisfy { $0 != $1 })
        #expect(callPlaceholder(for: "a", lineAt: 12.4) == names[1])
    }

    /// On a long call, each of your lines is held up only against the call lines around it: what's left
    /// out is what holding it up against the whole call leaves out.
    @Test func liveEchoesOnALongCall() {
        var seed: UInt64 = 42
        func random(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % n
        }
        let words = ["budget", "launch", "review", "design", "plan", "team", "sprint", "release", "client", "deck"]
        func sentence() -> String { (0..<(4 + random(10))).map { _ in words[random(words.count)] }.joined(separator: " ") }
        var lines: [LiveTranscriptLine] = []
        for i in 0..<600 {
            let start = Double(i) * 6 + Double(random(30)) / 10
            lines.append(LiveTranscriptLine(track: .system, start: start, end: start + 0.5 + Double(random(250)) / 10, text: sentence()))
        }
        let call = lines
        for i in 0..<400 {
            // Some of yours repeat a call line, up to 9 s away from it; the rest are your own.
            if i % 3 == 0 {
                let said = call[random(call.count)]
                let start = said.start + Double(random(180) - 90) / 10
                lines.append(LiveTranscriptLine(track: .mic, start: start, end: start + said.end - said.start, text: said.text))
            } else {
                let start = Double(random(36_000)) / 10
                lines.append(LiveTranscriptLine(track: .mic, start: start, end: start + 2, text: sentence()))
            }
        }
        let whole = call.map { Line(speaker: "A", start: $0.start, end: $0.end, text: $0.text) }
        let expected = lines.filter { $0.track == .system || !isEcho(Line(speaker: me, start: $0.start, end: $0.end, text: $0.text), whole) }
        let shown = liveShown(lines)
        #expect(shown.count < lines.count && shown.count > call.count)
        #expect(Set(shown.map(\.id)) == Set(expected.map(\.id)))
        #expect(zip(shown, shown.dropFirst()).allSatisfy { $0.start <= $1.start })
    }

    /// The live transcript is kept up to date a line at a time, and after every arrival it's what
    /// working it out afresh from every line so far gave, as the app did before (`liveTranscriptAfresh`,
    /// kept here): with the call side and yours interleaved or in any order, your echo of a call line
    /// arriving before the call line itself, lines starting at the same moment, a line arriving again
    /// with other words, and names given, changed and taken back.
    @Test(arguments: [1, 2, 3, 4] as [UInt64])
    func liveTranscriptLineByLine(seed: UInt64) {
        var seed = seed
        func random(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % n
        }
        let words = ["budget", "launch", "review", "design", "plan", "team", "sprint", "release", "client", "deck"]
        // From one word (no pair of words to compare, so never an echo) to a dozen.
        func sentence() -> String { (0..<(1 + random(12))).map { _ in words[random(words.count)] }.joined(separator: " ") }
        // Six minutes of a call, in whole tenths of a second so that some lines start together. No
        // longer: working the transcript out afresh after every arrival grows with the cube of the
        // lines, and at ten minutes it took the Test workflow's three cores for ten seconds, long
        // enough for a test that goes by the clock to fail beside it.
        var call: [LiveTranscriptLine] = []
        for _ in 0..<90 {
            let start = Double(random(3_600)) / 10
            call.append(LiveTranscriptLine(track: .system, start: start, end: start + Double(random(150)) / 10, text: sentence()))
        }
        var yours: [LiveTranscriptLine] = []
        for _ in 0..<60 {
            if random(3) == 0 {
                // A call line heard again on the microphone, up to 9 s from it, sometimes at the same moment.
                let said = call[random(call.count)]
                let start = random(4) == 0 ? said.start : max(0, said.start + Double(random(180) - 90) / 10)
                yours.append(LiveTranscriptLine(track: .mic, start: start, end: start + said.end - said.start, text: said.text))
            } else {
                let start = Double(random(3_600)) / 10
                yours.append(LiveTranscriptLine(track: .mic, start: start, end: start + Double(random(60)) / 10, text: sentence()))
            }
        }
        // Odd seeds: as the helper sends them, a stretch at a time, the call side's lines first, each
        // side in order. Even seeds: in any order at all.
        var order: [LiveTranscriptLine]
        if seed % 2 == 1 {
            order = stride(from: 0.0, to: 380, by: 20).flatMap { from in
                [call, yours].flatMap { side in side.filter { $0.start >= from && $0.start < from + 20 }.sorted { $0.start < $1.start } }
            }
        } else {
            order = call + yours
            for i in order.indices.reversed() { order.swapAt(i, random(i + 1)) }
        }

        enum Arrival {
            case line(LiveTranscriptLine)
            case name(String, String?)
        }
        var arrivals: [Arrival] = []
        var arrived: [LiveTranscriptLine] = []
        for line in order {
            arrivals.append(.line(line))
            arrived.append(line)
            if random(5) == 0 {
                arrivals.append(.name(arrived[random(arrived.count)].id, ["Jane Doe", "John Smith", nil][random(3)]))
            }
            if random(15) == 0 {
                // A line arriving again: the same side and start, other words.
                let again = arrived[random(arrived.count)]
                arrivals.append(.line(LiveTranscriptLine(track: again.track, start: again.start, end: again.end + 1, text: sentence())))
            }
        }
        arrivals.append(.name("system 9999.0", "Joe Bloggs"))

        // As the app kept them before: every line as it arrived, a name going on the first with its id.
        var lines: [LiveTranscriptLine] = []
        var live = LiveTranscript()
        var echoesTakenOut = 0
        for (n, arrival) in arrivals.enumerated() {
            let before = live.shown.count
            switch arrival {
            case .line(let line):
                lines.append(line)
                live.add(line)
                if line.track == .system && live.shown.count <= before { echoesTakenOut += 1 }
            case .name(let id, let name):
                if let i = lines.firstIndex(where: { $0.id == id }) { lines[i].speaker = name }
                live.name(id, name)
            }
            let afresh = liveTranscriptAfresh(lines)
            guard live.shown == afresh else {
                Issue.record("Differs after arrival \(n + 1) of \(arrivals.count): \(live.shown.count) lines shown, \(afresh.count) afresh")
                return
            }
        }
        #expect(live.shown.count < lines.count)
        // Some of your lines arrived before the call line they repeat, and went when it came.
        if seed % 2 == 0 { #expect(echoesTakenOut > 0) }
    }

    /// A line of the live transcript goes between the helper and the app without its id, which follows
    /// from its track and start.
    @Test func liveLineCoding() throws {
        let line = LiveTranscriptLine(track: .system, start: 12.4, end: 15, text: "Morning.", speaker: "Jane Doe", offset: 1.5)
        let json = try encodeJSON(LiveEvent(line: line))
        #expect(!json.contains("\"id\""))
        let back = try JSONDecoder().decode(LiveEvent.self, from: Data(json.utf8)).line
        #expect(back == line && back?.id == "system 12.4" && back?.offset == 1.5)
    }

    /// The live transcript places each track's lines where the analysis will: after the point in the
    /// recording where that track starts, as the recorder says in meta.json once it has finished,
    /// and in its status while it's recording, from the moment the track has its first sample. Where
    /// each track was paused comes from the same read.
    @Test func liveTracksStartWhereTheRecorderSays() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-starts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(trackTimes(in: dir) == nil)
        // The call audio has started; the microphone (a Bluetooth headset, say) hasn't yet.
        try encodeJSON(RecorderStatus(state: .recording, systemOffset: 0)).write(to: dir.appendingPathComponent(RecorderFile.status), atomically: true, encoding: .utf8)
        var said = try #require(trackTimes(in: dir))
        #expect(said == TrackTimes(micStart: nil, systemStart: 0, micPauses: [], systemPauses: []))
        try encodeJSON(RecorderStatus(state: .recording, micOffset: 2.5, systemOffset: 0, micPauses: [40], systemPauses: [42.5]))
            .write(to: dir.appendingPathComponent(RecorderFile.status), atomically: true, encoding: .utf8)
        said = try #require(trackTimes(in: dir))
        #expect(said == TrackTimes(micStart: 2.5, systemStart: 0, micPauses: [40], systemPauses: [42.5]))
        // Finished: the last status says nothing of them, and meta.json does.
        try encodeJSON(RecorderStatus(state: .stopped)).write(to: dir.appendingPathComponent(RecorderFile.status), atomically: true, encoding: .utf8)
        try encodeJSON(RecorderMeta(startedAt: "2026-12-09T10:00:00Z", endedAt: "2026-12-09T10:30:00Z", micOffset: 2.5, systemOffset: 0,
                                    micPauses: [40], systemPauses: [42.5]))
            .write(to: dir.appendingPathComponent(RecorderFile.meta), atomically: true, encoding: .utf8)
        said = try #require(trackTimes(in: dir))
        #expect(said == TrackTimes(micStart: 2.5, systemStart: 0, micPauses: [40], systemPauses: [42.5]))
    }

    /// The live transcript shows speech once it's finished. A sentence still going at the end of the
    /// audio so far waits for the next look, except on the last one, when the recording is over.
    @Test func speechThatHasFinished() {
        let second = sampleRate
        // Two stretches in four seconds of audio; the second runs to within 0.6 s of the end.
        let speaking = [(start: 0.5, end: 1.5), (start: 2.0, end: 3.9)]
        let waiting = finishedSpeech(speaking, samples: 4 * second, last: false)
        // The first is done; the audio is kept from a quarter of a second before the second.
        #expect(waiting.finished == 1 && waiting.consumed == 2 * second - second / 4)
        let over = finishedSpeech(speaking, samples: 4 * second, last: true)
        #expect(over.finished == 2 && over.consumed == 4 * second)
        // Both finished, then quiet: all but the last second is dealt with.
        let quiet = finishedSpeech(speaking, samples: 8 * second, last: false)
        #expect(quiet.finished == 2 && quiet.consumed == 7 * second)
        // Nothing said at all.
        #expect(finishedSpeech([], samples: 5 * second, last: false) == (0, 4 * second))
        // Speech from the very start: nothing before it to keep, so nothing is counted as dealt with.
        #expect(finishedSpeech([(start: 0.1, end: 1.9)], samples: 2 * second, last: false) == (0, 0))
    }

    /// The live transcript reads only what the recorder has written since its last look, and while
    /// someone is still talking, voice detection only hears what's new. After every look, the audio
    /// in hand, what voice detection made of it and how much is dealt with are what reading the
    /// unfinished end of the track again and detecting from its start gave, as the helper did before
    /// (`detectedAfresh`, kept here). The track is made up and written a little at a time, now and then
    /// half a sample short; the voice detector is made up too, and carries what it heard from one
    /// chunk to the next as Silero does.
    @Test func liveTrackIsHeardOnce() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-tail-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("system.pcm")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let second = sampleRate
        var seed: UInt64 = 11
        func random(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % n
        }
        // A minute of talking and quiet in turns, some talking long enough to be cut at 14 s.
        var track: [Int16] = []
        while track.count < 60 * second {
            let talking = random(2) == 0
            let length = talking ? second / 2 + random(16 * second) : second / 4 + random(3 * second)
            let loud = 2_000 + random(8_000)
            track += (0..<length).map { n in Int16(talking ? (n % 40 < 20 ? loud : -loud) + n * 7 % 401 : n * 13 % 64 - 32) }
        }
        let bytes = track.withUnsafeBufferPointer { Data(buffer: $0) }
        // The helper reads at most this much in one go (liveStretch, shorter here), and starts 30 s in.
        let stretch = 20 * second
        var written = 30 * second * 2
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        try output.write(contentsOf: bytes[..<written])

        var tail = TrackTail()
        var start = 0
        var heardNow = 0, heardAfresh = 0
        var looks = 0
        while looks < 1_000 {
            looks += 1
            let finished = written == bytes.count
            // Paused 40 s in: read up to there and no further, as the recorder says so before writing past it.
            let pause = nextPause(after: start, in: [40])
            let reach = min(stretch, pause.map { $0 - start } ?? stretch)
            // Before: everything not dealt with, read again and heard from its start.
            let fresh = readPcm(file, fromSample: start, count: reach)
            let afresh = detectedAfresh(fresh) { heardAfresh += 1 }
            tail.read(file, upTo: reach)
            let heard = try await tail.detected { chunk, before in
                heardNow += 1
                return madeUpVoiceDetector(chunk, before)
            }
            guard tail.start == start, tail.samples == fresh, heard.map(\.probability) == afresh.map(\.probability) else {
                Issue.record("Differs at look \(looks): start \(tail.start) or \(start), \(tail.samples.count) samples or \(fresh.count)")
                return
            }
            // What the helper does with it, the same for both.
            let atPause = pause.map { start + fresh.count == $0 } ?? false
            var behind = false
            if atPause, fresh.count < second / 2 {
                tail.drop(fresh.count)
                start += fresh.count
                behind = true
            } else if fresh.count >= second / 2 {
                let more = fresh.count == stretch
                behind = more || atPause
                let consumed = finishedSpeech(madeUpStretches(heard, samples: fresh.count), samples: fresh.count, last: atPause || (finished && !more)).consumed
                tail.drop(consumed)
                start += consumed
            }
            if finished && !behind { break }
            // About a second and a half between looks.
            if !behind {
                written = min(bytes.count, written + 3 * second + random(3) - 1)
                try output.write(contentsOf: bytes[Int(try output.offset())..<written])
            }
        }
        #expect(start == track.count)
        // Fewer chunks heard: while someone's talking only the last chunk is heard again, as it fills.
        #expect(heardNow < heardAfresh)

        // What's in hand isn't read again (the recorder never changes what it has written): here the
        // file's first two seconds are rubbed out after the first was read, and only the second reads as silence.
        var again = TrackTail()
        again.read(file, upTo: second)
        try output.seek(toOffset: 0)
        try output.write(contentsOf: Data(count: 4 * second))
        again.read(file, upTo: 2 * second)
        #expect(Array(again.samples[..<second]) == track[..<second].map { Float($0) / 32768 })
        #expect(again.samples.count == 2 * second && again.samples[second...].allSatisfy { $0 == 0 })
    }
}

/// A made-up voice detector, working as Silero does as far as this test goes: it hears a chunk of
/// 4,096 samples with the 64 before it (a short last chunk padded with its last sample), and what
/// it heard carries on to the next chunk, so the same chunk is heard differently after other audio.
/// Never quite sure, so that anything it heard differently shows in what it says.
private func madeUpVoiceDetector(_ chunk: [Float], _ before: VadResult?) -> VadResult {
    let state = before?.outputState ?? VadState(hiddenState: [0], cellState: [], context: [Float](repeating: 0, count: 64))
    let padded = chunk + [Float](repeating: chunk.last ?? 0, count: max(0, VadManager.chunkSize - chunk.count))
    // Every seventh sample is plenty to go on, and keeps the test quick.
    let heard = state.context + padded
    let loudness = stride(from: 0, to: heard.count, by: 7).reduce(Float(0)) { $0 + abs(heard[$1]) } / Float(heard.count / 7)
    let level = 0.5 * state.hiddenState[0] + loudness
    let probability = level / (level + 0.05)
    return VadResult(probability: probability, isVoiceActive: probability >= 0.5, processingTime: 0,
                     outputState: VadState(hiddenState: [level], cellState: [], context: Array(padded.suffix(64))))
}

/// How the live helper ran voice detection before: on everything not yet dealt with, from its start.
private func detectedAfresh(_ samples: [Float], counting: () -> Void) -> [VadResult] {
    var results: [VadResult] = []
    for from in stride(from: 0, to: samples.count, by: VadManager.chunkSize) {
        counting()
        results.append(madeUpVoiceDetector(Array(samples[from..<min(from + VadManager.chunkSize, samples.count)]), results.last))
    }
    return results
}

/// Stretches of speech in what the made-up detector heard, in seconds, a stand-in for FluidAudio's
/// (which needs the model loaded): runs of chunks heard as speech, quiet for under 0.4 s inside one,
/// cut at 14 s, with 0.1 s either side. One still going runs to the end of the audio.
private func madeUpStretches(_ heard: [VadResult], samples: Int) -> [(start: Double, end: Double)] {
    let size = VadManager.chunkSize
    var found: [(start: Int, end: Int)] = []
    var from: Int?, quiet: Int?
    for (i, result) in heard.enumerated() {
        let at = i * size
        if result.probability >= 0.5 {
            quiet = nil
            if let started = from, at - started >= 14 * sampleRate {
                found.append((started, at))
                from = at
            }
            from = from ?? at
        } else if let started = from {
            quiet = quiet ?? at
            if let since = quiet, at + size - since >= sampleRate * 4 / 10 {
                found.append((started, since))
                from = nil
                quiet = nil
            }
        }
    }
    if let started = from { found.append((started, samples)) }
    let pad = sampleRate / 10
    return found.map { (Double(max(0, $0.start - pad)) / Double(sampleRate), Double(min(samples, $0.end + pad)) / Double(sampleRate)) }
}

/// The live transcript as shown once `lines` have arrived, in that order.
private func liveShown(_ lines: [LiveTranscriptLine]) -> [LiveTranscriptLine] {
    var live = LiveTranscript()
    lines.forEach { live.add($0) }
    return live.shown
}

/// The live transcript as the app worked it out before, afresh from every line for each one that
/// arrived: what LiveTranscript, kept up to date a line at a time, must come to.
private func liveTranscriptAfresh(_ lines: [LiveTranscriptLine]) -> [LiveTranscriptLine] {
    let call = lines.filter { $0.track == .system }.sorted { $0.start < $1.start }.map { Line(speaker: "A", start: $0.start, end: $0.end, text: $0.text) }
    let longest = call.map { $0.end - $0.start }.max() ?? 0
    func firstStarting(after time: Double, including: Bool = false) -> Int {
        var low = 0, high = call.count
        while low < high {
            let mid = (low + high) / 2
            if call[mid].start < time || (!including && call[mid].start == time) { low = mid + 1 } else { high = mid }
        }
        return low
    }
    return lines
        .filter { line in
            guard line.track == .mic else { return true }
            let near = call[firstStarting(after: line.start - echoWindow - max(0, longest), including: true)..<firstStarting(after: line.end + echoWindow)]
            return !isEcho(Line(speaker: me, start: line.start, end: line.end, text: line.text), Array(near))
        }
        .sorted { $0.start < $1.start }
}
