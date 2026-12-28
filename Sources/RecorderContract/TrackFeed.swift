// How audio gets from Core Audio's IO thread to a track's file. The IO thread has a deadline: a cycle
// it doesn't finish in time is lost. So all it does with a buffer is copy it into memory set aside
// beforehand (AudioRing) and return: nothing is allocated there, no lock taken, no Objective-C called
// and nothing written to disk. A writer, on a queue of its own, takes what's there a few times a
// second, converts it and writes it (TrackFeed.drain), as fast or as slowly as the disk lets it.

import Foundation
import Synchronization

/// What a capture says about a buffer it hands over. Copied byte for byte into the ring, just before
/// the buffer's audio, so it can only hold plain values.
public struct AudioChunk: Equatable, Sendable {
    /// Which start of the capture it came from, and so which format it's in (TrackFeed.begin).
    public var generation: Int
    public var frames: Int
    /// Bytes of audio that follow it in the ring.
    public var bytes: Int
    /// Core Audio's stamp for its first frame (BufferTime): the device's count, and the host clock in ticks.
    public var sampleTime: Double?
    public var hostTime: UInt64?
    /// When the capture was handed it, by the host clock: when its last sample was heard.
    public var arrived: UInt64
    /// Frames the capture had no room for just before it (the writer had fallen behind).
    public var droppedBefore: Int
    /// Whether buffers just before it were left out for not fitting the capture's format.
    public var misfitBefore: Bool

    public init(generation: Int = 0, frames: Int = 0, bytes: Int = 0, sampleTime: Double? = nil, hostTime: UInt64? = nil,
                arrived: UInt64 = 0, droppedBefore: Int = 0, misfitBefore: Bool = false) {
        self.generation = generation
        self.frames = frames
        self.bytes = bytes
        self.sampleTime = sampleTime
        self.hostTime = hostTime
        self.arrived = arrived
        self.droppedBefore = droppedBefore
        self.misfitBefore = misfitBefore
    }
}

/**
 * A fixed amount of memory that one thread puts chunks into and one other thread takes them out of,
 * oldest first, round and round. Neither waits for the other: each only moves its own count of bytes
 * (put, or taken), and reads the other's. A chunk goes in whole or not at all, so when the writer has
 * fallen so far behind that there's no room, the capture knows exactly what it couldn't keep.
 *
 * Should a second thread put while one already is (a capture's old start still finishing its last
 * cycle as the new one begins), its chunk is refused as if there were no room, rather than either
 * waiting for the other.
 *
 * Each chunk and its audio take a whole number of 16-byte steps, in memory that starts on one and is a
 * whole number of them long, so every chunk's audio starts on a 16-byte boundary: the converter reads
 * it in place as 32-bit floats, which mustn't straddle one.
 */
public final class AudioRing: @unchecked Sendable {
    public let capacity: Int
    private let storage: UnsafeMutableRawPointer
    /// Bytes ever put in, moved only by the putting thread, and ever taken out, moved only by the taking one.
    private let putCount = Atomic<Int>(0)
    private let takenCount = Atomic<Int>(0)
    private let putting = Atomic<Bool>(false)
    private static let step = 16
    private static func whole(_ bytes: Int) -> Int { (bytes + step - 1) / step * step }
    private static let header = whole(MemoryLayout<AudioChunk>.size)
    /// Where a chunk whose audio runs past the end of the storage is put back together. The taker's own.
    private var joined = UnsafeMutableRawBufferPointer(start: nil, count: 0)

    /// Bytes a chunk with `audio` bytes of audio takes up in the ring.
    public static func space(for audio: Int) -> Int { header + whole(audio) }

    /// `capacity` is rounded up to a whole number of 16-byte steps.
    public init(capacity: Int) {
        self.capacity = Self.whole(capacity)
        storage = .allocate(byteCount: self.capacity, alignment: Self.step)
        // Written through once now, so the system has given it real memory before the audio thread first touches it.
        storage.initializeMemory(as: UInt8.self, repeating: 0, count: self.capacity)
    }

    deinit {
        storage.deallocate()
        joined.deallocate()
    }

    /// Bytes waiting to be taken.
    public var used: Int { putCount.load(ordering: .acquiring) - takenCount.load(ordering: .acquiring) }

    /// The putting thread: copies the chunk and its audio in, or nothing at all when there isn't room
    /// for both. Only copies: it's safe on Core Audio's IO thread.
    public func put(_ chunk: AudioChunk, _ audio: UnsafeRawBufferPointer) -> Bool {
        var chunk = chunk
        chunk.bytes = audio.count
        let size = Self.space(for: audio.count)
        guard putting.compareExchange(expected: false, desired: true, ordering: .acquiring).exchanged else { return false }
        defer { putting.store(false, ordering: .releasing) }
        let put = putCount.load(ordering: .relaxed)
        // Acquiring: whatever the taker has given back, it has finished reading.
        guard size <= capacity - (put - takenCount.load(ordering: .acquiring)) else { return false }
        withUnsafeBytes(of: chunk) { copy(in: $0, at: put) }
        copy(in: audio, at: put + Self.header)
        // Releasing: the taker sees the bytes before it sees the count that says they're there.
        putCount.store(put + size, ordering: .releasing)
        return true
    }

    /// The taking thread: hands the oldest chunk and its audio to `body`, then gives their room back.
    /// The audio is only there during `body`. False when there's nothing to take, or when the oldest
    /// arrived after `latest` (host-clock ticks), which leaves it there.
    @discardableResult
    public func take(arrivedBy latest: UInt64 = .max, _ body: (AudioChunk, UnsafeRawBufferPointer) -> Void) -> Bool {
        let taken = takenCount.load(ordering: .relaxed)
        guard putCount.load(ordering: .acquiring) - taken >= Self.header else { return false }
        var chunk = AudioChunk()
        withUnsafeMutableBytes(of: &chunk) { copy(out: $0, from: taken) }
        guard chunk.arrived <= latest else { return false }
        let start = (taken + Self.header) % capacity
        if start + chunk.bytes <= capacity {
            body(chunk, UnsafeRawBufferPointer(start: storage + start, count: chunk.bytes))
        } else {
            if joined.count < chunk.bytes {
                joined.deallocate()
                joined = .allocate(byteCount: chunk.bytes, alignment: Self.step)
            }
            let audio = UnsafeMutableRawBufferPointer(rebasing: joined[..<chunk.bytes])
            copy(out: audio, from: taken + Self.header)
            body(chunk, UnsafeRawBufferPointer(audio))
        }
        // Releasing: the putter can't write over the audio until `body` is done with it.
        takenCount.store(taken + Self.space(for: chunk.bytes), ordering: .releasing)
        return true
    }

    private func copy(in bytes: UnsafeRawBufferPointer, at position: Int) {
        guard let from = bytes.baseAddress, !bytes.isEmpty else { return }
        let start = position % capacity
        let first = min(bytes.count, capacity - start)
        (storage + start).copyMemory(from: from, byteCount: first)
        if first < bytes.count { storage.copyMemory(from: from + first, byteCount: bytes.count - first) }
    }

    private func copy(out bytes: UnsafeMutableRawBufferPointer, from position: Int) {
        guard let to = bytes.baseAddress, !bytes.isEmpty else { return }
        let start = position % capacity
        let first = min(bytes.count, capacity - start)
        to.copyMemory(from: storage + start, byteCount: first)
        if first < bytes.count { (to + first).copyMemory(from: storage, byteCount: bytes.count - first) }
    }
}

/**
 * One start of a capture: its IO block hands each buffer to the track's writer through `put`. Made on
 * the main queue before the capture starts; after that the IO thread puts and the main queue only
 * reads what it has counted.
 */
public final class ChunkProducer: @unchecked Sendable {
    private let ring: AudioRing
    public let generation: Int
    /// The shape of a buffer in this capture's format: what isn't this shape isn't kept.
    public let channels: Int
    public let bytesPerFrame: Int
    public let sampleRate: Double
    private let accepting = Atomic<Bool>(true)
    private let lastArrived = Atomic<UInt64>(0)
    /// Frames there was no room for: all of them, and those since the last chunk that was put.
    private let droppedFrames = Atomic<Int>(0)
    private let droppedSince = Atomic<Int>(0)
    private let misfits = Atomic<Int>(0)
    private let misfitSince = Atomic<Bool>(false)

    init(ring: AudioRing, generation: Int, channels: Int, bytesPerFrame: Int, sampleRate: Double) {
        self.ring = ring
        self.generation = generation
        self.channels = channels
        self.bytesPerFrame = bytesPerFrame
        self.sampleRate = sampleRate
    }

    /**
     * The IO block's whole job: copies the buffer into the ring. One whose shape doesn't fit the
     * format is left out (and the writer lines the track up by the clock at the next one); one there's
     * no room for is counted, and that time is filled with silence before the next one that fits.
     */
    public func put(_ audio: UnsafeRawBufferPointer, channels: Int, sampleTime: Double?, hostTime: UInt64?, arrived: UInt64) {
        guard accepting.load(ordering: .relaxed) else { return }
        // Audio arriving at all shows the capture is alive, whatever's done with it.
        lastArrived.store(arrived, ordering: .relaxed)
        guard !audio.isEmpty else { return }
        guard channels == self.channels, bytesPerFrame > 0, audio.count % bytesPerFrame == 0 else {
            leaveOut(arrived: arrived)
            return
        }
        let frames = audio.count / bytesPerFrame
        // Taken rather than read: what was dropped is carried by one chunk, or filled as the recording
        // finishes (takeDropped), never both.
        let droppedBefore = droppedSince.exchange(0, ordering: .relaxed)
        let chunk = AudioChunk(generation: generation, frames: frames, bytes: audio.count, sampleTime: sampleTime, hostTime: hostTime,
                               arrived: arrived, droppedBefore: droppedBefore, misfitBefore: misfitSince.load(ordering: .relaxed))
        if ring.put(chunk, audio) {
            misfitSince.store(false, ordering: .relaxed)
        } else {
            droppedSince.add(droppedBefore + frames, ordering: .relaxed)
            droppedFrames.add(frames, ordering: .relaxed)
        }
    }

    /// The writer, as the recording finishes: frames dropped since the last chunk that went in, which
    /// no chunk will carry now. Taken, so they're filled once.
    func takeDropped() -> Int { droppedSince.exchange(0, ordering: .relaxed) }

    /// The IO block was handed something that isn't in this capture's format (a list of buffers of
    /// another shape): it isn't kept, and the track is lined up by the clock at the next buffer that is.
    public func leaveOut(arrived: UInt64) {
        guard accepting.load(ordering: .relaxed) else { return }
        lastArrived.store(arrived, ordering: .relaxed)
        misfits.add(1, ordering: .relaxed)
        misfitSince.store(true, ordering: .relaxed)
    }

    /// Nothing more is put: the recording is finishing, and what's arrived up to now is all it keeps.
    public func close() { accepting.store(false, ordering: .relaxed) }

    /// When audio last arrived, in host-clock ticks; nil before any has.
    public var lastArrival: UInt64? {
        let ticks = lastArrived.load(ordering: .relaxed)
        return ticks == 0 ? nil : ticks
    }

    /// Seconds of audio there was no room for.
    public var dropped: Double { sampleRate > 0 ? Double(droppedFrames.load(ordering: .relaxed)) / sampleRate : 0 }

    /// Buffers left out so far for not fitting the format.
    public var misfitCount: Int { misfits.load(ordering: .relaxed) }
}

/// A moment by the clocks the recorder reads, to tell from a chunk's host-clock stamp when it arrived,
/// and how long the Mac had slept by then (SleepClock).
public struct HostMoment: Sendable {
    public var ticks: UInt64
    /// By the recorder's own time (SteadyTime), which everything in a recording is timed and lined up by.
    public var date: Date
    /// By the Mac's clock, which can be changed at any moment: only for the times written to files.
    public var wall: Date
    public var asleep: Double

    public init(ticks: UInt64, date: Date, asleep: Double = 0, wall: Date? = nil) {
        self.ticks = ticks
        self.date = date
        self.wall = wall ?? date
        self.asleep = asleep
    }

    public static var now: HostMoment { SteadyTime.recorder.moment(ticks: mach_absolute_time(), asleep: SleepClock.asleep, wall: Date()) }

    /// When something stamped `ticks` happened, by the recorder's own time.
    public func date(of ticks: UInt64) -> Date { date.addingTimeInterval(seconds(to: ticks)) }

    /// The same by the Mac's clock, as it's set now.
    public func wall(of ticks: UInt64) -> Date { wall.addingTimeInterval(seconds(to: ticks)) }

    private func seconds(to ticks: UInt64) -> Double {
        ticks <= self.ticks ? -HostClock.seconds(self.ticks - ticks) : HostClock.seconds(ticks - self.ticks)
    }
}

/**
 * The recorder's own time: the Mac's clock as it was when the recorder started, moved on from there by
 * the host clock and the time asleep. Changing the date, by hand or by a time server, doesn't move it:
 * by the Mac's clock, an hour's change mid-call would be an hour's silence in whichever track was next
 * lined up. It counts the time the Mac sleeps, as the Mac's clock does, because a sleep is taken out
 * of the recording by its length (TrackWriter.pauseForSleep).
 */
public struct SteadyTime: Sendable {
    /// This process's.
    static let recorder = SteadyTime(ticks: mach_absolute_time(), asleep: SleepClock.asleep, wall: Date())
    private let start: (seconds: Double, wall: Date)

    public init(ticks: UInt64, asleep: Double, wall: Date) {
        start = (HostClock.seconds(ticks) + asleep, wall)
    }

    /// The moment the three clocks read.
    public func moment(ticks: UInt64, asleep: Double, wall: Date) -> HostMoment {
        HostMoment(ticks: ticks, date: start.wall.addingTimeInterval(HostClock.seconds(ticks) + asleep - start.seconds), asleep: asleep, wall: wall)
    }
}

/**
 * A track's way in: its ring, the starts of its capture that put into it (each in a format of its
 * own, of type `Format`), and the writer side that takes from it. The writer side (drain) runs on one
 * queue only, which is also where the recording is paused, resumed and finished from (by running on
 * it), so those land between the right chunks.
 */
public final class TrackFeed<Format>: @unchecked Sendable {
    public let writer: TrackWriter
    private let ring: AudioRing
    private let lock = NSLock()
    private var starts: [(producer: ChunkProducer, format: Format)] = []
    private var closed = false
    // The writer side's own.
    private var trail = BufferTrail()
    private var lastGeneration: Int?
    private var misfitsSeen = 0
    /// Seconds of silence owed to the track for what was skipped or dropped before chunks that gave no
    /// samples (the converter failed, say), and for those chunks themselves: filled before the next
    /// that does. A chunk that gave nothing is owed as dropped audio is, which no key counts.
    private var owed = (skipped: 0.0, dropped: 0.0)
    private var sleep: SleepWatch

    /// 4 MiB holds more than 20 seconds of a 48 kHz mono capture in 32-bit floats, more than 5 of an
    /// eight-channel one: what's taken a few times a second needs only a sliver of it, and the rest is
    /// there for a disk that stalls. `asleep` is SleepClock.asleep as the recording starts, which the
    /// first drain otherwise takes note of.
    public init(writer: TrackWriter, capacity: Int = 4 << 20, asleep: Double? = nil) {
        self.writer = writer
        ring = AudioRing(capacity: capacity)
        sleep = SleepWatch(asleep: asleep)
    }

    /// The main queue, as a capture starts: what its IO block puts with the producer returned is read
    /// in `format`, whose buffers have `channels` and `bytesPerFrame`. The first of its chunks the
    /// writer takes lines the track up by the clock, as after any change of source.
    public func begin(_ format: Format, sampleRate: Double, channels: Int, bytesPerFrame: Int) -> ChunkProducer {
        lock.withLock {
            let producer = ChunkProducer(ring: ring, generation: starts.count, channels: channels, bytesPerFrame: bytesPerFrame, sampleRate: sampleRate)
            starts.append((producer, format))
            return producer
        }
    }

    private var current: ChunkProducer? { lock.withLock { starts.last?.producer } }

    /// When audio last arrived from the capture's latest start, in host-clock ticks.
    public var lastArrival: UInt64? { current?.lastArrival }

    /// Seconds of audio there was no room for, in every start of the capture.
    public var dropped: Double { lock.withLock { starts.reduce(0) { $0 + $1.producer.dropped } } }

    /// The recording is finishing: what arrives from now on isn't kept, and the drain that empties the
    /// ring fills what was lost at the end.
    public func close() {
        lock.withLock {
            closed = true
            starts.forEach { $0.producer.close() }
        }
    }

    /**
     * The writer: takes every chunk in the ring, oldest first, and writes it to the track through
     * `convert`, which is given the chunk, its format and its audio and hands back 16 kHz mono
     * samples (as often as it has any). Before a chunk, the track is lined up by the clock when it's
     * from a new start of the capture or comes after buffers that were left out, and if it has fallen
     * behind when the stamps start again (TrackWriter.suspectGap); what a cycle the
     * Mac skipped, or what there was no room for, is filled with silence. `now` is when the drain
     * began: it tells when each chunk arrived from its host-clock stamp, by the recorder's own time,
     * and only what arrived by then is taken. Says whether the format should be looked at now: the
     * stamps went back or changed rate (BufferGap.restarted), or buffers didn't fit it.
     *
     * A sleep pauses the recording (TrackWriter.pauseForSleep). It's looked for first, so that a drain
     * after waking pauses before it takes anything; and only what arrived by `now` is taken, so that a
     * drain already under way as the Mac went to sleep, which carries on as it wakes, takes nothing
     * heard after waking either. What arrived after the last drain before the sleep began goes with
     * the pause: as a rule no more than the moment between two drains.
     */
    public func drain(at now: HostMoment, convert: (AudioChunk, Format, UnsafeRawBufferPointer, (UnsafeBufferPointer<Int16>) -> Void) -> Void) -> Bool {
        var doubt = false
        if let slept = sleep.look(asleep: now.asleep) { writer.pauseForSleep(slept, at: now.date) }
        while ring.take(arrivedBy: now.ticks, { chunk, audio in
            guard let start = lock.withLock({ starts.indices.contains(chunk.generation) ? starts[chunk.generation] : nil }) else { return }
            let rate = start.producer.sampleRate
            let dropped = Double(chunk.droppedBefore) / rate
            var skipped = 0.0
            if chunk.generation != lastGeneration {
                // A capture started again: lined up by the clock, which covers anything lost meanwhile.
                writer.markGap()
                trail = BufferTrail()
                lastGeneration = chunk.generation
                owed = (0, 0)
            } else if chunk.misfitBefore {
                writer.markGap()
            }
            let gap = trail.follow(BufferTime(sampleTime: chunk.sampleTime, hostTime: chunk.hostTime.map(HostClock.seconds),
                                              frames: chunk.frames, sampleRate: rate))
            switch gap {
            case .missing(let missing):
                // What there was no room for shows in the stamps too: only the rest was skipped.
                skipped = max(0, missing - dropped)
            case .restarted:
                writer.suspectGap()
                doubt = true
            case .none:
                break
            }
            let arrived = now.date(of: chunk.arrived), wall = now.wall(of: chunk.arrived)
            owed.skipped += skipped
            owed.dropped += dropped
            var gave = false
            convert(chunk, start.format, audio) { samples in
                gave = true
                writer.append(samples, at: arrived, wall: wall, skipped: owed.skipped, dropped: owed.dropped)
                // Filled once, before the first samples this chunk gives. A chunk that gives none
                // leaves it owed to the next that does.
                owed = (0, 0)
            }
            // Nothing at all from it (its conversion failed): its own length is owed too, or the track
            // would come up short by it. A chunk that gives an empty buffer isn't one of these: a
            // converter that changes the rate can hold a sliver back and give it with the next.
            if !gave { owed.dropped += Double(chunk.frames) / rate }
        }) {}
        // Finishing: no chunk will come now to carry what was dropped since the last one, or what's
        // owed, so it's filled at the end, as it would have been before another chunk. Not while chunks
        // that arrived after `now` still wait in the ring: the fill would land before them.
        if ring.used == 0, let generation = lastGeneration,
           let following = lock.withLock({ closed && starts.indices.contains(generation) ? starts[generation].producer : nil }) {
            owed.dropped += Double(following.takeDropped()) / following.sampleRate
            writer.fill(skipped: owed.skipped, dropped: owed.dropped)
            owed = (0, 0)
        }
        let misfits = lock.withLock { starts.reduce(0) { $0 + $1.producer.misfitCount } }
        if misfits != misfitsSeen {
            misfitsSeen = misfits
            doubt = true
        }
        return doubt
    }
}
