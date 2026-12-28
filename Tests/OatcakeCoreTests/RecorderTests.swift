import Foundation
@testable import OatcakeCore
import Testing

/// The recorder's decisions (RecorderContract), without its audio devices.
@Suite struct RecorderTests {
    /// A track's file, in memory.
    private final class Memory: TrackOutput {
        var data = Data()
        var closed = false
        var full = false
        func write(_ more: Data) throws {
            if full { throw CocoaError(.fileWriteOutOfSpace) }
            data.append(more)
        }
        func close() { closed = true }
        var samples: [Int16] { data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) } }
    }

    private func append(_ track: TrackWriter, _ samples: [Int16], at time: Date) {
        samples.withUnsafeBufferPointer { track.append($0, at: time) }
    }

    /// The time a source change took is filled with silence, so the track stays lined up with the
    /// clock (and the other track); without a change, buffers follow one another as they come.
    @Test func trackGapsArePadded() throws {
        let file = Memory()
        let track = TrackWriter(output: file)
        let start = Date(timeIntervalSince1970: 1_000)
        let second = [Int16](repeating: 100, count: 16_000)
        append(track, second, at: start)
        #expect(track.firstBufferAt == start && track.elapsed == 1)
        // A late buffer with no change of source is written straight after: a moment's jitter isn't a gap.
        append(track, [Int16](repeating: 200, count: 1_600), at: start.addingTimeInterval(1.5))
        #expect(file.samples.count == 17_600)

        // The microphone changed (or the call audio stalled and was started again) and five seconds went by.
        track.markGap()
        append(track, [Int16](repeating: 300, count: 1_600), at: start.addingTimeInterval(6))
        // Its first buffer ends six seconds after the first one did: 96,000 samples in, silence before it.
        #expect(file.samples.count == 96_000 && track.elapsed == 6)
        #expect(file.samples[17_600..<94_400].allSatisfy { $0 == 0 } && file.samples[94_400...].allSatisfy { $0 == 300 })
        #expect(track.lastBufferAt == start.addingTimeInterval(6))
        // The gap is filled once.
        append(track, [Int16](repeating: 400, count: 1_600), at: start.addingTimeInterval(9))
        #expect(file.samples.count == 97_600)

        // The loudest sample since the last look, from 0 to 1; Int16.min doesn't overflow.
        append(track, [0, Int16.min, 5], at: start.addingTimeInterval(9.1))
        #expect(track.takePeak() == 1 && track.takePeak() == 0)
    }

    /// A track that can't be written stops taking buffers and says why; one that's closed drops what's still on its way.
    @Test func trackFailsAndCloses() {
        let file = Memory()
        let track = TrackWriter(output: file)
        let now = Date()
        append(track, [1, 2, 3], at: now)
        file.full = true
        append(track, [4, 5, 6], at: now)
        #expect(track.failure != nil && file.samples == [1, 2, 3])
        file.full = false
        append(track, [7], at: now)
        #expect(file.samples == [1, 2, 3])

        let other = Memory()
        let closing = TrackWriter(output: other)
        closing.close()
        append(closing, [1, 2], at: now)
        #expect(other.closed && other.data.isEmpty && closing.failure == nil)
    }

    /// While the recording is paused a track throws away what arrives, and the pause takes no time in
    /// it: what's heard after Resume follows straight on, and gaps are still filled by the right amount.
    @Test func pausedAudioIsLeftOut() {
        let file = Memory()
        let track = TrackWriter(output: file)
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        func second(_ value: Int16) -> [Int16] { [Int16](repeating: value, count: 16_000) }
        append(track, second(1), at: at(1))
        append(track, second(2), at: at(2))
        #expect(track.takePeak() > 0 && track.pauses.isEmpty)

        track.pause(at: at(2.5))
        append(track, second(9), at: at(3))
        append(track, second(9), at: at(60))
        // Nothing of it is kept, not even how loud it was; it still shows that the capture is alive.
        #expect(file.samples.count == 32_000 && track.takePeak() == 0 && track.lastBufferAt == at(60))
        // Where it was paused: two seconds into the track. Pausing again while paused changes nothing.
        track.pause(at: at(61))
        #expect(track.pauses == [2])

        // A minute later it carries on. The first buffer to arrive ends half a second after Resume, so
        // its first half was heard while paused: only the second half is kept, straight after the
        // track's first two seconds. The buffer after it is kept whole.
        track.resume(at: at(62.5))
        track.resume(at: at(62.7))
        append(track, [Int16](repeating: 9, count: 8_000) + [Int16](repeating: 3, count: 8_000), at: at(63))
        append(track, second(4), at: at(64))
        #expect(file.samples.count == 56_000 && track.elapsed == 3.5)
        #expect(file.samples[32_000..<40_000].allSatisfy { $0 == 3 } && file.samples[40_000...].allSatisfy { $0 == 4 } && !file.samples.contains(9))
        // Where the track starts is told by the recording's clock, which a pause after it doesn't move.
        #expect(track.firstBufferAt == at(1))

        // A change of microphone after the pause: the silence is what the recording's clock says went
        // by (the track ends nine seconds after its first buffer did), without the minute it was paused.
        track.markGap()
        append(track, second(5), at: at(70))
        #expect(file.samples.count == 144_000 && file.samples[56_000..<128_000].allSatisfy { $0 == 0 })

        // Paused again a second after its last audio, and slow to come back after Resume (two seconds
        // before its next second of audio starts): the three seconds it missed while recording are
        // silence, the nine it was paused for are nothing.
        track.pause(at: at(71))
        track.resume(at: at(80))
        // One that arrives at the moment of resuming is all from the pause, and none of it is kept.
        append(track, second(9), at: at(80))
        append(track, second(6), at: at(83))
        #expect(track.pauses == [2, 9])
        #expect(file.samples.count == 208_000 && file.samples[144_000..<192_000].allSatisfy { $0 == 0 } && file.samples[192_000...].allSatisfy { $0 == 6 })
    }

    /// Both tracks are paused and resumed at the same moments, so they stay lined up: also when one
    /// only gets its first audio after the pause, and when the recording is paused before any at all.
    @Test func tracksStayLinedUpAcrossAPause() {
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        let half = [Int16](repeating: 7, count: 8_000)
        /// Where a track has got to in the call: where it starts, as meta.json will say, and what's in it.
        func reached(_ track: TrackWriter) -> Double? { track.firstBufferAt.map { $0.timeIntervalSince(start) + track.elapsed } }

        let system = TrackWriter(output: Memory()), mic = TrackWriter(output: Memory())
        append(system, half, at: at(0.5))
        append(system, half, at: at(1))
        // Paused for half a minute before the microphone (a headset that's slow to start) has given anything.
        for track in [system, mic] { track.pause(at: at(1)) }
        append(system, half, at: at(1.5))
        for track in [system, mic] { track.resume(at: at(31)) }
        append(system, half, at: at(31.5))
        append(mic, half, at: at(31.5))
        // The microphone starts a second and a half into the recording, not thirty-one and a half.
        #expect(mic.firstBufferAt == at(1.5) && mic.pauses.isEmpty && system.pauses == [1])
        #expect(reached(mic) == 2 && reached(system) == 2)

        // Paused from the very start to the end: nothing in the track, no start, and nothing to keep apart.
        let never = Memory()
        let unheard = TrackWriter(output: never)
        unheard.pause(at: at(0))
        append(unheard, half, at: at(5))
        unheard.close()
        #expect(never.data.isEmpty && unheard.firstBufferAt == nil && unheard.pauses.isEmpty && unheard.elapsed == 0)
    }

    /// The recording's times start with the first audio on either track, however long the recorder
    /// waited for it (on macOS's permission questions): the other track's offset is only how much
    /// later it started, and the clock reads 0 until then.
    @Test func timesStartWithTheFirstAudio() {
        let launched = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { launched.addingTimeInterval(s) }
        let half = [Int16](repeating: 7, count: 8_000)
        var clock = RecordingClock()

        // Launched, and waiting on the permission question for 81 minutes: no start yet, and no time recorded.
        let system = TrackWriter(output: Memory()), mic = TrackWriter(output: Memory())
        let waiting = RecordingStart(mic: mic, system: system)
        #expect(waiting.startedAt == nil && waiting.micOffset == nil && waiting.systemOffset == nil)
        #expect(waiting.elapsed(by: clock, at: at(4_860)) == 0)

        // The call audio arrives first: it starts at 0, and the clock with it.
        append(system, half, at: at(4_894))
        let callOnly = RecordingStart(mic: mic, system: system)
        #expect(callOnly.startedAt == at(4_894) && callOnly.systemOffset == 0 && callOnly.micOffset == nil)
        #expect(callOnly.elapsed(by: clock, at: at(4_894.5)) == 0.5)
        // The microphone a quarter of a second later: that's all that's kept between them.
        append(mic, half, at: at(4_894.25))
        let both = RecordingStart(mic: mic, system: system)
        #expect(both.startedAt == at(4_894) && both.systemOffset == 0 && both.micOffset == 0.25)
        #expect(both.elapsed(by: clock, at: at(4_920)) == 26)
        // A pause after that takes no time on the clock, as before.
        clock.pause(at: at(4_920))
        clock.resume(at: at(4_980))
        #expect(both.elapsed(by: clock, at: at(4_990)) == 36)

        // The microphone first, and the call audio after a pause that came before it had any: its
        // offset is by the recording's clock, which doesn't count the pause, as its track doesn't.
        var later = RecordingClock()
        let call = TrackWriter(output: Memory()), you = TrackWriter(output: Memory())
        append(you, half, at: at(10))
        for track in [call, you] { track.pause(at: at(11)) }
        later.pause(at: at(11))
        for track in [call, you] { track.resume(at: at(71)) }
        later.resume(at: at(71))
        append(call, half, at: at(72))
        let paused = RecordingStart(mic: you, system: call)
        #expect(paused.startedAt == at(10) && paused.micOffset == 0 && paused.systemOffset == 2)
        #expect(paused.elapsed(by: later, at: at(80)) == 10)

        // Paused before either track had any audio: the start is when it arrived by the Mac's clock,
        // and the clock counts from there, without the pause.
        var first = RecordingClock()
        let quiet = TrackWriter(output: Memory()), still = TrackWriter(output: Memory())
        for track in [quiet, still] { track.pause(at: at(5)) }
        first.pause(at: at(5))
        for track in [quiet, still] { track.resume(at: at(65)) }
        first.resume(at: at(65))
        append(quiet, half, at: at(66))
        let afterPause = RecordingStart(mic: still, system: quiet)
        #expect(afterPause.startedAt == at(66) && afterPause.systemOffset == 0 && afterPause.micOffset == nil)
        #expect(afterPause.elapsed(by: first, at: at(70)) == 4)
    }

    /// The recording's clock stands still while it's paused, and never runs backwards.
    @Test func recordingClockStopsWhilePaused() {
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        var clock = RecordingClock()
        #expect(!clock.isPaused && clock.elapsed(since: start, at: at(10)) == 10)
        clock.pause(at: at(10))
        clock.pause(at: at(15))
        #expect(clock.isPaused && clock.elapsed(since: start, at: at(300)) == 10 && clock.time(at(300)) == at(10))
        clock.resume(at: at(310))
        clock.resume(at: at(320))
        #expect(!clock.isPaused && clock.elapsed(since: start, at: at(330)) == 30)
        // Paused the moment it starts, and stopped while still paused: no time at all, not less than none.
        var whole = RecordingClock()
        whole.pause(at: start)
        #expect(whole.elapsed(since: start, at: at(600)) == 0)
        // The Mac's clock put back during a pause: the pause counts for nothing, not for less.
        var putBack = RecordingClock()
        putBack.pause(at: at(10))
        putBack.resume(at: at(5))
        #expect(putBack.elapsed(since: start, at: at(20)) == 20 && putBack.elapsed(since: start, at: start.addingTimeInterval(-5)) == 0)
    }

    /// How long the Mac slept is told by its own count of time asleep, which grows by exactly that much
    /// and by nothing else: a moment's difference between two readings isn't a sleep, a sleep of under
    /// a second is, and each sleep is found once.
    @Test func sleepsAreFoundByTheMacsCount() {
        var watch = SleepWatch(asleep: 100)
        // Looked at again and again, as the recorder's writer does: the readings it's given, and what it found.
        func looks(_ readings: [Double]) -> [Double?] { readings.map { watch.look(asleep: $0) } }
        // Not moved; then the two clocks read a moment apart; then an hour asleep, found once.
        let found = looks([100, 100.0625, 3_700.0625, 3_700.0625])
        #expect(found == [nil, nil, 3_600, nil])
        // A reading somehow behind changes nothing, and isn't taken for a sleep when it catches up.
        let behind = looks([3_000, 3_700.0625, 3_701.3125])
        #expect(behind == [nil, nil, 1.25])
        // A Mac woken straight away: 0.92 s was measured, and a second was once the least looked for.
        #expect(looks([3_702.25]) == [0.9375])
        // A sleep's notice is kept until it's dealt with, however often it's asked after.
        let notice = SleepNotice()
        #expect(!notice.pending)
        notice.note()
        #expect(notice.pending && notice.pending)
        notice.settle()
        #expect(!notice.pending)
        // With no reading to start from, the first look only takes note.
        var fresh = SleepWatch()
        let first = [fresh.look(asleep: 50), fresh.look(asleep: 80)]
        #expect(first == [nil, 30])
        // The Mac's own count, read twice a moment apart: it hasn't slept in between.
        let before = SleepClock.asleep
        #expect(before >= 0 && SleepClock.asleep - before < SleepWatch.shortest)
    }

    /// A sleep pauses the recording as if Pause had been pressed the moment the Mac went to sleep. It's
    /// found after waking, `slept` seconds after it began: the track is paused from then, so nothing
    /// that arrives after waking is kept, and Resume carries on from before the sleep as from any pause,
    /// neither the hour asleep nor the time until Resume taking any time in the track or on its clock.
    /// It's marked where a pause is. Asleep while paused, the pause is all there is; and before a track
    /// has any audio, a sleep only moves where it starts, as a pause does.
    @Test func aSleepPausesTheRecording() {
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        let half = [Int16](repeating: 7, count: 8_000)

        let file = Memory()
        let track = TrackWriter(output: file)
        append(track, half, at: at(0.5))
        append(track, half, at: at(1))
        // An hour asleep from 1 s in, found a moment after waking: paused as at 1 s, and the clock says so.
        #expect(track.pauseForSleep(3_600, at: at(3_601)))
        #expect(track.clock.isPaused && track.clock.time(at(3_700)) == at(1))
        // What arrives after waking isn't kept, from a capture started again or not.
        append(track, [Int16](repeating: 9, count: 8_000), at: at(3_602))
        track.markGap()
        append(track, [Int16](repeating: 9, count: 8_000), at: at(3_605))
        #expect(file.samples.count == 16_000 && track.pauses == [1])
        // Resumed ten minutes after waking: what's heard then follows straight on, nothing filled.
        track.resume(at: at(4_200))
        append(track, half, at: at(4_200.5))
        #expect(file.samples.count == 24_000 && file.samples.allSatisfy { $0 == 7 } && track.skipped == 0)
        #expect(!track.clock.isPaused && track.clock.elapsed(since: at(0.5), at: at(4_201)) == 1.5)

        // Paused, and asleep while paused: that pause is all there is, and nothing more is marked.
        track.pause(at: at(4_201))
        #expect(!track.pauseForSleep(600, at: at(4_900)))
        track.resume(at: at(5_000))
        append(track, half, at: at(5_000.5))
        #expect(file.samples.count == 32_000 && track.pauses == [1, 1.5])

        // Before a track has any audio: where it starts is told by the recording's clock, so its offset
        // from the other track takes in neither the hour asleep nor the time until Resume. Nothing is
        // marked in a track that's still empty.
        let call = TrackWriter(output: Memory()), you = TrackWriter(output: Memory())
        append(call, half, at: at(0.5))
        for track in [call, you] { track.pauseForSleep(3_600, at: at(3_601)) }
        for track in [call, you] { track.resume(at: at(3_700)) }
        append(you, half, at: at(3_700.5))
        let both = RecordingStart(mic: you, system: call)
        #expect(both.micOffset == 1 && both.systemOffset == 0 && call.pauses == [0.5] && you.pauses.isEmpty)
    }

    /// A capture is started again when it isn't running, when its device or format has changed, and
    /// when two seconds go by without audio (three are allowed after it starts).
    @Test func capturesAreRestarted() {
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        #expect(CaptureCheck.needsRestart(running: false, changed: false, startedAt: start, lastBuffer: nil, now: at(0)))
        #expect(CaptureCheck.needsRestart(running: true, changed: true, startedAt: start, lastBuffer: at(1), now: at(1)))
        // No audio yet: a slow device gets three seconds, and two more.
        #expect(!CaptureCheck.needsRestart(running: true, changed: false, startedAt: start, lastBuffer: nil, now: at(4.5)))
        #expect(CaptureCheck.needsRestart(running: true, changed: false, startedAt: start, lastBuffer: nil, now: at(5.5)))
        // Audio arriving keeps it going; audio that stops for more than two seconds (the lid closed) restarts it.
        #expect(!CaptureCheck.needsRestart(running: true, changed: false, startedAt: start, lastBuffer: at(60), now: at(61.9)))
        #expect(CaptureCheck.needsRestart(running: true, changed: false, startedAt: start, lastBuffer: at(60), now: at(360)))
    }

    /// What Oatcake plays is left out of the call audio for as long as that gives any audio: a start
    /// that gave none is followed by one that takes everything, and one of those that gives none either (the
    /// devices are closed for a sleep, say) by one that leaves it out again. A change of format before the
    /// first audio, or a start that failed, isn't a sign of anything.
    @Test func oatcakesOwnSoundIsLeftOutUnlessThatsSilent() {
        func still(_ leavingOut: Bool = true, running: Bool = true, changed: Bool = false, heard: Bool) -> Bool {
            CaptureCheck.leavesOutOatcake(leavingOut, running: running, changed: changed, heard: heard)
        }
        #expect(still(heard: true) && still(changed: true, heard: false) && still(running: false, heard: false))
        #expect(!still(heard: false))
        #expect(!still(false, heard: true) && !still(false, running: false, heard: false) && !still(false, changed: true, heard: false))
        #expect(still(false, heard: false))
    }

    /// The name the recorder leaves Oatcake's sound out by is the one Oatcake is built with.
    @Test func oatcakeIsKnownByItsBundle() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let plist = try Data(contentsOf: repository.appendingPathComponent("Resources/Oatcake-Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        #expect(info?["CFBundleIdentifier"] as? String == ProgramName.appBundle)
    }

    /// A change of format that Core Audio reports (or a buffer that doesn't fit) is looked at straight
    /// away, but a capture that's just been started again for one waits for its once-a-second check,
    /// so a device that changes each time it's started can't keep it starting over.
    @Test func formatChangesAreLookedAtOnce() {
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        #expect(CaptureCheck.looksAtOnce(lastRestart: .distantPast, now: start))
        #expect(!CaptureCheck.looksAtOnce(lastRestart: start, now: at(0.2)))
        #expect(!CaptureCheck.looksAtOnce(lastRestart: start, now: at(0.99)))
        #expect(CaptureCheck.looksAtOnce(lastRestart: start, now: at(1)))
        #expect(CaptureCheck.looksAtOnce(lastRestart: start, now: at(-5)))
    }

    /// A cycle the Mac skipped is found by the device's count of frames running on past the last
    /// buffer, with the host clock agreeing; stamps that waver aren't a skip, and a count that goes back,
    /// starts again elsewhere or runs at another rate is a restart, which isn't filled.
    @Test func skippedCyclesAreFound() {
        let rate = 48_000.0
        /// A 512-frame buffer `at` frames into the device's count, stamped by the host clock to match
        /// (from 1,000 s), give or take `waver` seconds.
        func buffer(_ at: Double, waver: Double = 0, rate: Double = rate, frames: Int = 512) -> BufferTime {
            BufferTime(sampleTime: at, hostTime: 1_000 + at / 48_000 + waver, frames: frames, sampleRate: rate)
        }
        func gap(_ a: BufferTime, _ b: BufferTime) -> BufferGap { BufferTrail.gap(after: a, to: b) }

        // One after another.
        #expect(gap(buffer(0), buffer(512)) == .none)
        #expect(gap(buffer(1_000_000), buffer(1_000_512)) == .none)
        // Stamps that waver by a few frames and a millisecond: not a skip.
        #expect(gap(buffer(0), buffer(515, waver: 0.001)) == .none)
        #expect(gap(buffer(0, waver: 0.001), buffer(509)) == .none)
        #expect(gap(buffer(0.25), buffer(512.75)) == .none)
        // One cycle skipped, then ten: exactly that long is missing.
        #expect(gap(buffer(0), buffer(1_024)) == .missing(512 / rate))
        #expect(gap(buffer(0), buffer(512 * 11)) == .missing(5_120 / rate))
        // Half a second, while the disk was busy.
        #expect(gap(buffer(0), buffer(512 + 24_000)) == .missing(0.5))
        // The count going back (the device started again) is a restart, not a skip.
        #expect(gap(buffer(48_000), buffer(0)) == .restarted)
        #expect(gap(buffer(48_000), buffer(47_000)) == .restarted)
        // On by a second by the device's count, but only 11 ms by the host clock: it's counting afresh from elsewhere.
        #expect(gap(buffer(0), BufferTime(sampleTime: 48_512, hostTime: 1_000 + 512 / rate, frames: 512, sampleRate: rate)) == .restarted)
        // The rate it's read at changed between the two: they can't be put end to end.
        #expect(gap(buffer(0), buffer(512, rate: 16_000)) == .restarted)
        // The device went over to a third of the rate without the format saying so (a headset gone
        // over to its call mode): the count follows on, but the host clock took three times as long.
        #expect(gap(buffer(0), BufferTime(sampleTime: 512, hostTime: 1_000 + 3 * 512 / rate, frames: 512, sampleRate: rate)) == .restarted)
        // A stamp without the device's count says nothing; one without the host clock can't confirm a skip.
        #expect(gap(BufferTime(sampleTime: nil, hostTime: 1_000, frames: 512, sampleRate: rate), buffer(1_024)) == .none)
        #expect(gap(buffer(0), BufferTime(sampleTime: 1_024, hostTime: nil, frames: 512, sampleRate: rate)) == .restarted)
        #expect(gap(buffer(0), BufferTime(sampleTime: 512, hostTime: nil, frames: 512, sampleRate: rate)) == .none)

        // Followed buffer by buffer: the first has nothing before it.
        var trail = BufferTrail()
        #expect(trail.follow(buffer(0)) == .none)
        #expect(trail.follow(buffer(512)) == .none)
        #expect(trail.follow(buffer(2_048)) == .missing(1_024 / rate))
        #expect(trail.follow(buffer(2_560)) == .none)
    }

    /// What a skipped cycle missed is filled with silence, exactly as long, so the track stays in time
    /// and the stretch is counted; not before the track's first audio, not while paused, and not
    /// again where the track is being lined up by the clock anyway.
    @Test func skippedCyclesAreFilled() {
        let file = Memory()
        let track = TrackWriter(output: file)
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        func samples(_ value: Int16, _ count: Int = 1_600) -> [Int16] { [Int16](repeating: value, count: count) }
        func add(_ value: Int16, at time: Double, skipped: Double = 0) {
            samples(value).withUnsafeBufferPointer { track.append($0, at: at(time), skipped: skipped) }
        }

        // Nothing comes before the first buffer, whatever it says.
        add(1, at: 0.125, skipped: 2)
        #expect(file.samples.count == 1_600 && track.skipped == 0)
        // A tenth of a second skipped: 1,600 samples of silence, then the buffer.
        add(2, at: 0.25, skipped: 0.1)
        #expect(file.samples.count == 4_800 && file.samples[1_600..<3_200].allSatisfy { $0 == 0 } && file.samples[3_200...].allSatisfy { $0 == 2 })
        #expect(track.skipped == 0.1)
        // By the device's count, not by when the buffer happened to arrive.
        add(3, at: 0.375, skipped: 0.05)
        #expect(file.samples.count == 7_200 && track.skipped == 0.15)

        // A change of source lines the track up by the clock (this buffer ends 0.875 s after the
        // first did), which takes in what was skipped: it isn't filled twice.
        track.markGap()
        add(4, at: 1, skipped: 0.5)
        #expect(file.samples.count == 14_000 && track.skipped == 0.15)

        // Paused: nothing kept, nothing filled. After Resume the track is lined up by the clock too.
        track.pause(at: at(1))
        add(9, at: 1.125, skipped: 0.5)
        track.resume(at: at(2))
        add(5, at: 2.125, skipped: 0.5)
        #expect(file.samples.count == 16_000 && !file.samples.contains(9) && track.skipped == 0.15)
    }

    /// pause.json, mic.json and owner.pid are read again only when they've changed, however they're
    /// written; what a look gives is what reading the file every time would.
    @Test func filesAreReadOnlyWhenChanged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(RecorderFile.pause)
        let reads = Counter()
        var pause = WatchedFile(path: file.path) { data -> Bool? in
            reads.add()
            return (try? JSONDecoder().decode(PauseRequest.self, from: data))?.paused
        }
        // No file: no saying, and nothing read.
        #expect(pause.read() == nil && reads.value == 0)

        // Oatcake's way: a new file renamed into place (Data's .atomic writes the same way).
        try JSONEncoder().encode(PauseRequest(paused: true)).write(to: file, options: .atomic)
        #expect(pause.read() == true && reads.value == 1)
        for _ in 0..<5 { #expect(pause.read() == true) }
        #expect(reads.value == 1)
        try JSONEncoder().encode(PauseRequest(paused: false)).write(to: file, options: .atomic)
        #expect(pause.read() == false && reads.value == 2)
        // The same words again, in a new file, are read again: it's a new file.
        try JSONEncoder().encode(PauseRequest(paused: false)).write(to: file, options: .atomic)
        #expect(pause.read() == false && reads.value == 3)

        // Written in place, the same length: the modification time tells.
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: Data(#"{"paused":true} "#.utf8))
        try handle.close()
        #expect(pause.read() == true && reads.value == 4)
        // Something that can't be read is no saying, and isn't read again until it changes.
        try Data("{\"paused\":".utf8).write(to: file)
        #expect(pause.read() == nil && pause.read() == nil && reads.value == 5)
        // Deleted, then back.
        try FileManager.default.removeItem(at: file)
        #expect(pause.read() == nil)
        try JSONEncoder().encode(PauseRequest(paused: true)).write(to: file, options: .atomic)
        #expect(pause.read() == true && reads.value == 6)
    }

    private final class Counter: @unchecked Sendable {
        private(set) var value = 0
        func add() { value += 1 }
    }

    /// Free space is asked about every ten seconds while there's plenty, and every second (as every
    /// look used to) once there's under 5 GB or the last answer couldn't be had.
    @Test func freeSpaceIsAskedLessOften() {
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        let plenty: Int64 = 50_000_000_000
        #expect(RecorderWatch.spaceLookDue(lastAsked: nil, lastFree: nil, now: start))
        #expect(!RecorderWatch.spaceLookDue(lastAsked: start, lastFree: plenty, now: at(1)))
        #expect(!RecorderWatch.spaceLookDue(lastAsked: start, lastFree: plenty, now: at(9)))
        // The tenth look, a moment early or late.
        #expect(RecorderWatch.spaceLookDue(lastAsked: start, lastFree: plenty, now: at(9.98)))
        #expect(RecorderWatch.spaceLookDue(lastAsked: start, lastFree: plenty, now: at(10.02)))
        #expect(RecorderWatch.spaceLookDue(lastAsked: start, lastFree: 4_000_000_000, now: at(1)))
        #expect(RecorderWatch.spaceLookDue(lastAsked: start, lastFree: nil, now: at(1)))
        // The Mac's clock put back: asked, not left for good.
        #expect(RecorderWatch.spaceLookDue(lastAsked: start, lastFree: plenty, now: at(-60)))
    }

    /// The recording stops by itself when its folder goes, when a track can't be written, before the
    /// disk is full, and after Oatcake has been gone for ten minutes.
    @Test func recorderStopsByItself() {
        let start = Date(timeIntervalSince1970: 1_000)
        func seen(folder: Bool = true, failure: String? = nil, owner: Bool = true, free: Int64? = 50_000_000_000) -> RecorderSurroundings {
            RecorderSurroundings(folderExists: folder, writeFailure: failure, ownerIsRunning: owner, freeSpace: free)
        }
        var watch = RecorderWatch()
        #expect(watch.look(at: seen(), now: start) == .carryOn)
        // No way of telling the free space isn't a reason to stop.
        #expect(watch.look(at: seen(free: nil), now: start) == .carryOn)
        #expect(watch.look(at: seen(free: RecorderWatch.minimumFreeSpace - 1), now: start) == .finish(.diskAlmostFull))
        #expect(watch.look(at: seen(failure: "The disk is full."), now: start) == .finish(.cantWrite("The disk is full.")))
        // Cancelled or discarded: whatever else is true, there's nothing to finish.
        #expect(watch.look(at: seen(folder: false, failure: "The disk is full.", owner: false), now: start) == .abandon)

        // Oatcake goes: ten minutes' grace, which starts again if it comes back.
        #expect(watch.look(at: seen(owner: false), now: start) == .carryOn)
        #expect(watch.look(at: seen(owner: false), now: start.addingTimeInterval(599)) == .carryOn)
        #expect(watch.look(at: seen(owner: true), now: start.addingTimeInterval(599.5)) == .carryOn)
        #expect(watch.look(at: seen(owner: false), now: start.addingTimeInterval(600)) == .carryOn)
        #expect(watch.look(at: seen(owner: false), now: start.addingTimeInterval(1_199)) == .carryOn)
        #expect(watch.look(at: seen(owner: false), now: start.addingTimeInterval(1_200)) == .finish(.oatcakeGone))
    }

    /// What's lost and filled in goes in status.json and meta.json only when there's some: a recording
    /// that lost nothing writes the same keys as before, and one from before reads as having lost nothing.
    @Test func lossesAreWrittenOnlyWhenThereAreSome() throws {
        let clean = String(decoding: try JSONEncoder().encode(RecorderMeta(startedAt: "a", endedAt: "b", micOffset: 0, systemOffset: 0)), as: UTF8.self)
        #expect(!clean.contains("Skipped") && !clean.contains("Dropped"))
        let status = String(decoding: try JSONEncoder().encode(RecorderStatus(state: .recording)), as: UTF8.self)
        #expect(!status.contains("Skipped") && !status.contains("Dropped"))

        let lossy = RecorderMeta(startedAt: "a", endedAt: "b", micOffset: 0, systemOffset: 0, micSkipped: 0.1, systemDropped: 2.5)
        let back = try JSONDecoder().decode(RecorderMeta.self, from: JSONEncoder().encode(lossy))
        #expect(back.micSkipped == 0.1 && back.systemDropped == 2.5 && back.systemSkipped == nil && back.micDropped == nil)

        let old = Data(#"{"startedAt":"a","endedAt":"b","micOffset":0,"systemOffset":0}"#.utf8)
        let read = try JSONDecoder().decode(RecorderMeta.self, from: old)
        #expect(read.micSkipped == nil && read.micDropped == nil && read.systemSkipped == nil && read.systemDropped == nil)
    }
}
