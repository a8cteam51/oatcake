import AVFoundation
import FluidAudio
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct AudioTests {
    @MainActor @Test func savedAudioPlayback() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-player-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("audio.m4a")
        let player = RecordingPlayback()
        defer { player.stop() }
        player.toggle(file)
        #expect(player.failure == .missingFile && !player.isPlaying && player.duration == 0)
        try Data("not audio".utf8).write(to: file)
        player.toggle(file)
        #expect(player.failure == .unreadableFile && !player.isPlaying && player.duration == 0)

        try FileManager.default.removeItem(at: file)
        try Data(count: 2 * sampleRate * 5).write(to: dir.appendingPathComponent("mic.pcm"))
        try exportAudio(recording: dir, to: file)
        // Opened without playing: its length is there for the transcript's times.
        let prepared = RecordingPlayback()
        prepared.prepare(file)
        #expect(prepared.failure == nil && !prepared.isPlaying && abs(prepared.duration - 5) < 0.25)
        prepared.seek(to: 3)
        prepared.toggle(file)
        #expect(prepared.isPlaying && prepared.elapsed >= 2.85)
        prepared.stop()
        player.toggle(file)
        #expect(player.failure == nil && player.isPlaying && abs(player.duration - 5) < 0.25)
        player.toggle(file)
        #expect(!player.isPlaying)
        player.seek(to: 2)
        player.refreshPosition()
        #expect(abs(player.elapsed - 2) < 0.15)
        player.toggle(file)
        #expect(player.isPlaying && player.elapsed >= 1.85)

        let line = try #require(parseTranscript("**[00:04] Jane Doe:** Pick up here.").first)
        player.seek(to: line.at)
        player.refreshPosition()
        #expect(player.isPlaying && abs(player.elapsed - 4) < 0.15)

        player.seek(to: player.duration - 0.25)
        // A quarter of a second is left to play, but CI's small runner, running the other suites at
        // the same time, has twice gone more than 4 s without reporting the end. The loop leaves
        // as soon as playback ends, so a long wait costs nothing when it's quick.
        let deadline = ContinuousClock.now + .seconds(30)
        while player.isPlaying && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(!player.isPlaying && player.failure == nil)
        #expect(player.elapsed == player.duration)
        player.toggle(file)
        #expect(player.isPlaying && player.elapsed == 0)
        player.refreshPosition()
        #expect(player.elapsed < 1)

        player.toggle(file)
        try FileManager.default.removeItem(at: file)
        player.toggle(file)
        #expect(player.failure == .missingFile && !player.isPlaying)
        player.stop()
        #expect(player.failure == nil && !player.isPlaying && player.duration == 0 && player.elapsed == 0)
    }

    /// More of a call put on the end of its meeting's audio (Carry On Recording) takes the file's place:
    /// a player that has the meeting open goes on with the longer one, from where it was.
    @MainActor @Test func playerFollowsAudioThatIsReplaced() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-player-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("audio.m4a")
        func record(_ seconds: Int) throws { try Data(count: 2 * sampleRate * seconds).write(to: dir.appendingPathComponent("mic.pcm")) }
        try record(5)
        try exportAudio(recording: dir, to: file)
        let player = RecordingPlayback()
        defer { player.stop() }
        // Nothing open yet: that's for prepare or Play.
        player.reopenIfReplaced(file)
        #expect(player.duration == 0 && player.failure == nil)

        player.prepare(file)
        player.seek(to: 3)
        // The same file: left alone.
        player.reopenIfReplaced(file)
        #expect(abs(player.duration - 5) < 0.25 && player.elapsed == 3)

        try record(4)
        try appendAudio(recording: dir, to: file, at: 6)
        player.reopenIfReplaced(file)
        #expect(abs(player.duration - 10) < 0.25 && !player.isPlaying && player.failure == nil)
        player.refreshPosition()
        #expect(abs(player.elapsed - 3) < 0.15)

        // Playing, it goes on playing from the same place.
        player.toggle(file)
        try record(4)
        try appendAudio(recording: dir, to: file, at: 11)
        player.reopenIfReplaced(file)
        #expect(player.isPlaying && abs(player.duration - 15) < 0.25)
        player.refreshPosition()
        #expect(player.elapsed >= 2.85 && player.elapsed < 6)
        player.toggle(file)

        // A file that can't be played, or that has gone, leaves what's open as it was.
        let before = player.elapsed
        try Data("not audio".utf8).write(to: file, options: .atomic)
        player.reopenIfReplaced(file)
        try FileManager.default.removeItem(at: file)
        player.reopenIfReplaced(file)
        #expect(player.failure == nil && player.elapsed == before && abs(player.duration - 15) < 0.25)
    }

    /// Keeping a call's audio fails out loud, and leaves nothing half-written behind.
    @Test func keptAudioFailures() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-export-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let meeting = tmp.appendingPathComponent("Meeting")
        try fm.createDirectory(at: meeting, withIntermediateDirectories: true)
        let audio = meeting.appendingPathComponent("audio.m4a")
        #expect(throws: OatcakeError("This call has no audio to keep.")) { try exportAudio(recording: tmp, to: audio) }

        try Data(count: 2 * sampleRate).write(to: tmp.appendingPathComponent("mic.pcm"))
        // Nowhere to write it: the meeting's folder has gone.
        #expect(throws: (any Error).self) { try exportAudio(recording: tmp, to: tmp.appendingPathComponent("Gone/audio.m4a")) }
        // Written whole, then not put in place: what's there already stays, and the copy being written goes.
        try Data("already here".utf8).write(to: audio)
        #expect(throws: (any Error).self) { try exportAudio(recording: tmp, to: audio) }
        #expect(try fm.contentsOfDirectory(atPath: meeting.path) == ["audio.m4a"] && readText(audio) == "already here")
    }

    /// A copy that was being written when Oatcake quit is hidden, so the next try deletes it. Hidden
    /// files that aren't one are left alone.
    @Test func aCopyLeftPartWrittenGoes() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-export-\(UUID().uuidString)")
        let meeting = tmp.appendingPathComponent("Meeting")
        try fm.createDirectory(at: meeting, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        try Data(count: 2 * sampleRate).write(to: tmp.appendingPathComponent("mic.pcm"))
        try Data("half".utf8).write(to: meeting.appendingPathComponent(".0F1E2D3C-4B5.audio.m4a"))
        try Data("mine".utf8).write(to: meeting.appendingPathComponent(".notes.audio.m4a"))
        try exportAudio(recording: tmp, to: meeting.appendingPathComponent("audio.m4a"))
        #expect(try fm.contentsOfDirectory(atPath: meeting.path).sorted() == [".notes.audio.m4a", "audio.m4a"])
    }

    /// The recorder's raw tracks are read as they were written, whole or from where the last read stopped, and a clip is a proper WAV file.
    @Test func tracksAndClips() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-audio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        // Two seconds of made-up samples: a ramp, so every one is different.
        let samples = (0..<2 * sampleRate).map { Int16(truncatingIfNeeded: $0 - 16_000) }
        let track = tmp.appendingPathComponent("mic.pcm")
        try samples.withUnsafeBytes { Data($0) }.write(to: track)

        let read = try readPcm(track)
        #expect(read.count == samples.count && read[0] == Float(samples[0]) / 32768 && read[20_000] == Float(samples[20_000]) / 32768)
        #expect(readPcm(track, fromSample: 30_000) == Array(read[30_000...]))
        #expect(readPcm(track, fromSample: 30_000, count: 1_000) == Array(read[30_000..<31_000]))
        #expect(readPcm(track, fromSample: samples.count).isEmpty)
        // A track that isn't there is an error to an analysis, not silence; to the live transcript it's
        // only not there yet. One that's there with nothing in it is empty.
        let none = tmp.appendingPathComponent("none.pcm")
        #expect(throws: CocoaError.self) { try readPcm(none) }
        #expect(readPcm(none, fromSample: 0).isEmpty)
        try Data().write(to: none)
        #expect(try readPcm(none).isEmpty)
        // A stretch of a mapped track is the same as the same stretch of the whole of it.
        let mapped = try PcmFile(track)
        #expect(mapped.count == samples.count && mapped.samples(0.5, 1.5) == Array(slice(read, 0.5, 1.5)))
        #expect(mapped.samples(-1, 0.25).count == 4_000 && mapped.samples(1.9, 9) == Array(slice(read, 1.9, 9)) && mapped.samples(5, 6).isEmpty)

        // Half a second to a second and a half; times past either end are brought back to it.
        #expect(Array(slice(read, 0.5, 1.5)) == Array(read[8_000..<24_000]))
        #expect(slice(read, -1, 0.25).count == 4_000 && slice(read, 1.9, 9).count == 1_600 && slice(read, 5, 6).isEmpty)

        let clip = tmp.appendingPathComponent("A-1.wav")
        try writeWav(clip, slice(read, 0.5, 1.5))
        let wav = try Data(contentsOf: clip)
        #expect(wav.count == 44 + 16_000 * 2)
        #expect(String(decoding: wav[0..<4], as: UTF8.self) == "RIFF" && String(decoding: wav[8..<16], as: UTF8.self) == "WAVEfmt " && String(decoding: wav[36..<40], as: UTF8.self) == "data")
        // What macOS makes of it: one channel at 16 kHz, a second long.
        let file = try AVAudioFile(forReading: clip)
        #expect(file.fileFormat.sampleRate == 16_000 && file.fileFormat.channelCount == 1 && file.length == 16_000)
        // The samples come back as they went in (to within the rounding of a 16-bit sample).
        let back = wav[44...].withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        #expect(back.count == 16_000 && zip(back, samples[8_000..<24_000]).allSatisfy { abs(Int($0) - Int($1)) <= 1 })
    }

    /// Telling voices apart reads the mapped track a window at a time. FluidAudio's voice model only
    /// ever asks a source for its length and for windows of it, so a mapped track that answers every
    /// ask as the floats it used to be given would can't change the voices it finds.
    @Test func voicesAreToldApartFromTheMappedTrack() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-audio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        // Three seconds of made-up samples, all over the 16-bit range, the loudest of both signs included.
        var samples = (0..<3 * sampleRate).map { Int16(truncatingIfNeeded: $0 * 7 - 32_768) }
        (samples[1], samples[2]) = (.max, .min)
        let track = tmp.appendingPathComponent("system.pcm")
        try samples.withUnsafeBytes { Data($0) }.write(to: track)
        let mapped = try PcmFile(track)
        let floats = ArrayAudioSampleSource(samples: mapped.samples())
        #expect(mapped.sampleCount == floats.sampleCount)

        // The diarizer's ten-second windows a fifth of one apart (longer than this track), windows here
        // and there, and asks that start before it, past its end, or for nothing.
        let window = 10 * sampleRate
        var asks = stride(from: 0, to: samples.count, by: window / 5).map { ($0, window) }
        asks += [(0, samples.count), (0, 1), (12_345, 4_096), (samples.count - 1, 4_096), (samples.count, 10), (-500, 1_000), (100, 0), (100, -3)]
        for (offset, count) in asks {
            // What's past the window is there to show nothing is written beyond it.
            var got = [Float](repeating: 9, count: max(0, count) + 100), want = got
            try got.withUnsafeMutableBufferPointer { try mapped.copySamples(into: $0.baseAddress!, offset: offset, count: count) }
            try want.withUnsafeMutableBufferPointer { try floats.copySamples(into: $0.baseAddress!, offset: offset, count: count) }
            #expect(got.withUnsafeBytes { a in want.withUnsafeBytes { b in memcmp(a.baseAddress!, b.baseAddress!, a.count) } } == 0, "offset \(offset), count \(count)")
        }
    }

    /// Voice detection reads the mapped track a window at a time, where FluidAudio's segmentSpeech was
    /// given all of it as floats and cut them into chunks of 4,096 samples (`heardWhole`, below, is that
    /// way). Every chunk is heard as it was there, in the same order, after what was heard of the same
    /// chunk before it: across the edges of windows, on a track shorter than a window or a chunk, and on
    /// lengths that are neither. Windows of three chunks here, so a short track crosses several.
    @Test func voiceDetectionReadsTheMappedTrackAWindowAtATime() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-audio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let chunk = VadManager.chunkSize
        for length in [0, 1, chunk - 1, chunk, chunk + 1, 3 * chunk - 1, 3 * chunk, 3 * chunk + 1, 10 * chunk + 2_049] {
            // Made-up samples all over the 16-bit range, the loudest of both signs included.
            var samples = (0..<length).map { Int16(truncatingIfNeeded: $0 * 7 - 32_768) }
            if length > 2 { (samples[1], samples[2]) = (.max, .min) }
            let track = tmp.appendingPathComponent("\(length).pcm")
            try samples.withUnsafeBytes { Data($0) }.write(to: track)
            let mapped = try PcmFile(track)
            var heard: [[Float]] = []
            let results = await mapped.detected(window: 3) { chunk, before in
                heard.append(chunk)
                return madeUpHearing(chunk, before)
            }
            let whole = heardWhole(try readPcm(track))
            #expect(heard == whole.chunks, "\(length) samples")
            #expect(results.map(\.probability) == whole.results.map(\.probability), "\(length) samples")
            // What's kept is the probability alone; the state went on to the next chunk.
            #expect(results.allSatisfy { $0.outputState.hiddenState.isEmpty && $0.outputState.context.isEmpty })
        }

        // A window is the track's samples from where it starts, as floats as they always were, and only as
        // many as there are; a half sample left at the end of the file isn't one.
        var samples = (0..<(2 * chunk + 3)).map { Int16(truncatingIfNeeded: $0 * 13 - 32_768) }
        (samples[1], samples[2]) = (.max, .min)
        let track = tmp.appendingPathComponent("odd.pcm")
        try (samples.withUnsafeBytes { Data($0) } + Data([0x7F])).write(to: track)
        let mapped = try PcmFile(track)
        let whole = try readPcm(track)
        #expect(mapped.count == samples.count && whole.count == samples.count)
        #expect(mapped.samples(from: 0, count: 3) == [-1, Float(Int16.max) / 32768, -1])
        for (first, count) in [(0, chunk), (chunk, chunk), (2 * chunk, chunk), (chunk - 1, 2), (5, 0), (5, -2), (-3, 4), (samples.count, 10)] {
            let from = max(0, min(samples.count, first)), to = max(from, min(samples.count, first + max(0, count)))
            #expect(mapped.samples(from: first, count: count) == Array(whole[from..<to]), "from \(first), \(count)")
        }
        var heard: [[Float]] = []
        _ = await mapped.detected(window: 1) { chunk, before in
            heard.append(chunk)
            return madeUpHearing(chunk, before)
        }
        #expect(heard == heardWhole(whole).chunks && heard.last?.count == 3)
    }

    // MARK: - Parts carried on

    /// A part carried on goes on the end of the meeting's audio.m4a without what's there being decoded
    /// and encoded again: its packets are copied as they are, so it loses nothing however many parts
    /// follow. The file comes out as long and in the same form as when the whole was made again, with
    /// each part where that put it (`madeAgain`, below, is that way, kept as the reference).
    @Test func aPartGoesOnWithoutMakingTheAudioAgain() throws {
        let place = try TempMeeting()
        defer { place.remove() }
        // The first part: 1.3 s of a quiet tone on the microphone, kept as the meeting's audio.
        try exportAudio(recording: try place.recording("one", mic: tone(1.3, 440, 0.25)), to: place.audio)
        // The next from 2 s in: a louder tone, and the call audio's own from a quarter of a second after it.
        // Then a third from 4 s in, and a fourth from 4.5 s, just as the third ends: no room for the
        // join there, so the whole is made again, and comes out the same way.
        let parts = [(try place.recording("two", mic: tone(1, 880, 0.5), system: tone(0.5, 330, 0.3), systemOffset: 0.25), 2.0, true),
                     (try place.recording("three", mic: tone(0.5, 660, 0.4)), 4.0, true),
                     (try place.recording("four", mic: tone(0.5, 550, 0.4)), 4.5, false)]
        for (part, start, joins) in parts {
            let before = place.copy("before.m4a")
            let reference = place.tmp.appendingPathComponent("reference.m4a")
            try? FileManager.default.removeItem(at: reference)
            try madeAgain(recording: part, after: before, at: start, to: reference)
            try appendAudio(recording: part, to: place.audio, at: start)

            let (joined, made) = (try AVAudioFile(forReading: place.audio), try AVAudioFile(forReading: reference))
            #expect(joined.length == made.length && joined.fileFormat.channelCount == 1 && joined.fileFormat.sampleRate == Double(sampleRate))
            #expect(joined.fileFormat.settings[AVFormatIDKey] as? UInt32 == kAudioFormatMPEG4AAC)
            // As long to the player the meeting's page uses.
            #expect(try AVAudioPlayer(contentsOf: place.audio).duration == AVAudioPlayer(contentsOf: reference).duration)
            // What was there is there as it was: the same packets, so the same sound to the last sample.
            let kept = try packets(before)
            #expect((Array(try packets(place.audio).prefix(kept.count)) == kept) == joins)
            let (heard, was, wanted) = (try decoded(place.audio), try decoded(before), try decoded(reference))
            #expect((Array(heard.prefix(was.count)) == was) == joins)
            // Then silence until the part, which starts where it did, and sounds as it did to within an encoding.
            let from = Int(start * Double(sampleRate))
            #expect(rms(heard[was.count..<from]) < 0.005)
            #expect(onset(heard, after: was.count) == onset(wanted, after: was.count))
            #expect(rms(zip(heard[from...], wanted[from...]).map(-)[...]) < 0.1 * rms(wanted[from...]))
        }
        #expect(try AVAudioFile(forReading: place.audio).length == 5 * Int64(sampleRate))
    }

    /// A part carried on starts where its audio can be joined onto the meeting's, whatever fraction of
    /// a second the audio so far ends at: the whole second it always started at, or the one after
    /// when the audio ends too close to that for the join (which then made the whole again).
    @Test func aPartStartsWhereItCanBeJoined() throws {
        var later = 0
        for length in [1.0, 1.5, 1.8, 1.85, 1.9, 1.99] {
            let place = try TempMeeting()
            defer { place.remove() }
            try exportAudio(recording: try place.recording("one", mic: tone(length, 440, 0.25)), to: place.audio)
            let from = try #require(audioTakesAPartFrom(place.audio))
            // After its sound by the priming and the last packet's padding: 2,112 to 3,135 samples.
            #expect(from - length >= 2_112 / Double(sampleRate) - 0.001 && from - length < 3_136 / Double(sampleRate), "\(length)")
            var meta = MeetingMeta()
            meta.length = length
            let (was, start) = (carriedOnStart(meta, transcript: ""), carriedOnStart(meta, transcript: "", afterAudio: from))
            #expect(start == max(was, from.rounded(.up)) && (start == was || start == was + 1), "\(length)")
            let part = try place.recording("two", mic: tone(0.3, 880, 0.5))
            if start != was {
                // Where it used to start, it can't be joined, and nothing is changed by trying.
                later += 1
                let untouched = try Data(contentsOf: place.audio)
                #expect(try !joinAudio(recording: part, to: place.audio, at: was), "\(length)")
                #expect(try Data(contentsOf: place.audio) == untouched)
            }
            #expect(try joinAudio(recording: part, to: place.audio, at: start), "\(length)")
            #expect(try AVAudioFile(forReading: place.audio).length == Int64((start + 0.3) * Double(sampleRate)))
        }
        #expect(later > 0 && later < 6)
        // No audio kept, or audio that isn't Oatcake's: where it always was, and after the audio's end.
        var meta = MeetingMeta()
        meta.length = 1.9
        #expect(carriedOnStart(meta, transcript: "") == 2 && carriedOnStart(meta, transcript: "", afterAudio: 2.4) == 3)
    }

    /// A meeting whose first part's audio wasn't kept gets silence until the part starts, as before,
    /// without the silence being made a sample at a time.
    @Test func silenceGoesBeforeAPartWithNoAudioBeforeIt() throws {
        let place = try TempMeeting()
        defer { place.remove() }
        let part = try place.recording("two", mic: tone(1, 880, 0.5))
        let reference = place.tmp.appendingPathComponent("reference.m4a")
        try madeAgain(recording: part, after: nil, at: 3, to: reference)
        try appendAudio(recording: part, to: place.audio, at: 3)
        let (heard, wanted) = (try decoded(place.audio), try decoded(reference))
        #expect(heard.count == wanted.count && heard.count == 4 * sampleRate)
        // Nothing at all until the packet the part starts in, whose sound begins a little early in both.
        #expect(heard[..<(3 * sampleRate - 1_024)].allSatisfy { $0 == 0 } && rms(heard[(3 * sampleRate - 1_024)..<(3 * sampleRate)]) < 0.005)
        #expect(onset(heard, after: 0) == onset(wanted, after: 0))
        #expect(rms(zip(heard, wanted).map(-)[...]) < 0.1 * rms(wanted[...]))
    }

    /// Adding a part that fails part-way through (the meeting's audio so far can't be read to its end)
    /// leaves audio.m4a as it was, with nothing half-written beside it.
    @Test func aPartThatCantBeAddedLeavesTheAudioAsItWas() throws {
        let place = try TempMeeting()
        defer { place.remove() }
        try exportAudio(recording: try place.recording("one", mic: tone(1.3, 440, 0.25)), to: place.audio)
        // Its end is lost (a disk error, say): it opens, and says how long it is, but its last packets can't be read.
        let whole = try Data(contentsOf: place.audio)
        let was = whole.prefix(whole.count - 1_000)
        try was.write(to: place.audio)
        let part = try place.recording("two", mic: tone(1, 880, 0.5))
        #expect(throws: (any Error).self) { try appendAudio(recording: part, to: place.audio, at: 2) }
        #expect(try Data(contentsOf: place.audio) == was)
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.audio.deletingLastPathComponent().path) == ["audio.m4a"])
    }

    /// A meeting's folder and the recordings of its parts, in a temporary folder.
    private struct TempMeeting {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-join-\(UUID().uuidString)")
        var audio: URL { tmp.appendingPathComponent("Meeting/audio.m4a") }

        init() throws { try FileManager.default.createDirectory(at: audio.deletingLastPathComponent(), withIntermediateDirectories: true) }

        func remove() { try? FileManager.default.removeItem(at: tmp) }

        /// A recording's folder with these samples as its tracks, the call audio's starting `systemOffset` seconds after the microphone's.
        func recording(_ name: String, mic: [Int16], system: [Int16]? = nil, systemOffset: Double = 0) throws -> URL {
            let dir = tmp.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try mic.withUnsafeBytes { Data($0) }.write(to: dir.appendingPathComponent(RecorderFile.micTrack))
            if let system {
                try system.withUnsafeBytes { Data($0) }.write(to: dir.appendingPathComponent(RecorderFile.systemTrack))
                try writeAtomic(dir.appendingPathComponent(RecorderFile.meta), try encodeJSON(RecorderMeta(
                    startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:00:01.000Z", micOffset: 0, systemOffset: systemOffset)))
            }
            return dir
        }

        /// A copy of the meeting's audio as it is now.
        func copy(_ name: String) -> URL {
            let copy = tmp.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.copyItem(at: audio, to: copy)
            return copy
        }
    }

    /// A sine wave that long, at that pitch, that loud (of full scale), as a track's samples.
    private func tone(_ seconds: Double, _ hertz: Double, _ level: Double) -> [Int16] {
        (0..<Int(seconds * Double(sampleRate))).map { Int16(32_767 * level * sin(2 * Double.pi * hertz * Double($0) / Double(sampleRate))) }
    }

    /**
     * How a part's audio went on the end of a meeting's before it was joined without decoding, kept
     * as it was to check the join against: the meeting's audio so far decoded, cut or with silence after
     * it to `start`, the part's tracks mixed in where meta.json puts them, and the whole encoded again.
     */
    private func madeAgain(recording dir: URL, after earlier: URL?, at start: Double, to file: URL) throws {
        let meta = tryJSON(RecorderMeta.self, dir.appendingPathComponent(RecorderFile.meta))
        let first = Int((max(0, min(start, 86_400)) * Double(sampleRate)).rounded())
        let tracks = [(RecorderFile.micTrack, meta?.micOffset ?? 0), (RecorderFile.systemTrack, meta?.systemOffset ?? 0)].compactMap { name, offset -> (samples: [Float], lead: Int)? in
            guard let samples = try? readPcm(dir.appendingPathComponent(name)), !samples.isEmpty else { return nil }
            return (samples, first + Int(min(max(0, offset), 86_400) * Double(sampleRate)))
        }
        let total = tracks.map { $0.lead + $0.samples.count }.max() ?? 0
        var mixed = [Float](repeating: 0, count: total)
        if let earlier {
            let audio = try AVAudioFile(forReading: earlier)
            let before = AVAudioFrameCount(min(Int64(first), audio.length))
            let read = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: before))
            try audio.read(into: read, frameCount: before)
            for i in 0..<Int(read.frameLength) { mixed[i] = read.floatChannelData![0][i] }
        }
        for track in tracks {
            for (i, sample) in track.samples.enumerated() { mixed[track.lead + i] += sample }
        }
        let writer = try AVAudioFile(forWriting: file, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1],
                                     commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: AVAudioFrameCount(total)))
        buffer.frameLength = AVAudioFrameCount(total)
        for i in 0..<total { buffer.floatChannelData![0][i] = max(-1, min(1, mixed[i])) }
        try writer.write(from: buffer)
        writer.close()
    }

    /// An .m4a's AAC packets, as they are in the file.
    private func packets(_ file: URL) throws -> [Data] {
        var id: AudioFileID?
        try #require(AudioFileOpenURL(file as CFURL, .readPermission, 0, &id) == noErr)
        let audio = try #require(id)
        defer { AudioFileClose(audio) }
        var (count, largest): (UInt64, UInt32) = (0, 0)
        var size = UInt32(MemoryLayout<UInt64>.size)
        try #require(AudioFileGetProperty(audio, kAudioFilePropertyAudioDataPacketCount, &size, &count) == noErr)
        size = UInt32(MemoryLayout<UInt32>.size)
        try #require(AudioFileGetProperty(audio, kAudioFilePropertyMaximumPacketSize, &size, &largest) == noErr)
        var buffer = [UInt8](repeating: 0, count: Int(largest))
        return try (0..<Int64(count)).map { i in
            var (bytes, n, description) = (largest, UInt32(1), AudioStreamPacketDescription())
            try #require(AudioFileReadPacketData(audio, false, &bytes, &description, i, &n, &buffer) == noErr && n == 1)
            return Data(buffer[Int(description.mStartOffset)..<Int(description.mStartOffset) + Int(description.mDataByteSize)])
        }
    }

    /// Every sample of an audio file, decoded.
    private func decoded(_ file: URL) throws -> [Float] {
        let audio = try AVAudioFile(forReading: file)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    private func rms(_ samples: ArraySlice<Float>) -> Float {
        samples.isEmpty ? 0 : (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }

    /// The first sample after `after` that's clearly sound.
    private func onset(_ samples: [Float], after: Int) -> Int? {
        (after..<samples.count).first { abs(samples[$0]) > 0.05 }
    }

    /// How voice detection went through a track before, as FluidAudio's segmentSpeech does with floats
    /// it's given: all of them cut into chunks of 4,096 from the first, each heard after the one before.
    private func heardWhole(_ samples: [Float]) -> (chunks: [[Float]], results: [VadResult]) {
        var chunks: [[Float]] = [], results: [VadResult] = []
        for from in stride(from: 0, to: samples.count, by: VadManager.chunkSize) {
            chunks.append(Array(samples[from..<min(from + VadManager.chunkSize, samples.count)]))
            results.append(madeUpHearing(chunks[chunks.count - 1], results.last))
        }
        return (chunks, results)
    }

    /// A made-up voice detector that carries what it heard from one chunk to the next, as Silero does:
    /// what it says of a chunk depends on every chunk before it, so a chunk heard out of turn, after
    /// the wrong one or without what was heard before it, says something else.
    private func madeUpHearing(_ chunk: [Float], _ before: VadResult?) -> VadResult {
        let level = 0.5 * (before?.outputState.hiddenState.first ?? 0) + chunk.reduce(0) { $0 + abs($1) } / Float(VadManager.chunkSize)
        return VadResult(probability: level / (level + 0.05), isVoiceActive: level > 0.05, processingTime: 0,
                         outputState: VadState(hiddenState: [level], cellState: [], context: Array(chunk.suffix(64))))
    }
}
