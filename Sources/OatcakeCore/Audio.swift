import AVFoundation
import FluidAudio
import Foundation

public let sampleRate = recorderSampleRate

/**
 * A raw 16 kHz mono PCM16 track, mapped rather than read. Its samples are made floats (twice the
 * size) when they're wanted, and only as many as are: an hour of a track is about 115 MB as samples
 * and 230 MB as floats, so analysing a call never holds a track's floats whole. Voice detection reads
 * it a window at a time (`detected`), the speech model a stretch of speech at a time, and the voice
 * model a window at a time (AudioSampleSource).
 */
struct PcmFile {
    private let data: Data

    /// Throws when the file can't be read: a track that isn't there isn't silence.
    init(_ url: URL) throws {
        data = try Data(contentsOf: url, options: .alwaysMapped)
    }

    var count: Int { data.count / 2 }

    /// Every sample, as floats in [-1, 1].
    func samples() -> [Float] { floats(data) }

    /// `count` samples from sample `first` on, as floats in [-1, 1]: fewer where the track ends first.
    func samples(from first: Int, count wanted: Int) -> [Float] {
        let from = max(0, min(count, first))
        let to = max(from, min(count, first + max(0, wanted)))
        return floats(data[(data.startIndex + from * 2)..<(data.startIndex + to * 2)])
    }

    /// The samples between two times in seconds, clamped to the track.
    func samples(_ start: Double, _ end: Double) -> [Float] {
        let from = max(0, min(count, Int((start * Double(sampleRate)).rounded(.down))))
        let to = max(from, min(count, Int((end * Double(sampleRate)).rounded(.up))))
        return floats(data[(data.startIndex + from * 2)..<(data.startIndex + to * 2)])
    }
}

/// What FluidAudio's voice model reads: the same floats as `samples()`, a window at a time, so telling
/// voices apart doesn't need the whole track as floats. Out-of-range reads are handled as its own
/// ArrayAudioSampleSource handles them (an offset before the start counts from it, nothing is written
/// past the end), so it can't tell the two apart.
extension PcmFile: AudioSampleSource {
    var sampleCount: Int { count }

    func copySamples(into destination: UnsafeMutablePointer<Float>, offset: Int, count wanted: Int) throws {
        let from = max(0, offset)
        guard wanted > 0, from < count else { return }
        let n = min(count - from, wanted)
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for i in 0..<n { destination[i] = Float(Int16(littleEndian: samples[from + i])) / 32768 }
        }
    }
}

/// Reads a raw 16 kHz mono PCM16 file into floats in [-1, 1].
func readPcm(_ url: URL) throws -> [Float] { try PcmFile(url).samples() }

/// PCM16 samples, little-endian, as floats in [-1, 1].
private func floats(_ data: Data) -> [Float] {
    data.withUnsafeBytes { raw in raw.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32768 } }
}

/// The samples of a raw PCM16 file from one sample onwards, `count` at most: what a recording still
/// being written has gained since. Nothing when the file isn't there yet.
func readPcm(_ url: URL, fromSample: Int, count: Int? = nil) -> [Float] {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
    defer { try? handle.close() }
    guard (try? handle.seek(toOffset: UInt64(fromSample) * 2)) != nil else { return [] }
    let data: Data?
    if let count { data = try? handle.read(upToCount: count * 2) } else { data = try? handle.readToEnd() }
    return data.map(floats) ?? []
}

/// The samples between two times in seconds, clamped to the track.
func slice(_ samples: [Float], _ start: Double, _ end: Double) -> ArraySlice<Float> {
    let from = max(0, min(samples.count, Int((start * Double(sampleRate)).rounded(.down))))
    let to = max(from, min(samples.count, Int((end * Double(sampleRate)).rounded(.up))))
    return samples[from..<to]
}

/// Writes floats as a 16 kHz mono PCM16 WAV file (the review screen's clips).
func writeWav(_ url: URL, _ samples: ArraySlice<Float>) throws {
    var data = Data(capacity: 44 + samples.count * 2)
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    data.append(contentsOf: Array("RIFF".utf8))
    u32(UInt32(36 + samples.count * 2))
    data.append(contentsOf: Array("WAVEfmt ".utf8))
    u32(16)
    u16(1) // PCM
    u16(1) // mono
    u32(UInt32(sampleRate))
    u32(UInt32(sampleRate * 2))
    u16(2)
    u16(16)
    data.append(contentsOf: Array("data".utf8))
    u32(UInt32(samples.count * 2))
    for s in samples {
        u16(UInt16(bitPattern: Int16((max(-1, min(1, s)) * 32767).rounded())))
    }
    try data.write(to: url)
}

/// How long a recording's audio runs, in seconds: to the end of whichever track ends later, each placed
/// where meta.json says it starts. Time spent paused isn't in it. nil when neither track can be read.
func recordedLength(_ dir: URL) -> Double? {
    let meta = tryJSON(RecorderMeta.self, dir.appendingPathComponent(RecorderFile.meta))
    let ends = [(RecorderFile.micTrack, meta?.micOffset ?? 0), (RecorderFile.systemTrack, meta?.systemOffset ?? 0)].compactMap { name, offset -> Double? in
        guard let bytes = (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(name).path))?[.size] as? Int64, bytes >= 2 else { return nil }
        return max(0, offset.isFinite ? offset : 0) + Double(bytes / 2) / Double(sampleRate)
    }
    return ends.max()
}

/**
 * A recording's two tracks as one file to listen to: mixed to mono, each placed where meta.json
 * says it starts, as AAC in an .m4a. Read and written half a minute at a time, so an afternoon's
 * call isn't held in memory, and under another name until it's whole. `earlier`: a later part of a
 * meeting carried on (appendAudio) that couldn't be joined on (joinAudio), the meeting's audio so
 * far, which goes first, cut or with silence after it to `start` seconds, where the part's tracks
 * start; the file then takes its place.
 */
func exportAudio(recording dir: URL, to file: URL, after earlier: AVAudioFile? = nil, at start: Double = 0) throws {
    let part = try PartTracks(dir, at: start)
    defer { part.close() }
    // The meeting's audio so far is read as it was written: one channel, at the tracks' rate.
    if let earlier, earlier.processingFormat.sampleRate != Double(sampleRate) || earlier.processingFormat.channelCount != 1 {
        throw OatcakeError("The meeting’s audio.m4a isn’t in the form Oatcake writes, so this part’s audio couldn’t be added to it.")
    }
    let before = earlier.map { Int(min(Int64(part.first), $0.length)) } ?? 0

    removeUnfinishedCopies(of: file)
    let tmp = unfinishedCopy(of: file)
    do {
        let writer = try aacWriter(tmp)
        try part.write(into: writer, after: earlier, before: before)
        writer.close()
        if let earlier {
            earlier.close()
            _ = try FileManager.default.replaceItemAt(file, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: file)
        }
    } catch {
        try? FileManager.default.removeItem(at: tmp)
        throw error
    }
}

/**
 * A later part of a meeting carried on, put on the end of the meeting's audio.m4a, so a time in the
 * transcript is the same time in the file: what's there is cut, or has silence after it, to `start`
 * seconds, where the part starts, and the part's audio follows. A meeting with no audio.m4a (its
 * first part's audio wasn't kept) gets silence until then. Nothing is done when the file already runs
 * on well into the part: the part is in it (tidying was cut short after writing it). Within a few
 * seconds of where it starts, it's the parts before it, whose length and the clock's can differ a little.
 *
 * Joined on as it is when it can be (joinAudio); otherwise, or if that goes wrong, made again whole
 * (exportAudio), which says what's wrong when it's wrong for that too.
 */
func appendAudio(recording dir: URL, to file: URL, at start: Double) throws {
    let earlier = FileManager.default.exists(file) ? try AVAudioFile(forReading: file) : nil
    let into = min(5, (recordedLength(dir) ?? 0) / 2)
    if let earlier, Double(earlier.length) / earlier.processingFormat.sampleRate > start + into { return }
    if (try? joinAudio(recording: dir, to: file, at: start)) == true { return }
    try exportAudio(recording: dir, to: file, after: earlier, at: start)
}

/**
 * appendAudio without decoding what's there and encoding it again: the AAC packets of the meeting's
 * audio so far are copied as they are, then packets of silence (which are all alike) to near where
 * the part starts, then the part's own, encoded as exportAudio would. Its time goes on the part alone,
 * and what's there loses nothing however many parts follow.
 *
 * AAC puts 2,112 samples of nothing (its priming) before a stream's first sample. The file says to
 * skip those at its start, but there's no saying so in the middle: the part's priming stays in, just
 * after the packets before it, and the part is encoded from where its priming ends, so each of its
 * samples still lands where the part's tracks put it. That priming has to fall where the meeting's
 * audio is silent anyway, so the audio so far has to end at least 0.13–0.2 s (its last packet's
 * padding, then the priming) before the part starts. When it doesn't, or runs on into the part (it
 * would be cut), or isn't AAC as Oatcake writes it, nothing is changed and it's false: the whole has
 * to be made again.
 */
func joinAudio(recording dir: URL, to file: URL, at start: Double) throws -> Bool {
    // carriedOnStart starts a part where the audio before it lets it be joined, there or still to come (meetingAudioTakesAPartFrom).
    let part = try PartTracks(dir, at: start)
    defer { part.close() }
    let fm = FileManager.default
    var earlier = fm.exists(file) ? try AacPackets(reading: file) : nil
    let replacing = earlier != nil
    if let earlier {
        guard try earlier.isOatcakes, try earlier.table.mNumberValidFrames <= part.first else { return false }
    }
    // The part's priming goes where the packets so far end, so its first sample comes as many samples
    // in as those packets hold (the priming the file skips at its start is the same length as the
    // part's: that's checked once the part is encoded).
    let frames = Int(AacPackets.frames)
    let packetsSoFar = Int(try earlier?.packets ?? 0)
    guard part.start >= packetsSoFar * frames else { return false }
    let silent = (part.start - packetsSoFar * frames) / frames
    let from = (packetsSoFar + silent) * frames

    removeUnfinishedCopies(of: file)
    let (encodedFile, silenceFile, joinedFile) = (unfinishedCopy(of: file), unfinishedCopy(of: file), unfinishedCopy(of: file))
    defer { [encodedFile, silenceFile, joinedFile].forEach { try? fm.removeItem(at: $0) } }
    let writer = try aacWriter(encodedFile)
    try part.write(into: writer, from: from)
    writer.close()
    let encoded = try AacPackets(reading: encodedFile)
    let priming = Int(try (earlier ?? encoded).table.mPrimingFrames)
    guard try encoded.isOatcakes, try encoded.table.mPrimingFrames == priming else { return false }
    let silence = silent > 0 ? try silentPacket(silenceFile) : []
    guard silent == 0 || !silence.isEmpty else { return false }

    let joined = try AacPackets(writing: joinedFile, like: earlier ?? encoded)
    var at: Int64 = 0
    try earlier?.copy(to: joined, at: &at)
    try joined.write(silence, times: silent, at: &at)
    try encoded.copy(to: joined, at: &at)
    let remainder = Int(at) * frames - priming - part.total
    guard try remainder == encoded.table.mRemainderFrames else { return false }
    try joined.finish(priming: priming, frames: part.total, remainder: remainder)
    // As the player, and the next part, will read it.
    guard try AVAudioFile(forReading: joinedFile).length == part.total else { return false }
    earlier = nil
    if replacing {
        _ = try fm.replaceItemAt(file, withItemAt: joinedFile)
    } else {
        try fm.moveItem(at: joinedFile, to: file)
    }
    return true
}

/**
 * Where a part carried on can start, in seconds into the meeting, for its audio to be joined onto the
 * meeting's as it is (joinAudio): where the audio's packets end, which is after its sound by the
 * priming every AAC stream starts with and its last packet's padding (an eighth to a fifth of a
 * second), and is where the part's own priming goes. For audio that isn't AAC as Oatcake writes it,
 * which is made again whole whatever follows it, where its sound ends. Nil when the file isn't there
 * or can't be read.
 */
func audioTakesAPartFrom(_ file: URL) -> Double? {
    guard FileManager.default.exists(file), let audio = try? AVAudioFile(forReading: file), audio.processingFormat.sampleRate > 0 else { return nil }
    let ends = Double(audio.length) / audio.processingFormat.sampleRate
    guard let packets = try? AacPackets(reading: file), (try? packets.isOatcakes) == true, let count = try? packets.packets else { return ends }
    return max(ends, Double(count) * Double(AacPackets.frames) / Double(sampleRate))
}

/**
 * audioTakesAPartFrom for the meeting's audio once a part's, still in its recording's folder, has
 * gone on the end of it from `start` seconds into the meeting (appendAudio): joined on or made again
 * whole, the file is then AAC as Oatcake writes it to the end of that part, so its packets hold the
 * priming and every sample to there, the last packet padded out. Nil when the part has no audio.
 */
func audioTakesAPartFrom(after dir: URL, at start: Double) -> Double? {
    guard let part = try? PartTracks(dir, at: start) else { return nil }
    part.close()
    let frames = Int(AacPackets.frames)
    let packets = (AacPackets.priming + part.total + frames - 1) / frames
    return Double(packets * frames) / Double(sampleRate)
}

/// The AAC packet of silence the encoder makes, the same every time it's given nothing but silence.
/// Empty if it doesn't make the same one each time.
private func silentPacket(_ tmp: URL) throws -> [UInt8] {
    let writer = try aacWriter(tmp)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 4 * AacPackets.frames) else {
        throw OatcakeError("Couldn’t write the call’s audio.")
    }
    buffer.frameLength = buffer.frameCapacity
    for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData?[0][i] = 0 }
    try writer.write(from: buffer)
    writer.close()
    let packets = try AacPackets(reading: tmp).all()
    return Set(packets).count == 1 ? packets[0] : []
}

/// A writer of the kind of .m4a Oatcake keeps: AAC, one channel, at the tracks' rate.
private func aacWriter(_ file: URL) throws -> AVAudioFile {
    try AVAudioFile(forWriting: file, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1],
                    commonFormat: .pcmFormatFloat32, interleaved: false)
}

/// A copy that an earlier try was writing when Oatcake quit is no use, and nobody would know to
/// delete it: its name starts with a dot, so Finder doesn't show it.
private func removeUnfinishedCopies(of file: URL) {
    let folder = file.deletingLastPathComponent()
    let unfinished = "^\\.[0-9A-F-]{12}\\." + NSRegularExpression.escapedPattern(for: file.lastPathComponent) + "$"
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.range(of: unfinished, options: .regularExpression) != nil {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }
}

/// Where to write `file` until it's whole: beside it, hidden, under a name removeUnfinishedCopies knows.
private func unfinishedCopy(of file: URL) -> URL {
    file.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString.prefix(12)).\(file.lastPathComponent)")
}

/// A recording's tracks as they go into a meeting's audio: each placed where meta.json says it
/// starts, from `start` seconds into the meeting.
private struct PartTracks {
    /// Each track: where to read it, how many samples into the meeting it starts, and how many it has.
    let tracks: [(handle: FileHandle, lead: Int, samples: Int)]
    /// Samples into the meeting: where the part starts, where its first track does, and where its audio ends.
    let first: Int, start: Int, total: Int

    init(_ dir: URL, at start: Double) throws {
        let meta = tryJSON(RecorderMeta.self, dir.appendingPathComponent(RecorderFile.meta))
        let first = Int((max(0, min(start, 86_400)) * Double(sampleRate)).rounded())
        tracks = [(RecorderFile.micTrack, meta?.micOffset ?? 0), (RecorderFile.systemTrack, meta?.systemOffset ?? 0)].compactMap { name, offset in
            let url = dir.appendingPathComponent(name)
            guard let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64, bytes >= 2,
                  let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            let lead = offset.isFinite ? Int(min(max(0, offset), 86_400) * Double(sampleRate)) : 0
            return (handle, first + lead, Int(bytes / 2))
        }
        self.first = first
        self.start = tracks.map(\.lead).min() ?? first
        total = tracks.map { $0.lead + $0.samples }.max() ?? 0
        guard total > first else {
            close()
            throw OatcakeError("This call has no audio to keep.")
        }
    }

    func close() { tracks.forEach { try? $0.handle.close() } }

    /// The tracks mixed from sample `from` of the meeting to their end, half a minute at a time, after
    /// the meeting's audio so far up to `before` (exportAudio).
    func write(into writer: AVAudioFile, from: Int = 0, after earlier: AVAudioFile? = nil, before: Int = 0) throws {
        let stretch = sampleRate * 30
        var at = from
        while at < total {
            let count = min(stretch, total - at)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: AVAudioFrameCount(count)),
                  let mixed = buffer.floatChannelData?[0] else { throw OatcakeError("Couldn’t write the call’s audio.") }
            buffer.frameLength = AVAudioFrameCount(count)
            for i in 0..<count { mixed[i] = 0 }
            // The meeting's audio so far, in the stretch it reaches into.
            if let earlier, at < before {
                let n = min(count, before - at)
                guard let read = AVAudioPCMBuffer(pcmFormat: earlier.processingFormat, frameCapacity: AVAudioFrameCount(n)) else {
                    throw OatcakeError("Couldn’t write the call’s audio.")
                }
                earlier.framePosition = AVAudioFramePosition(at)
                try earlier.read(into: read, frameCount: AVAudioFrameCount(n))
                if let samples = read.floatChannelData?[0] {
                    for i in 0..<min(n, Int(read.frameLength)) { mixed[i] = samples[i] }
                }
            }
            for track in tracks {
                // The part of this track that falls in this stretch.
                let from = max(at, track.lead), to = min(at + count, track.lead + track.samples)
                guard from < to else { continue }
                try track.handle.seek(toOffset: UInt64(from - track.lead) * 2)
                let data = try track.handle.read(upToCount: (to - from) * 2) ?? Data()
                for (i, sample) in floats(data).enumerated() { mixed[from - at + i] += sample }
            }
            // Two people talking at once can add up to more than full scale.
            for i in 0..<count { mixed[i] = max(-1, min(1, mixed[i])) }
            try writer.write(from: buffer)
            at += count
        }
    }
}

/// An .m4a's AAC packets, read and written as they are, so audio can be put together without being
/// decoded and encoded again (another generation of AAC each time).
private final class AacPackets {
    /// Samples in each AAC packet.
    static let frames: AVAudioFrameCount = 1024
    /// Samples of nothing the encoder puts before a stream's first: its priming (joinAudio).
    static let priming = 2_112
    private let file: AudioFileID
    private var open = true

    init(reading url: URL) throws {
        var file: AudioFileID?
        try check(AudioFileOpenURL(url as CFURL, .readPermission, kAudioFileM4AType, &file))
        guard let file else { throw OatcakeError("Couldn’t write the call’s audio.") }
        self.file = file
    }

    /// A new file in the form of another: its format and the decoder's settings (its magic cookie).
    init(writing url: URL, like other: AacPackets) throws {
        var format = try other.format
        var file: AudioFileID?
        try check(AudioFileCreateWithURL(url as CFURL, kAudioFileM4AType, &format, .eraseFile, &file))
        guard let file else { throw OatcakeError("Couldn’t write the call’s audio.") }
        self.file = file
        var cookie = try other.cookie
        try check(AudioFileSetProperty(file, kAudioFilePropertyMagicCookieData, UInt32(cookie.count), &cookie))
    }

    deinit { if open { AudioFileClose(file) } }

    var format: AudioStreamBasicDescription { get throws { try property(kAudioFilePropertyDataFormat, AudioStreamBasicDescription()) } }
    var packets: Int64 { get throws { Int64(try property(kAudioFilePropertyAudioDataPacketCount, UInt64(0))) } }
    /// How many samples of the first packets are priming, how many of the last are padding, and how many are the audio.
    var table: AudioFilePacketTableInfo { get throws { try property(kAudioFilePropertyPacketTableInfo, AudioFilePacketTableInfo()) } }

    /// AAC as Oatcake writes it: one channel, at the tracks' rate, 1,024 samples a packet.
    var isOatcakes: Bool {
        get throws {
            let format = try format
            return format.mFormatID == kAudioFormatMPEG4AAC && format.mSampleRate == Double(sampleRate)
                && format.mChannelsPerFrame == 1 && format.mFramesPerPacket == Self.frames
        }
    }

    private var cookie: [UInt8] {
        get throws {
            var size: UInt32 = 0
            try check(AudioFileGetPropertyInfo(file, kAudioFilePropertyMagicCookieData, &size, nil))
            var cookie = [UInt8](repeating: 0, count: Int(size))
            try check(AudioFileGetProperty(file, kAudioFilePropertyMagicCookieData, &size, &cookie))
            return Array(cookie.prefix(Int(size)))
        }
    }

    private func property<T: BitwiseCopyable>(_ id: AudioFilePropertyID, _ empty: T) throws -> T {
        var value = empty
        var size = UInt32(MemoryLayout<T>.size)
        try check(withUnsafeMutableBytes(of: &value) { AudioFileGetProperty(file, id, &size, $0.baseAddress!) })
        return value
    }

    /// Every packet, a few thousand at a time: how many, their bytes, and where each is in them.
    private func batches(_ body: (UInt32, UInt32, [AudioStreamPacketDescription], [UInt8]) throws -> Void) throws {
        let count = try packets
        let largest = Int(max(1, try property(kAudioFilePropertyMaximumPacketSize, UInt32(0))))
        let batch = 4_096
        var data = [UInt8](repeating: 0, count: batch * largest)
        var descriptions = [AudioStreamPacketDescription](repeating: .init(), count: batch)
        var next: Int64 = 0
        while next < count {
            var n = UInt32(min(Int64(batch), count - next))
            var bytes = UInt32(data.count)
            try check(AudioFileReadPacketData(file, false, &bytes, &descriptions, next, &n, &data))
            guard n > 0 else { throw OatcakeError("Couldn’t read the meeting’s audio.m4a.") }
            try body(n, bytes, descriptions, data)
            next += Int64(n)
        }
    }

    /// Every packet, each on its own: for a short file.
    func all() throws -> [[UInt8]] {
        var packets: [[UInt8]] = []
        try batches { n, _, descriptions, data in
            for d in descriptions.prefix(Int(n)) { packets.append(Array(data[Int(d.mStartOffset)..<Int(d.mStartOffset) + Int(d.mDataByteSize)])) }
        }
        return packets
    }

    /// Every packet of this file, written to `other` from packet `at` on.
    func copy(to other: AacPackets, at: inout Int64) throws {
        try batches { n, bytes, descriptions, data in try other.write(n, bytes, descriptions, data, at: &at) }
    }

    /// The same packet `count` times.
    func write(_ packet: [UInt8], times count: Int, at: inout Int64) throws {
        guard count > 0, !packet.isEmpty else { return }
        let batch = min(count, 4_096)
        let data = Array([[UInt8]](repeating: packet, count: batch).joined())
        let descriptions = (0..<batch).map {
            AudioStreamPacketDescription(mStartOffset: Int64($0 * packet.count), mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
        }
        var left = count
        while left > 0 {
            let n = min(left, batch)
            try write(UInt32(n), UInt32(n * packet.count), descriptions, data, at: &at)
            left -= n
        }
    }

    private func write(_ n: UInt32, _ bytes: UInt32, _ descriptions: [AudioStreamPacketDescription], _ data: [UInt8], at: inout Int64) throws {
        var written = n
        try check(AudioFileWritePackets(file, false, bytes, descriptions, at, &written, data))
        guard written == n else { throw OatcakeError("Couldn’t write the call’s audio.") }
        at += Int64(n)
    }

    /// Says which samples are the audio (the rest is the first packets' priming and the last's padding), and closes the file.
    func finish(priming: Int, frames: Int, remainder: Int) throws {
        var table = AudioFilePacketTableInfo(mNumberValidFrames: Int64(frames), mPrimingFrames: Int32(priming), mRemainderFrames: Int32(remainder))
        try check(AudioFileSetProperty(file, kAudioFilePropertyPacketTableInfo, UInt32(MemoryLayout<AudioFilePacketTableInfo>.size), &table))
        open = false
        try check(AudioFileClose(file))
    }
}

private func check(_ status: OSStatus) throws {
    guard status == noErr else { throw OatcakeError("Couldn’t write the call’s audio (error \(status)).") }
}
