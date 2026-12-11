// The two looks Oatcake takes every couple of seconds while a call is live: is the recorder still
// there, and is the call still on? What they decide is here, where a made-up clock can test it. The
// app gathers what it sees and carries out what's decided (RecordingController's checkRecorder and
// checkCall). A mistake here cuts a meeting short, or says nothing about one that isn't being recorded.

import Foundation

/**
 * Is the recorder still there? It stops by itself when the disk fills or Oatcake has been gone a
 * while, it can crash, and it can fail to start (no microphone permission). A recorder still on its
 * way up isn't running yet either, so only a status that has moved on, or a quarter of a minute of
 * nothing since Oatcake began launching it, counts as not having started. (While macOS asks about the
 * microphone or system audio, the recorder is running: it says who it is before it asks.)
 */
public enum RecorderCheck {
    /// How long a recorder that still says it's starting has, from when Oatcake began launching it,
    /// before it counts as not having started.
    public static let patience: TimeInterval = 15

    /// What a look at the recording's folder found.
    public struct Seen: Equatable, Sendable {
        /// Its process is still there (recorder.pid names a recorder that's running).
        public var running: Bool
        /// What its status.json says: starting, when there's none yet or it can't be read.
        public var status: RecorderStatus
        /// It has written meta.json, as it does when it finishes.
        public var finished: Bool
        /// Either track has something in it.
        public var hasAudio: Bool

        public init(running: Bool, status: RecorderStatus, finished: Bool, hasAudio: Bool) {
            self.running = running
            self.status = status
            self.finished = finished
            self.hasAudio = hasAudio
        }

        /// A look at `rec`'s folder. Whether the recorder is running is asked first: it writes
        /// meta.json and its last status before it goes, so once it's seen to have gone, what's
        /// read after says how it ended.
        public init(_ rec: Recording) {
            running = Recordings.isRunning(rec)
            status = Recordings.status(rec)
            finished = FileManager.default.fileExists(atPath: rec.dir.appendingPathComponent(RecorderFile.meta).path)
            hasAudio = Recordings.hasAudio(rec)
        }
    }

    /// Whether the call has been taken for one whose recorder didn't start.
    public enum Failure: Equatable, Sendable {
        case none
        /// Only because nothing had been heard from it: a recorder that's slow to start can still put that right.
        case unheard
        /// The recorder said so itself, or couldn't be launched at all: that's the last word.
        case final
    }

    public enum Step: Equatable, Sendable {
        /// A recorder taken for not having started has turned up: the call goes back to being a
        /// recording like any other.
        case startedAfterAll
        /// One taken for not having started has since said why it failed: `reason`, its words, if it gave any.
        case failedAfterAll(reason: String?)
        /// It finished by itself (the disk filled, Oatcake was gone a while): what was recorded is
        /// processed. `reason`: why, in its words, if its status says.
        case stoppedByItself(reason: String?)
        /// It went part-way through without finishing (it crashed, or was killed): what was
        /// recorded is processed. `reason`: why, in its words, if its status says.
        case stoppedPartWay(reason: String?)
        /// It hasn't started, and nothing was recorded. `reason`: why, in its words, if it failed and
        /// said so. `final`: its status has moved on from starting, so it isn't going to; otherwise
        /// it may yet turn up.
        case didNotStart(reason: String?, final: Bool)
    }

    /// The latest look, every couple of seconds while a call is live (not while Oatcake is stopping
    /// it: the recorder going is expected then). `launchedAt`: when Oatcake began launching the
    /// recorder. `open` can take a while, and the quarter of a minute counts that too, so a launch
    /// that hangs ends as a recorder that never answers does: one that gets there after all is
    /// recording after all.
    public static func look(failure: Failure, launchedAt: Date, seen: Seen, at now: Date) -> Step? {
        if failure == .final { return nil }
        if seen.running {
            // A recorder that turns up late is recording after all.
            return failure == .unheard ? .startedAfterAll : nil
        }
        // Gone, leaving something recorded: what it left says how it ended, and what it recorded is
        // processed. That's so for one taken for not having started too, which can turn up, record and
        // go again between two looks: otherwise its audio would go with the call's folder.
        if seen.finished { return .stoppedByItself(reason: seen.status.error) }
        if seen.hasAudio { return .stoppedPartWay(reason: seen.status.error) }
        // Nothing was recorded. One taken for not having started that then says why it failed has
        // had the last word.
        if failure == .unheard { return seen.status.state == .error ? .failedAfterAll(reason: seen.status.error) : nil }
        guard seen.status.state != .starting || now.timeIntervalSince(launchedAt) > patience else { return nil }
        return .didNotStart(reason: seen.status.state == .error ? seen.status.error : nil, final: seen.status.state != .starting)
    }
}

/**
 * Is there a call? Every couple of seconds Oatcake looks at which calling apps have the microphone
 * (CallDetector). A call that starts while nothing is being recorded is offered, or recorded unless
 * you say no, as Settings › General says (NoticedCall, Config.answer). A call whose recorder didn't
 * start isn't being recorded, though its screen is still up: the recording started for the new call
 * takes its place. A recording that has had a calling app on the microphone, once that app has let
 * go and the call audio has been quiet for a quarter of a minute, says the call seems to have ended
 * and stops half a minute after that, unless you choose Keep recording or the call comes back. Music
 * still playing, or a call you're only muted on, keeps it going. A paused recording stays paused,
 * however quiet it is: the quarter of a minute starts again at Resume.
 */
public struct CallCheck: Sendable {
    /// How long a recorded call has seemed over before the warning that recording is about to stop.
    public static let quiet: TimeInterval = 15
    /// How long the warning gives before the recording stops.
    public static let warning: TimeInterval = 30

    /// The call the calling apps are on: whether it has been answered, and the countdown to recording it.
    public var noticed: NoticedCall
    /// The recording in progress has had a calling app on the microphone (not while it was paused:
    /// a call made then isn't one the recording has had). Only one that has stops by itself.
    public var callSeen: Bool
    /// Since when the call has seemed over: no calling app on the microphone, and no call audio.
    public var overSince: Date?
    /// When the recording stops by itself, once the warning has said so.
    public var stoppingAt: Date?

    public init(noticed: NoticedCall = NoticedCall(), callSeen: Bool = false, overSince: Date? = nil, stoppingAt: Date? = nil) {
        self.noticed = noticed
        self.callSeen = callSeen
        self.overSince = overSince
        self.stoppingAt = stoppingAt
    }

    /// What a look found, and how the recording stands.
    public struct Seen: Equatable, Sendable {
        /// The calling apps with the microphone open, as CallDetector.appsOnCall gives them: none, for no call.
        public var apps: [String]
        /// A call is live: being recorded, or one whose recorder didn't start.
        public var recording: Bool
        /// The recorder's state, as its last status said.
        public var recorder: RecorderStatus.State
        /// The recorder didn't start: nothing is being recorded, and a call is answered as if none were live.
        public var recorderFailed: Bool
        /// The recording is paused, or Pause has been chosen.
        public var paused: Bool
        /// No call audio right now. Oatcake's own notification sounds aren't taken for the call.
        public var callAudioQuiet: Bool
        /// Settings › General › Stop recording when the call ends.
        public var autoStop: Bool
        /// Keep recording has been chosen for this recording.
        public var keepsRecording: Bool

        public init(apps: [String], recording: Bool, recorder: RecorderStatus.State, recorderFailed: Bool, paused: Bool,
                    callAudioQuiet: Bool, autoStop: Bool, keepsRecording: Bool) {
            self.apps = apps
            self.recording = recording
            self.recorder = recorder
            self.recorderFailed = recorderFailed
            self.paused = paused
            self.callAudioQuiet = callAudioQuiet
            self.autoStop = autoStop
            self.keepsRecording = keepsRecording
        }
    }

    /// What's to be done, in the order a look gives them.
    public enum Effect: Equatable, Sendable {
        /// The countdown to recording has been called off by itself: its notification goes.
        case withdrawCountdown
        /// The call "On a call?" offered to record is over: the offer goes, if it's up.
        case withdrawOffer
        /// The warning that the recording is about to stop is taken back.
        case withdrawStopWarning
        /// The call seems to have ended: the warning says the recording stops at `stoppingAt`.
        case warnOfStop
        /// The call has ended: the recording stops.
        case stop
        /// The countdown has run out: the call `app` is on is recorded.
        case record(app: String)
        /// The call `app` is on is to be answered as Settings › General says.
        case answer(app: String)
    }

    /// The latest look, every couple of seconds (while a call is being recorded, or When a call
    /// starts is on). What it does to the call's notifications and the recording, in order.
    public mutating func look(_ seen: Seen, at now: Date) -> [Effect] {
        var effects: [Effect] = []
        // A call whose recorder didn't start isn't being recorded: left on its screen, it would otherwise
        // hold up every call after it.
        let recording = seen.recording && !seen.recorderFailed
        // Stop recording part-way through a call, or say Don't record, and it isn't offered, or
        // counted down to, again.
        let step = noticed.look(onMic: !seen.apps.isEmpty, recording: recording, at: now)
        // Called off: the calling app let go, or a recording was started some other way.
        if step == .cancel { effects.append(.withdrawCountdown) }
        if noticed.isOver(at: now) { effects.append(.withdrawOffer) }
        guard let app = seen.apps.first else {
            guard recording, callSeen, seen.autoStop, !seen.keepsRecording,
                  seen.recorder == .recording, !seen.paused, seen.callAudioQuiet else {
                return effects + notOver()
            }
            let since = overSince ?? now
            overSince = since
            if let stoppingAt {
                if now >= stoppingAt { effects += notOver() + [.stop] }
            } else if now.timeIntervalSince(since) >= Self.quiet {
                stoppingAt = now.addingTimeInterval(Self.warning)
                effects.append(.warnOfStop)
            }
            return effects
        }
        effects += notOver()
        if recording {
            if !seen.paused { callSeen = true }
        } else if step == .start {
            effects += [.withdrawCountdown, .record(app: app)]
        } else if step == .answer {
            effects.append(.answer(app: app))
        }
        return effects
    }

    /// The call isn't over after all, or the recording is stopping now: the quarter of a minute
    /// starts again, and a warning that was given is taken back.
    private mutating func notOver() -> [Effect] {
        overSince = nil
        guard stoppingAt != nil else { return [] }
        stoppingAt = nil
        return [.withdrawStopWarning]
    }
}
