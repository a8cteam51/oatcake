// The recorder's decisions, kept apart from its audio devices so they can be tested: how a track is
// written and kept lined up with the other, where the recording's times start, when a capture is
// started again, and when the recording stops by itself. The recorder (Sources/OatcakeRecorder) is
// top-level code in an app of its own, which tests can't reach.

import Foundation
import IOKit
import IOKit.pwr_mgt

/// The programs' names, as their paths end: a process ID is only believed when it's one of these.
public enum ProgramName {
    public static let app = "Oatcake"
    public static let recorder = "oatcake-recorder"
    /// Oatcake's bundle identifier, which macOS knows the sound it plays by.
    public static let appBundle = "local.oatcake"
}

/// Whether a process ID is a running copy of the program whose path ends with `name`: a pid file
/// outlives its process when that crashes, and macOS gives process IDs out again.
public func isRunning(_ pid: pid_t, program name: String) -> Bool {
    guard pid > 1 else { return false }
    var path = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
    return path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }.hasSuffix("/" + name)
}

// MARK: - Pausing

/**
 * The recording's own clock, told by the recorder's own time (SteadyTime), which stands still while the recording is paused. Times in a recording
 * (where each track starts, how long it has run, where a gap is filled) are told by it, so a pause
 * takes no time in either track: what's said after it follows straight on from what was said before.
 */
public struct RecordingClock: Sendable {
    private var pausedFor: TimeInterval = 0
    private var pausedSince: Date?

    public init() {}

    public var isPaused: Bool { pausedSince != nil }

    public mutating func pause(at now: Date) {
        if pausedSince == nil { pausedSince = now }
    }

    public mutating func resume(at now: Date) {
        guard let since = pausedSince else { return }
        // Never less than nothing, whatever the two moments were told by.
        pausedFor += max(0, now.timeIntervalSince(since))
        pausedSince = nil
    }

    /// A moment by this clock: with the time spent paused before it taken off. While paused, it's the
    /// moment of pausing.
    public func time(_ now: Date) -> Date {
        (pausedSince.map { min($0, now) } ?? now).addingTimeInterval(-pausedFor)
    }

    /// Seconds recorded from `start` to `now`, without the time spent paused.
    public func elapsed(since start: Date, at now: Date) -> Double {
        max(0, time(now).timeIntervalSince(start))
    }
}

// MARK: - Tracks

/// Where a track's samples go: its file in the recorder, memory in a test.
public protocol TrackOutput: AnyObject {
    func write(_ data: Data) throws
    func close()
}

/**
 * One track, once its audio is 16 kHz mono PCM16. It's lined up with the other track by when its
 * first buffer arrived; after its source changes (another microphone, the call audio started again
 * after a stall) the time that took is filled with silence, so the two stay lined up. While the
 * recording is paused its buffers are thrown away, and the pause takes no time in the track: both
 * tracks are paused and resumed at the same moments, so they stay lined up across it too. A sleep
 * pauses it as Pause does (pauseForSleep). Buffers come from the recorder's writer queue (TrackFeed),
 * which pausing, resuming and closing run on as well; the main queue reads how it's going.
 */
public final class TrackWriter: @unchecked Sendable {
    private let output: TrackOutput
    private let lock = NSLock()
    private var samplesWritten = 0
    private var _firstBufferAt: Date?
    private var _firstArrivedAt: Date?
    private var _lastBufferAt: Date?
    private var gapPending = false
    private var gapSuspected = false
    /// How far behind the clock a track has to be for a suspected gap to be one, in samples: a tenth of
    /// a second, which is longer than buffers waver in arriving, and too short to put the tracks out of step.
    private static let slack = recorderSampleRate / 10
    private var peak: Float = 0
    private var closed = false
    private var _failure: String?
    private var _clock = RecordingClock()
    private var _pauses: [Int] = []
    /// When the recording was last resumed, until the first buffer that ends after it has been taken.
    private var resumedAt: Date?
    private var skippedSamples = 0

    public init(output: TrackOutput) { self.output = output }

    /// `now` is when the buffer arrived, which is when its last sample was heard, and `wall` the same by
    /// the Mac's clock (HostMoment), where that has been changed since. `skipped` is how much
    /// audio should have come just before it and never did (BufferTrail), and `dropped` how much came
    /// but couldn't be kept (there was no room for it, ChunkProducer, or it couldn't be converted):
    /// both are filled with silence. Only `skipped` is counted here.
    public func append(_ whole: UnsafeBufferPointer<Int16>, at now: Date, wall: Date? = nil, skipped: Double = 0, dropped: Double = 0) {
        lock.lock()
        defer { lock.unlock() }
        // A buffer that was already on its way when the recording finished, or after the disk filled.
        guard !closed, _failure == nil else { return }
        // Paused: nothing of it is kept, not its samples and not how loud it was. It only shows that
        // the capture is still alive, so that isn't started again for want of audio.
        guard !_clock.isPaused else {
            _lastBufferAt = now
            return
        }
        // The first buffer after Resume was partly heard while paused: its last sample is from `now`,
        // so whatever of it is older than the moment of resuming is left out, like the rest of the pause.
        var samples = whole
        if let resumed = resumedAt {
            let since = Int((now.timeIntervalSince(resumed) * Double(recorderSampleRate)).rounded(.down))
            let early = min(whole.count, max(0, whole.count - since))
            guard early < whole.count else {
                _lastBufferAt = now
                return
            }
            samples = UnsafeBufferPointer(rebasing: whole[early...])
            resumedAt = nil
        }
        let count = samples.count
        var bufferPeak: Int16 = 0
        for v in samples {
            let level = v == Int16.min ? Int16.max : abs(v)
            if level > bufferPeak { bufferPeak = level }
        }
        let heard = _clock.time(now)
        do {
            if let first = _firstBufferAt {
                let expected = Int(heard.timeIntervalSince(first) * Double(recorderSampleRate)) - count
                if gapPending || (gapSuspected && expected - samplesWritten >= Self.slack) {
                    // Lined up afresh by the clock, which covers whatever was skipped as well.
                    if expected > samplesWritten {
                        try output.write(Data(count: (expected - samplesWritten) * 2))
                        samplesWritten = expected
                    }
                } else if skipped > 0 || dropped > 0 {
                    try writeLost(skipped: skipped, dropped: dropped)
                }
            } else {
                _firstBufferAt = heard
                _firstArrivedAt = wall ?? now
            }
            gapPending = false
            gapSuspected = false
            _lastBufferAt = now
            try output.write(Data(buffer: samples))
            samplesWritten += count
            peak = max(peak, Float(bufferPeak) / Float(Int16.max))
        } catch {
            // Most likely a full disk. The recorder's next look sees this and finishes with what's there.
            _failure = error.localizedDescription
        }
    }

    /// Silence for what was lost, exactly as long as the device's own count says: not by when the
    /// buffers happened to arrive, which wavers by more than a short skip lasts. Under the lock.
    private func writeLost(skipped: Double, dropped: Double) throws {
        let lost = Int((skipped * Double(recorderSampleRate)).rounded())
        let missing = lost + Int((dropped * Double(recorderSampleRate)).rounded())
        try output.write(Data(count: missing * 2))
        samplesWritten += missing
        skippedSamples += lost
    }

    /// What was lost after the last buffer, with none to come after it (the recording is finishing):
    /// filled with silence as it would have been before another. Not before the first buffer, while
    /// paused, or where the next buffer would have been lined up by the clock instead.
    public func fill(skipped: Double, dropped: Double) {
        lock.withLock {
            guard !closed, _failure == nil, !_clock.isPaused, !gapPending, _firstBufferAt != nil, skipped > 0 || dropped > 0 else { return }
            do {
                try writeLost(skipped: skipped, dropped: dropped)
            } catch {
                _failure = error.localizedDescription
            }
        }
    }

    /// Why this track could no longer be written, once it couldn't.
    public var failure: String? { lock.withLock { _failure } }
    /// When the first buffer that was kept arrived, by the recording's clock: time spent paused
    /// before it isn't counted.
    public var firstBufferAt: Date? { lock.withLock { _firstBufferAt } }
    /// When that buffer arrived by the Mac's clock, as it was set then: the start that's written to
    /// files. firstBufferAt is earlier by any time spent paused before it.
    public var firstArrivedAt: Date? { lock.withLock { _firstArrivedAt } }
    /// When the last buffer arrived, kept or not, with time spent paused counted.
    public var lastBufferAt: Date? { lock.withLock { _lastBufferAt } }
    /// Seconds of audio written so far.
    public var elapsed: Double { lock.withLock { Double(samplesWritten) / Double(recorderSampleRate) } }
    /// Seconds of silence written for audio the Mac skipped while the track was recording.
    public var skipped: Double { lock.withLock { Double(skippedSamples) / Double(recorderSampleRate) } }
    /// The track's clock, which is the recording's: both tracks are paused and resumed at the same
    /// moments (for a sleep as for Pause), so the recorder reads either for whether it's paused and
    /// how long it has recorded.
    public var clock: RecordingClock { lock.withLock { _clock } }

    /// The source is changing: pad with silence before the next buffer.
    public func markGap() { lock.withLock { gapPending = true } }

    /// The next buffer may not follow straight on from the last (BufferGap.restarted): it's lined up by
    /// the clock too, but only if the track has fallen behind it by more than `slack`. The stamps that
    /// say so can be wrong, and then all of the audio is there and nothing belongs in it.
    public func suspectGap() { lock.withLock { gapSuspected = true } }

    /// The recording is paused: buffers are thrown away until `resume`. Both tracks are given the
    /// same `now`, so the same stretch of time is left out of each.
    public func pause(at now: Date) {
        lock.withLock { _ = pauseHeld(at: now) }
    }

    /**
     * The Mac slept for `seconds` (SleepWatch), found at `now`, after it woke: the recording is paused
     * as if Pause had been pressed the moment it went to sleep, `seconds` before. Nothing heard from
     * then on is kept until `resume`, which carries on from it as from any pause: neither the time
     * asleep nor the time from waking to Resume takes any time in the track. Both tracks are given the
     * same `now`. Says whether it paused: while already paused, that pause is all there is.
     */
    @discardableResult public func pauseForSleep(_ seconds: Double, at now: Date) -> Bool {
        lock.withLock { seconds > 0 && pauseHeld(at: now.addingTimeInterval(-seconds)) }
    }

    /// Under the lock.
    private func pauseHeld(at moment: Date) -> Bool {
        guard !_clock.isPaused else { return false }
        _clock.pause(at: moment)
        resumedAt = nil
        // Not at the very start, where there's nothing before it to keep apart, nor twice in one place.
        if samplesWritten > 0, _pauses.last != samplesWritten { _pauses.append(samplesWritten) }
        return true
    }

    /// The recording carries on. The track is lined up afresh by the recording's clock, as after a
    /// change of source: if its audio is slow to come back, that time is filled with silence.
    public func resume(at now: Date) {
        lock.withLock {
            guard _clock.isPaused else { return }
            _clock.resume(at: now)
            resumedAt = now
            gapPending = true
        }
    }

    /// Seconds into the track at which the recording was paused (by you, or by the Mac sleeping),
    /// earliest first.
    public var pauses: [Double] { lock.withLock { _pauses.map { Double($0) / Double(recorderSampleRate) } } }

    /// Peak level (0–1) since the last call.
    public func takePeak() -> Float {
        lock.withLock {
            defer { peak = 0 }
            return peak
        }
    }

    /// Nothing more is written: a buffer still on its way is dropped.
    public func close() {
        lock.withLock {
            closed = true
            output.close()
        }
    }
}

/**
 * Where a recording's times count from: the first audio to arrive on either track. The recorder can
 * wait a long while after it's launched before any does (on macOS's permission questions, the first
 * time), and that wait isn't part of the call: counted, it would start the call's clock that far on,
 * stamp every line of the transcript that late and open the saved audio with that much silence. So a
 * track's offset is only how much later than the other track it started, and one of them is 0.
 */
public struct RecordingStart: Equatable, Sendable {
    /// Seconds from the start to each track's first sample, once it has one.
    public let micOffset: Double?
    public let systemOffset: Double?
    /// When the first audio arrived, by the Mac's clock (meta.json's startedAt); nil until some has.
    public let startedAt: Date?
    /// The same moment by the recording's clock, which the tracks are lined up by and the elapsed time counts from.
    private let zero: Date?

    /// Where the two tracks have got to now.
    public init(mic: TrackWriter, system: TrackWriter) {
        // firstArrivedAt is set with firstBufferAt and never changes after, so it's there whenever that is.
        let firsts = [mic, system].map { track in track.firstBufferAt.flatMap { heard in track.firstArrivedAt.map { (heard: heard, arrived: $0) } } }
        let earliest = firsts.compactMap { $0 }.min { $0.heard < $1.heard }
        zero = earliest?.heard
        startedAt = earliest?.arrived
        let offsets = firsts.map { first in first.flatMap { f in earliest.map { f.heard.timeIntervalSince($0.heard) } } }
        micOffset = offsets[0]
        systemOffset = offsets[1]
    }

    /// Seconds recorded so far, by the recording's clock: none until the first audio has arrived.
    public func elapsed(by clock: RecordingClock, at now: Date) -> Double {
        zero.map { clock.elapsed(since: $0, at: now) } ?? 0
    }
}

/// When a capture is started again. The recorder looks once a second at each of its two.
public enum CaptureCheck {
    /// One that isn't running, whose device or format has changed, or that has had no audio for two
    /// seconds is started again. Three seconds are allowed after it starts: some devices, Bluetooth
    /// especially, take a moment to deliver their first audio.
    public static func needsRestart(running: Bool, changed: Bool, startedAt: Date, lastBuffer: Date?, now: Date) -> Bool {
        guard running else { return true }
        let lastSign = max(startedAt.addingTimeInterval(3), lastBuffer ?? .distantPast)
        return changed || now.timeIntervalSince(lastSign) > 2
    }

    /// Whether the call audio, about to be started again, still leaves out what Oatcake plays. After a start
    /// that gave no buffers at all, not even silent ones, the next is made the other way: leaving it out is
    /// worth less than the call, in case that's why; but if taking everything gives nothing either, it
    /// wasn't, and it's left out again.
    public static func leavesOutOatcake(_ leavingOut: Bool, running: Bool, changed: Bool, heard: Bool) -> Bool {
        running && !changed && !heard ? !leavingOut : leavingOut
    }

    /**
     * Whether a capture is checked straight away, between its once-a-second checks, when Core Audio
     * says its format has changed or a buffer doesn't fit the format it was started with. Not when
     * that last started it again less than a second ago: a device that changed format every time it
     * was started (a headset that went back and forth between its modes) would otherwise keep the
     * capture starting over and over, so from the second time it waits for the once-a-second check.
     */
    public static func looksAtOnce(lastRestart: Date, now: Date) -> Bool {
        // A clock put back counts as long enough ago, not as never.
        !(0..<1).contains(now.timeIntervalSince(lastRestart))
    }
}

// MARK: - Cycles the Mac skips

/// The Mac's host clock (mach_absolute_time), which Core Audio stamps buffers with, in seconds.
public enum HostClock {
    private static let timebase: (numer: UInt32, denom: UInt32) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (info.numer, info.denom)
    }()

    public static func seconds(_ ticks: UInt64) -> Double { Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1e9 }
}

/// When a buffer was captured, as Core Audio stamps it: by the device's count of frames and by the
/// Mac's host clock, each nil when the stamp doesn't have it.
public struct BufferTime: Equatable, Sendable {
    /// The device's count at the buffer's first frame.
    public var sampleTime: Double?
    /// The same moment by the host clock, in seconds (HostClock).
    public var hostTime: Double?
    public var frames: Int
    /// The rate the buffer is read at: its format's.
    public var sampleRate: Double

    public init(sampleTime: Double?, hostTime: Double?, frames: Int, sampleRate: Double) {
        self.sampleTime = sampleTime
        self.hostTime = hostTime
        self.frames = frames
        self.sampleRate = sampleRate
    }
}

/// What came between one buffer and the next.
public enum BufferGap: Equatable, Sendable {
    /// Nothing: the next follows straight on.
    case none
    /// This many seconds of audio never arrived: cycles the Mac skipped, busy with something else.
    case missing(Double)
    /// The two can't be put end to end: the device's count went back or started again, or the rate
    /// changed. How long was missed can't be told from the stamps, so if the track has fallen behind it's
    /// lined up by the clock instead (TrackWriter.suspectGap). It may be the device's format changing,
    /// so that's looked at straight away.
    case restarted
}

/**
 * Follows a capture's buffers by Core Audio's stamps, to find a cycle the Mac skipped (an overload,
 * while the disk or memory was busy). The device goes on counting frames through a skipped cycle,
 * so the next buffer starts later in its count than the last one ended; without filling that in,
 * the track would come up short and fall out of step with the other one until the next pause or
 * change of device.
 */
public struct BufferTrail: Sendable {
    private var last: BufferTime?

    public init() {}

    /// What's missing before `next`, which becomes the last.
    public mutating func follow(_ next: BufferTime) -> BufferGap {
        defer { last = next }
        return last.map { BufferTrail.gap(after: $0, to: next) } ?? .none
    }

    public static func gap(after last: BufferTime, to next: BufferTime) -> BufferGap {
        guard last.sampleRate == next.sampleRate else { return .restarted }
        let rate = next.sampleRate
        guard rate > 0, let from = last.sampleTime, let to = next.sampleTime else { return .none }
        let late = to - (from + Double(last.frames))
        let bySamples = (to - from) / rate
        // Whether the host clock agrees with the device's count about how long it was from one buffer
        // to the next. A quarter either way, and never less than 2 ms, is room for stamps that waver;
        // a device that has started counting again from elsewhere, or now runs at a third of the rate
        // it's read at (a headset gone over to its call mode), is far outside it.
        let clocksAgree = { () -> Bool? in
            guard let start = last.hostTime, let end = next.hostTime else { return nil }
            return abs((end - start) - bySamples) <= max(0.002, bySamples / 4)
        }()
        // A skipped cycle is a whole buffer: less than half of one either way is the stamps wavering.
        if abs(late) < max(1, Double(last.frames) / 2) { return clocksAgree == false ? .restarted : .none }
        // Back, or on by an amount the host clock doesn't bear out (or can't be asked about): counting afresh.
        guard late > 0, clocksAgree == true else { return .restarted }
        return .missing(late / rate)
    }
}

// MARK: - Sleep

/// How long the Mac has slept since it started up. The host clock (mach_absolute_time) stands still
/// while it sleeps and mach_continuous_time doesn't, so the gap between them grows by exactly as long
/// as each sleep, and by nothing else: not by the time of day being changed, a timer firing late or a
/// disk holding the writer up.
public enum SleepClock {
    /// In seconds.
    public static var asleep: Double {
        // The host clock first: read the other way round, the moment between the two readings would
        // count against the sleep, and below none on a Mac that hasn't slept.
        let awake = mach_absolute_time()
        let all = mach_continuous_time()
        return all > awake ? HostClock.seconds(all - awake) : 0
    }
}

/**
 * Finds a sleep during a recording, which pauses it from the moment the Mac went to sleep
 * (TrackWriter.pauseForSleep). Nothing is heard while it sleeps; left in the recording's clock, the
 * whole of it would be written as silence the next time a track was lined up by the clock (a capture
 * started again after waking, say): hours of it, in one go, for a Mac that slept overnight, and in one
 * track and not the other. Each look is given SleepClock.asleep, or a stand-in for it.
 */
public struct SleepWatch: Sendable {
    /// Less than this isn't a sleep: the Mac's two clocks read a moment apart, which is millionths of
    /// a second, or thousandths for a recorder that's kept waiting between the two. A sleep can be
    /// short: one that's woken straight away has stood the clock still for under a second (0.92 s,
    /// measured), which a whole second here once took for no sleep at all.
    public static let shortest: Double = 0.1
    private var seen: Double?

    /// `asleep` is SleepClock.asleep now; without it, the first look only takes note.
    public init(asleep: Double? = nil) { seen = asleep }

    /// Seconds slept since the last look, if the Mac has slept.
    public mutating func look(asleep: Double) -> Double? {
        let before = seen
        // It only ever grows; a reading that's somehow behind changes nothing.
        seen = max(before ?? asleep, asleep)
        guard let before, asleep - before >= Self.shortest else { return nil }
        return asleep - before
    }
}

/**
 * macOS has said the Mac is about to sleep (PowerWatch), and the recording is being paused for it
 * there and then, on the queue the notice came on: the recorder's main queue can be held up for
 * seconds as the Mac goes to sleep, by the audio devices closing. Noted before the tracks are paused,
 * and kept until the main queue has asked for the pause in pause.json as well, so that it doesn't take
 * a recording that's paused, with a pause.json that doesn't say so yet, for one to resume.
 */
public final class SleepNotice: @unchecked Sendable {
    private let lock = NSLock()
    private var noted = false

    public init() {}

    /// The Mac is about to sleep.
    public func note() { lock.withLock { noted = true } }

    /// A sleep has been announced and the main queue hasn't dealt with it yet.
    public var pending: Bool { lock.withLock { noted } }

    /// The main queue has: the pause is asked for in pause.json, and said in the status.
    public func settle() { lock.withLock { noted = false } }
}

/**
 * Hears from macOS that the Mac is about to sleep, before it does: `onSleep` is run on `queue`, and
 * the sleep waits for it (up to half a minute, macOS's limit). The recording is paused from this
 * moment, not from the moment the Mac's clocks stop, for two reasons. No audio arrives in between
 * (the devices close first, about seven seconds before the clocks stop, measured), so nothing is
 * lost; and a sleep that's woken at once, or called off after the devices have closed, may stop the
 * clocks for under a second or not at all, which SleepWatch alone can't see. SleepWatch still looks
 * after waking, for a sleep that came with no notice.
 */
public final class PowerWatch: @unchecked Sendable {
    // IOKit's message numbers (IOMessage.h), which are macros Swift doesn't see.
    static let canSleep: UInt32 = 0xE000_0270
    static let willSleep: UInt32 = 0xE000_0280

    private let onSleep: @Sendable () -> Void
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var root: io_connect_t = 0

    /// nil when macOS won't say (the recorder then has SleepWatch alone, as before).
    public init?(queue: DispatchQueue, onSleep: @escaping @Sendable () -> Void) {
        self.onSleep = onSleep
        root = IORegisterForSystemPower(Unmanaged.passUnretained(self).toOpaque(), &port, { context, _, message, argument in
            guard let context else { return }
            Unmanaged<PowerWatch>.fromOpaque(context).takeUnretainedValue().heard(message, argument)
        }, &notifier)
        guard root != 0, let port else { return nil }
        IONotificationPortSetDispatchQueue(port, queue)
    }

    deinit {
        if notifier != 0 { IODeregisterForSystemPower(&notifier) }
        if root != 0 { IOServiceClose(root) }
        if let port { IONotificationPortDestroy(port) }
    }

    private func heard(_ message: UInt32, _ argument: UnsafeMutableRawPointer?) {
        switch message {
        case Self.willSleep:
            onSleep()
            // macOS waits for this before sleeping.
            IOAllowPowerChange(root, Int(bitPattern: argument))
        case Self.canSleep:
            // Asked whether an idle Mac may sleep: the recorder never says no.
            IOAllowPowerChange(root, Int(bitPattern: argument))
        default:
            break
        }
    }
}

// MARK: - Files Oatcake writes

/// What the file system says about a file without opening it: which file it is, how big, and when it
/// was last written. Oatcake replaces pause.json and mic.json whole (a new file renamed into place),
/// and any other way of writing one changes its size or modification time, so a file whose stamp is
/// the same as last time has the same contents.
public struct FileStamp: Equatable, Sendable {
    let device: Int32
    let inode: UInt64
    let size: Int64
    /// Modification and status-change times, to the nanosecond.
    let modified: Int, modifiedNanoseconds: Int, changed: Int, changedNanoseconds: Int

    /// nil when there's no such file (or it can't be looked at).
    public init?(path: String) {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modified = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        changed = info.st_ctimespec.tv_sec
        changedNanoseconds = info.st_ctimespec.tv_nsec
    }
}

/**
 * A file the recorder looks at again and again (pause.json five times a second, mic.json and
 * owner.pid every second) and only reads when it has changed: looking costs one `stat`, reading and
 * decoding it ten times that. `read` gives what the file says, nil when there's no file or it can't
 * be read, as reading it every time would.
 */
public struct WatchedFile<Value: Sendable>: Sendable {
    public let path: String
    private let decode: @Sendable (Data) -> Value?
    private var last: (stamp: FileStamp, value: Value?)?

    public init(path: String, decode: @escaping @Sendable (Data) -> Value?) {
        self.path = path
        self.decode = decode
    }

    public mutating func read() -> Value? {
        guard let stamp = FileStamp(path: path) else {
            last = nil
            return nil
        }
        if let last, last.stamp == stamp { return last.value }
        let value = FileManager.default.contents(atPath: path).flatMap(decode)
        last = (stamp, value)
        return value
    }
}

// MARK: - Stopping by itself

/// What the recorder sees in its once-a-second look around.
public struct RecorderSurroundings: Sendable {
    /// The recording's folder is still there: Oatcake makes it, and deletes it to cancel or discard.
    public var folderExists: Bool
    /// Why a track could no longer be written, once one couldn't.
    public var writeFailure: String?
    /// The Oatcake that owns the recording is running. True when there's no saying.
    public var ownerIsRunning: Bool
    /// Bytes free on the recording's disk; nil when that can't be told.
    public var freeSpace: Int64?

    public init(folderExists: Bool, writeFailure: String? = nil, ownerIsRunning: Bool, freeSpace: Int64?) {
        self.folderExists = folderExists
        self.writeFailure = writeFailure
        self.ownerIsRunning = ownerIsRunning
        self.freeSpace = freeSpace
    }
}

/**
 * Whether the recording goes on. It stops by itself when its folder is deleted, when a track can't
 * be written, before the disk is full (so there's still room for meta.json, and for what Oatcake
 * writes next), and when Oatcake has been gone for ten minutes (it may have crashed, to be opened
 * again in a moment; quitting stops the recorder itself).
 */
public struct RecorderWatch: Sendable {
    public enum Verdict: Equatable, Sendable {
        case carryOn
        /// The folder has gone: nothing is left to record into or to finish.
        case abandon
        case finish(Reason)
    }

    /// Why the recording stopped by itself.
    public enum Reason: Equatable, Sendable {
        case cantWrite(String)
        case diskAlmostFull
        case oatcakeGone
    }

    /// A recording stops with this much still free: room for meta.json and for what processing and
    /// saving the call write (its transcript, clips and analysis are small next to the tracks, which
    /// take about 230 MB an hour).
    public static let minimumFreeSpace: Int64 = 100_000_000
    private var ownerGoneSince: Date?

    public init() {}

    /**
     * Whether to ask again how much space is free. The answer takes milliseconds (macOS works out
     * what it could clear for an important write), far more than the rest of the look, so with plenty
     * free it's asked every ten seconds: the tracks take 640 KB in that time, and something else
     * would have to write half a gigabyte a second to get from there to the minimum unseen. With
     * less than 5 GB free, or when the last answer couldn't be had, it's asked every second.
     */
    public static func spaceLookDue(lastAsked: Date?, lastFree: Int64?, now: Date) -> Bool {
        guard let lastAsked, let lastFree, lastFree >= 5_000_000_000 else { return true }
        // At the tenth look, which a timer's jitter can bring a moment early; a clock put back counts as due, not as never.
        return !(0..<9.5).contains(now.timeIntervalSince(lastAsked))
    }

    public mutating func look(at surroundings: RecorderSurroundings, now: Date) -> Verdict {
        guard surroundings.folderExists else { return .abandon }
        if let failure = surroundings.writeFailure { return .finish(.cantWrite(failure)) }
        if let free = surroundings.freeSpace, free < Self.minimumFreeSpace { return .finish(.diskAlmostFull) }
        guard !surroundings.ownerIsRunning else {
            ownerGoneSince = nil
            return .carryOn
        }
        let since = ownerGoneSince ?? now
        ownerGoneSince = since
        return now.timeIntervalSince(since) >= recorderOwnerGrace ? .finish(.oatcakeGone) : .carryOn
    }
}
