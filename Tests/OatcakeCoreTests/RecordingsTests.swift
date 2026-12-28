import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct RecordingsTests {
    /// Once a call is saved as a meeting its working folder goes. Audio that was kept goes into the
    /// meeting first, as one file to listen to, wherever the meeting has been moved to since.
    @Test func savedRecordingsAreClearedAway() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-tidy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings"), root = tmp.appendingPathComponent("Meetings")
        // There before the calls were saved: a Meetings folder made since says nothing of where a meeting went.
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        /// A tone, as the recorder writes a track: 16 kHz, 16-bit, one channel. Made here.
        func tone(_ seconds: Double, hz: Double) -> Data {
            let samples = (0..<Int(seconds * Double(sampleRate))).map { Int16(8000 * sin(2 * .pi * hz * Double($0) / Double(sampleRate))).littleEndian }
            return samples.withUnsafeBufferPointer { Data(buffer: $0) }
        }
        func recording(_ id: String, saved: String?, audio: Bool) throws -> URL {
            let dir = recordings.appendingPathComponent(id)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try #"{"title":"Call","startedAt":"2026-11-10T14:00:00.000Z"}"#.write(to: dir.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
            if let saved { try encodeJSON(["meeting": saved]).write(to: dir.appendingPathComponent("saved.json"), atomically: true, encoding: .utf8) }
            if audio {
                // You for a second from the start; the call for a second and a half, from half a second in.
                try tone(1, hz: 440).write(to: dir.appendingPathComponent("mic.pcm"))
                try tone(1.5, hz: 660).write(to: dir.appendingPathComponent("system.pcm"))
                try #"{"startedAt":"2026-11-10T14:00:00.000Z","endedAt":"2026-11-10T14:00:02.000Z","sampleRate":16000,"micOffset":0,"systemOffset":0.5}"#
                    .write(to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
            }
            return dir
        }
        func meeting(_ rel: String, recording id: String) throws -> URL {
            let dir = root.appendingPathComponent(rel)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try #"{"title":"Call","recording":"\#(id)"}"#.write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
            return dir
        }
        let plain = try recording("r1", saved: "2026-11-10 1400 One", audio: false)
        let kept = try recording("r2", saved: "2026-11-10 1400 Two", audio: true)
        let orphan = try recording("r3", saved: "2026-11-10 1400 Three", audio: true)
        let waiting = try recording("r4", saved: nil, audio: true)
        // A track of one byte, which isn't a sample: there's no audio to write into its meeting.
        let broken = try recording("r5", saved: "2026-11-10 1400 Five", audio: false)
        try Data([0]).write(to: broken.appendingPathComponent("mic.pcm"))
        _ = try meeting("2026-11-10 1400 One", recording: "r1")
        // Saved as "…Two" at the top level, and moved into a folder and renamed since.
        let two = try meeting("Clients/2026-11-10 1400 Second", recording: "r2")
        _ = try meeting("2026-11-10 1400 Five", recording: "r5")
        let rec = { (dir: URL) in Recording(id: dir.lastPathComponent, dir: dir, title: "Call", startedAt: Date(), state: .saved) }
        #expect(Recordings.hasAudio(rec(kept)) && !Recordings.hasAudio(rec(plain)) && Recordings.hasAudio(rec(orphan)))

        var trashed: [String] = []
        let problems = Recordings.tidySaved(meetingsRoot: root, recordings: recordings) {
            trashed.append($0.lastPathComponent)
            try? fm.removeItem(at: $0)
        }
        // Nothing kept: gone. Audio kept: in its meeting, then gone. Its meeting gone: to the Trash, as
        // it's the only copy of that audio. Not saved yet: left alone. Audio that couldn't be written into
        // its meeting: left to try again, and said.
        #expect(try fm.contentsOfDirectory(atPath: recordings.path).sorted() == ["r4", "r5"])
        #expect(trashed == ["r3"])
        #expect(Recordings.hasAudio(rec(waiting)) && Recordings.hasAudio(rec(broken)))
        #expect(problems == ["The call audio of “Call” couldn’t be kept with its meeting: This call has no audio to keep."])
        // With the Meetings folder missing altogether (a drive that isn't plugged in), nothing is taken for gone.
        let elsewhere = try recording("r6", saved: "2026-11-10 1400 Six", audio: true)
        Recordings.tidySaved(meetingsRoot: tmp.appendingPathComponent("Unplugged"), recordings: recordings)
        #expect(fm.exists(elsewhere))
        let audio = try AVAudioFile(forReading: two.appendingPathComponent("audio.m4a"))
        #expect(abs(Double(audio.length) / audio.fileFormat.sampleRate - 2.0) < 0.1)
        #expect(try fm.contentsOfDirectory(atPath: two.path).sorted() == ["audio.m4a", "meeting.json"])
    }

    /// A meeting that can't be found counts as gone only from a Meetings folder that holds meetings
    /// and was there when the call was saved. One that's empty (emptied, or not synced yet), or was
    /// made since (made again where one went missing), says nothing of where it went: the recording
    /// stays, audio and all, whatever made that folder.
    @Test func anEmptyOrNewMeetingsFolderIsNoProofAMeetingHasGone() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-tidy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings"), root = tmp.appendingPathComponent("Meetings")
        let dir = recordings.appendingPathComponent("r1")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"{"title":"Call","startedAt":"2026-11-10T14:00:00.000Z"}"#.write(to: dir.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        try encodeJSON(["meeting": "2026-11-10 1400 Call"]).write(to: dir.appendingPathComponent("saved.json"), atomically: true, encoding: .utf8)
        try Data([1, 2]).write(to: dir.appendingPathComponent("mic.pcm"))
        // Saved an hour ago, into a Meetings folder that has gone since.
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: dir.appendingPathComponent("saved.json").path)
        var trashed: [String] = []
        func tidy() { Recordings.tidySaved(meetingsRoot: root, recordings: recordings) { trashed.append($0.lastPathComponent) } }

        // Not there at all.
        tidy()
        // Made again, empty, where it was.
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        tidy()
        // Made again, with another meeting in it.
        let other = root.appendingPathComponent("2026-11-11 0900 Other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try #"{"title":"Other","recording":"r2"}"#.write(to: other.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
        tidy()
        #expect(trashed.isEmpty && fm.exists(dir.appendingPathComponent("mic.pcm")))

        // The same folder, there since before the call was saved and holding meetings: the meeting has gone.
        try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: dir.appendingPathComponent("saved.json").path)
        tidy()
        #expect(trashed == ["r1"])
    }

    /// Move to Trash can be undone for as long as Oatcake is open, so the working folder of a meeting
    /// that has gone is only cleared away at launch (`clearGone`): put back, the meeting can still have
    /// its voices named, and audio that hadn't reached it yet still does.
    @Test func aMeetingPutBackFromTheTrashFindsItsWorkingFolder() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-tidy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings"), root = tmp.appendingPathComponent("Meetings"), bin = tmp.appendingPathComponent("Trash")
        for dir in [recordings, root, bin] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        func meeting(_ name: String, _ id: String) throws -> URL {
            let dir = root.appendingPathComponent(name)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try #"{"title":"Call","recording":"\#(id)"}"#.write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
            return dir
        }
        _ = try meeting("Another", "r9")
        // Saved without checking who's who; and one whose kept audio is still to go into its meeting.
        let unchecked = try make("r1", in: recordings, files: ["analysis.json": "{}", "saved.json": try encodeJSON(SavedInfo(meeting: "One", unchecked: true))])
        let withAudio = try make("r2", in: recordings, files: ["saved.json": try encodeJSON(SavedInfo(meeting: "Two"))])
        try Data(count: 2 * sampleRate * 3).write(to: withAudio.appendingPathComponent("mic.pcm"))
        let one = try meeting("One", "r1"), two = try meeting("Two", "r2")
        // What's left of an export the Trash cut short.
        let leftover = ".\(UUID().uuidString.prefix(12)).audio.m4a"
        try Data([1]).write(to: two.appendingPathComponent(leftover))

        var trashed: [String] = []
        func tidy(clearGone: Bool) -> [String] {
            Recordings.tidySaved(meetingsRoot: root, recordings: recordings, clearGone: clearGone) { trashed.append($0.lastPathComponent) }
        }
        try fm.moveItem(at: one, to: bin.appendingPathComponent("One"))
        try fm.moveItem(at: two, to: bin.appendingPathComponent("Two"))
        // Another call saved meanwhile clears up after itself, and leaves these.
        #expect(tidy(clearGone: false).isEmpty)
        #expect(fm.exists(unchecked.appendingPathComponent("analysis.json")) && fm.exists(withAudio.appendingPathComponent("mic.pcm")) && trashed.isEmpty)

        // Undo.
        try fm.moveItem(at: bin.appendingPathComponent("One"), to: one)
        try fm.moveItem(at: bin.appendingPathComponent("Two"), to: two)
        #expect(tidy(clearGone: false).isEmpty)
        #expect(Recordings.unchecked(recordings: recordings).map(\.id) == ["r1"])
        #expect(try fm.contentsOfDirectory(atPath: two.path).sorted() == ["audio.m4a", "meeting.json"])
        #expect(!fm.exists(withAudio))

        // Still in the Trash at the next launch: there's no undoing it from Oatcake, and it goes.
        try fm.moveItem(at: one, to: bin.appendingPathComponent("One"))
        #expect(tidy(clearGone: true).isEmpty && !fm.exists(unchecked))
    }

    /// A meeting put in the Trash while its audio is being written into it isn't an error to say: the
    /// audio stays in the recording's working folder, for the meeting if it's put back.
    @Test func audioWhoseMeetingGoesWhileItsWrittenIsKept() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("oatcake-tidy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let recordings = tmp.appendingPathComponent("recordings"), root = tmp.appendingPathComponent("Meetings"), bin = tmp.appendingPathComponent("Two")
        let two = root.appendingPathComponent("Two")
        try fm.createDirectory(at: two, withIntermediateDirectories: true)
        try #"{"title":"Call","recording":"r2"}"#.write(to: two.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
        let dir = try make("r2", in: recordings, files: ["saved.json": try encodeJSON(SavedInfo(meeting: "Two"))])
        // Five minutes, which takes long enough to write for the meeting to go meanwhile.
        try Data(count: 2 * sampleRate * 300).write(to: dir.appendingPathComponent("mic.pcm"))

        // The meeting goes as soon as its audio has begun to be written.
        let moved = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline, (try? fm.contentsOfDirectory(atPath: two.path))?.contains(where: { $0.hasSuffix(".audio.m4a") }) != true { usleep(1000) }
            try? fm.moveItem(at: two, to: bin)
            moved.signal()
        }
        let problems = Recordings.tidySaved(meetingsRoot: root, recordings: recordings, clearGone: false)
        moved.wait()
        #expect(problems.isEmpty)
        #expect(fm.exists(dir.appendingPathComponent("mic.pcm")))
        // Put back, it has its audio, and nothing half-written beside it.
        try fm.moveItem(at: bin, to: two)
        #expect(Recordings.tidySaved(meetingsRoot: root, recordings: recordings, clearGone: false).isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: two.path).sorted() == ["audio.m4a", "meeting.json"])
        #expect(!fm.exists(dir))
    }

    /// A recordings folder for a test, and a recording's folder in it holding the files named.
    private func folder() throws -> URL {
        let recordings = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-recordings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
        return recordings
    }

    private func make(_ id: String, in recordings: URL, title: String = "Weekly sync", folder: String = "Team", files: [String: String] = [:]) throws -> URL {
        let dir = recordings.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try encodeJSON(CallInfo(title: title, folder: folder, startedAt: "2026-11-10T14:00:00.000Z", eventId: "e1", attendees: ["Jane"]))
            .write(to: dir.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        for (name, text) in files { try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return dir
    }

    /// Where a recording has got to is read from which files its folder holds.
    @Test func statesFromFiles() throws {
        let recordings = try folder()
        defer { try? FileManager.default.removeItem(at: recordings) }
        // Its audio started a minute and 21 seconds after Record was pressed (macOS asked about the microphone).
        let meta = try encodeJSON(RecorderMeta(startedAt: "2026-11-10T14:01:21Z", endedAt: "2026-11-10T14:30:00Z", micOffset: 0.2, systemOffset: 0))
        _ = try make("2026-11-10T14-00-00-000Z", in: recordings)
        _ = try make("2026-11-11T14-00-00-000Z", in: recordings, files: ["meta.json": meta])
        _ = try make("2026-11-12T14-00-00-000Z", in: recordings, files: ["meta.json": meta, "analysis.json": "{}"])
        _ = try make("2026-11-13T14-00-00-000Z", in: recordings, files: ["meta.json": meta, "analysis.json": "{}", "saved.json": "{}"])
        // One damaged call.json hides that recording, not the others.
        let damaged = try make("2026-11-14T14-00-00-000Z", in: recordings)
        try "{ cut short".write(to: damaged.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)

        let all = Recordings.list(recordings: recordings)
        // Newest first.
        #expect(all.map(\.state) == [.saved, .processed, .recorded, .recording])
        #expect(all.first?.id == "2026-11-13T14-00-00-000Z" && all.first?.folder == "Team" && all.first?.attendees == ["Jane"])
        #expect(all.first?.endedAt == parseISO("2026-11-10T14:30:00Z") && all.last?.endedAt == nil)
        // One that's over started when its audio did, as its meeting will say; one still recording, when Record was pressed.
        #expect(all.first?.startedAt == parseISO("2026-11-10T14:01:21Z") && all.last?.startedAt == parseISO("2026-11-10T14:00:00.000Z"))
        #expect(Recordings.get("2026-11-11T14-00-00-000Z", recordings: recordings)?.state == .recorded)
        #expect(Recordings.get("2026-11-14T14-00-00-000Z", recordings: recordings) == nil)
        #expect(Recordings.list(recordings: recordings.appendingPathComponent("nowhere")).isEmpty)
        // The invite's addresses are read beside its names; a call.json written before they were kept still reads.
        #expect(all.first?.attendeeEmails == nil)
        let invited = recordings.appendingPathComponent("2026-11-15T14-00-00-000Z")
        try FileManager.default.createDirectory(at: invited, withIntermediateDirectories: true)
        try encodeJSON(CallInfo(title: "Weekly sync", startedAt: "2026-11-15T14:00:00.000Z", attendees: ["Jane Doe", "Joe Bloggs"],
                                attendeeEmails: ["Jane Doe": "jane.doe@example.com"]))
            .write(to: invited.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        let read = Recordings.get("2026-11-15T14-00-00-000Z", recordings: recordings)
        #expect(read?.attendees == ["Jane Doe", "Joe Bloggs"] && read?.attendeeEmails == ["Jane Doe": "jane.doe@example.com"])
    }

    /// Several people on the microphone is said on the call (during it, or in Who's who) and read back
    /// with the recording. Said in Who's who, the call is analysed again: it goes back to waiting to
    /// be transcribed, with what it was given during the call kept.
    @Test func severalPeopleOnTheMicrophone() throws {
        let recordings = try folder()
        defer { try? FileManager.default.removeItem(at: recordings) }
        let meta = try encodeJSON(RecorderMeta(startedAt: "2026-11-10T14:00:00Z", endedAt: "2026-11-10T14:30:00Z", micOffset: 0, systemOffset: 0))
        let id = "2026-11-10T14-00-00-000Z"
        let dir = try make(id, in: recordings, files: ["meta.json": meta, "analysis.json": "{}", "last-step": "", "notes.json": "[]", "live-names.json": "[]"])
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("clips"), withIntermediateDirectories: true)
        // Off unless it's said: call.json written before there was such a thing reads as off.
        #expect(Recordings.get(id, recordings: recordings)?.severalOnMic == nil)

        try Recordings.setSeveralOnMic(dir, true)
        let on = try #require(Recordings.get(id, recordings: recordings))
        #expect(on.severalOnMic == true && on.title == "Weekly sync" && on.folder == "Team" && on.attendees == ["Jane"] && on.state == .processed)
        Recordings.clearAnalysis(dir)
        #expect(Recordings.get(id, recordings: recordings)?.state == .recorded && Recordings.waiting(except: [], recordings: recordings).map(\.id) == [id])
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        #expect(left == ["call.json", "live-names.json", "meta.json", "notes.json"])

        // Taken back, it's left out of call.json, as for a call that never had it.
        try Recordings.setSeveralOnMic(dir, false)
        #expect(Recordings.get(id, recordings: recordings)?.severalOnMic == nil && !readText(dir.appendingPathComponent("call.json")).contains("severalOnMic"))
        // A recording whose call.json can't be read isn't changed.
        #expect(throws: (any Error).self) { try Recordings.setSeveralOnMic(recordings.appendingPathComponent("nowhere"), true) }
    }

    /// A folder renamed or moved while a call in it is being recorded, or waits to be transcribed or
    /// checked: the call is saved where the folder is now, not under its old name. A call already
    /// saved, or in a folder that only starts with the same letters, is left as it was.
    @Test func recordingsFollowAFolderThatMoves() throws {
        let recordings = try folder()
        defer { try? FileManager.default.removeItem(at: recordings) }
        let meta = try encodeJSON(RecorderMeta(startedAt: "2026-11-10T14:00:00Z", endedAt: "2026-11-10T14:30:00Z", micOffset: 0, systemOffset: 0))
        _ = try make("2026-11-10T14-00-00-000Z", in: recordings)
        _ = try make("2026-11-11T14-00-00-000Z", in: recordings, folder: "Team/Planning", files: ["meta.json": meta])
        _ = try make("2026-11-12T14-00-00-000Z", in: recordings, files: ["meta.json": meta, "analysis.json": "{}"])
        _ = try make("2026-11-13T14-00-00-000Z", in: recordings, files: ["meta.json": meta, "analysis.json": "{}", "saved.json": "{}"])
        _ = try make("2026-11-14T14-00-00-000Z", in: recordings, folder: "Teams")
        _ = try make("2026-11-15T14-00-00-000Z", in: recordings, folder: "")

        Recordings.folderMoved(from: "Team", to: "Clients/Acme team", recordings: recordings)
        let folders = Dictionary(uniqueKeysWithValues: Recordings.list(recordings: recordings).map { ($0.id, $0.folder) })
        #expect(folders == ["2026-11-10T14-00-00-000Z": "Clients/Acme team", "2026-11-11T14-00-00-000Z": "Clients/Acme team/Planning",
                            "2026-11-12T14-00-00-000Z": "Clients/Acme team", "2026-11-13T14-00-00-000Z": "Team",
                            "2026-11-14T14-00-00-000Z": "Teams", "2026-11-15T14-00-00-000Z": ""])
        // Only the folder changes: the rest of what call.json says stays.
        let moved = try #require(Recordings.get("2026-11-10T14-00-00-000Z", recordings: recordings))
        #expect(moved.title == "Weekly sync" && moved.eventId == "e1" && moved.attendees == ["Jane"] && moved.state == .recording)
    }

    /// One recording is read from its own folder, each time as it is then, and is what the list has for
    /// it. Nothing but a folder in the recordings folder is one.
    @Test func oneRecordingIsReadFromItsOwnFolder() throws {
        let recordings = try folder()
        defer { try? FileManager.default.removeItem(at: recordings) }
        let id = "2026-11-10T14-00-00-000Z"
        let dir = try make(id, in: recordings)
        _ = try make("2026-11-11T14-00-00-000Z", in: recordings, title: "Another")
        #expect(Recordings.get(id, recordings: recordings) == Recordings.list(recordings: recordings).last)
        #expect(Recordings.get(id, recordings: recordings)?.state == .recording)
        // Changed since by the helper that analyses it, then gone.
        try "{}".write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        #expect(Recordings.get(id, recordings: recordings)?.state == .processed)
        try Recordings.discard(id, recordings: recordings)
        #expect(Recordings.get(id, recordings: recordings) == nil)
        // A call.json where no recording's is: in the recordings folder itself.
        try encodeJSON(CallInfo(title: "Stray", startedAt: "2026-11-10T14:00:00.000Z")).write(to: recordings.appendingPathComponent("call.json"), atomically: true, encoding: .utf8)
        let inside = recordings.lastPathComponent
        for bad in ["", ".", "..", "../\(inside)", "2026-11-11T14-00-00-000Z/", "2026-11-11T14-00-00-000Z/.."] {
            #expect(Recordings.get(bad, recordings: recordings) == nil)
        }
    }

    /// Notes are kept by the recording's ID, which is only ever its start time: nothing else names a folder.
    @Test func notesAndIds() throws {
        let recordings = try folder()
        defer { try? FileManager.default.removeItem(at: recordings) }
        let id = "2026-11-10T14-00-00-000Z"
        let dir = try make(id, in: recordings)
        try Recordings.saveNotes(id, [Note(at: nil, text: "Ask about the budget"), Note(at: 12.5, text: "Agreed")], recordings: recordings)
        // A prep note's time is written as null, not left out.
        #expect(readText(dir.appendingPathComponent("notes.json")).contains("\"at\" : null"))
        #expect(Recordings.loadNotes(id, recordings: recordings) == [Note(at: nil, text: "Ask about the budget"), Note(at: 12.5, text: "Agreed")])
        #expect(Recordings.loadNotes("2026-11-10T15-00-00-000Z", recordings: recordings).isEmpty)
        for bad in ["../\(id)", "notes", "2026-11-10T14-00-00-000Z/..", ""] {
            #expect(throws: OatcakeError("Recording not found")) { try Recordings.dir(bad, recordings: recordings) }
            #expect(throws: OatcakeError("Recording not found")) { try Recordings.saveNotes(bad, [], recordings: recordings) }
            #expect(throws: OatcakeError("Recording not found")) { try Recordings.discard(bad, recordings: recordings) }
        }
        try Recordings.discard(id, recordings: recordings)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    /// A call thrown away before anything was recorded (Cancel, Close, the notification's Stop, a quit
    /// after its recorder failed) asks first if it has notes. Prep notes are in its folder from the
    /// start (Recordings.start puts them there), and only its screen reads them from there: with
    /// Oatcake's window closed since before the call began, they're on disk and nowhere else, and
    /// they count.
    @Test func notesOnlyInTheCallsFolderCount() throws {
        let recordings = try folder()
        defer { try? FileManager.default.removeItem(at: recordings) }
        let id = "2026-11-10T14-00-00-000Z"
        _ = try make(id, in: recordings)
        #expect(!Recordings.hasNotes(id, typed: nil, recordings: recordings))
        // Its screen's lines: the empty one to type in doesn't count, nor does a line of spaces.
        #expect(!Recordings.hasNotes(id, typed: ["", "  "], recordings: recordings))
        #expect(Recordings.hasNotes(id, typed: ["Agreed", ""], recordings: recordings))

        // Prep for the event, moved into the call as it started; its screen has never been open.
        try Recordings.saveNotes(id, [Note(at: nil, text: "Ask about the budget")], recordings: recordings)
        #expect(Recordings.hasNotes(id, typed: nil, recordings: recordings))
        // On disk they count even when the screen's lines don't have them (taken out a moment ago,
        // and not saved over yet): asking once too often loses nothing.
        #expect(Recordings.hasNotes(id, typed: [""], recordings: recordings))

        // Taken out on its screen and saved: nothing left to lose.
        try Recordings.saveNotes(id, [], recordings: recordings)
        #expect(!Recordings.hasNotes(id, typed: [""], recordings: recordings))
        try Recordings.saveNotes(id, [Note(at: 3, text: " ")], recordings: recordings)
        #expect(!Recordings.hasNotes(id, typed: nil, recordings: recordings))
    }

    /// A recorder that went without finishing: what it captured is kept, and its offsets are marked as a guess.
    @Test func recorderThatNeverFinished() throws {
        let recordings = try folder()
        defer { try? FileManager.default.removeItem(at: recordings) }
        let id = "2026-11-10T14-00-00-000Z"
        // Its pid file names a process that isn't a recorder (this one), as after a crash and a reused ID.
        let dir = try make(id, in: recordings, files: ["recorder.pid": String(getpid())])
        let rec = try #require(Recordings.get(id, recordings: recordings))
        #expect(rec.state == .recording && !Recordings.isRunning(rec) && !Recordings.hasAudio(rec))
        try Data(count: 3200).write(to: dir.appendingPathComponent("mic.pcm"))
        #expect(Recordings.hasAudio(rec))

        Recordings.finishInterrupted(rec)
        let meta = try readJSON(RecorderMeta.self, dir.appendingPathComponent("meta.json"))
        #expect(meta.interrupted == true && meta.micOffset == 0 && meta.systemOffset == 0 && meta.startedAt == isoString(rec.startedAt))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("recorder.pid").path))
        #expect(Recordings.get(id, recordings: recordings)?.state == .recorded)
        // Done once: a meta.json that's there is left as it is.
        try "{}".write(to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
        Recordings.finishInterrupted(rec)
        #expect(readText(dir.appendingPathComponent("meta.json")) == "{}")

        // Its last status said where each track starts, and when the first did: the tracks line up,
        // nothing is a guess, and the recording starts with its audio.
        let id2 = "2026-11-10T15-00-00-000Z"
        let dir2 = try make(id2, in: recordings, files: [
            "status.json": try encodeJSON(RecorderStatus(state: .recording, elapsed: 1500, micOffset: 1200.5, systemOffset: 0, startedAt: "2026-11-10T15:01:21Z",
                                                         micSkipped: 0.25, systemDropped: 14)),
        ])
        try Data(count: 3200).write(to: dir2.appendingPathComponent("mic.pcm"))
        try Data(count: 3200).write(to: dir2.appendingPathComponent("system.pcm"))
        Recordings.finishInterrupted(try #require(Recordings.get(id2, recordings: recordings)))
        let known = try readJSON(RecorderMeta.self, dir2.appendingPathComponent("meta.json"))
        #expect(known.micOffset == 1200.5 && known.systemOffset == 0 && known.interrupted == nil && known.startedAt == "2026-11-10T15:01:21Z")
        // What the recorder had to fill with silence is kept too, so Who's who can say so.
        #expect(known.micSkipped == 0.25 && known.systemDropped == 14 && known.systemSkipped == nil && known.micDropped == nil)
    }

    /// Pause and Resume are asked for through the recording's folder, and where the recorder says it
    /// paused is kept: read from its status during the call, and from meta.json once it's over, also
    /// when the recorder went without finishing.
    @Test func pausingARecording() throws {
        let recordings = try folder()
        defer { try? FileManager.default.removeItem(at: recordings) }
        let id = "2026-11-10T14-00-00-000Z"
        let dir = try make(id, in: recordings)
        #expect(trackTimes(in: dir) == nil)
        try Recordings.setPaused(dir, true)
        #expect(try readJSON(PauseRequest.self, dir.appendingPathComponent("pause.json")) == PauseRequest(paused: true))
        try Recordings.setPaused(dir, false)
        #expect(try readJSON(PauseRequest.self, dir.appendingPathComponent("pause.json")).paused == false)

        let status = RecorderStatus(state: .recording, elapsed: 90, micOffset: 0.3, systemOffset: 0.1, paused: true, micPauses: [40, 89.7], systemPauses: [40.2, 89.9])
        try encodeJSON(status).write(to: dir.appendingPathComponent("status.json"), atomically: true, encoding: .utf8)
        var paused = try #require(trackTimes(in: dir))
        #expect(paused.micPauses == [40, 89.7] && paused.systemPauses == [40.2, 89.9])
        // The recorder is killed while paused: its meta.json is written from that status, pauses and all.
        try Data(count: 3200).write(to: dir.appendingPathComponent("mic.pcm"))
        Recordings.finishInterrupted(try #require(Recordings.get(id, recordings: recordings)))
        let meta = try readJSON(RecorderMeta.self, dir.appendingPathComponent("meta.json"))
        #expect(meta.micPauses == [40, 89.7] && meta.systemPauses == [40.2, 89.9] && meta.micOffset == 0.3 && meta.interrupted == nil)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("status.json"))
        paused = try #require(trackTimes(in: dir))
        #expect(paused.micPauses == [40, 89.7] && paused.systemPauses == [40.2, 89.9])

        // The button follows the recorder: done when its status says what was asked, and given up on
        // when it hasn't after five seconds.
        let asked = Date(timeIntervalSince1970: 1_800_000_000)
        let pause = PauseAsk(paused: true, at: asked), resume = PauseAsk(paused: false, at: asked)
        let recording = RecorderStatus(state: .recording, elapsed: 90)
        #expect(pause.outcome(recording, now: asked.addingTimeInterval(0.5)) == .waiting)
        #expect(pause.outcome(status, now: asked.addingTimeInterval(0.5)) == .done)
        #expect(pause.outcome(recording, now: asked.addingTimeInterval(5)) == .ignored)
        #expect(resume.outcome(status, now: asked.addingTimeInterval(4.9)) == .waiting)
        #expect(resume.outcome(status, now: asked.addingTimeInterval(5)) == .ignored)
        #expect(resume.outcome(recording, now: asked.addingTimeInterval(60)) == .done)
    }

    /// What waits under Needs review: recorded and processed recordings, and one whose recorder went
    /// without a meta.json that nobody could write, unless it's the call being recorded now.
    @Test func waitingRecordings() throws {
        let recordings = try folder()
        defer { try? FileManager.default.removeItem(at: recordings) }
        let meta = try encodeJSON(RecorderMeta(startedAt: "2026-11-10T14:00:00Z", endedAt: "2026-11-10T14:30:00Z", micOffset: 0, systemOffset: 0))
        _ = try make("2026-11-10T14-00-00-000Z", in: recordings, files: ["meta.json": meta])
        _ = try make("2026-11-11T14-00-00-000Z", in: recordings, files: ["meta.json": meta, "analysis.json": "{}"])
        _ = try make("2026-11-12T14-00-00-000Z", in: recordings, files: ["meta.json": meta, "analysis.json": "{}", "saved.json": "{}"])
        // No meta.json, and no recorder: its pid file names this process, which isn't one.
        let stranded = try make("2026-11-13T14-00-00-000Z", in: recordings, files: ["recorder.pid": String(getpid())])
        try Data(count: 32_000 * 3).write(to: stranded.appendingPathComponent("system.pcm"))
        try Data(count: 32_000).write(to: stranded.appendingPathComponent("mic.pcm"))

        let waiting = Recordings.waiting(except: [], recordings: recordings)
        #expect(waiting.map(\.id) == ["2026-11-13T14-00-00-000Z", "2026-11-11T14-00-00-000Z", "2026-11-10T14-00-00-000Z"])
        #expect(waiting.map(\.state) == [.recorded, .processed, .recorded])
        #expect(Recordings.waiting(except: ["2026-11-13T14-00-00-000Z"], recordings: recordings).count == 2)
        // The longer track's length: three seconds.
        #expect(Recordings.audioSeconds(waiting[0]) == 3 && Recordings.audioSeconds(waiting[1]) == 0)
    }

    /// The line asking you to let everyone know is there from the start of each recording until the
    /// notice is copied or the line dismissed. That's kept in the recording, so it stays answered when
    /// the recording is picked up again after a relaunch, and the recording is still being recorded.
    @Test func recordingNoticePrompt() throws {
        let recordings = try folder()
        defer { try? FileManager.default.removeItem(at: recordings) }
        let id = "2026-11-10T14-00-00-000Z"
        let dir = try make(id, in: recordings)
        let other = try make("2026-11-10T15-00-00-000Z", in: recordings)
        #expect(!RecordingNoticePrompt.answered(dir))
        #expect(RecordingNoticePrompt.shows(answered: false, state: .starting, failed: false))
        #expect(RecordingNoticePrompt.shows(answered: false, state: .recording, failed: false))
        // Nothing is being recorded: the recorder couldn't start, or has stopped.
        #expect(!RecordingNoticePrompt.shows(answered: false, state: .starting, failed: true))
        #expect(!RecordingNoticePrompt.shows(answered: false, state: .error, failed: false))
        #expect(!RecordingNoticePrompt.shows(answered: false, state: .stopped, failed: false))

        try RecordingNoticePrompt.answer(dir)
        #expect(RecordingNoticePrompt.answered(dir) && !RecordingNoticePrompt.answered(other))
        #expect(!RecordingNoticePrompt.shows(answered: true, state: .recording, failed: false))
        try RecordingNoticePrompt.answer(dir)
        #expect(RecordingNoticePrompt.answered(dir))
        #expect(Recordings.get(id, recordings: recordings)?.state == .recording)
    }
}
