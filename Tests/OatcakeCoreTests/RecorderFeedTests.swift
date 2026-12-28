import Foundation
@testable import OatcakeCore
import Synchronization
import Testing

/// How audio gets from Core Audio's IO thread to a track (TrackFeed): the ring, the capture's side of
/// it, and the writer's.
@Suite struct RecorderFeedTests {
    /// What a chunk with no audio takes up in the ring: its header.
    private let header = AudioRing.space(for: 0)

    /// A track's file, in memory.
    private final class Memory: TrackOutput {
        var data = Data()
        var closed = false
        func write(_ more: Data) throws { data.append(more) }
        func close() { closed = true }
        var samples: [Int16] { data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) } }
    }

    /// `count` bytes that say which chunk they're from.
    private func bytes(_ seq: Int, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: seq &* 31 &+ $0) } }

    private func put(_ ring: AudioRing, _ seq: Int, _ count: Int) -> Bool {
        bytes(seq, count).withUnsafeBytes { ring.put(AudioChunk(generation: seq, frames: count), $0) }
    }

    /// The oldest chunk's number and audio, or nil when there's none.
    private func take(_ ring: AudioRing) -> (seq: Int, bytes: [UInt8], chunk: AudioChunk)? {
        var got: (Int, [UInt8], AudioChunk)?
        ring.take { chunk, audio in got = (chunk.generation, Array(audio), chunk) }
        return got
    }

    // MARK: - The ring

    /// Empty, a chunk in and out, and full: a chunk goes in whole or not at all, and one that doesn't
    /// fit leaves what's there as it was.
    @Test func ringFillsAndEmpties() throws {
        // A chunk takes a whole number of 16-byte steps: 30 bytes of audio take 32.
        #expect(AudioRing.space(for: 30) == header + 32 && AudioRing.space(for: 32) == header + 32 && header % 16 == 0)
        let ring = AudioRing(capacity: 3 * (header + 32))
        #expect(take(ring) == nil && ring.used == 0)
        #expect(put(ring, 1, 30) && ring.used == header + 32)
        let first = try #require(take(ring))
        #expect(first.seq == 1 && first.bytes == bytes(1, 30) && first.chunk.bytes == 30 && first.chunk.frames == 30)
        #expect(take(ring) == nil && ring.used == 0)

        // Two chunks, and a third that's a byte too big for what's left: refused, and nothing of it written.
        #expect(put(ring, 2, 32) && put(ring, 3, 30))
        #expect(!put(ring, 4, 33) && ring.used == 2 * (header + 32))
        // One that fills it exactly goes in.
        #expect(put(ring, 5, 32) && ring.used == ring.capacity)
        #expect(!put(ring, 6, 0))
        for (seq, count) in [(2, 32), (3, 30), (5, 32)] {
            let next = try #require(take(ring))
            #expect(next.seq == seq && next.bytes == bytes(seq, count))
        }
        #expect(take(ring) == nil)
        // A chunk bigger than the whole ring never goes in; one with no audio does.
        #expect(!put(ring, 7, ring.capacity))
        #expect(put(ring, 8, 0) && take(ring)?.bytes == [])
    }

    /// Round and round: chunks whose stamps and audio run past the end of the memory come out whole
    /// and in order, every way they can be split.
    @Test func ringWrapsAround() throws {
        let ring = AudioRing(capacity: 2 * header + 77)
        var waiting: [(Int, Int)] = []
        var seq = 0
        for round in 0..<2_000 {
            // Put a few of varied sizes while they fit, then take some, so where each starts keeps moving.
            while true {
                let count = (seq * 7 + round) % 40
                guard put(ring, seq, count) else { break }
                waiting.append((seq, count))
                seq += 1
            }
            for _ in 0...(round % 2) {
                guard let (expected, count) = waiting.first else { break }
                let got = try #require(take(ring))
                #expect(got.seq == expected && got.bytes == bytes(expected, count) && got.chunk.bytes == count)
                waiting.removeFirst()
            }
        }
        while let (expected, count) = waiting.first {
            let got = try #require(take(ring))
            #expect(got.seq == expected && got.bytes == bytes(expected, count))
            waiting.removeFirst()
        }
        #expect(take(ring) == nil && ring.used == 0)
        #expect(seq > 2_500, "only \(seq) chunks went round")
    }

    /// Every chunk's audio comes out 16-byte aligned, whatever the sizes of the chunks before it and
    /// wherever it wraps round: the converter reads it in place as 32-bit floats.
    @Test func ringKeepsAudioAligned() {
        let ring = AudioRing(capacity: 1_000)
        var taken = 0
        var misaligned = 0
        for round in 0..<500 {
            // Odd sizes and even, so where each starts would drift if records weren't kept to whole steps.
            for n in 0..<3 { _ = put(ring, round * 3 + n, (round * 7 + n * 13) % 61 + 1) }
            while ring.take({ _, audio in
                taken += 1
                if let start = audio.baseAddress, Int(bitPattern: start) % 16 != 0 { misaligned += 1 }
            }) {}
        }
        #expect(taken == 1_500 && misaligned == 0)
    }

    /// One thread putting and another taking, as the IO thread and the writer do: everything the putter
    /// got in comes out once, whole and in order, and what it was refused for want of room is
    /// exactly what's missing. Then a putter that waits for room loses nothing at all.
    @Test func ringAcrossTwoThreads() async throws {
        for waits in [false, true] {
            let ring = AudioRing(capacity: 4_096)
            let total = waits ? 10_000 : 25_000
            let done = Flag()
            let putter = Task.detached { () -> [Int] in
                var kept: [Int] = []
                kept.reserveCapacity(total)
                let scratch = UnsafeMutableRawBufferPointer.allocate(byteCount: 128, alignment: 8)
                defer { scratch.deallocate() }
                for seq in 0..<total {
                    let count = seq % 97
                    for i in 0..<count { scratch[i] = UInt8(truncatingIfNeeded: seq &* 31 &+ i) }
                    let audio = UnsafeRawBufferPointer(rebasing: scratch[0..<count])
                    while true {
                        if ring.put(AudioChunk(generation: seq, frames: count), audio) {
                            kept.append(seq)
                            break
                        }
                        if !waits { break }
                        await Task.yield()
                    }
                }
                done.value.store(true, ordering: .releasing)
                return kept
            }
            let taker = Task.detached { () -> (seqs: [Int], damaged: Int) in
                var seqs: [Int] = []
                var damaged = 0
                seqs.reserveCapacity(total)
                while true {
                    let finished = done.value.load(ordering: .acquiring)
                    var any = false
                    while ring.take({ chunk, audio in
                        any = true
                        let seq = chunk.generation
                        seqs.append(seq)
                        var intact = chunk.bytes == seq % 97 && audio.count == chunk.bytes
                        for i in 0..<audio.count where audio[i] != UInt8(truncatingIfNeeded: seq &* 31 &+ i) { intact = false }
                        if !intact { damaged += 1 }
                    }) {}
                    if finished, !any { return (seqs, damaged) }
                    if !any { await Task.yield() }
                }
            }
            let kept = await putter.value
            let taken = await taker.value
            #expect(taken.damaged == 0)
            #expect(taken.seqs == kept)
            #expect(kept.count == total || !waits)
            #expect(ring.used == 0)
        }
    }

    /// Two threads putting at once (an old start of a capture finishing its last cycle as the new one
    /// begins): neither waits, neither's chunk is damaged, and what one was refused it knows about.
    @Test func ringRefusesASecondPutter() async {
        let ring = AudioRing(capacity: 1 << 14)
        let done = Flag()
        let putters = (0..<2).map { putter in
            Task.detached { () -> [Int] in
                var kept: [Int] = []
                let scratch = UnsafeMutableRawBufferPointer.allocate(byteCount: 64, alignment: 8)
                defer { scratch.deallocate() }
                for n in 0..<5_000 {
                    let seq = n * 2 + putter
                    for i in 0..<64 { scratch[i] = UInt8(truncatingIfNeeded: seq &* 31 &+ i) }
                    if ring.put(AudioChunk(generation: seq, frames: 64), UnsafeRawBufferPointer(scratch)) { kept.append(seq) }
                }
                return kept
            }
        }
        let taker = Task.detached { () -> (seqs: [Int], damaged: Int) in
            var seqs: [Int] = []
            var damaged = 0
            while true {
                let finished = done.value.load(ordering: .acquiring)
                var any = false
                while ring.take({ chunk, audio in
                    any = true
                    seqs.append(chunk.generation)
                    var intact = audio.count == 64
                    for i in 0..<audio.count where audio[i] != UInt8(truncatingIfNeeded: chunk.generation &* 31 &+ i) { intact = false }
                    if !intact { damaged += 1 }
                }) {}
                if finished, !any { return (seqs, damaged) }
                if !any { await Task.yield() }
            }
        }
        var kept: [[Int]] = []
        for putter in putters { kept.append(await putter.value) }
        done.value.store(true, ordering: .releasing)
        let taken = await taker.value
        #expect(taken.damaged == 0)
        // Each putter's chunks come out in its own order, and all of those it was told went in.
        #expect(taken.seqs.filter { $0 % 2 == 0 } == kept[0] && taken.seqs.filter { $0 % 2 == 1 } == kept[1])
    }

    private final class Flag: Sendable {
        let value = Atomic<Bool>(false)
    }

    // MARK: - A capture's side

    /// A buffer that isn't the capture's shape is left out (and the next one says so); an empty one
    /// is nothing; any of them shows the capture is alive. Once closed, nothing more goes in.
    @Test func producerKeepsWhatFits() {
        let feed = TrackFeed<Void>(writer: TrackWriter(output: Memory()))
        let capture = feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2)
        func put(_ count: Int, channels: Int = 1, at ticks: UInt64) {
            bytes(0, count).withUnsafeBytes { capture.put($0, channels: channels, sampleTime: nil, hostTime: nil, arrived: ticks) }
        }
        #expect(capture.lastArrival == nil)
        put(3, at: 10)  // half a frame over
        put(4, channels: 2, at: 11)
        #expect(capture.misfitCount == 2 && capture.lastArrival == 11)
        put(0, at: 12)
        #expect(capture.misfitCount == 2 && capture.lastArrival == 12)

        // The next that fits says buffers before it were left out; the one after doesn't. The writer
        // is told to look at the format.
        put(4, at: 13)
        put(6, at: 14)
        var chunks: [AudioChunk] = []
        #expect(feed.drain(at: HostMoment(ticks: 100, date: Date())) { chunk, _, _, _ in chunks.append(chunk) })
        #expect(chunks.map(\.frames) == [2, 3] && chunks.map(\.misfitBefore) == [true, false] && chunks.map(\.arrived) == [13, 14])

        feed.close()
        put(4, at: 15)
        put(3, at: 16)
        #expect(capture.lastArrival == 14 && capture.misfitCount == 2)
        #expect(!feed.drain(at: HostMoment(ticks: 100, date: Date())) { chunk, _, _, _ in chunks.append(chunk) } && chunks.count == 2)
    }

    /// When the writer has fallen so far behind that there's no room, what arrives is counted, and the
    /// next buffer that goes in says how much went before it.
    @Test func producerCountsWhatThereWasNoRoomFor() throws {
        let feed = TrackFeed<Void>(writer: TrackWriter(output: Memory()), capacity: 2 * (header + 64))
        let capture = feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2)
        func put(_ seq: Int) { bytes(seq, 64).withUnsafeBytes { capture.put($0, channels: 1, sampleTime: nil, hostTime: nil, arrived: UInt64(seq)) } }
        put(1)
        put(2)
        put(3)
        put(4)
        // Two of 32 frames each had no room: 4 ms.
        #expect(feed.dropped == 0.004 && capture.dropped == 0.004)
        var chunks: [AudioChunk] = []
        _ = feed.drain(at: HostMoment(ticks: 100, date: Date())) { chunk, _, _, _ in chunks.append(chunk) }
        put(5)
        _ = feed.drain(at: HostMoment(ticks: 100, date: Date())) { chunk, _, _, _ in chunks.append(chunk) }
        #expect(chunks.map(\.arrived) == [1, 2, 5] && chunks.map(\.droppedBefore) == [0, 0, 64])
        #expect(feed.dropped == 0.004)
    }

    // MARK: - The writer's side

    /// Ticks of the host clock in `seconds`.
    private func ticks(_ seconds: Double) -> UInt64 {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return UInt64((seconds * 1e9 * Double(timebase.denom) / Double(timebase.numer)).rounded())
    }

    /// A capture feeding a track as the recorder's would: 16 kHz mono PCM16 already, a tenth of a second
    /// a buffer, stamped by the device's count and the host clock from `zero`.
    private struct Capture {
        let producer: ChunkProducer
        let zero: UInt64
        let ticks: (Double) -> UInt64

        /// A buffer of `value` whose first frame is `frame` into the device's count; it arrives as its
        /// last is heard, or half a sample after, where the clock lines the track up (so that where
        /// it lands doesn't hang on how the last digit of a time rounds).
        func put(_ value: Int16, frame: Int, count: Int = 1_600, halfASampleLate: Bool = false) {
            let samples = [Int16](repeating: value, count: count)
            let first = Double(frame) / 16_000
            samples.withUnsafeBytes {
                producer.put($0, channels: 1, sampleTime: Double(frame), hostTime: zero + ticks(first),
                             arrived: zero + ticks(first + (Double(count) + (halfASampleLate ? 0.5 : 0)) / 16_000))
            }
        }
    }

    private func feed(capacity: Int = 1 << 20) -> (TrackFeed<Void>, Memory, (UInt64, Date)) {
        let file = Memory()
        return (TrackFeed<Void>(writer: TrackWriter(output: file), capacity: capacity), file, (ticks(5_000), Date(timeIntervalSince1970: 1_000)))
    }

    /// The writer takes everything waiting, as it is (the converter here passes 16 kHz PCM16 through).
    private func drain(_ feed: TrackFeed<Void>, _ zero: (UInt64, Date), at seconds: Double) -> Bool {
        feed.drain(at: HostMoment(ticks: zero.0 + ticks(seconds), date: zero.1.addingTimeInterval(seconds))) { _, _, audio, emit in
            emit(audio.bindMemory(to: Int16.self))
        }
    }

    /// What arrived is written in order, when it arrived; a cycle the Mac skipped and what there was no
    /// room for are both filled with silence, exactly as long, and only the first counts as skipped.
    @Test func feedWritesWhatArrivedInTime() {
        let (feed, file, zero) = self.feed(capacity: 2 * (header + 3_200))
        let capture = Capture(producer: feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        capture.put(1, frame: 0)
        capture.put(2, frame: 1_600)
        #expect(!drain(feed, zero, at: 0.25))
        #expect(file.samples == [Int16](repeating: 1, count: 1_600) + [Int16](repeating: 2, count: 1_600))
        // The track starts when its first buffer arrived, by the Mac's clock.
        #expect(abs(feed.writer.firstBufferAt!.timeIntervalSince(zero.1) - 0.1) < 0.000_01)

        // A cycle skipped: the next buffer starts a tenth of a second further on in the device's count.
        capture.put(3, frame: 4_800)
        _ = drain(feed, zero, at: 0.5)
        #expect(file.samples.count == 6_400 && file.samples[3_200..<4_800].allSatisfy { $0 == 0 } && file.samples[4_800...].allSatisfy { $0 == 3 })
        #expect(feed.writer.skipped == 0.1 && feed.dropped == 0)

        // The writer falls behind: two buffers wait, the third has no room, the fourth goes in once there is.
        capture.put(4, frame: 6_400)
        capture.put(5, frame: 8_000)
        capture.put(6, frame: 9_600)
        _ = drain(feed, zero, at: 0.75)
        capture.put(7, frame: 11_200)
        _ = drain(feed, zero, at: 0.8)
        #expect(file.samples.count == 12_800 && file.samples[9_600..<11_200].allSatisfy { $0 == 0 } && file.samples[11_200...].allSatisfy { $0 == 7 })
        #expect(!file.samples.contains(6))
        // Counted as dropped, not as skipped.
        #expect(feed.dropped == 0.1 && feed.writer.skipped == 0.1)
        // The track is as long as the device's count says the call was.
        #expect(feed.writer.elapsed == 0.8)
    }

    /// A chunk that gives no samples (its conversion failed) doesn't take the silence owed before it
    /// with it, and doesn't leave the track short by its own length: both are filled with silence
    /// before the next chunk that does give some. Its own length isn't counted as skipped or dropped.
    @Test func silenceOwedOutlastsAChunkThatGivesNothing() {
        let (feed, file, zero) = self.feed()
        let capture = Capture(producer: feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        capture.put(1, frame: 0)
        _ = drain(feed, zero, at: 0.15)
        // A tenth of a second skipped, then a buffer the converter makes nothing of.
        capture.put(2, frame: 3_200)
        _ = feed.drain(at: HostMoment(ticks: zero.0 + ticks(0.35), date: zero.1.addingTimeInterval(0.35))) { _, _, _, _ in }
        #expect(file.samples.count == 1_600 && feed.writer.skipped == 0)
        // The next one is written, after the silence for the tenth that was skipped and the tenth that
        // couldn't be converted.
        capture.put(3, frame: 4_800)
        _ = drain(feed, zero, at: 0.45)
        #expect(feed.writer.skipped == 0.1 && feed.dropped == 0)
        #expect(file.samples.count == 6_400 && file.samples[1_600..<4_800].allSatisfy { $0 == 0 } && file.samples[4_800...].allSatisfy { $0 == 3 })
        // The track is as long as the device's count says the call was.
        #expect(feed.writer.elapsed == 0.4)
    }

    /// What there was no room for in the last moments, with no chunk after it to carry it, is filled
    /// with silence as the recording finishes, as earlier drops are before the next chunk; so is a last
    /// chunk that couldn't be converted. Once.
    @Test func whatsLostAtTheEndIsFilled() {
        let (feed, file, zero) = self.feed(capacity: 2 * (header + 3_200))
        let capture = Capture(producer: feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        capture.put(1, frame: 0)
        _ = drain(feed, zero, at: 0.15)
        // The writer falls behind at the very end: two buffers wait, the third has no room, and the
        // recording finishes.
        capture.put(2, frame: 1_600)
        capture.put(3, frame: 3_200)
        capture.put(4, frame: 4_800)
        feed.close()
        _ = drain(feed, zero, at: 0.35)
        #expect(feed.dropped == 0.1)
        #expect(file.samples.count == 6_400 && file.samples[1_600..<4_800].allSatisfy { $0 != 0 } && file.samples[4_800...].allSatisfy { $0 == 0 })
        _ = drain(feed, zero, at: 0.4)
        #expect(file.samples.count == 6_400 && feed.writer.elapsed == 0.4)

        // A drain that began before the last chunk arrived leaves the fill for the one that takes it:
        // the silence goes after that chunk, not before.
        let (early, earlyFile, _) = self.feed(capacity: 2 * (header + 3_200))
        let ending = Capture(producer: early.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        ending.put(1, frame: 0)
        _ = drain(early, zero, at: 0.15)
        ending.put(2, frame: 1_600)
        ending.put(3, frame: 3_200)
        ending.put(4, frame: 4_800)
        early.close()
        _ = drain(early, zero, at: 0.25)
        #expect(earlyFile.samples.count == 3_200)
        _ = drain(early, zero, at: 0.35)
        #expect(earlyFile.samples.count == 6_400 && earlyFile.samples[3_200..<4_800].allSatisfy { $0 == 3 } && earlyFile.samples[4_800...].allSatisfy { $0 == 0 })

        // A last chunk the converter makes nothing of (here, the one of 9s).
        let (other, otherFile, _) = self.feed()
        let last = Capture(producer: other.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        last.put(1, frame: 0)
        last.put(9, frame: 1_600)
        other.close()
        _ = other.drain(at: HostMoment(ticks: zero.0 + ticks(0.25), date: zero.1.addingTimeInterval(0.25))) { _, _, audio, emit in
            let samples = audio.bindMemory(to: Int16.self)
            if samples.first != 9 { emit(samples) }
        }
        #expect(otherFile.samples.count == 3_200 && otherFile.samples[1_600...].allSatisfy { $0 == 0 })
    }

    /// A new start of the capture is lined up by the clock, as a change of source always has been;
    /// buffers that didn't fit are too. Stamps that go back say the format should be looked at, as
    /// do buffers left out, once each.
    @Test func feedLinesUpANewStart() {
        let (feed, file, zero) = self.feed()
        let first = Capture(producer: feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        first.put(1, frame: 0)
        #expect(!drain(feed, zero, at: 0.2))
        // The device's count going back: a restart, not a skip. Nothing filled, and the format is in doubt.
        first.put(2, frame: 800)
        #expect(drain(feed, zero, at: 0.3))
        #expect(file.samples.count == 3_200 && feed.writer.skipped == 0)
        #expect(!drain(feed, zero, at: 0.35))

        // Started again (another microphone, say), its first buffer arriving 0.9 s after the track's
        // first did: the track is filled up to there by the clock.
        let second = Capture(producer: feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        second.put(3, frame: 14_400, halfASampleLate: true)
        #expect(!drain(feed, zero, at: 1.1))
        #expect(file.samples.count == 14_400 && file.samples[3_200..<12_800].allSatisfy { $0 == 0 } && file.samples[12_800...].allSatisfy { $0 == 3 })

        // A buffer of the wrong shape (half a sample over): left out, and the next is lined up by the
        // clock where it belongs, not straight after the last; the format is in doubt.
        [UInt8](repeating: 9, count: 3_199).withUnsafeBytes {
            second.producer.put($0, channels: 1, sampleTime: 16_000, hostTime: nil, arrived: zero.0 + ticks(1.1))
        }
        second.put(4, frame: 17_600, halfASampleLate: true)
        #expect(drain(feed, zero, at: 1.3))
        #expect(file.samples.count == 17_600 && file.samples[14_400..<16_000].allSatisfy { $0 == 0 } && file.samples[16_000...].allSatisfy { $0 == 4 })
        #expect(feed.writer.skipped == 0 && !drain(feed, zero, at: 1.4))
    }

    /// Finishing, as the recorder does it: the captures hand over nothing more, what they handed over
    /// before is all written, and only then is the track closed.
    @Test func feedIsDrainedBeforeTheTrackCloses() {
        let (feed, file, zero) = self.feed()
        let capture = Capture(producer: feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        for n in 0..<5 { capture.put(Int16(n + 1), frame: n * 1_600) }
        feed.close()
        capture.put(9, frame: 8_000)
        _ = drain(feed, zero, at: 1)
        feed.writer.close()
        #expect(file.closed && file.samples.count == 8_000 && !file.samples.contains(9) && file.samples.last == 5)
    }

    /// Paused and resumed between drains, as the recorder does (on the writer's queue, after taking
    /// what's there): what arrived before the pause is kept, what arrived during it isn't.
    @Test func feedPausesBetweenTheRightBuffers() {
        let (feed, file, zero) = self.feed()
        let capture = Capture(producer: feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        capture.put(1, frame: 0)
        capture.put(2, frame: 1_600)
        // Paused at 0.25 s: the two buffers that arrived before are written first.
        _ = drain(feed, zero, at: 0.25)
        feed.writer.pause(at: zero.1.addingTimeInterval(0.25))
        capture.put(9, frame: 3_200)
        capture.put(9, frame: 4_800)
        _ = drain(feed, zero, at: 0.5)
        feed.writer.resume(at: zero.1.addingTimeInterval(0.5))
        capture.put(3, frame: 8_000, halfASampleLate: true)
        _ = drain(feed, zero, at: 0.65)
        #expect(!file.samples.contains(9) && file.samples.count == 4_800 && file.samples.suffix(1_600).allSatisfy { $0 == 3 })
        #expect(feed.writer.pauses == [0.2])
    }

    // MARK: - Sleep

    /// `awake` seconds of the host clock after `zero`, the Mac having slept `slept` seconds before then:
    /// the host clock stands still while it sleeps, and the Mac's clock doesn't.
    private func moment(_ zero: (UInt64, Date), awake: Double, slept: Double = 0) -> HostMoment {
        HostMoment(ticks: zero.0 + ticks(awake), date: zero.1.addingTimeInterval(awake + slept), asleep: slept)
    }

    /// The Mac sleeps for a minute mid-call, and the recording is paused as if Pause had been pressed as
    /// it went to sleep: nothing heard after waking is kept, in either track, until it's resumed. What
    /// was heard before the sleep is kept, also by a drain that was under way as the Mac slept and
    /// carries on as it wakes. Resumed, both tracks follow on from before the sleep, in step, with only
    /// the moment the writer took to find the sleep after waking filled with silence; neither the
    /// minute asleep nor the time until Resume takes any. Where it was paused is marked in each.
    @Test func aSleepPausesBothTracks() {
        let zero = (ticks(5_000), Date(timeIntervalSince1970: 1_000))
        let callFile = Memory(), youFile = Memory()
        let call = TrackFeed<Void>(writer: TrackWriter(output: callFile)), you = TrackFeed<Void>(writer: TrackWriter(output: youFile))
        /// Both, as the recorder's writer drains them: at the same moment.
        func drainBoth(awake: Double, slept: Double = 0) {
            for feed in [call, you] {
                _ = feed.drain(at: moment(zero, awake: awake, slept: slept)) { _, _, audio, emit in emit(audio.bindMemory(to: Int16.self)) }
            }
        }
        let callCapture = Capture(producer: call.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        let youCapture = Capture(producer: you.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        for n in 0..<5 {
            callCapture.put(1, frame: n * 1_600)
            youCapture.put(1, frame: n * 1_600)
        }
        drainBoth(awake: 0.55)
        // One more buffer of each arrives, and the Mac sleeps (a moment after 0.6 s awake) before it's written.
        callCapture.put(2, frame: 8_000)
        youCapture.put(2, frame: 8_000)
        // Awake again: the call audio's count starts afresh, and the microphone has been started again.
        let callAgain = Capture(producer: callCapture.producer, zero: zero.0 + ticks(0.6), ticks: ticks)
        let youAgain = Capture(producer: you.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0 + ticks(0.6), ticks: ticks)
        callAgain.put(3, frame: 0)
        youAgain.put(3, frame: 0)

        // A drain that began before the Mac slept, and carries on after it wakes: it takes only what
        // arrived before it began, so what was heard before the sleep is written and nothing after it is.
        drainBoth(awake: 0.61)
        #expect(callFile.samples.count == 9_600 && youFile.samples.count == 9_600)
        #expect(callFile.samples[8_000...].allSatisfy { $0 == 2 } && youFile.samples[8_000...].allSatisfy { $0 == 2 })

        // The first to look after waking finds the minute asleep, and pauses both before taking anything.
        drainBoth(awake: 0.75, slept: 60)
        callAgain.put(4, frame: 1_600)
        youAgain.put(4, frame: 1_600)
        drainBoth(awake: 0.85, slept: 60)
        #expect(callFile.samples.count == 9_600 && youFile.samples.count == 9_600)
        #expect(call.writer.pauses == [0.6] && you.writer.pauses == [0.6])
        // Both tracks' clocks, which are the recording's, stand still at the moment the sleep was found
        // less the minute asleep: as the Mac went to sleep, give or take the moment the writer took to look.
        let later = moment(zero, awake: 0.85, slept: 60).date
        #expect(call.writer.clock.isPaused && you.writer.clock.isPaused && call.writer.clock.time(later) == you.writer.clock.time(later))
        #expect(abs(call.writer.clock.time(later).timeIntervalSince(zero.1) - 0.75) < 0.000_01)

        // Resumed, as the recorder does it (taking what's there first, then both at the same moment).
        drainBoth(awake: 0.9, slept: 60)
        for feed in [call, you] { feed.writer.resume(at: moment(zero, awake: 0.9, slept: 60).date) }
        callAgain.put(5, frame: 4_800, halfASampleLate: true)
        youAgain.put(5, frame: 4_800, halfASampleLate: true)
        drainBoth(awake: 1.05, slept: 60)
        #expect(callFile.samples.count == 12_000 && youFile.samples.count == 12_000,
                "call \(callFile.samples.count), you \(youFile.samples.count)")
        #expect(!callFile.samples.contains(3) && !callFile.samples.contains(4) && !youFile.samples.contains(3) && !youFile.samples.contains(4))
        #expect(callFile.samples[9_600..<10_400].allSatisfy { $0 == 0 } && callFile.samples[10_400...].allSatisfy { $0 == 5 })
        #expect(youFile.samples[9_600..<10_400].allSatisfy { $0 == 0 } && youFile.samples[10_400...].allSatisfy { $0 == 5 })
        #expect(call.writer.pauses == [0.6] && call.writer.skipped == 0 && you.writer.skipped == 0)
        let start = RecordingStart(mic: you.writer, system: call.writer)
        #expect(start.micOffset == 0 && start.systemOffset == 0)
    }

    // MARK: - The Mac's date changed

    /// Two tracks recorded as the recorder does it, by clocks the test moves: `awake` seconds of the
    /// host clock, `slept` seconds asleep, and the Mac's date put `moved` seconds on or back.
    private final class Call {
        let you = TrackFeed<Void>(writer: TrackWriter(output: Memory())), them = TrackFeed<Void>(writer: TrackWriter(output: Memory()))
        let zero: UInt64, start = Date(timeIntervalSince1970: 1_000_000), time: SteadyTime, ticks: (Double) -> UInt64
        var slept = 0.0, moved = 0.0

        init(ticks: @escaping (Double) -> UInt64) {
            self.ticks = ticks
            zero = ticks(5_000)
            time = SteadyTime(ticks: zero, asleep: 0, wall: start)
        }

        func now(_ awake: Double) -> HostMoment {
            time.moment(ticks: zero + ticks(awake), asleep: slept, wall: start.addingTimeInterval(awake + slept + moved))
        }
        func begin(_ feed: TrackFeed<Void>) -> Capture {
            Capture(producer: feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero, ticks: ticks)
        }
        /// Buffers of `value` from one tenth of a second to another, a hundredth each.
        func hear(_ capture: Capture, _ value: Int16, _ tenths: Range<Int>) {
            for n in tenths.lowerBound * 10..<tenths.upperBound * 10 { capture.put(value, frame: n * 160, count: 160, halfASampleLate: true) }
        }
        /// Both tracks are `seconds` long, give or take the one buffer that lining up by the clock can.
        func bothAre(_ seconds: Double) -> Bool { [you, them].allSatisfy { abs($0.writer.elapsed - seconds) < 0.0101 } }
        func drain(_ awake: Double) {
            for feed in [you, them] { _ = feed.drain(at: now(awake)) { _, _, audio, emit in emit(audio.bindMemory(to: Int16.self)) } }
        }
        func setPaused(_ paused: Bool, _ awake: Double) {
            drain(awake)
            for feed in [you, them] { if paused { feed.writer.pause(at: now(awake).date) } else { feed.writer.resume(at: now(awake).date) } }
        }
        func elapsed(_ awake: Double) -> Double {
            RecordingStart(mic: you.writer, system: them.writer).elapsed(by: you.writer.clock, at: now(awake).date)
        }
    }

    /// The Mac's date put an hour on, or back, during a call: the time recorded doesn't jump, a track
    /// that's then started again is filled by as long as that took and no more, and a pause takes none.
    /// The start that's written to files is by the Mac's clock as the first audio arrived.
    @Test(arguments: [3_600.0, -3_600]) func aDateChangeMovesNothing(by change: Double) {
        let call = Call(ticks: ticks)
        let you = call.begin(call.you), them = call.begin(call.them)
        call.hear(you, 1, 0..<10)
        call.hear(them, 1, 0..<10)
        call.drain(1.01)
        call.moved = change
        #expect(abs(call.elapsed(1.1) - 1.09) < 0.001)

        // The microphone is changed, which takes half a second; the call audio carries on.
        call.hear(them, 2, 10..<20)
        call.hear(call.begin(call.you), 2, 15..<20)
        call.drain(2.01)
        #expect(call.bothAre(2))

        // Paused for a second, in which the date is put right again.
        call.setPaused(true, 2.01)
        call.moved = 0
        call.setPaused(false, 3.01)
        #expect(abs(call.elapsed(3.01) - 2) < 0.001)
        let youAgain = call.begin(call.you), themAgain = call.begin(call.them)
        call.hear(youAgain, 3, 31..<50)
        call.hear(themAgain, 3, 31..<50)
        call.drain(5.01)
        #expect(call.bothAre(4))

        let start = RecordingStart(mic: call.you.writer, system: call.them.writer)
        #expect(start.micOffset == 0 && start.systemOffset == 0)
        #expect(abs(start.startedAt!.timeIntervalSince(call.start) - 0.01) < 0.001)
    }

    /// The date changed while the recorder waited for the first audio (on macOS's questions): the
    /// start is written by the Mac's clock as it then was, and the recording still counts from 0.
    @Test(arguments: [3_600.0, -3_600]) func theStartIsByTheMacsClock(moved change: Double) {
        let call = Call(ticks: ticks)
        call.moved = change
        call.hear(call.begin(call.them), 1, 600..<610)
        call.drain(61.01)
        let start = RecordingStart(mic: call.you.writer, system: call.them.writer)
        #expect(abs(start.startedAt!.timeIntervalSince(call.start) - change - 60.01) < 0.001)
        #expect(abs(call.elapsed(61.1) - 1.09) < 0.001)
    }

    /// The Mac sleeps and wakes during a pause, with the date changed meanwhile too: the pause is all
    /// there is, and what's said after Resume follows on in both tracks.
    @Test(arguments: [0, 3_600.0, -3_600]) func aSleepDuringAPauseTakesNoTime(moved change: Double) {
        let call = Call(ticks: ticks)
        let you = call.begin(call.you), them = call.begin(call.them)
        call.hear(you, 1, 0..<10)
        call.hear(them, 1, 0..<10)
        call.setPaused(true, 1.01)
        call.drain(2)
        call.slept = 28_800
        call.moved = change
        call.drain(2.1)
        #expect(abs(call.elapsed(2.1) - 1) < 0.001)
        call.setPaused(false, 3.01)
        // The microphone is a second slow to come back, which is filled; the call audio isn't.
        call.hear(call.begin(call.them), 2, 31..<50)
        call.hear(call.begin(call.you), 2, 41..<50)
        call.drain(5.01)
        #expect(call.bothAre(3))
        #expect(call.you.writer.pauses == [1] && call.them.writer.pauses == [1])
    }

    /// Put back an hour, the date doesn't keep a capture that has stopped from being started again;
    /// put on an hour, it doesn't use up the ten minutes the recorder gives an Oatcake that's gone.
    @Test func aDateChangeDoesntMisleadTheChecks() {
        let call = Call(ticks: ticks)
        let started = call.now(1).date, gone = RecorderSurroundings(folderExists: true, ownerIsRunning: false, freeSpace: nil)
        var watch = RecorderWatch()
        #expect(watch.look(at: gone, now: call.now(1).date) == .carryOn)
        call.moved = -3_600
        #expect(CaptureCheck.needsRestart(running: true, changed: false, startedAt: started, lastBuffer: call.now(10).date(of: call.zero + ticks(5)), now: call.now(10).date))
        call.moved = 3_600
        #expect(watch.look(at: gone, now: call.now(10).date) == .carryOn)
        #expect(watch.look(at: gone, now: call.now(602).date) == .finish(.oatcakeGone))
    }

    // MARK: - Counting that starts again

    /// A capture whose device starts its count again without being started again itself: when that
    /// took a while, the track is lined up by the clock, not left short by as long.
    @Test func aRestartedCountIsLinedUpByTheClock() {
        let (feed, file, zero) = self.feed()
        let capture = Capture(producer: feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2), zero: zero.0, ticks: ticks)
        for n in 0..<5 { capture.put(1, frame: n * 1_600, halfASampleLate: true) }
        #expect(!drain(feed, zero, at: 0.51))
        // A second and a half later it's back, counting from 0. Its first buffer ends two seconds after
        // the track's first did, which is how the clock lines a track up.
        let again = Capture(producer: capture.producer, zero: zero.0 + ticks(2), ticks: ticks)
        for n in 0..<5 { again.put(2, frame: n * 1_600, halfASampleLate: true) }
        #expect(drain(feed, zero, at: 2.51))
        #expect(file.samples.count == 38_400 && file.samples[8_000..<30_400].allSatisfy { $0 == 0 } && file.samples[30_400...].allSatisfy { $0 == 2 })
        // Filled by the clock, which isn't counted as skipped, as for any other start.
        #expect(feed.writer.skipped == 0)
    }

    /// Restarts too short to matter one by one are made up for once they come to a tenth of a second.
    @Test func shortRestartsDontAddUp() {
        let (feed, file, zero) = self.feed()
        let producer = feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2)
        for n in 0..<50 {
            // A tenth of a second of audio, then 40 ms of none, and the count from 0 again.
            Capture(producer: producer, zero: zero.0 + ticks(0.14 * Double(n)), ticks: ticks).put(1, frame: 0, halfASampleLate: true)
        }
        _ = drain(feed, zero, at: 8)
        // The last buffer ended this long after the first did.
        let behind = 49 * 0.14 - feed.writer.elapsed
        #expect(behind > -0.001 && behind < 0.1 && file.samples.count > 80_000, "\(behind) s behind")
    }

    /// Stamps that say the count started again, from a device whose audio is all there: nothing is
    /// put into it, however its host-clock stamps and its buffers' arrivals waver.
    @Test func waveringStampsAreNotAGap() {
        let (feed, file, zero) = self.feed()
        let producer = feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2)
        let samples = [Int16](repeating: 1, count: 160)
        var doubts = 0
        for n in 0..<500 {
            // Up to 60 ms late, and stamped as if by another clock.
            let wavers = Double([0, 13, 60, 2, 31, 7][n % 6]) / 1_000, end = Double(n + 1) / 100
            samples.withUnsafeBytes {
                producer.put($0, channels: 1, sampleTime: Double(n * 160), hostTime: zero.0 + ticks(end + wavers), arrived: zero.0 + ticks(end + wavers))
            }
            if drain(feed, zero, at: end + wavers) { doubts += 1 }
        }
        #expect(doubts > 100 && file.samples.count == 80_000 && !file.samples.contains(0))
    }

    /// A device that runs a little slow, for long enough to end up 0.3 s behind the clock (as 50 parts
    /// in a million does in an hour and forty minutes): nothing is put into the track on the way, and
    /// when the device's count does start again the track is lined up by the clock, drift and all.
    @Test func driftIsNotAGap() {
        let (feed, file, zero) = self.feed(capacity: 1 << 20)
        let producer = feed.begin((), sampleRate: 16_000, channels: 1, bytesPerFrame: 2)
        let second = [Int16](repeating: 1, count: 16_000), slow = 1.000_5
        func put(_ sampleTime: Double, endingAt end: Double) {
            second.withUnsafeBytes {
                producer.put($0, channels: 1, sampleTime: sampleTime, hostTime: zero.0 + ticks(end - slow), arrived: zero.0 + ticks(end + 0.5 / 16_000))
            }
            _ = drain(feed, zero, at: end + 0.01)
        }
        for n in 0..<600 { put(Double(n * 16_000), endingAt: Double(n + 1) * slow) }
        #expect(file.samples.count == 600 * 16_000 && !file.samples.contains(0))
        // Two seconds without any audio, and it counts from 0.
        put(0, endingAt: 600 * slow + 3)
        #expect(abs(feed.writer.elapsed - (599 * slow + 3)) < 0.001 && feed.writer.skipped == 0)
    }

    /// A host-clock stamp told by the Mac's clock, before and after the moment it's told from.
    @Test func hostMomentsTellTheTime() {
        let now = HostMoment(ticks: ticks(100), date: Date(timeIntervalSince1970: 1_000))
        #expect(abs(now.date(of: ticks(99.5)).timeIntervalSince1970 - 999.5) < 0.000_01)
        #expect(abs(now.date(of: ticks(100.25)).timeIntervalSince1970 - 1_000.25) < 0.000_01)
        #expect(now.date(of: now.ticks) == now.date)
    }
}
