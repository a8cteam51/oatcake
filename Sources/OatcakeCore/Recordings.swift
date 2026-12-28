// One call's working folder in the recordings folder (Paths.recordings, or wherever a test says): call.json, the recorder's audio and status,
// meta.json, notes.json, analysis.json, clips/, saved.json. It's there until the call has been saved
// as a meeting; then it goes (tidySaved), since everything the meeting needs is in its own folder. A
// meeting saved without checking who's who keeps its analysis and clips until the voices are named.

import Foundation
// The recorder's status, its meta.json and the microphone choice are shared with the recorder itself.
@_exported import RecorderContract

public struct Recording: Codable, Identifiable, Equatable, Hashable, Sendable {
    public enum State: String, Codable, Sendable { case recording, recorded, processed, saved }
    public var id: String
    public var dir: URL
    public var title: String
    /// Meetings folder (relative path) picked when the recording started; "" is the top level.
    public var folder: String?
    public var summaryTemplate: String?
    /// The category its meeting is saved with (MeetingMeta.category): its series' latest meeting's, or
    /// the one chosen on Record a call. nil is none.
    public var category: String?
    /// The recurring calendar event it was started from, by the UID its occurrences share
    /// (CalendarEvent.seriesId): kept with the meeting, so the series' later calls know it as theirs.
    public var series: String?
    /// The calendar event it was started from, if any, and who else was invited to it.
    public var eventId: String?
    public var attendees: [String]?
    /// Those people's addresses on the invite, by the name `attendees` has for them (not everyone has
    /// one). Read once, when the call is saved, to give a person Oatcake recognises their address.
    public var attendeeEmails: [String: String]?
    public var calendarIDs: [UUID]?
    /// When its audio started (the recorder's meta.json), as its meeting will say, once it's over;
    /// until then, when it was started (call.json), however long macOS's permission questions took.
    public var startedAt: Date
    /// When recording stopped (from the recorder's meta.json).
    public var endedAt: Date?
    public var state: State
    /// Made from an audio or video file rather than recorded: all of its sound is the call audio, so
    /// your own voice is among the voices to name and the microphone track is empty.
    public var imported: Bool?
    /// Several people are on the microphone (a meeting in a room): its voices are told apart, as the
    /// call audio's are, rather than all taken to be you.
    public var severalOnMic: Bool?
    /// More of a meeting that's saved already (Carry On Recording): it's saved into that meeting.
    public var carriesOn: CarryOn?
    /// Made from a saved meeting's own audio (Regenerate Transcript…): saved, it takes the place of
    /// that meeting's transcript.
    public var regenerates: Regenerates?
    /// The speech-to-text model it's transcribed with, and the language that model is told to expect,
    /// when they were chosen for this recording alone; nil for those in Settings.
    public var asrModel: String?
    public var asrLanguage: String?
}

public struct InputDevice: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var uid: String
    public var name: String
    public var isDefault: Bool
    public var id: String { uid }
}

public struct Note: Codable, Equatable, Sendable {
    /// Seconds into the recording when the line was started; nil for a prep note written beforehand,
    /// and for a line added after the call.
    public var at: Double?
    public var text: String
    /// Added to the meeting's notes after the call (NoteLine.added). A recording's own notes never are,
    /// so it isn't kept in its notes.json.
    public var added = false
    private enum CodingKeys: String, CodingKey { case at, text }
    public init(at: Double?, text: String, added: Bool = false) {
        self.at = at
        self.text = text
        self.added = added
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let at { try c.encode(at, forKey: .at) } else { try c.encodeNil(forKey: .at) }
        try c.encode(text, forKey: .text)
    }
}

/// What saved.json holds: where the recording was saved and, while who's who hasn't been checked, the
/// name each voice was saved under (so naming them later knows what to replace).
public struct SavedInfo: Codable, Equatable, Sendable {
    public var meeting: String?
    public var unchecked: Bool?
    public var names: [String: String]?
    public init(meeting: String?, unchecked: Bool? = nil, names: [String: String]? = nil) {
        self.meeting = meeting
        self.unchecked = unchecked
        self.names = names
    }
    public var isUnchecked: Bool { unchecked == true }
}

/// call.json is read, changed and written back from the main thread (setSeveralOnMic) and off it
/// (folderMoved, for a rename made in Finder): one at a time, so neither change undoes the other.
private let callFileLock = NSLock()

/// What call.json holds.
struct CallInfo: Codable {
    var title: String
    var folder: String?
    var startedAt: String
    var eventId: String?
    var series: String?
    var attendees: [String]?
    var attendeeEmails: [String: String]?
    var calendarIDs: [UUID]?
    var summaryTemplate: String?
    /// Recording.category.
    var category: String?
    /// Made from a file (importRecording), not by the recorder.
    var imported: Bool?
    /// Recording.severalOnMic.
    var severalOnMic: Bool?
    /// Recording.carriesOn.
    var carriesOn: CarryOn?
    /// Recording.regenerates.
    var regenerates: Regenerates?
    /// Recording.asrModel and asrLanguage.
    var asrModel: String?
    var asrLanguage: String?
}

public enum Recordings {
    /// Answers the recorder when it asks whether Oatcake wants a recording (RecorderDoor).
    static let door = RecorderDoor()

    /// The recorder app: inside Oatcake.app, or beside the binary in a development build.
    public static var recorderApp: URL {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/OatcakeRecorder.app")
        if FileManager.default.exists(bundled) { return bundled }
        return Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("OatcakeRecorder.app")
    }

    /**
     * macOS gives the microphone and system-audio permissions to Oatcake itself (the recorder is
     * inside it), and remembers them against Oatcake's code-signing requirement as it was when you
     * allowed them. Before 0.5.0 that was "this identifier, this certificate", which every earlier
     * release meets, and their recorders record for whoever starts them. From 0.5.0 the requirement
     * also says "0.5.0 or later" (Scripts/bundle.sh). So the permissions are withdrawn once, and
     * macOS asks again at the next recording: given to this version, they no longer cover an
     * earlier copy of Oatcake that something else has started. False when macOS wouldn't.
     *
     * The recorder's own identifier is done too, in case a version of macOS remembers them against
     * that, but it doesn't count towards the answer: macOS refuses an identifier it has never seen
     * launched, as a new install's recorder is, and trying again later would take away permissions
     * that had been given since.
     */
    public static func withdrawEarlierPermissions(of bundleID: String) -> Bool {
        func withdraw(_ id: String) -> Bool {
            ["Microphone", "AudioCapture"].map { (try? runCapturing("/usr/bin/tccutil", ["reset", $0, id])) != nil }.allSatisfy { $0 }
        }
        _ = withdraw(bundleID + ".recorder")
        return withdraw(bundleID)
    }

    static var recorderBinary: URL { recorderApp.appendingPathComponent("Contents/MacOS/oatcake-recorder") }

    /// The Mac's input devices, read by the recorder (listing them needs no permission).
    public static func listInputs() async throws -> [InputDevice] {
        let binary = recorderBinary.path
        do {
            return try await offTaskThreads {
                Result { try JSONDecoder().decode([InputDevice].self, from: Data(runCapturing(binary, ["--list-inputs"]).utf8)) }
            }.get()
        } catch {
            // Both that ask show no microphones instead, and one of them asks again and again.
            logFailure(.calls, "Listing the microphones", error, once: true)
            throw error
        }
    }

    /// The recorder re-reads mic.json every second, so this switches input mid-call.
    public static func setMic(_ dir: URL, uid: String?) throws {
        try writeAtomic(dir.appendingPathComponent(RecorderFile.mic), try JSONEncoder().encode(MicRequest(uid: uid)))
    }

    /// Asks the recorder to pause, or to carry on. It looks at pause.json five times a second, throws
    /// away the audio that arrives while paused, and says in its status when it has paused or resumed.
    public static func setPaused(_ dir: URL, _ paused: Bool) throws {
        try writeAtomic(dir.appendingPathComponent(RecorderFile.pause), try JSONEncoder().encode(PauseRequest(paused: paused)))
    }

    public struct StartOptions: Sendable {
        /// The calendar event this call was started from.
        public var eventId: String?
        /// That event's series, when it recurs (CalendarEvent.seriesId).
        public var series: String?
        /// Prep notes written before the call; they open the call's notes.
        public var prep: [String] = []
        /// The other people on the event's invite: offered as names in Who's who.
        public var attendees: [String] = []
        /// Their addresses on the invite, by those names: kept with the recording until it's saved.
        public var attendeeEmails: [String: String] = [:]
        public var summaryTemplate: String?
        /// The category the call's meeting is saved with, as it's kept (keptCategory).
        public var category: String?
        public var calendarIDs: [UUID]
        /// Several people are on the microphone (Record a call's checkbox).
        public var severalOnMic: Bool
        /// The saved meeting this records more of (Carry On Recording).
        public var carriesOn: CarryOn?
        public init(eventId: String? = nil, series: String? = nil, prep: [String] = [], attendees: [String] = [], attendeeEmails: [String: String] = [:],
                    summaryTemplate: String? = nil, category: String? = nil, calendarIDs: [UUID] = [], severalOnMic: Bool = false,
                    carriesOn: CarryOn? = nil) {
            self.eventId = eventId
            self.series = series
            self.prep = prep
            self.attendees = attendees
            self.attendeeEmails = attendeeEmails
            self.summaryTemplate = summaryTemplate
            self.category = category
            self.calendarIDs = calendarIDs
            self.severalOnMic = severalOnMic
            self.carriesOn = carriesOn
        }
    }

    /// Makes a recording's folder and gets ready for its recorder, which `launchRecorder` then starts.
    /// Returns the recording and the socket its recorder is to ask at.
    public static func start(title: String, folder: String, micUid: String?, options: StartOptions = StartOptions(),
                             recordings: URL = Paths.recordings) throws -> (recording: Recording, socket: String) {
        guard FileManager.default.exists(recorderApp) else {
            throw OatcakeError("The recorder isn't built. Run Scripts/bundle.sh.")
        }
        let startedAt = Date()
        let id = isoString(startedAt).replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: ".", with: "-")
        let dir = recordings.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // A folder left half-made would come back at the next launch as an empty recording to review.
        do {
            let calendarIDs = options.calendarIDs.isEmpty ? nil : options.calendarIDs
            let emails = options.attendeeEmails.isEmpty ? nil : options.attendeeEmails
            let several = options.severalOnMic ? true : nil
            try writeAtomic(dir.appendingPathComponent("call.json"),
                            try encodeJSON(CallInfo(title: title, folder: folder, startedAt: isoString(startedAt), eventId: options.eventId,
                                                    series: options.series,
                                                    attendees: options.attendees.isEmpty ? nil : options.attendees, attendeeEmails: emails,
                                                    calendarIDs: calendarIDs, summaryTemplate: options.summaryTemplate,
                                                    category: options.category, severalOnMic: several, carriesOn: options.carriesOn)))
            let prep = options.prep.map(\.trimmed).filter { !$0.isEmpty }
            if !prep.isEmpty { try saveNotes(id, prep.map { Note(at: nil, text: $0) }, recordings: recordings) }
            try setMic(dir, uid: micUid)
            try writeAtomic(dir.appendingPathComponent(RecorderFile.owner), String(getpid()))
            // The recorder only records for Oatcake: it asks at this socket whether this folder's recording is wanted.
            let socket = try door.expect(dir)
            let rec = Recording(id: id, dir: dir, title: title, folder: folder, summaryTemplate: options.summaryTemplate,
                                category: options.category, series: options.series, eventId: options.eventId,
                                attendees: options.attendees.isEmpty ? nil : options.attendees, attendeeEmails: emails,
                                calendarIDs: calendarIDs, startedAt: startedAt, state: .recording, severalOnMic: several,
                                carriesOn: options.carriesOn)
            return (rec, socket)
        } catch {
            logFailure(.calls, "Making a new recording's folder", error)
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    /**
     * Starts a recording's recorder, through LaunchServices, so it runs as an app of its own and not
     * as Oatcake's child (macOS still counts the microphone and system audio it uses as Oatcake's).
     * `open` can take a while, the first time especially, so it's waited for on a thread of its own.
     */
    public static func launchRecorder(_ rec: Recording, socket: String) async throws {
        let app = recorderApp.path
        do {
            _ = try await offTaskThreads {
                Result { try runCapturing("/usr/bin/open", ["-n", "-g", app, "--args", "--out", rec.dir.path, RecorderGate.argument, socket]) }
            }.get()
        } catch {
            logFailure(.calls, "Starting the recorder", error)
            door.forget(rec.dir)
            throw error
        }
    }

    public static func status(_ rec: Recording) -> RecorderStatus {
        // Missing, or caught mid-write.
        tryJSON(RecorderStatus.self, rec.dir.appendingPathComponent(RecorderFile.status)) ?? RecorderStatus(state: .starting)
    }

    /// The recording is being stopped or thrown away before its recorder got going: a recorder that
    /// asks about it from now on is told no, and goes away.
    public static func cancelStart(_ rec: Recording) {
        door.forget(rec.dir)
    }

    /// Says that this copy of Oatcake is looking after a recording (a new one, or one picked up again
    /// at launch). The recorder stops by itself once the process named here has been gone ten minutes.
    public static func adopt(_ rec: Recording) {
        orLog(.calls, "Noting that this Oatcake looks after a recording") { try writeAtomic(rec.dir.appendingPathComponent(RecorderFile.owner), String(getpid())) }
    }

    /// The recorder's process ID, while that process is still running and is our recorder.
    static func recorderPid(_ rec: Recording) -> pid_t? {
        runningPid(in: rec.dir.appendingPathComponent(RecorderFile.pid), program: ProgramName.recorder)
    }

    public static func isRunning(_ rec: Recording) -> Bool { recorderPid(rec) != nil }

    /// Asks the recorder to finish (it writes meta.json as it exits). Does nothing if it already stopped.
    public static func stop(_ rec: Recording) {
        if let pid = recorderPid(rec) { Darwin.kill(pid, SIGTERM) }
    }

    /// Stops a recorder that didn't finish when asked. It writes no meta.json then: finishInterrupted makes one.
    public static func kill(_ rec: Recording) {
        if let pid = recorderPid(rec) { Darwin.kill(pid, SIGKILL) }
    }

    /// Whether the recorder captured anything at all.
    public static func hasAudio(_ rec: Recording) -> Bool { audioTracks.contains { size(rec.dir.appendingPathComponent($0)) > 0 } }

    /// Seconds of audio in the longer of the two tracks.
    public static func audioSeconds(_ rec: Recording) -> Double {
        Double(audioTracks.map { size(rec.dir.appendingPathComponent($0)) }.max() ?? 0) / 2 / Double(sampleRate)
    }

    private static let audioTracks = [RecorderFile.micTrack, RecorderFile.systemTrack]

    private static func size(_ file: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int64) ?? 0
    }

    /**
     * A recording whose recorder stopped without writing meta.json: it crashed, was killed, or never got
     * past the permission prompt. Writes a meta.json from what's on disk, so the audio it did capture is
     * processed like any other recording (and can be discarded from Needs review if there's nothing).
     * Where each track starts (and when the first of them did), where it was paused, and how much of
     * it the recorder had to fill with silence, is in the recorder's last status; a track with audio that it doesn't give a start for is taken as
     * starting with the recording, a guess Who's who mentions.
     */
    public static func finishInterrupted(_ rec: Recording) {
        let fm = FileManager.default
        guard !fm.exists(rec.dir.appendingPathComponent(RecorderFile.meta)), !isRunning(rec) else { return }
        let modified = (audioTracks + [RecorderFile.status])
            .compactMap { (try? fm.attributesOfItem(atPath: rec.dir.appendingPathComponent($0).path))?[.modificationDate] as? Date }
            .max() ?? rec.startedAt
        let status = tryJSON(RecorderStatus.self, rec.dir.appendingPathComponent(RecorderFile.status))
        let mic = status?.micOffset, system = status?.systemOffset
        let guessed = (mic == nil && size(rec.dir.appendingPathComponent(RecorderFile.micTrack)) > 0)
            || (system == nil && size(rec.dir.appendingPathComponent(RecorderFile.systemTrack)) > 0)
        // A status from a recorder that didn't say counts its offsets from when it started, which is about when Record was pressed.
        let meta = RecorderMeta(startedAt: status?.startedAt ?? isoString(rec.startedAt), endedAt: isoString(modified),
                                micOffset: mic ?? 0, systemOffset: system ?? 0, interrupted: guessed ? true : nil,
                                micPauses: status?.micPauses, systemPauses: status?.systemPauses,
                                micSkipped: status?.micSkipped, systemSkipped: status?.systemSkipped,
                                micDropped: status?.micDropped, systemDropped: status?.systemDropped)
        orLog(.calls, "Finishing a recording that was cut short") { try writeAtomic(rec.dir.appendingPathComponent(RecorderFile.meta), try encodeJSON(meta)) }
        try? fm.removeItem(at: rec.dir.appendingPathComponent(RecorderFile.pid))
    }

    /**
     * The recordings waiting to be processed or reviewed: recorded and processed ones, and one still
     * "recording" whose recorder has gone (no meta.json, no recorder running, not one of `live`).
     * That's a recorder that couldn't write meta.json and Oatcake couldn't either (the disk was full),
     * which would otherwise stay out of sight until Oatcake was reopened.
     */
    public static func waiting(except live: Set<String>, recordings: URL = Paths.recordings) -> [Recording] {
        list(recordings: recordings).compactMap { rec in
            var rec = rec
            switch rec.state {
            case .recorded, .processed: return rec
            case .recording where !live.contains(rec.id) && !isRunning(rec):
                rec.state = .recorded
                return rec
            default: return nil
            }
        }
    }

    /// The analysis helper writes this beside analysis.json, and Oatcake takes it away once it has done
    /// its own part (suggesting names, then saving the call by itself if Settings says to). One still
    /// there at launch was cut short by a quit, and that part is done again.
    static let lastStepFile = "last-step"

    public static func lastStepPending(_ rec: Recording) -> Bool { FileManager.default.exists(rec.dir.appendingPathComponent(lastStepFile)) }

    public static func lastStepDone(_ rec: Recording) { delete(lastStepFile, in: rec.dir) }

    /// Deletes one of a recording's files, if it's there.
    private static func delete(_ name: String, in dir: URL) {
        orLog(.calls, "Deleting one of a recording's files", missingIsFine: true) { try FileManager.default.removeItem(at: dir.appendingPathComponent(name)) }
    }

    public static func list(recordings: URL = Paths.recordings) -> [Recording] {
        guard let ids = try? FileManager.default.contentsOfDirectory(atPath: recordings.path) else { return [] }
        // One damaged file shouldn't hide every other recording.
        return ids.sorted().reversed().compactMap { read($0, in: recordings) }
    }

    /// The recording `id`, as its own folder says it is now. The other folders aren't looked in: there
    /// can be hundreds, of calls saved without checking who's who, and this is asked on the main thread.
    public static func get(_ id: String, recordings: URL = Paths.recordings) -> Recording? {
        // A folder in the recordings folder, by its name: never a path out of it, or that folder itself.
        guard !id.isEmpty, !id.contains("/"), id != ".", id != ".." else { return nil }
        return read(id, in: recordings)
    }

    /// The recording in the folder called `id`; nil when there's none there, or its call.json can't be read.
    private static func read(_ id: String, in recordings: URL) -> Recording? {
        let dir = recordings.appendingPathComponent(id, isDirectory: true)
        // A file still being imported isn't a recording until it's whole.
        guard !isUnfinishedImport(id), let call = tryJSON(CallInfo.self, dir.appendingPathComponent("call.json")) else { return nil }
        let has = { FileManager.default.exists(dir.appendingPathComponent($0)) }
        let state: Recording.State = has("saved.json") ? .saved : has("analysis.json") ? .processed : has(RecorderFile.meta) ? .recorded : .recording
        let meta = tryJSON(RecorderMeta.self, dir.appendingPathComponent(RecorderFile.meta))
        return Recording(id: id, dir: dir, title: call.title, folder: call.folder, summaryTemplate: call.summaryTemplate,
                         category: call.category, series: call.series,
                         eventId: call.eventId, attendees: call.attendees, attendeeEmails: call.attendeeEmails, calendarIDs: call.calendarIDs,
                         startedAt: meta.flatMap { parseISO($0.startedAt) } ?? parseISO(call.startedAt) ?? Date(),
                         endedAt: meta.flatMap { parseISO($0.endedAt) }, state: state, imported: call.imported,
                         severalOnMic: call.severalOnMic, carriesOn: call.carriesOn, regenerates: call.regenerates,
                         asrModel: call.asrModel, asrLanguage: call.asrLanguage)
    }

    /// Recording IDs are their start time, e.g. 2026-11-05T22-35-10-123Z. Anything else is refused.
    static func dir(_ id: String, recordings: URL = Paths.recordings) throws -> URL {
        guard id.range(of: #"^\d{4}-\d\d-\d\dT[\dZ-]+$"#, options: .regularExpression) != nil else { throw OatcakeError("Recording not found") }
        return recordings.appendingPathComponent(id, isDirectory: true)
    }

    public static func saveNotes(_ id: String, _ notes: [Note], recordings: URL = Paths.recordings) throws {
        try writeAtomic(try dir(id, recordings: recordings).appendingPathComponent("notes.json"), try encodeJSON(notes))
    }

    public static func loadNotes(_ id: String, recordings: URL = Paths.recordings) -> [Note] {
        (try? dir(id, recordings: recordings)).map(notes(in:)) ?? []
    }

    /// The notes typed for the recording whose folder this is.
    static func notes(in dir: URL) -> [Note] { tryJSON([Note].self, dir.appendingPathComponent("notes.json")) ?? [] }

    /// Whether throwing the call `id` away would delete notes: on its screen (`typed`, its lines as
    /// shown, nil when the screen hasn't read them), or in its folder. Prep notes are put there as the
    /// call starts, and only its screen reads them from there, so a call whose screen was never open
    /// (the window closed since before it began) has them on disk alone. They count either way.
    public static func hasNotes(_ id: String, typed: [String]?, recordings: URL = Paths.recordings) -> Bool {
        typed?.contains { !$0.trimmed.isEmpty } == true || loadNotes(id, recordings: recordings).contains { !$0.text.trimmed.isEmpty }
    }

    /**
     * Says whether several people are on a recording's microphone: during the call, from its screen,
     * or in Who's who before it's saved, which then has it analysed again (clearAnalysis). Kept in
     * call.json, which the analysis reads.
     */
    public static func setSeveralOnMic(_ dir: URL, _ on: Bool) throws {
        let file = dir.appendingPathComponent("call.json")
        try callFileLock.withLock {
            var call = try readJSON(CallInfo.self, file)
            call.severalOnMic = on ? true : nil
            try writeAtomic(file, try encodeJSON(call))
        }
    }

    /**
     * A folder in the Meetings folder has been renamed or moved (`from` is now `to`), in Oatcake or, as
     * macOS told, outside it, which is followed off the main thread (AppModel.read): a
     * recording that isn't saved yet (being recorded, or waiting to be transcribed or checked) is
     * saved where its folder is now. Left with the old name in call.json, saving it would make that
     * folder again, holding only this meeting. One whose call.json can't be written keeps the old name.
     * A meeting whose transcript is being regenerated is followed the same way: one that no recording
     * of Oatcake's was saved from (Quill's) is only known by where it is.
     */
    public static func folderMoved(from: String, to: String, recordings: URL = Paths.recordings) {
        for rec in list(recordings: recordings) where rec.state != .saved {
            let folder = rec.folder.map { remapped($0, from: from, to: to) }
            let meeting = rec.regenerates.map { remapped($0.meeting, from: from, to: to) }
            guard folder != rec.folder || meeting != rec.regenerates?.meeting else { continue }
            let file = rec.dir.appendingPathComponent("call.json")
            callFileLock.withLock {
                guard var call = tryJSON(CallInfo.self, file) else { return }
                call.folder = folder
                if let meeting { call.regenerates?.meeting = meeting }
                orLog(.calls, "Following a folder that moved, in a recording") { try writeAtomic(file, try encodeJSON(call)) }
            }
        }
    }

    /// Takes a recording back to how it was before it was analysed, so it's analysed again: its
    /// analysis, the clips cut for Who's who, and the mark that the app's part of it was due. The
    /// tracks, notes and names given during the call stay.
    public static func clearAnalysis(_ dir: URL) {
        for name in ["analysis.json", "clips", lastStepFile] { delete(name, in: dir) }
    }

    public static func discard(_ id: String, recordings: URL = Paths.recordings) throws {
        try FileManager.default.removeItem(at: try dir(id, recordings: recordings))
    }

    static func deleteAudio(_ rec: Recording) {
        for name in audioTracks + ["clips"] { delete(name, in: rec.dir) }
    }

    /// The call's tracks, but not the short clips who's who plays.
    static func deleteTracks(_ dir: URL) {
        for name in audioTracks { delete(name, in: dir) }
    }

    public static func savedInfo(_ dir: URL) -> SavedInfo? { tryJSON(SavedInfo.self, dir.appendingPathComponent("saved.json")) }

    /// Recordings saved as meetings without checking who's who: their voices can still be named.
    public static func unchecked(recordings: URL = Paths.recordings) -> [Recording] {
        list(recordings: recordings).filter { $0.state == .saved && savedInfo($0.dir)?.isUnchecked == true }
    }

    /// Keep as is: the meeting stays as it was saved, and the recording's working folder can go (tidySaved).
    public static func markChecked(_ rec: Recording) throws {
        let info = savedInfo(rec.dir) ?? SavedInfo(meeting: nil)
        try writeAtomic(rec.dir.appendingPathComponent("saved.json"), try encodeJSON(SavedInfo(meeting: info.meeting)) + "\n")
    }

    /// Where a saved recording's meeting is now, relative to the Meetings folder (it may have been moved or renamed).
    public static func meetingPath(_ rec: Recording, meetingsRoot: URL) -> String? {
        meetingPath(of: rec.id, near: savedInfo(rec.dir)?.meeting, meetingsRoot: meetingsRoot)
    }

    /// Where the meeting saved from the recording `id` (as any of its parts) is now, relative to the
    /// Meetings folder: at `rel`, where it was last seen, or wherever it has been moved or renamed to since.
    public static func meetingPath(of id: String, near rel: String?, meetingsRoot: URL) -> String? {
        guard let dir = savedMeeting(id, rel, under: meetingsRoot) else { return nil }
        let root = meetingsRoot.standardizedFileURL.path, path = dir.standardizedFileURL.path
        return path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : nil
    }

    /**
     * Clears away the working folders of recordings that have been saved as meetings. One whose audio
     * was kept (Keep call audio) first has it written into its meeting's folder as audio.m4a, so it's
     * with the meeting and goes to the Trash with it; if that can't be written, the folder stays to be
     * tried again, and what went wrong is returned to be said. Slow for kept audio, so it's run in
     * the background: at launch and after each save.
     *
     * With `clearGone`, one whose meeting has gone (to the Trash, say) goes too, so its meeting isn't
     * searched for through the whole Meetings folder every time: to the Trash if it still holds audio,
     * deleted if not. That's for launch alone: until Oatcake quits, Undo can put the meeting back, with
     * its voices still to be named or its audio still to be put into it.
     *
     * Nothing is cleared away while the Meetings folder isn't there (moved, or on a drive that isn't
     * plugged in). And a meeting that can't be found counts as gone only from a folder that holds
     * meetings and was there when the recording was saved: one that's empty (emptied, or still
     * syncing), or was made since (made again empty where the old one was), says nothing of where
     * that meeting went.
     */
    @discardableResult
    public static func tidySaved(meetingsRoot: URL, recordings: URL = Paths.recordings, clearGone: Bool = true,
                                 trash: (URL) -> Void = { url in
                                     orLog(.calls, "Moving a recording to the Trash") { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
                                 }) -> [String] {
        let fm = FileManager.default
        guard fm.isDirectory(meetingsRoot) else { return [] }
        var info = stat()
        let made = stat(meetingsRoot.path, &info) == 0
            ? Date(timeIntervalSince1970: TimeInterval(info.st_birthtimespec.tv_sec) + TimeInterval(info.st_birthtimespec.tv_nsec) / 1e9) : nil
        // Looked for once, the first time a meeting isn't found.
        var holdsMeetings: Bool?
        func hasGone(savedIn dir: URL) -> Bool {
            let saved = (try? fm.attributesOfItem(atPath: dir.appendingPathComponent("saved.json").path))?[.modificationDate] as? Date
            guard let made, let saved, made <= saved else { return false }
            if holdsMeetings == nil { holdsMeetings = anyMeeting(under: meetingsRoot) }
            return holdsMeetings == true
        }
        func delete(_ dir: URL) { orLog(.calls, "Deleting a saved call's recording") { try fm.removeItem(at: dir) } }
        var problems: [String] = []
        // Oldest first (a recording's id is when it started): a meeting's parts in order.
        for id in ((try? fm.contentsOfDirectory(atPath: recordings.path)) ?? []).sorted() {
            let dir = recordings.appendingPathComponent(id, isDirectory: true)
            guard let saved = savedInfo(dir) else { continue }
            let hasTracks = audioTracks.contains { size(dir.appendingPathComponent($0)) > 0 }
            guard hasTracks || saved.isUnchecked else {
                delete(dir)
                continue
            }
            guard let meeting = savedMeeting(id, saved.meeting, under: meetingsRoot) else {
                // Audio that never reached its meeting is the only copy, so it goes to the Trash, where
                // it can still be got back, rather than being deleted.
                if clearGone, hasGone(savedIn: dir) {
                    if hasTracks { trash(dir) } else { delete(dir) }
                }
                continue
            }
            if hasTracks {
                let audio = meeting.appendingPathComponent("audio.m4a")
                // Which of the meeting's parts it is. One whose meeting.json can't say stays to be tried
                // again once that's put right, rather than its audio being taken for the first part's.
                let read = try? readMeetingJSON(meeting, in: meetingsRoot)
                guard let meta = read?.meta, read?.unreadable.contains(where: { partsKeys.contains($0) }) == false else {
                    let title = tryJSON(CallInfo.self, dir.appendingPathComponent("call.json"))?.title ?? id
                    problems.append("The call audio of “\(title)” couldn’t be kept with its meeting: its meeting.json can’t be read.")
                    continue
                }
                let index = meta.recordings.firstIndex(of: id) ?? 0
                if index > 0, let part = meta.carriedOn?[index - 1] {
                    // A part carried on: its audio goes on the end of the meeting's, not until the audio
                    // of the parts before it is there (one that couldn't be kept is tried again first).
                    let ahead = meta.recordings.prefix(index).contains { other in
                        audioTracks.contains { size(recordings.appendingPathComponent(other).appendingPathComponent($0)) > 0 }
                    }
                    if ahead { continue }
                    do {
                        try appendAudio(recording: dir, to: audio, at: part.at)
                    } catch {
                        if !fm.exists(meeting) { continue }
                        logFailure(.calls, "Adding a part's audio to its meeting's", error)
                        let title = tryJSON(CallInfo.self, dir.appendingPathComponent("call.json"))?.title ?? id
                        problems.append("The call audio of “\(title)” after it carried on couldn’t be added to its meeting’s: \(error.localizedDescription)")
                        continue
                    }
                } else if !fm.exists(audio) {
                    do {
                        try exportAudio(recording: dir, to: audio)
                    } catch {
                        // Moved, or put in the Trash, while it was written: not a fault to say. The tracks
                        // stay here, for wherever the meeting is next time.
                        if !fm.exists(meeting) { continue }
                        logFailure(.calls, "Keeping a call's audio with its meeting", error)
                        let title = tryJSON(CallInfo.self, dir.appendingPathComponent("call.json"))?.title ?? id
                        problems.append("The call audio of “\(title)” couldn’t be kept with its meeting: \(error.localizedDescription)")
                        continue
                    }
                }
            }
            // Its voices can still be named: the analysis and clips stay, the tracks have gone to the meeting.
            if saved.isUnchecked {
                deleteTracks(dir)
            } else {
                delete(dir)
            }
        }
        return problems
    }

    /// The keys of meeting.json that say which recordings a meeting was saved from (MeetingMeta.recordings).
    private static let partsKeys = ["recording", "carriedOn"]

    /// The meeting folder a saved recording went to: where saved.json says, or wherever it has been
    /// moved or renamed to since (its meeting.json names the recording, as its first part or a later one).
    private static func savedMeeting(_ id: String, _ rel: String?, under root: URL) -> URL? {
        /// `unsure`: what to say of a meeting.json that's there and can't say which recordings it was
        /// saved from (readMeetingJSON).
        func isIt(_ dir: URL, unsure: Bool = false) -> Bool {
            do {
                guard let read = try readMeetingJSON(dir, in: root) else { return false }
                return read.unreadable.contains { partsKeys.contains($0) } ? unsure : read.meta.recordings.contains(id)
            } catch {
                return unsure
            }
        }
        // Where saved.json says it went, when the meeting there can't say: taken for it, so its audio is
        // kept for it rather than taken for lost (tidySaved).
        if let rel, let dir = try? resolveInside(root, rel), isIt(dir, unsure: true) { return dir }
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        while let url = walker?.nextObject() as? URL {
            if url.lastPathComponent == "meeting.json", isIt(url.deletingLastPathComponent()) { return url.deletingLastPathComponent() }
        }
        return nil
    }

    /// Whether there's a meeting anywhere in the Meetings folder.
    private static func anyMeeting(under root: URL) -> Bool {
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        while let url = walker?.nextObject() as? URL {
            if url.lastPathComponent == "meeting.json" { return true }
        }
        return false
    }
}

/**
 * Pause or Resume has been chosen, and the recorder hasn't yet said that it has. Oatcake says
 * "Paused" only when the recorder does, so until then the button says it's on its way. The recorder
 * looks five times a second: one that hasn't followed in five seconds isn't going to (a recorder
 * from an earlier version of Oatcake, picked up after an update, doesn't know how).
 */
public struct PauseAsk: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable { case waiting, done, ignored }

    public static let patience: TimeInterval = 5
    /// What was asked for: true to pause, false to carry on.
    public var paused: Bool
    public var at: Date

    public init(paused: Bool, at: Date) {
        self.paused = paused
        self.at = at
    }

    public func outcome(_ status: RecorderStatus, now: Date) -> Outcome {
        if (status.paused == true) == paused { return .done }
        return now.timeIntervalSince(at) >= Self.patience ? .ignored : .waiting
    }
}

/**
 * The line at the top of a call's screen that asks you to let everyone on the call know it's being
 * recorded, with Copy recording notice. Oatcake has no part in the call, so it can't tell them
 * itself; this makes the notice hard to miss without forcing it on you. It's there from when a
 * recording starts, however it was started, until you copy the notice (from the line or the
 * Recording menu) or dismiss it.
 */
public enum RecordingNoticePrompt {
    /// Left in the recording's folder once you've copied the notice or dismissed the line, so a
    /// recording picked up again when Oatcake reopens mid-call doesn't ask again.
    static let file = "notice-answered"

    public static func answered(_ dir: URL) -> Bool { FileManager.default.exists(dir.appendingPathComponent(file)) }

    public static func answer(_ dir: URL) throws { try writeAtomic(dir.appendingPathComponent(file), "") }

    /// Whether the line shows. Not while nothing is being recorded (the recorder couldn't start, or
    /// has stopped): there's nothing to tell anyone then. Paused is still recording the call.
    public static func shows(answered: Bool, state: RecorderStatus.State, failed: Bool) -> Bool {
        !answered && !failed && (state == .starting || state == .recording)
    }
}
