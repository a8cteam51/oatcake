import Foundation
@testable import OatcakeCore
import Testing

/// Regenerate Transcript…: a saved meeting's transcript written again from the audio kept with it
/// (RegenerateTranscript.swift, saveMeeting). Every meeting, recording and name here is made up, and
/// so is what each recording is said to have heard: the speech models aren't run.
@Suite struct RegenerateTranscriptTests {
    typealias Place = CarryOnTests.Place

    private func speaker(_ id: String, _ seconds: Double, _ embedding: [Float]? = nil, suggestion: Suggestion? = nil) -> SpeakerInfo {
        SpeakerInfo(id: id, seconds: seconds, embedding: embedding, suggestion: suggestion, quotes: [])
    }

    /// A call saved with its audio kept, which is in its meeting's folder by now: you for the first
    /// half minute, then the voice "A", saved as Jane Smith, in two paragraphs. Returns the meeting and its recording.
    private func savedCall(_ place: Place, _ config: Config, unchecked: Bool = false) throws -> (rel: String, recording: String) {
        var config = config
        config.keepAudio = true
        let first = try place.recording("2026-11-10T14-00-00-000Z", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:00:03.000Z",
                                        lines: [Line(speaker: me, start: 0, end: 28, text: "Morning all."),
                                                Line(speaker: "A", start: 41, end: 70, text: "The deck is late."),
                                                Line(speaker: "A", start: 75, end: 100, text: "It needs another week.")],
                                        speakers: [speaker("A", 200, [1, 0, 0])], notes: [Note(at: 45, text: "Deck late")], tone: (3, 440, 0.25))
        let rel = try place.save(config, first, ["A": .name("Jane Smith")], unchecked: unchecked)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        return (rel, first.id)
    }

    /// What a recording made of a meeting's audio would be left with once it was analysed, written
    /// into its folder as `analyse` writes it.
    private func analysed(_ rec: Recording, _ place: Place, lines: [Line], speakers: [SpeakerInfo]) throws -> Recording {
        let analysis = Analysis(title: rec.title, startedAt: isoString(rec.startedAt), endedAt: isoString(rec.endedAt ?? rec.startedAt), lines: lines,
                                speakers: speakers, echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try writeAtomic(rec.dir.appendingPathComponent("analysis.json"), try encodeJSON(analysis))
        return try #require(Recordings.get(rec.id, recordings: place.recordings))
    }

    /// Every file in a meeting's folder, by its name.
    private func snapshot(_ place: Place, _ rel: String) throws -> [String: Data] {
        let dir = place.meetings.appendingPathComponent(rel)
        return Dictionary(uniqueKeysWithValues: try FileManager.default.contentsOfDirectory(atPath: dir.path).map {
            ($0, try Data(contentsOf: dir.appendingPathComponent($0)))
        })
    }

    private func waiting(_ place: Place) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: place.recordings.path)) ?? []).sorted()
    }

    /// The meeting's audio becomes a recording as a file that's imported does, which says which
    /// meeting it's of and which speech-to-text model it's to be transcribed with. Settings keep
    /// their own model, the meeting isn't touched, and a second can't be started until it's done with.
    @Test func aMeetingsAudioBecomesARecording() async throws {
        let place = Place()
        defer { place.remove() }
        let config = place.config
        let (rel, first) = try savedCall(place, config)
        let before = try snapshot(place, rel)
        #expect(before["audio.m4a"] != nil && whyNotRegenerated(rel, meetingsRoot: place.meetings, recordings: place.recordings) == nil)

        let rec = try await regenerateTranscript(of: rel, asrModel: "sensevoice", asrLanguage: "hi", meetingsRoot: place.meetings, recordings: place.recordings)
        #expect(rec.regenerates == Regenerates(meeting: rel, recording: first) && rec.imported == true && rec.state == .recorded)
        #expect(rec.title == "Weekly sync" && rec.folder == "Team" && rec.startedAt == parseISO("2026-11-10T14:00:00.000Z"))
        #expect(Recordings.get(rec.id, recordings: place.recordings) == rec && meetingRegenerated(by: rec, meetingsRoot: place.meetings) == rel)
        // Its sound is the call audio, three seconds of it, beside a microphone track with nothing in it.
        let heard = try Data(contentsOf: rec.dir.appendingPathComponent(RecorderFile.systemTrack)).count / 2
        let microphone = try Data(contentsOf: rec.dir.appendingPathComponent(RecorderFile.micTrack))
        #expect(abs(heard - 3 * sampleRate) <= 3_200 && microphone.isEmpty)

        // The model chosen for it is what it's transcribed with: `analyse` reads call.json and asks
        // for this. Settings keep theirs, and a recording nothing was chosen for is transcribed with it.
        let call = try readJSON(CallInfo.self, rec.dir.appendingPathComponent("call.json"))
        let used = config.transcribing(asrModel: call.asrModel, asrLanguage: call.asrLanguage)
        #expect(used.asrModel == "sensevoice" && used.asrLanguage == "hi" && rec.asrModel(config) == "sensevoice")
        #expect(config.asrModel == SpeechModels.defaultAsr && config.asrLanguage == SpeechModels.defaultLanguage)
        let other = try place.recording("2026-11-11T09-00-00-000Z", from: "2026-11-11T09:00:00.000Z", to: "2026-11-11T09:05:00.000Z", lines: [])
        #expect(other.asrModel(config) == config.asrModel && other.regenerates == nil)
        try Recordings.discard(other.id, recordings: place.recordings)

        // One at a time: while that one waits, another isn't made, and nothing is left behind by trying.
        #expect(whyNotRegenerated(rel, meetingsRoot: place.meetings, recordings: place.recordings)?.contains("already being regenerated") == true)
        await #expect(throws: OatcakeError.self) {
            _ = try await regenerateTranscript(of: rel, asrModel: "sensevoice", asrLanguage: "hi", meetingsRoot: place.meetings, recordings: place.recordings)
        }
        #expect(waiting(place) == [rec.id])
        // Nothing of the meeting has changed, and discarding the recording leaves it so, free to be asked again.
        #expect(try snapshot(place, rel) == before)
        try Recordings.discard(rec.id, recordings: place.recordings)
        #expect(try snapshot(place, rel) == before && whyNotRegenerated(rel, meetingsRoot: place.meetings, recordings: place.recordings) == nil)
    }

    /// A meeting whose audio wasn't kept can't be regenerated, and is told why: Keep call audio was
    /// off, or it was imported without any. Nor can one whose audio isn't in its folder yet.
    @Test func noAudioNoRegenerating() async throws {
        let place = Place()
        defer { place.remove() }
        let config = place.config
        // Keep call audio is off (Place's settings): the save deletes the tracks.
        let call = try place.recording("2026-11-10T14-00-00-000Z", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:00:03.000Z",
                                       lines: [Line(speaker: me, start: 0, end: 2, text: "Morning all.")], tone: (3, 440, 0.25))
        let rel = try place.save(config, call)
        let why = try #require(whyNotRegenerated(rel, meetingsRoot: place.meetings, recordings: place.recordings))
        #expect(why.contains("audio wasn’t kept") && why.contains("Settings › Storage › Keep call audio after saving"))
        let before = waiting(place)
        let refused = await #expect(throws: OatcakeError.self) {
            _ = try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings)
        }
        #expect(refused?.localizedDescription == why && waiting(place) == before)

        // Imported from Granola, or from Quill without its recording.
        let library = TestMeetings()
        defer { library.remove() }
        try library.write("Granola/2026-11-09 1000 Planning", .transcript, "[00:04] Microphone: Hello.\n", meta: #"{"source":"granola"}"#)
        try library.write("Quill/2026-11-09 1100 Review", .transcript, "**[00:04] Jane Smith:** Hello.\n", meta: #"{"source":"quill","quillMeeting":"made-up"}"#)
        #expect(whyNotRegenerated("Granola/2026-11-09 1000 Planning", meetingsRoot: library.root, recordings: place.recordings)?.contains("Granola") == true)
        #expect(whyNotRegenerated("Quill/2026-11-09 1100 Review", meetingsRoot: library.root, recordings: place.recordings)?.contains("Quill without its recording") == true)
        // A meeting.json the save couldn't write into is found out before anything is transcribed.
        try library.write("Team/2026-11-09 1200 Odd", .transcript, "**[00:04] Jane Smith:** Hello.\n", meta: #"{"recording":"made-up","carriedOn":"yes"}"#)
        #expect(whyNotRegenerated("Team/2026-11-09 1200 Odd", meetingsRoot: library.root, recordings: place.recordings)?.contains("can’t be read") == true)

        // Kept, but not in the meeting's folder until the clear-up after the save has run.
        var keeping = config
        keeping.keepAudio = true
        let kept = try place.recording("2026-11-12T14-00-00-000Z", title: "Retro", from: "2026-11-12T14:00:00.000Z", to: "2026-11-12T14:00:02.000Z",
                                       lines: [Line(speaker: me, start: 0, end: 1, text: "One.")], tone: (2, 440, 0.25))
        let later = try place.save(keeping, kept)
        #expect(whyNotRegenerated(later, meetingsRoot: place.meetings, recordings: place.recordings)?.contains("still being put with it") == true)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        #expect(whyNotRegenerated(later, meetingsRoot: place.meetings, recordings: place.recordings) == nil)
    }

    /// Saved, it goes into the same meeting, wherever that is now, in place of its transcript. The
    /// audio, your notes and meeting.json's details stay; what was written from the old transcript is
    /// emptied to be written again; and nothing is noted for Reminders or a script, as it's no new meeting.
    @Test func savingReplacesTheTranscriptInTheSameMeeting() async throws {
        let place = Place()
        defer { place.remove() }
        var config = place.config
        config.todosToReminders = true
        config.remindersList = "made-up-list"
        config.afterSave = .shortcut
        config.afterSaveShortcut = "Add to Notes"
        let (rel, first) = try savedCall(place, config)
        let library = Meetings(root: place.meetings)
        try library.write(rel, .summary, "## Deck\n- Jane Smith says the deck is late. Edited by hand.\n")
        try library.write(rel, .todo, "- [x] Send the deck — Jane Smith\n- [ ] One I added\n")
        try library.write(rel, .draft, "The deck is late.\n")
        try library.write(rel, .chapters, "- [00:41] Deck\n")
        try library.changeMeetingJSON(rel) { $0["tags"] = ["launch"]; $0["category"] = "Acme" }
        #expect(Voiceprints.load(place.voiceprints).people["Jane Smith"]?.samples.map(\.call) == [first])

        var rec = try await regenerateTranscript(of: rel, asrModel: "sensevoice", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings)
        // Renamed while it was transcribed: found by the recording it was saved from.
        let moved = try library.retitle(rel, to: "Weekly sync, renamed")
        let before = try snapshot(place, moved)
        rec = try analysed(rec, place, lines: [Line(speaker: "A", start: 0.5, end: 39, text: "Good morning, all."),
                                               Line(speaker: "B", start: 41, end: 70, text: "The deck is running late.")],
                           speakers: [speaker("A", 60, [0, 1, 0]), speaker("B", 200, [0.6, 0.8, 0])])
        let path = try place.save(config, rec, ["A": .merge(into: me), "B": .name("Jane Smith")])
        #expect(path == moved)

        var files = try library.read(moved)
        #expect(files.transcript == "**[00:00] John Doe:** Good morning, all.\n\n**[00:41] Jane Smith:** The deck is running late.\n")
        // What was written from the transcript before, hand edits and ticks included, is to be written again.
        #expect(files.summary.isEmpty && files.todo.isEmpty && files.draft.isEmpty && files.chapters.isEmpty)
        let after = try snapshot(place, moved)
        #expect(after["notes.md"] == before["notes.md"] && after["audio.m4a"] == before["audio.m4a"] && files.notes == "- [00:45] Deck late\n")
        // meeting.json is the file it was: its title, times, recording and tags, and only who was in it may change.
        func details(_ data: Data?) throws -> NSDictionary {
            let data = try #require(data)
            var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            json["participants"] = nil
            return json as NSDictionary
        }
        #expect(try details(after["meeting.json"]) == details(before["meeting.json"]))
        #expect(files.meta.title == "Weekly sync, renamed" && files.meta.recording == first && files.meta.tags == ["launch"] && files.meta.category == "Acme" && files.meta.imported == nil)
        #expect(files.meta.participants == ["John Doe", "Jane Smith"])

        // One call still: Jane Smith keeps the fingerprint she has from it (from the call's own track,
        // not this one of everyone mixed), and yours is kept from the one track, as from a file's.
        let prints = Voiceprints.load(place.voiceprints)
        #expect(prints.people["Jane Smith"]?.samples.map(\.call) == [first] && prints.people["Jane Smith"]?.samples.map(\.embedding) == [[1, 0, 0]])
        #expect(prints.people["John Doe"]?.samples.map(\.embedding) == [[0, 1, 0]])
        // No new meeting: nothing more waits for Reminders or the Shortcut.
        #expect(Set(try #require(tryJSON(WaitingMeetings.self, place.todoReminders)).waiting.keys) == [first])
        #expect(Set(try #require(tryJSON(WaitingMeetings.self, place.afterSave)).waiting.keys) == [first])
        // The copy made of the audio goes, whatever Keep call audio says, and the meeting's stays.
        var keeping = config
        keeping.keepAudio = true
        let saved = try #require(Recordings.get(rec.id, recordings: place.recordings))
        #expect(saved.state == .saved && !Recordings.hasAudio(saved) && Recordings.meetingPath(saved, meetingsRoot: place.meetings) == nil)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty && waiting(place).isEmpty)
        #expect(try snapshot(place, moved)["audio.m4a"] == before["audio.m4a"])

        // With to-dos turned off they're not written again, so those there are left alone.
        try library.write(moved, .summary, "## Deck\n- Late.\n")
        try library.write(moved, .todo, "- [ ] One I added\n")
        keeping.todosEnabled = false
        let again = try analysed(try await regenerateTranscript(of: moved, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings),
                                 place, lines: [Line(speaker: "A", start: 41, end: 70, text: "Late, I’m afraid.")], speakers: [speaker("A", 200)])
        try place.save(keeping, again, ["A": .name("Jane Smith")])
        files = try library.read(moved)
        #expect(files.transcript == "**[00:41] Jane Smith:** Late, I’m afraid.\n" && files.summary.isEmpty && files.todo == "- [ ] One I added\n")
        // You were on the call it was saved from, whoever the one track's voices turn out to be.
        let done = try #require(Recordings.get(again.id, recordings: place.recordings))
        #expect(files.meta.participants == ["John Doe", "Jane Smith"] && !Recordings.hasAudio(done))
    }

    /// A name put right in Who's who (Jane Smith, from the transcript as it was, made Joe Bloggs) takes
    /// the fingerprint saved from the call with it, as Rename People does: left with her too, one voice
    /// would be two people, and the next call recognised as neither. Only when everyone the old name
    /// was has the one new name: split between two, the fingerprint stays where it is.
    @Test func aNamePutRightTakesTheCallsFingerprint() async throws {
        let place = Place()
        defer { place.remove() }
        let config = place.config
        let (rel, first) = try savedCall(place, config)
        var rec = try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings)
        rec = try analysed(rec, place, lines: [Line(speaker: "B", start: 41, end: 70, text: "The deck is running late."),
                                               Line(speaker: "B", start: 75, end: 100, text: "It needs another week.")],
                           speakers: [speaker("B", 200, [0.6, 0.8, 0])])
        nameVoicesFromBefore(rec, meetingsRoot: place.meetings)
        #expect(try loadAnalysis(rec).speakers.first?.suggestion == Suggestion(name: "Jane Smith", how: .earlier, detail: ""))
        try place.save(config, rec, ["B": .name("Joe Bloggs")])
        var prints = Voiceprints.load(place.voiceprints)
        // Hers was the one from the call's own track, and her only one, so she's forgotten.
        #expect(prints.people["Jane Smith"] == nil)
        #expect(prints.people["Joe Bloggs"]?.samples.map(\.call) == [first] && prints.people["Joe Bloggs"]?.samples.map(\.embedding) == [[1, 0, 0]])
        #expect(prints.match([1, 0, 0])?.name == "Joe Bloggs")

        // Again, his two paragraphs as two voices now, one of them given to someone else: his stays his.
        rec = try analysed(try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings),
                           place, lines: [Line(speaker: "B", start: 41, end: 70, text: "The deck is running late."),
                                          Line(speaker: "C", start: 75, end: 100, text: "It needs another week.")],
                           speakers: [speaker("B", 100, [0.6, 0.8, 0]), speaker("C", 100, [0, 0, 1])])
        try place.save(config, rec, ["B": .name("Joe Bloggs"), "C": .name("Richard Roe")])
        prints = Voiceprints.load(place.voiceprints)
        #expect(prints.people["Joe Bloggs"]?.samples.map(\.embedding) == [[1, 0, 0]])
        #expect(prints.people["Richard Roe"]?.samples.map(\.call) == [first] && prints.people["Richard Roe"]?.samples.map(\.embedding) == [[0, 0, 1]])
    }

    /// A meeting saved without checking who's who keeps its recording's analysis to name its voices
    /// from later. That would write the old lines back over a regenerated transcript, so it's put aside.
    @Test func aMeetingSavedWithoutCheckingIsCheckedNow() async throws {
        let place = Place()
        defer { place.remove() }
        let config = place.config
        let (rel, first) = try savedCall(place, config, unchecked: true)
        #expect(Recordings.unchecked(recordings: place.recordings).map(\.id) == [first])
        let rec = try analysed(try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings),
                               place, lines: [Line(speaker: "A", start: 41, end: 70, text: "The deck is late.")], speakers: [speaker("A", 200)])
        try place.save(config, rec, ["A": .name("Jane Smith")])
        #expect(Recordings.unchecked(recordings: place.recordings).isEmpty)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty && waiting(place).isEmpty)
    }

    /// A meeting recorded in parts (Carry On Recording) stays in parts: each part's lines are those
    /// said in its span of the one recording, under the line it had, with its times on the meeting's
    /// clock as before. meeting.json's parts are as they were, and it can be carried on again.
    @Test func aMeetingInPartsStaysInParts() async throws {
        let place = Place()
        defer { place.remove() }
        var config = place.config
        config.keepAudio = true
        let first = try place.recording("2026-11-10T14-00-00-000Z", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:00:02.000Z",
                                        lines: [Line(speaker: me, start: 0, end: 1, text: "One.")], tone: (2, 440, 0.25))
        let rel = try place.save(config, first)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        let second = try place.recording("2026-11-10T14-10-00-000Z", from: "2026-11-10T14:10:00.000Z", to: "2026-11-10T14:10:01.000Z",
                                         lines: [Line(speaker: me, start: 0, end: 1, text: "Two.")],
                                         carriesOn: CarryOn(meeting: rel, recording: first.id), tone: (1, 880, 0.5))
        try place.save(config, second)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        let library = Meetings(root: place.meetings)
        let old = try library.read(rel)
        let line = try #require(transcriptParts(old.transcript).last?.line)
        #expect(old.transcript == "**[00:00] John Doe:** One.\n\n\(line)\n\n**[00:03] John Doe:** Two.\n" && old.meta.carriedOn?.map(\.at) == [3])

        // One voice either side of where the second part starts, with no pause to speak of between:
        // they're still two paragraphs, one in each part.
        var rec = try analysed(try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings),
                               place, lines: [Line(speaker: "A", start: 0.2, end: 1, text: "One again."), Line(speaker: "A", start: 1.5, end: 2.8, text: "Still the first part."),
                                              Line(speaker: "A", start: 3.1, end: 3.6, text: "Two again."), Line(speaker: "B", start: 3.7, end: 4, text: "Yes.")],
                               speakers: [speaker("A", 60, [1, 0, 0]), speaker("B", 40, [0, 0, 1])])
        // Someone remembered from the second part keeps that fingerprint: it's from the call's own
        // track, under the part's recording, and isn't joined by one from the meeting's mixed audio.
        try addVoiceprints([("Joe Bloggs", [0, 1, 0])], call: second.id, file: place.voiceprints)
        #expect(try place.save(config, rec, ["A": .name("Jane Smith"), "B": .name("Joe Bloggs")]) == rel)
        let prints = Voiceprints.load(place.voiceprints)
        #expect(prints.people["Joe Bloggs"]?.samples.map(\.call) == [second.id] && prints.people["Joe Bloggs"]?.samples.map(\.embedding) == [[0, 1, 0]])
        #expect(prints.people["Jane Smith"]?.samples.map(\.call) == [first.id])
        var files = try library.read(rel)
        let partTwo = "**[00:03] Jane Smith:** Two again.\n\n**[00:03] Joe Bloggs:** Yes."
        #expect(files.transcript == "**[00:00] Jane Smith:** One again. Still the first part.\n\n\(line)\n\n\(partTwo)\n")
        #expect(files.meta.carriedOn == old.meta.carriedOn && files.meta.recordings == [first.id, second.id])
        #expect(files.meta.endedAt == old.meta.endedAt && files.meta.length == old.meta.length && files.meta.startedAt == old.meta.startedAt)
        #expect(files.meta.participants == ["John Doe", "Jane Smith", "Joe Bloggs"])
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)

        // A part nothing was heard in keeps the lines it had: its audio may not be in the meeting's.
        rec = try analysed(try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings),
                           place, lines: [Line(speaker: "A", start: 0.2, end: 1, text: "One, once more.")], speakers: [speaker("A", 60)])
        try place.save(config, rec, ["A": .name("Jane Smith")])
        files = try library.read(rel)
        #expect(files.transcript == "**[00:00] Jane Smith:** One, once more.\n\n\(line)\n\n\(partTwo)\n" && files.meta.carriedOn == old.meta.carriedOn)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)

        // Carried on again afterwards, as before: a third part, after the second.
        let third = try place.recording("2026-11-10T14-20-00-000Z", from: "2026-11-10T14:20:00.000Z", to: "2026-11-10T14:20:01.000Z",
                                        lines: [Line(speaker: me, start: 0, end: 1, text: "Three.")],
                                        carriesOn: CarryOn(meeting: rel, recording: first.id), tone: (1, 660, 0.5))
        try place.save(config, third)
        files = try library.read(rel)
        let parts = transcriptParts(files.transcript)
        #expect(parts.count == 3 && parts[1].text == partTwo && parts[2].text.hasSuffix("John Doe:** Three.") && files.meta.recordings.count == 3)
        #expect(try #require(files.meta.carriedOn?.last?.at) > 3)
    }

    /// Where a call was paused, a regenerated transcript starts a new paragraph, as its first did: the
    /// pauses are kept in meeting.json, each part's on the meeting's clock, and stay there through
    /// carrying on, naming a part's voices later, Rename People and regenerating itself. A meeting
    /// without them is regenerated as it always was.
    @Test func paragraphsStayApartAtPauses() async throws {
        let place = Place()
        defer { place.remove() }
        var config = place.config
        config.keepAudio = true
        /// Three seconds of a call paused half way (its microphone's track; the call's, which starts
        /// 0.1 s later, says the same), with what was said either side of it.
        func paused(_ id: String, at time: String, _ first: String, _ second: String, carriesOn: CarryOn? = nil) throws -> Recording {
            let start = "2026-11-10T\(time):00.000Z"
            let rec = try place.recording(id, from: start, to: "2026-11-10T\(time):03.000Z",
                                          lines: [Line(speaker: "A", start: 0.2, end: 1.4, text: first), Line(speaker: "A", start: 1.6, end: 2.8, text: second)],
                                          speakers: [speaker("A", 60)], carriesOn: carriesOn, tone: (3, 440, 0.25))
            try writeAtomic(rec.dir.appendingPathComponent(RecorderFile.meta),
                            try encodeJSON(RecorderMeta(startedAt: start, endedAt: "2026-11-10T\(time):03.000Z", micOffset: 0, systemOffset: 0.1,
                                                        micPauses: [1.5], systemPauses: [1.4])))
            return rec
        }
        let library = Meetings(root: place.meetings)
        func said(_ rel: String) throws -> [String] { parseTranscript(try library.read(rel).transcript).map(\.text) }
        func regenerated(_ rel: String, _ lines: [Line]) async throws {
            let rec = try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings)
            try place.save(config, try analysed(rec, place, lines: lines, speakers: [speaker("A", 60)]), ["A": .name("Jane Smith")])
            #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        }

        let first = try paused("2026-11-10T14-00-00-000Z", at: "14:00", "One.", "Two.")
        let rel = try place.save(config, first, ["A": .name("Jane Smith")])
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        #expect(try said(rel) == ["One.", "Two."] && library.read(rel).meta.pauses == [1.5])
        let again = [Line(speaker: "A", start: 0.2, end: 1.4, text: "One again."), Line(speaker: "A", start: 1.6, end: 2.8, text: "Two again.")]
        try await regenerated(rel, again)
        #expect(try said(rel) == ["One again.", "Two again."] && library.read(rel).meta.pauses == [1.5])

        // Carried on, and that part paused too: its pause is as far into the meeting as the part is.
        // Saved without checking who's who, then named: the pauses aren't added a second time.
        let second = try paused("2026-11-10T14-10-00-000Z", at: "14:10", "Three.", "Four.", carriesOn: CarryOn(meeting: rel, recording: first.id))
        try place.save(config, second, ["A": .name("")], unchecked: true)
        let at = try #require(library.read(rel).meta.carriedOn?.first?.at)
        #expect(at >= 3)
        try place.save(config, second, ["A": .name("Jane Smith")], into: rel)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        try library.renameSpeakers(rel, ["Jane Smith": "Joe Bloggs"], me: "John Doe", voiceprints: place.voiceprints)
        #expect(try library.read(rel).meta.pauses == [1.5, at + 1.5])
        try await regenerated(rel, again + [Line(speaker: "A", start: at + 0.2, end: at + 1.4, text: "Three again."), Line(speaker: "A", start: at + 1.6, end: at + 2.8, text: "Four again.")])
        #expect(try said(rel) == ["One again.", "Two again.", "Three again.", "Four again."] && library.read(rel).meta.pauses == [1.5, at + 1.5])

        // Saved before pauses were kept: nothing says where they were.
        try library.changeMeetingJSON(rel) { $0["pauses"] = nil }
        try await regenerated(rel, again)
        #expect(try Array(said(rel).prefix(1)) == ["One again. Two again."] && library.read(rel).meta.pauses == nil)
    }

    /// Naming the voices of a meeting saved without checking writes its meeting.json again, whole:
    /// the pauses stay, from the recording or, when that has lost its times, as the meeting has them.
    @Test func namingVoicesLaterKeepsThePauses() throws {
        let place = Place()
        defer { place.remove() }
        let rec = try place.recording("2026-11-10T14-00-00-000Z", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:00:03.000Z",
                                      lines: [Line(speaker: "A", start: 0.2, end: 1.4, text: "One.")], speakers: [speaker("A", 60)], tone: (3, 440, 0.25))
        let meta = rec.dir.appendingPathComponent(RecorderFile.meta)
        try writeAtomic(meta, try encodeJSON(RecorderMeta(startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:00:03.000Z", micOffset: 0, systemOffset: 0,
                                                          micPauses: [2.0004, 1.5])))
        let rel = try place.save(place.config, rec, unchecked: true)
        let library = Meetings(root: place.meetings)
        let first = try library.read(rel).meta
        #expect(first.pauses == [1.5, 2] && first.length != nil)
        try FileManager.default.removeItem(at: meta)
        try place.save(place.config, rec, ["A": .name("Jane Smith")], into: rel)
        let files = try library.read(rel)
        #expect(files.meta.pauses == [1.5, 2] && files.meta.participants == ["John Doe", "Jane Smith"])
        #expect(files.meta.length == first.length)
    }

    /// Until it's saved the meeting is as it was, to the byte: when the analysis never finishes, when
    /// it finds no speech, when the recording is discarded from Who's who. And one whose meeting has
    /// gone isn't saved as a meeting of its own.
    @Test func discardedOrFailedLeavesTheMeetingAsItWas() async throws {
        let place = Place()
        defer { place.remove() }
        let config = place.config
        let (rel, _) = try savedCall(place, config)
        let library = Meetings(root: place.meetings)
        try library.write(rel, .summary, "## Deck\n- Jane Smith says the deck is late.\n")
        try library.write(rel, .todo, "- [x] Send the deck — Jane Smith\n")
        try library.write(rel, .draft, "The deck is late.\n")
        let before = try snapshot(place, rel)

        // Transcribing failed, or was stopped: there's no analysis, and nothing to name or save.
        var rec = try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings)
        nameVoicesFromBefore(rec, meetingsRoot: place.meetings)
        #expect(throws: (any Error).self) { try place.save(config, rec, [:]) }
        #expect(try snapshot(place, rel) == before && Recordings.get(rec.id, recordings: place.recordings)?.state == .recorded)

        // No speech was found: saving is refused rather than leaving the meeting with no transcript.
        rec = try analysed(rec, place, lines: [], speakers: [])
        let silent = #expect(throws: OatcakeError.self) { try place.save(config, rec, [:]) }
        #expect(silent?.localizedDescription.contains("No speech was found") == true)
        #expect(try snapshot(place, rel) == before)

        // Analysed, its voices named from the transcript as it is, then discarded from Who's who.
        rec = try analysed(rec, place, lines: [Line(speaker: "A", start: 41, end: 70, text: "The deck is running late.")], speakers: [speaker("A", 200)])
        nameVoicesFromBefore(rec, meetingsRoot: place.meetings)
        #expect(try loadAnalysis(rec).speakers.first?.suggestion == Suggestion(name: "Jane Smith", how: .earlier, detail: ""))
        try Recordings.discard(rec.id, recordings: place.recordings)
        #expect(try snapshot(place, rel) == before && waiting(place).isEmpty)

        // The meeting went to the Trash while it was transcribed: it isn't made again from this.
        rec = try analysed(try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings),
                           place, lines: [Line(speaker: "A", start: 41, end: 70, text: "The deck is running late.")], speakers: [speaker("A", 200)])
        try FileManager.default.removeItem(at: place.meetings.appendingPathComponent(rel))
        let gone = #expect(throws: OatcakeError.self) { try place.save(config, rec, ["A": .name("Jane Smith")]) }
        #expect(gone?.localizedDescription.contains("couldn’t be found") == true)
        #expect((try FileManager.default.subpathsOfDirectory(atPath: place.meetings.path)).allSatisfy { !$0.hasSuffix("meeting.json") })
        #expect(Recordings.get(rec.id, recordings: place.recordings)?.state == .processed)
    }

    /// A meeting no recording of Oatcake's was saved from (imported from Quill, with its audio) is
    /// known by where it is, and followed there when it's renamed or moved.
    @Test func aMeetingWithNoRecordingOfItsOwnIsFollowed() async throws {
        let place = Place()
        defer { place.remove() }
        let config = place.config
        let (made, _) = try savedCall(place, config)
        let rel = "Quill/2026-11-09 1100 Review"
        let dir = place.meetings.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: place.meetings.appendingPathComponent(made + "/audio.m4a"), to: dir.appendingPathComponent("audio.m4a"))
        try #"{"source":"quill","quillMeeting":"made-up","title":"Review","participants":["Jane Smith"]}"#
            .write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
        try "**[00:41] Jane Smith:** The deck is late.\n".write(to: dir.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)

        var rec = try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings)
        #expect(rec.regenerates == Regenerates(meeting: rel, recording: nil) && rec.title == "Review")
        #expect(whyNotRegenerated(rel, meetingsRoot: place.meetings, recordings: place.recordings)?.contains("already being regenerated") == true)
        let moved = try Meetings(root: place.meetings).retitle(rel, to: "Review, renamed")
        #expect(meetingRegenerated(by: rec, meetingsRoot: place.meetings) == nil)
        Recordings.folderMoved(from: rel, to: moved, recordings: place.recordings)
        rec = try #require(Recordings.get(rec.id, recordings: place.recordings))
        #expect(rec.regenerates?.meeting == moved && meetingRegenerated(by: rec, meetingsRoot: place.meetings) == moved)

        rec = try analysed(rec, place, lines: [Line(speaker: "A", start: 41, end: 70, text: "The deck is running late.")], speakers: [speaker("A", 200, [1, 0, 0])])
        nameVoicesFromBefore(rec, meetingsRoot: place.meetings)
        let decisions = try #require(everyoneAccountedFor(try loadAnalysis(rec), myName: config.myName))
        #expect(try place.save(config, rec, decisions) == moved)
        let files = try Meetings(root: place.meetings).read(moved)
        #expect(files.transcript == "**[00:41] Jane Smith:** The deck is running late.\n" && files.meta.source == "quill" && files.meta.recording == nil)
        // You weren't in it as it was imported, and no voice in it is you.
        #expect(files.meta.participants == ["Jane Smith"])
    }

    /// A meeting imported from Quill with its audio has no recording of Oatcake's for its voices'
    /// fingerprints to be kept under, so they're kept under the Quill meeting it came from: regenerated
    /// again, it keeps the one set, and Rename People moves them as it would any meeting's.
    @Test func aMeetingFromQuillKeepsOneSetOfFingerprints() async throws {
        let place = Place()
        defer { place.remove() }
        let config = place.config
        let (made, _) = try savedCall(place, config)
        try FileManager.default.removeItem(at: place.voiceprints)
        let rel = "Quill/2026-11-09 1100 Review"
        let dir = place.meetings.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: place.meetings.appendingPathComponent(made + "/audio.m4a"), to: dir.appendingPathComponent("audio.m4a"))
        try #"{"source":"quill","quillMeeting":"made-up","title":"Review","participants":["Jane Smith"]}"#
            .write(to: dir.appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
        try "**[00:41] Jane Smith:** The deck is late.\n".write(to: dir.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        let before = try Data(contentsOf: dir.appendingPathComponent("meeting.json"))

        for embedding: [Float] in [[1, 0, 0], [0.8, 0.6, 0]] {
            let rec = try analysed(try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings),
                                   place, lines: [Line(speaker: "A", start: 41, end: 70, text: "The deck is running late.")], speakers: [speaker("A", 200, embedding)])
            try place.save(config, rec, ["A": .name("Jane Smith")])
            #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty && waiting(place).isEmpty)
        }
        // The first time's, kept the second time as a recording's is.
        #expect(Voiceprints.load(place.voiceprints).people["Jane Smith"]?.samples.map(\.call) == ["made-up"])
        #expect(Voiceprints.load(place.voiceprints).people["Jane Smith"]?.samples.map(\.embedding) == [[1, 0, 0]])
        // meeting.json is as it was imported, but for who was in it, which is the same.
        #expect(try Data(contentsOf: dir.appendingPathComponent("meeting.json")) == before)

        try Meetings(root: place.meetings).renameSpeakers(rel, ["Jane Smith": "Joe Bloggs"], me: config.myName, voiceprints: place.voiceprints)
        let prints = Voiceprints.load(place.voiceprints)
        #expect(prints.people["Jane Smith"] == nil && prints.people["Joe Bloggs"]?.samples.map(\.call) == ["made-up"])
    }

    // MARK: - Names from the transcript as it was

    /// A transcript as a meeting has it: you until 0:30, Jane Smith until 1:00, you until 1:30, Jane
    /// Smith until 2:00, then a voice nobody named and one that was several people.
    private let before = """
        **[00:00] John Doe:** Morning all.

        **[00:30] Jane Smith:** The deck is late.

        **[01:00] John Doe:** How late?

        **[01:30] Jane Smith:** A week.

        **[02:00] Voice 2:** That’s fine.

        **[02:30] Several people:** Agreed.

        """

    private func line(_ voice: String, _ start: Double, _ end: Double) -> Line { Line(speaker: voice, start: start, end: end, text: "Words.") }

    /// A voice that talks when one person did, by the old transcript, is that person: for most of
    /// what it said (earlierNameShare), and enough of it to go by (earlierNameSeconds).
    @Test func aVoiceIsNamedFromWhenItTalks() {
        // All of it in Jane Smith's half minute.
        #expect(namesFromBefore([line("A", 32, 58)], transcript: before) == ["A": "Jane Smith"])
        // A voice the new transcript split in two: both are her, each by its own talking.
        #expect(namesFromBefore([line("A", 31, 55), line("B", 91, 115)], transcript: before) == ["A": "Jane Smith", "B": "Jane Smith"])
        // Half in your paragraph and half in hers: neither's.
        #expect(namesFromBefore([line("A", 16, 46)], transcript: before).isEmpty)
        // Just under the share, and just over it: 22 of 28 seconds in hers, then 24 of 28.
        #expect(namesFromBefore([line("A", 36, 58), line("A", 70, 76)], transcript: before).isEmpty)
        #expect(namesFromBefore([line("A", 34, 58), line("A", 70, 74)], transcript: before) == ["A": "Jane Smith"])
        // All of it in hers, and too little of it to go by.
        #expect(namesFromBefore([line("A", 35, 50)], transcript: before).isEmpty)
        #expect(namesFromBefore([line("A", 35, 50), line("A", 95, 101)], transcript: before) == ["A": "Jane Smith"])
        // A label isn't a name to carry: a voice nobody named stays unnamed, and "Several people" is nobody.
        #expect(namesFromBefore([line("A", 121, 149), line("B", 151, 179)], transcript: before).isEmpty)
        // A paragraph runs until the next starts, and never more than half a minute: what's said
        // after that wasn't heard the first time, and is nobody's.
        #expect(namesFromBefore([line("A", 185, 215)], transcript: before).isEmpty)
        // Times are written in whole seconds, rounded down: a line that ends just into the second the
        // next paragraph is timed at is still all its own speaker's.
        #expect(namesFromBefore([line("A", 5, 30.8)], transcript: before) == ["A": "John Doe"])
        // Your microphone's lines are yours already.
        #expect(namesFromBefore([line(me, 32, 58)], transcript: before).isEmpty)
        // A transcript with no times in it (imported without them) names nobody.
        #expect(namesFromBefore([line("A", 32, 58)], transcript: "Jane Smith said the deck is late.\n").isEmpty)
    }

    /// A voice that talks where the transcript has your lines is you: it starts merged into you, as
    /// a voice recognised as you does. Your lines are under your name, or "Me" with none set.
    @Test func yourOwnNameMergesIntoYou() {
        let name = namesFromBefore([line("A", 2, 28), line("B", 32, 58)], transcript: before)
        #expect(name == ["A": "John Doe", "B": "Jane Smith"])
        func voice(_ id: String, _ name: String, _ how: Suggestion.How = .earlier) -> SpeakerInfo {
            speaker(id, 60, suggestion: Suggestion(name: name, how: how, detail: ""))
        }
        #expect(recognisedAsYou(voice("A", "John Doe"), myName: " john doe ") && !recognisedAsYou(voice("B", "Jane Smith"), myName: "John Doe"))
        #expect(recognisedAsYou(voice("A", "Me"), myName: "") && recognisedAsYou(voice("A", "Me"), myName: "John Doe"))
        #expect(!recognisedAsYou(voice("A", "John Doe"), myName: "") && !recognisedAsYou(voice("A", "John Doe", .transcript), myName: "John Doe"))
        // Saved with no question: you merged into you, and she under her name.
        let analysis = Analysis(title: "Weekly sync", startedAt: "2026-11-10T14:00:00.000Z", endedAt: "2026-11-10T14:30:00.000Z",
                                lines: [line("A", 2, 28), line("B", 32, 58)], speakers: [voice("A", "John Doe"), voice("B", "Jane Smith")],
                                echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        #expect(everyoneAccountedFor(analysis, myName: "John Doe") == ["A": .merge(into: me), "B": .name("Jane Smith")])
        #expect(suggestedDecisions(analysis)["B"] == .name("Jane Smith"))
    }

    /// In a meeting in parts a paragraph ends with its part: what's said at the start of the next
    /// part, before that part's first paragraph, isn't the last speaker's of the part before.
    @Test func aParagraphEndsWithItsPart() {
        let parts = "**[00:55] John Doe:** Shall we stop there?\n\n*Carried on at 15:10.*\n\n**[01:30] Jane Smith:** Where were we?\n"
        // The second part starts a minute in. Without that, your paragraph would run for its half minute.
        #expect(namesFromBefore([line("A", 61, 84)], transcript: parts, partsAt: [60]).isEmpty)
        #expect(namesFromBefore([line("A", 61, 84)], transcript: parts) == ["A": "John Doe"])
        // The second part's times are on the meeting's clock, as the new lines are.
        #expect(namesFromBefore([line("A", 61, 84), line("B", 91, 118)], transcript: parts, partsAt: [60]) == ["B": "Jane Smith"])
    }

    /// The whole of it, as the app does it once the recording is analysed: a voice gets the name the
    /// transcript has for whoever was talking then, in place of the name a voice match gave it; one
    /// the times say nothing of keeps its voice match; and with every voice known it's saved with no
    /// question, two voices that are one person as one.
    @Test func namedFromBeforeItsSavedWithNoQuestion() async throws {
        let place = Place()
        defer { place.remove() }
        let config = place.config
        let (rel, first) = try savedCall(place, config)
        var rec = try await regenerateTranscript(of: rel, asrModel: "parakeet-en", asrLanguage: "ar", meetingsRoot: place.meetings, recordings: place.recordings)
        // The one track's voices: you, Jane Smith in two voices (one of them recognised, wrongly and
        // surely, as someone else), and someone who said a few words, recognised from before.
        let joe = Suggestion(name: "Joe Bloggs", how: .voice, detail: "voice match 0.95", score: 0.95)
        let richard = Suggestion(name: "Richard Roe", how: .voice, detail: "voice match 0.90", score: 0.9)
        rec = try analysed(rec, place, lines: [Line(speaker: "A", start: 0.5, end: 27, text: "Good morning, all."),
                                               Line(speaker: "B", start: 41, end: 70, text: "The deck is running late."),
                                               Line(speaker: "C", start: 75.5, end: 100, text: "It needs another week."),
                                               Line(speaker: "D", start: 101, end: 104, text: "Fine by me.")],
                           speakers: [speaker("B", 200, [0.6, 0.8, 0], suggestion: joe), speaker("C", 100, [0.8, 0.6, 0]), speaker("A", 60, [0, 1, 0]),
                                      speaker("D", 3, [0, 0, 1], suggestion: richard)])
        nameVoicesFromBefore(rec, meetingsRoot: place.meetings)
        let analysis = try loadAnalysis(rec)
        func suggested(_ id: String) -> Suggestion? { analysis.speakers.first { $0.id == id }?.suggestion }
        let jane = Suggestion(name: "Jane Smith", how: .earlier, detail: "")
        #expect(suggested("B") == jane && suggested("C") == jane && suggested("A") == Suggestion(name: "John Doe", how: .earlier, detail: ""))
        #expect(suggested("D") == richard)
        let decisions = try #require(everyoneAccountedFor(analysis, myName: config.myName))
        #expect(decisions == ["A": .merge(into: me), "B": .name("Jane Smith"), "C": .name("Jane Smith"), "D": .name("Richard Roe")])

        try place.save(config, rec, decisions)
        let files = try Meetings(root: place.meetings).read(rel)
        #expect(files.transcript == "**[00:00] John Doe:** Good morning, all.\n\n**[00:41] Jane Smith:** The deck is running late.\n\n"
            + "**[01:15] Jane Smith:** It needs another week.\n\n**[01:41] Richard Roe:** Fine by me.\n")
        #expect(files.meta.participants == ["John Doe", "Jane Smith", "Richard Roe"])
        // The one fingerprint she has from this call stays as it was; none for Joe
        // Bloggs, whose name the transcript's took the place of; none from a few words.
        let prints = Voiceprints.load(place.voiceprints)
        #expect(prints.people["Jane Smith"]?.samples.map(\.embedding) == [[1, 0, 0]] && prints.people["Jane Smith"]?.samples.map(\.call) == [first])
        #expect(prints.people["Joe Bloggs"] == nil && prints.people["Richard Roe"] == nil && prints.people["John Doe"]?.samples.count == 1)

        // A voice neither the times nor a voice match can name: it waits for Who's who, with the others filled in.
        var waits = analysis
        waits.speakers.append(speaker("E", 12, [0, 0, 1]))
        waits.lines.append(Line(speaker: "E", start: 110, end: 122, text: "Sorry I’m late."))
        #expect(everyoneAccountedFor(waits, myName: config.myName) == nil)
    }
}
