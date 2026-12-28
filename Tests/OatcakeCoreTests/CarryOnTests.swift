import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

/// Carry On Recording: more of a call that's saved already, recorded into its meeting (CarryOn.swift,
/// saveMeeting). Every meeting, recording and name here is made up.
@Suite struct CarryOnTests {
    /// A folder for one test: its Meetings folder and recordings, and the files saving writes besides
    /// (voiceprints, the meetings waiting for Reminders or a script), so nothing reaches the Mac's own.
    struct Place {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-carry-on-\(UUID().uuidString)")
        var meetings: URL { tmp.appendingPathComponent("Meetings") }
        var recordings: URL { tmp.appendingPathComponent("Recordings") }
        var voiceprints: URL { tmp.appendingPathComponent("voiceprints.json") }
        var todoReminders: URL { tmp.appendingPathComponent("todo-reminders.json") }
        var afterSave: URL { tmp.appendingPathComponent("after-save.json") }
        var config: Config {
            var config = Config.defaults()
            config.myName = "John Doe"
            config.outputDir = meetings.path
            config.keepAudio = false
            config.llm = LlmConfig(model: LlmConfig.ownServer)
            return config
        }

        /// With the Meetings folder made, as on a first run: Oatcake doesn't make one that isn't there.
        init() { try? FileManager.default.createDirectory(at: meetings, withIntermediateDirectories: true) }

        func remove() { try? FileManager.default.removeItem(at: tmp) }

        /// A recording as the recorder and the analysis leave one: call.json, analysis.json and notes.json,
        /// and with `tone`, meta.json and a microphone track of a sine wave that long, that loud.
        func recording(_ id: String, title: String = "Weekly sync", from start: String, to end: String, lines: [Line],
                       speakers: [SpeakerInfo] = [], notes: [Note] = [], carriesOn: CarryOn? = nil, imported: Bool = false,
                       tone: (seconds: Double, hertz: Double, level: Double)? = nil) throws -> Recording {
            let dir = recordings.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var call = CallInfo(title: title, folder: "Team", startedAt: start)
            call.carriesOn = carriesOn
            call.imported = imported ? true : nil
            try writeAtomic(dir.appendingPathComponent("call.json"), try encodeJSON(call))
            let analysis = Analysis(title: title, startedAt: start, endedAt: end, lines: lines, speakers: speakers,
                                    echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
            try writeAtomic(dir.appendingPathComponent("analysis.json"), try encodeJSON(analysis))
            if !notes.isEmpty { try writeAtomic(dir.appendingPathComponent("notes.json"), try encodeJSON(notes)) }
            if let tone {
                try writeAtomic(dir.appendingPathComponent(RecorderFile.meta),
                                try encodeJSON(RecorderMeta(startedAt: start, endedAt: end, micOffset: 0, systemOffset: 0)))
                let samples = (0..<Int(tone.seconds * Double(sampleRate))).map { i in
                    Int16(32_767 * tone.level * sin(2 * Double.pi * tone.hertz * Double(i) / Double(sampleRate)))
                }
                try samples.withUnsafeBytes { Data($0) }.write(to: dir.appendingPathComponent(RecorderFile.micTrack))
            }
            return try #require(Recordings.get(id, recordings: recordings))
        }

        @discardableResult
        func save(_ config: Config, _ rec: Recording, _ decisions: [String: Decision] = [:], unchecked: Bool = false, into existing: String? = nil) throws -> String {
            try saveMeeting(config, rec, decisions: decisions, folder: "Team", title: rec.title, unchecked: unchecked, into: existing,
                            voiceprints: voiceprints, todoReminders: todoReminders, afterSave: afterSave)
        }
    }

    private func speaker(_ id: String, _ seconds: Double) -> SpeakerInfo {
        SpeakerInfo(id: id, seconds: seconds, embedding: nil, suggestion: nil, quotes: [])
    }

    private func date(_ iso: String) throws -> Date { try #require(parseISO(iso)) }

    /// The line between two parts of a transcript is nobody's: every reader of a transcript passes
    /// over it as a line someone said, and the parts are found again by it.
    @Test func carriedOnLineIsNobodys() throws {
        // 14:00 in the Mac's own time zone, which the line reads the day in: 14:00 UTC and 70 minutes
        // later fall on different days nine hours east of UTC (in Tokyo, say).
        let start = try #require(gregorian.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 14)))
        let later = start.addingTimeInterval(70 * 60)
        let uk = Locale(identifier: "en_GB")
        #expect(carriedOnWords(later, meetingStartedAt: start, locale: uk) == "Carried on at \(timeOfDay(later, locale: uk))")
        let nextDay = later.addingTimeInterval(86_400)
        #expect(carriedOnWords(nextDay, meetingStartedAt: start, locale: uk) == "Carried on at \(timeOfDay(nextDay, locale: uk)) on \(longDay(nextDay, locale: uk))")
        let line = carriedOnLine("Carried on at 15:10")
        #expect(line == "*Carried on at 15:10.*")
        // On a 12-hour clock and another day, it's still the line; a line someone said in italics is theirs.
        #expect(isCarriedOnLine("*Carried on at 3:10 PM on Wednesday, November 11, 2026.*"))
        #expect(!isCarriedOnLine("**[00:04] John Doe:** *Carried on at 15:10.*") && !isCarriedOnLine("Carried on at 15:10."))

        let transcript = "**[00:04] John Doe:** Shall we stop there?\n\n**[34:50] Voice 2:** Back after lunch.\n\n\(line)\n\n"
            + "**[35:02] Jane Smith:** Where were we?\n\n**[35:10] Voice 3:** Pricing.\n"
        #expect(parseTranscript(transcript).map(\.stamp) == ["00:04", "34:50", "35:02", "35:10"])
        #expect(meetingSpeakers(transcript).map(\.name) == ["John Doe", "Voice 2", "Jane Smith", "Voice 3"])
        #expect(highestVoiceNumber(in: transcript) == 3 && highestVoiceNumber(in: "**[00:04] John Doe:** Hi.\n") == 0)
        let parts = transcriptParts(transcript)
        #expect(parts.count == 2 && parts[0].line == nil && parts[1].line == line && parts[1].text.hasPrefix("**[35:02] Jane Smith:**"))
        #expect(joinedParts(parts) == transcript && transcriptParts("**[00:04] John Doe:** Hi.\n").count == 1)
        // The summary's times go to a line someone said, and so do the chapters'.
        #expect(checkedTimes("- Pricing [35:10]\n- Nothing [35:00]\n", in: transcript) == "- Pricing [35:10]\n- Nothing\n")
        #expect(chapters([ChapterTopic(title: "Pricing", at: "35:10")], in: transcript).map(\.stamp) == ["35:10"])

        // Search finds what was said after it carried on, under its time; Rename People renames
        // through every part and leaves the line as it is.
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-10 1400 Weekly sync"
        try meetings.write(rel, .transcript, transcript, meta: #"{"title":"Weekly sync","participants":["John Doe","Voice 2","Jane Smith","Voice 3"]}"#)
        let library = Meetings(root: meetings.root)
        let hit = try #require(library.search("pricing", in: [(rel, "Weekly sync")]).first)
        #expect(hit.file == .transcript && hit.line.contains("Pricing") && hit.stamp == "35:10")
        try library.renameSpeakers(rel, ["Voice 2": "Joe Bloggs", "Voice 3": "Richard Roe"], me: "John Doe",
                                   voiceprints: meetings.root.appendingPathComponent("voiceprints.json"))
        let renamed = try library.read(rel).transcript
        #expect(renamed.contains("**[34:50] Joe Bloggs:**") && renamed.contains("**[35:10] Richard Roe:**") && renamed.contains("\n\n\(line)\n\n"))
    }

    /// More of a call goes into its meeting, wherever it is now and under its title as it is now: its
    /// lines after a line saying when it carried on, their times on from where the meeting ended; its
    /// notes on the same clock; its people among the meeting's. Named later, only its own lines change.
    @Test func savesMoreOfAMeetingIntoIt() throws {
        let place = Place()
        defer { place.remove() }
        var config = place.config
        config.todosToReminders = true
        config.remindersList = "made-up-list"
        config.afterSave = .shortcut
        config.afterSaveShortcut = "Add to Notes"
        // A 35-minute call, saved without checking who's who: one voice named from before, one not.
        let first = try place.recording("2026-11-10T14-00-00-000Z", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:35:00.000Z",
                                        lines: [Line(speaker: me, start: 2, end: 4, text: "Morning all."),
                                                Line(speaker: "A", start: 600, end: 604, text: "The deck is late."),
                                                Line(speaker: "B", start: 2000, end: 2004, text: "Back after lunch.")],
                                        speakers: [speaker("A", 900), speaker("B", 40)], notes: [Note(at: 610, text: "Deck late")])
        let rel = try place.save(config, first, ["A": .name("Jane Smith"), "B": .name("")], unchecked: true)
        // Renamed while the rest of the call was recorded.
        let library = Meetings(root: place.meetings)
        let renamed = try library.retitle(rel, to: "Weekly sync, continued")
        let second = try place.recording("2026-11-10T15-10-00-000Z", from: "2026-11-10T15:10:00.000Z", to: "2026-11-10T15:20:00.000Z",
                                         lines: [Line(speaker: "C", start: 1, end: 3, text: "Where were we?"),
                                                 Line(speaker: me, start: 5, end: 8, text: "Pricing."),
                                                 Line(speaker: "D", start: 9, end: 12, text: "Agreed.")],
                                         speakers: [speaker("C", 300), speaker("D", 20)], notes: [Note(at: 6, text: "Pricing agreed")],
                                         carriesOn: CarryOn(meeting: rel, recording: first.id))
        // Who's who numbers its unnamed voices as saving will: on from the meeting's "Voice 2".
        #expect(voiceNumbersFrom(second, meetingsRoot: place.meetings) == 2 && voiceNumbersFrom(first, meetingsRoot: place.meetings) == 0)
        let path = try place.save(config, second, ["C": .name("Jane Smith"), "D": .name("")], unchecked: true)
        #expect(path == renamed && carriedOnInto(second.id, in: path, meetingsRoot: place.meetings)?.at == 2100 && carriedOnInto(first.id, in: path, meetingsRoot: place.meetings) == nil)
        // Said under the title it has now.
        #expect(carriedOnInto(second.id, in: path, meetingsRoot: place.meetings)?.title == "Weekly sync, continued")

        let words = carriedOnWords(try date("2026-11-10T15:10:00.000Z"), meetingStartedAt: try date("2026-11-10T14:00:00.000Z"))
        let partOne = "**[00:02] John Doe:** Morning all.\n\n**[10:00] Jane Smith:** The deck is late.\n\n**[33:20] Voice 2:** Back after lunch."
        let partTwo = "**[35:01] Jane Smith:** Where were we?\n\n**[35:05] John Doe:** Pricing.\n\n**[35:09] Voice 4:** Agreed."
        var files = try library.read(path)
        #expect(files.transcript == "\(partOne)\n\n*\(words).*\n\n\(partTwo)\n")
        #expect(files.notes == "- [10:10] Deck late\n- [35:06] Pricing agreed\n")
        let meta = files.meta
        #expect(meta.title == "Weekly sync, continued" && meta.recording == first.id && meta.recordings == [first.id, second.id])
        #expect(meta.carriedOn == [CarriedOnPart(recording: second.id, startedAt: "2026-11-10T15:10:00.000Z", at: 2100)])
        // It ends when the second part did, and runs 35 minutes and then the second part's 10.
        #expect(meta.startedAt == "2026-11-10T14:00:00.000Z" && meta.endedAt == "2026-11-10T15:20:00.000Z" && meta.length == 2700)
        #expect(meta.participants == ["John Doe", "Jane Smith", "Voice 2", "Voice 4"])
        // The second part is found as the meeting's wherever it goes, and its to-dos wait for Reminders on their own.
        let moved = try library.retitle(path, to: "Weekly sync, all of it")
        #expect(Recordings.meetingPath(try #require(Recordings.get(second.id, recordings: place.recordings)), meetingsRoot: place.meetings) == moved)
        let waiting = try #require(tryJSON(WaitingMeetings.self, place.todoReminders)).waiting
        #expect(Set(waiting.keys) == [first.id, second.id])
        // And so does the Shortcut set to run when a meeting is saved: it runs again once the part is ready.
        #expect(Set(try #require(tryJSON(WaitingMeetings.self, place.afterSave)).waiting.keys) == [first.id, second.id])

        // Saved again after a failure part-way: in its own place, not added a second time.
        try place.save(config, second, ["C": .name("Jane Smith"), "D": .name("")], unchecked: true)
        files = try library.read(moved)
        #expect(files.transcript == "\(partOne)\n\n*\(words).*\n\n\(partTwo)\n" && files.notes == "- [10:10] Deck late\n- [35:06] Pricing agreed\n")
        #expect(files.meta.carriedOn?.count == 1 && files.meta.length == 2700)

        // Its voices named later: only its lines change. "Voice 4" becomes Richard Roe in the summary,
        // but Jane Smith, who is in the first part too, isn't changed there to the second part's Jane Doe.
        try library.write(moved, .summary, "## Deck\n- Jane Smith says the deck is late.\n\n## \(words)\n\n### Pricing\n- Voice 4 agreed.\n")
        try library.write(moved, .todo, "- [ ] Send the deck — Jane Smith\n- [ ] Check the numbers — Voice 4\n")
        try place.save(config, try #require(Recordings.get(second.id, recordings: place.recordings)),
                       ["C": .name("Jane Doe"), "D": .name("Richard Roe")], into: moved)
        files = try library.read(moved)
        #expect(files.transcript == "\(partOne)\n\n*\(words).*\n\n"
            + "**[35:01] Jane Doe:** Where were we?\n\n**[35:05] John Doe:** Pricing.\n\n**[35:09] Richard Roe:** Agreed.\n")
        #expect(files.summary == "## Deck\n- Jane Smith says the deck is late.\n\n## \(words)\n\n### Pricing\n- Richard Roe agreed.\n")
        #expect(files.todo == "- [ ] Send the deck — Jane Smith\n- [ ] Check the numbers — Richard Roe\n")
        #expect(files.meta.carriedOn?.count == 1 && files.meta.endedAt == "2026-11-10T15:20:00.000Z" && files.meta.length == 2700)
        #expect(files.meta.participants == ["John Doe", "Jane Smith", "Voice 2", "Jane Doe", "Richard Roe"])
        #expect(files.notes == "- [10:10] Deck late\n- [35:06] Pricing agreed\n")

        // A third part, two days later: on from where the second ended, its voices on from the parts
        // before it, and the line says which day. More than a day after the meeting started, so it's
        // another day in every time zone: the line reads the day in the Mac's own.
        let third = try place.recording("2026-11-12T09-00-00-000Z", from: "2026-11-12T09:00:00.000Z", to: "2026-11-12T09:05:00.000Z",
                                        lines: [Line(speaker: "E", start: 2, end: 4, text: "One more thing.")], speakers: [speaker("E", 30)],
                                        carriesOn: CarryOn(meeting: rel, recording: first.id))
        try place.save(config, third, ["E": .name("")])
        files = try library.read(moved)
        let anotherDay = carriedOnWords(try date("2026-11-12T09:00:00.000Z"), meetingStartedAt: try date("2026-11-10T14:00:00.000Z"))
        #expect(anotherDay.hasSuffix(" on \(longDay(try date("2026-11-12T09:00:00.000Z")))"))
        #expect(files.transcript.hasSuffix("**[35:09] Richard Roe:** Agreed.\n\n*\(anotherDay).*\n\n**[45:02] Voice 3:** One more thing.\n"))
        #expect(files.meta.carriedOn?.map(\.at) == [2100, 2700] && files.meta.length == 3000 && files.meta.recordings.count == 3)
    }

    /// Rename People in a meeting carried on moves the fingerprint of every part of the call.
    @Test func renamingMovesEveryPartsVoiceprint() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-10 1400 Weekly sync"
        try meetings.write(rel, .transcript, "**[00:04] Jane Smith:** Hi.\n\n*Carried on at 15:10.*\n\n**[35:01] Jane Smith:** Back again.\n",
                           meta: #"{"title":"Weekly sync","recording":"call-a","carriedOn":[{"recording":"call-b","startedAt":"2026-11-10T15:10:00.000Z","at":2100}]}"#)
        let file = meetings.root.appendingPathComponent("voiceprints.json")
        let sample = { (call: String) in Voiceprints.Sample(embedding: [1, 0], call: call, at: "2026-11-10T14:00:00.000Z") }
        try Voiceprints(model: voiceprintModel, people: ["Jane Smith": .init(samples: [sample("call-a"), sample("call-b")])]).save(file)
        try Meetings(root: meetings.root).renameSpeakers(rel, ["Jane Smith": "Jane Doe"], me: "John Doe", voiceprints: file)
        #expect(knownVoices(file).map(\.name) == ["Jane Doe"])
    }

    /// Saving into a meeting that's there already (naming its voices later, or a part carried on)
    /// changes its meeting.json once a change under way is done (a tag added, here by another
    /// process), and from the file as that left it: the tag stays, and so does what the save changed.
    @Test func savingIntoAMeetingKeepsAChangeMadeMeanwhile() async throws {
        let place = Place()
        defer { place.remove() }
        let config = place.config
        let first = try place.recording("2026-11-10T14-00-00-000Z", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:35:00.000Z",
                                        lines: [Line(speaker: me, start: 2, end: 4, text: "Morning all."),
                                                Line(speaker: "A", start: 10, end: 12, text: "The deck is late.")],
                                        speakers: [speaker("A", 300)])
        let rel = try place.save(config, first, ["A": .name("")], unchecked: true)
        let file = place.meetings.appendingPathComponent(rel + "/meeting.json")
        let library = Meetings(root: place.meetings)

        // Its voices named later: meeting.json is written whole, with the tag it was given meanwhile.
        let named = try #require(Recordings.get(first.id, recordings: place.recordings))
        try await whileAnotherProcessChanges(file, in: place.meetings, changingJSON { $0["tags"] = ["launch"] }) {
            _ = try place.save(config, named, ["A": .name("Jane Smith")], into: rel)
        }
        var meta = try library.read(rel).meta
        #expect(meta.participants == ["John Doe", "Jane Smith"] && meta.tags == ["launch"])

        // A part carried on: its entry goes in beside the tag added meanwhile.
        let second = try place.recording("2026-11-10T15-10-00-000Z", from: "2026-11-10T15:10:00.000Z", to: "2026-11-10T15:20:00.000Z",
                                         lines: [Line(speaker: "C", start: 1, end: 3, text: "Where were we?")], speakers: [speaker("C", 60)],
                                         carriesOn: CarryOn(meeting: rel, recording: first.id))
        try await whileAnotherProcessChanges(file, in: place.meetings, changingJSON { $0["tags"] = ["launch", "pricing"] }) {
            _ = try place.save(config, second, ["C": .name("Jane Doe")])
        }
        meta = try library.read(rel).meta
        #expect(meta.carriedOn?.map(\.recording) == [second.id] && meta.tags == ["launch", "pricing"])
        #expect(meta.participants == ["John Doe", "Jane Smith", "Jane Doe"])
    }

    /// More of a meeting that has gone (to the Trash, while it was recorded) is saved as a meeting of
    /// its own, as any call is, in the folder that meeting was in.
    @Test func meetingGoneMeanwhile() throws {
        let place = Place()
        defer { place.remove() }
        let config = place.config
        let first = try place.recording("2026-11-10T14-00-00-000Z", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:35:00.000Z",
                                        lines: [Line(speaker: me, start: 2, end: 4, text: "Morning all.")])
        let rel = try place.save(config, first)
        try FileManager.default.removeItem(at: place.meetings.appendingPathComponent(rel))
        let second = try place.recording("2026-11-10T15-10-00-000Z", from: "2026-11-10T15:10:00.000Z", to: "2026-11-10T15:20:00.000Z",
                                         lines: [Line(speaker: me, start: 1, end: 3, text: "Where were we?")],
                                         carriesOn: CarryOn(meeting: rel, recording: first.id))
        let path = try place.save(config, second)
        let files = try Meetings(root: place.meetings).read(path)
        #expect(path != rel && path.hasPrefix("Team/") && carriedOnInto(second.id, in: path, meetingsRoot: place.meetings) == nil)
        #expect(files.transcript == "**[00:01] John Doe:** Where were we?\n" && files.meta.recording == second.id && files.meta.carriedOn == nil)
    }

    /// A meeting carried on whose second part has its summary written: from that part's lines alone,
    /// with the summary before it for context and its to-dos not to repeat, under its own heading
    /// below the first part's, above your notes. Its to-dos go below the meeting's, its chapters among
    /// the meeting's. Written again (Try again, or a voice left out), only its section changes.
    @Test func summaryOfThePartCarriedOn() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-10 1400 Weekly sync"
        let partTwo = "2026-11-10T15-10-00-000Z"
        let words = carriedOnWords(try date("2026-11-10T15:10:00.000Z"), meetingStartedAt: try date("2026-11-10T14:00:00.000Z"))
        try meetings.write(rel, .transcript, "**[10:00] Jane Smith:** The deck is late.\n\n*\(words).*\n\n**[35:01] Jane Smith:** Where were we?\n\n"
                           + "**[35:05] John Doe:** Pricing. I'll send the numbers.\n\n**[50:00] Jane Smith:** Then the launch.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"2026-11-10T14:00:00.000Z","endedAt":"2026-11-10T15:30:00.000Z","#
                           + #""participants":["John Doe","Jane Smith"],"recording":"2026-11-10T14-00-00-000Z","length":3300,"#
                           + #""carriedOn":[{"recording":"2026-11-10T15-10-00-000Z","startedAt":"2026-11-10T15:10:00.000Z","at":2100}]}"#)
        try meetings.write(rel, .summary, "## Deck\n- Jane Smith says the deck is late [10:00].\n\n## Your notes\n\n- [10:10] Deck late\n")
        try meetings.write(rel, .todo, "- [ ] Send the deck — Jane Smith — [10:00]\n")
        try meetings.write(rel, .notes, "- [10:10] Deck late\n- [35:06] Pricing agreed\n")
        try meetings.write(rel, .chapters, "- [10:00] Deck\n")
        let server = try await StandIn.model { request in
            if request.json["response_format"] == nil { return "## Pricing\n- John Doe will send the numbers [35:05].\n" }
            return request.messages.user.contains("List the main topics")
                ? #"{"chapters":[{"title":"Pricing","at":"35:05"},{"title":"Launch","at":"50:00"}]}"#
                : #"{"todos":[{"task":"Send the deck","owner":"Jane Smith","due":null,"at":"[35:01]"},{"task":"Send the numbers","owner":"John Doe","due":null,"at":"[35:05]"}]}"#
        }
        var config = server.config
        config.outputDir = meetings.root.path
        // A part has the meeting's tags: none are suggested with its summary.
        config.tagsEnabled = true

        let draft = try #require(try await draftCarriedOn(config, meeting: rel, part: partTwo))
        let sent = server.requests.map(\.messages.user)
        #expect(sent.count == 3)
        // The summary before it, without its times or your notes, for context; the notes taken during
        // this part; then this part's lines, and no others.
        let context = try #require(sent[0].range(of: "Summary of the meeting before it carried on, for context only:\n"))
        #expect(sent[0][context.upperBound...].hasPrefix("## Deck\n- Jane Smith says the deck is late"))
        #expect(!sent[0].contains("[10:00]") && !sent[0].contains("Deck late") && sent[0].contains("[35:06] Pricing agreed"))
        #expect(sent[0].contains("Transcript of the meeting after it carried on ([mm:ss] is the time into the call):\n**[35:01] Jane Smith:** Where were we?"))
        #expect(!sent[0].contains("The deck is late") && !sent[0].contains(words))
        #expect(sent[0].hasSuffix(defaultSummaryInstructions + "\n" + carriedOnSummaryTask + "\n" + summaryTimesFormat))
        #expect(sent[1].contains("Action items already collected from earlier in the meeting. Don't list these again:\n- Send the deck — Jane Smith\n\n" + defaultTodoInstructions))
        // The to-do the meeting has already isn't listed again.
        #expect(draft.summary == "## Pricing\n- John Doe will send the numbers [35:05].\n" && !draft.nothingNew && draft.todo == "- [ ] Send the numbers — John Doe — [35:05]\n")
        #expect(draft.chapters.map(\.stamp) == ["35:05", "50:00"])

        try writeCarriedOn(draft, config: config, meeting: rel, part: partTwo)
        let library = Meetings(root: meetings.root)
        var files = try library.read(rel)
        let summaryBefore = "## Deck\n- Jane Smith says the deck is late [10:00].\n\n## \(words)\n\n"
        let notes = "\n\n## Your notes\n\n- [10:10] Deck late\n- [35:06] Pricing agreed\n"
        #expect(files.summary == summaryBefore + "### Pricing\n- John Doe will send the numbers [35:05]." + notes)
        #expect(files.todo == "- [ ] Send the deck — Jane Smith — [10:00]\n- [ ] Send the numbers — John Doe — [35:05]\n")
        #expect(files.chapters == "- [10:00] Deck\n- [35:05] Pricing\n- [50:00] Launch\n")
        #expect(hasOwnSection(files.summary, meta: files.meta, part: partTwo) && hasOwnSection(files.summary, meta: files.meta, part: "2026-11-10T14-00-00-000Z"))
        #expect(!hasOwnSection("## Deck\n- All of it.\n", meta: files.meta, part: partTwo))

        // Written again: its section alone, in its place. Your notes aren't added twice.
        let again = try await StandIn.model { $0.messages.user.contains("List the main topics") ? #"{"chapters":[]}"# : "## Pricing\n- Settled [35:05].\n" }
        config.llm = again.config.llm
        let rewrite = try #require(try await draftCarriedOn(config, meeting: rel, part: partTwo, only: .summary))
        #expect(again.requests.allSatisfy { $0.json["response_format"] == nil || $0.messages.user.contains("List the main topics") })
        try writeCarriedOn(rewrite, config: config, meeting: rel, part: partTwo, only: .summary)
        files = try library.read(rel)
        #expect(files.summary == summaryBefore + "### Pricing\n- Settled [35:05]." + notes)
        #expect(files.todo == "- [ ] Send the deck — Jane Smith — [10:00]\n- [ ] Send the numbers — John Doe — [35:05]\n")

        // A summary of the whole meeting being written when this part was carried on is of the parts
        // there were when it was asked for.
        let whole = try await StandIn.model { _ in "## Deck\n- Late.\n" }
        config.llm = whole.config.llm
        config.todosEnabled = false
        _ = try await draftSummary(config, meeting: rel, parts: 1)
        #expect(!whole.requests.isEmpty && whole.requests.allSatisfy { $0.messages.user.contains("The deck is late") && !$0.messages.user.contains("Where were we") })
    }

    /// A part nobody said anything in has nothing to summarise: the model isn't asked.
    @Test func partWithNoSpeech() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-10 1400 Weekly sync"
        try meetings.write(rel, .transcript, "**[10:00] Jane Smith:** The deck is late.\n\n*Carried on at 15:10.*\n",
                           meta: #"{"title":"Weekly sync","recording":"call-a","carriedOn":[{"recording":"call-b","startedAt":"2026-11-10T15:10:00.000Z","at":2100}]}"#)
        let server = try await StandIn.model { _ in "## Nothing\n" }
        var config = server.config
        config.outputDir = meetings.root.path
        #expect(try await draftCarriedOn(config, meeting: rel, part: "call-b") == nil && server.requests.isEmpty)
        await #expect(throws: OatcakeError("This part of the meeting isn’t in it any more.")) { try await draftCarriedOn(config, meeting: rel, part: "call-c") }
    }

    /// A part whose summary is still to be written when Oatcake quits is noted in Oatcake's data folder
    /// and taken up at the next launch, in its meeting wherever that is now, in the meeting's order.
    /// One whose section is there already isn't written again; one whose meeting has gone (or whose
    /// Meetings folder isn't there) isn't taken up, and stays noted; a summary of the whole meeting is
    /// of the parts in it, so none of them is owed one of its own after it.
    @Test func aPartsSummaryIsOwedUntilItsWritten() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-carried-on-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: data) }
        let record = data.appendingPathComponent("carried-on.json")
        func noted() -> [String] { tryJSON(WaitingMeetings.self, record)?.waiting.keys.sorted() ?? [] }
        func owed() -> [String] { carriedOnSummariesOwed(meetingsRoot: meetings.root, file: record).map { "\($0.meeting) \($0.part)" } }
        let rel = "Team/2026-11-10 1400 Weekly sync"
        try meetings.write(rel, .transcript, "**[10:00] Jane Smith:** The deck is late.\n\n*Carried on at 15:10.*\n\n**[35:01] Jane Smith:** Pricing.\n\n"
                           + "*Carried on at 15:40.*\n\n**[45:01] Jane Smith:** Launch.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"2026-11-10T14:00:00.000Z","recording":"call-a","carriedOn":["#
                           + #"{"recording":"call-b","startedAt":"2026-11-10T15:10:00.000Z","at":2100},"#
                           + #"{"recording":"call-c","startedAt":"2026-11-10T15:40:00.000Z","at":2700}]}"#)
        try meetings.write(rel, .summary, "## Deck\n- Late [10:00].\n")
        let library = Meetings(root: meetings.root)
        let heading = carriedOnHeading(try #require(carriedOnWords(try library.read(rel).meta, part: 1)))
        for part in ["call-c", "call-b", "call-z"] { try expectCarriedOnSummary(part: part, file: record) }
        #expect(owed() == ["\(rel) call-b", "\(rel) call-c"])

        // The second part's section was written, and Oatcake went before crossing it off.
        try library.write(rel, .summary, "## Deck\n- Late [10:00].\n\n\(heading)\n\n### Pricing\n- Agreed [35:01].\n")
        #expect(owed() == ["\(rel) call-c"] && noted() == ["call-c", "call-z"])

        // Renamed and moved: found all the same.
        let moved = "Elsewhere/2026-11-10 1400 Weekly sync, continued"
        try FileManager.default.createDirectory(at: meetings.root.appendingPathComponent("Elsewhere"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: meetings.root.appendingPathComponent(rel), to: meetings.root.appendingPathComponent(moved))
        #expect(owed() == ["\(moved) call-c"])

        // In the Trash, or the Meetings folder unplugged: not taken up, and still noted.
        let away = data.appendingPathComponent("Trash")
        try FileManager.default.moveItem(at: meetings.root.appendingPathComponent(moved), to: away)
        #expect(owed().isEmpty && noted() == ["call-c", "call-z"])
        try FileManager.default.moveItem(at: away, to: meetings.root.appendingPathComponent(moved))
        let unplugged = meetings.root.appendingPathExtension("away")
        try FileManager.default.moveItem(at: meetings.root, to: unplugged)
        #expect(owed().isEmpty && noted() == ["call-c", "call-z"])
        try FileManager.default.moveItem(at: unplugged, to: meetings.root)

        // A summary of the whole meeting covers its parts, but not one waiting to have its own written after it.
        carriedOnSummariesDone(meeting: moved, later: ["call-c"], meetingsRoot: meetings.root, file: record)
        #expect(noted() == ["call-c", "call-z"])
        carriedOnSummariesDone(meeting: moved, meetingsRoot: meetings.root, file: record)
        #expect(noted() == ["call-z"] && owed().isEmpty)
        // Its own written, or put aside with Dismiss.
        carriedOnSummaryDone(part: "call-z", file: record)
        #expect(noted().isEmpty)
    }

    /// A second part's section, as a summary of it was written in a test copy (with made-up names).
    private let partTwo = """
        ### Android Launch Scope Reversal
        *   Joe Bloggs detailed specific technical issues with Android, including Samsung share sheet crashes (98.8% crash-free rate), stale home screen widgets due to legacy library usage, and lower beta user signal (300 vs 1500 iOS users) [21:07].
        *   John Doe initially agreed to Joe Bloggs’s proposal to drop Android from the December 8th launch entirely [22:54].
        *   Jane Roe suggested relabeling it as a beta, but Joe Bloggs noted this would not prevent negative reviews [22:44].
        *   After considering Jane Roe’s suggestion to ship the Android beta one week later with widgets omitted, John Doe reversed the decision; Android will launch as a beta on Tuesday, December 15th [33:07].

        ### Engineering Status: Sync Bug and Infrastructure
        *   Joe Bloggs committed to fixing the bug by Friday, December 4th, treating it as a blocker for the launch if unresolved [28:38].
        *   Joe Bloggs will double database server capacity on Monday, December 7th, based on expected traffic increases [28:51].

        ### Next Steps and Retrospective
        *   Jane Roe will update the press release to reflect the Android beta following on December 15th without widgets [34:04].
        *   John Doe scheduled a launch retrospective for Friday, December 11th [34:11].
        """

    /// What the model wrote for a third part of three minutes and four lines of next to nothing, there:
    /// the second part's points again, each given one of the third part's times.
    private let copied = """
        ## Android Launch Scope Reversal
        *   John Doe initially agreed to Joe Bloggs’s proposal to drop Android from the December 8th launch entirely [37:02].
        *   After Jane Roe suggested relabeling it as a beta, Joe Bloggs noted this would not prevent negative reviews [36:46].
        *   John Doe reversed the decision after considering Jane Roe’s suggestion to ship the Android beta one week later with widgets omitted; Android will launch as a beta on Tuesday, December 15th [37:02].

        ## Engineering Status: Sync Bug and Infrastructure
        *   Joe Bloggs committed to fixing the bug by Friday, December 4th, treating it as a blocker for the launch if unresolved [36:46].
        *   Joe Bloggs will double database server capacity on Monday, December 7th, based on expected traffic increases [37:02].

        ## Next Steps and Retrospective
        *   Jane Roe will update the press release to reflect the Android beta following on December 15th without widgets [37:59].
        *   John Doe scheduled a launch retrospective for Friday, December 11th [37:02].
        """

    /// A part that adds nothing to the summary before it gets no section: a summary copied from that
    /// summary is left out, point by point, and so is a reply that says there's nothing new. No
    /// failure is said, and the part's to-dos still go in. A reply that went wrong is said, and a
    /// section the part had stays.
    @Test func partThatAddsNothingHasNoSection() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-30 1000 Launch review"
        try meetings.write(rel, .transcript, "**[01:16] Joe Bloggs:** The iOS build is feature complete.\n\n*Carried on at 10:25.*\n\n"
                           + "**[21:07] Joe Bloggs:** Android has problems.\n\n*Carried on at 22:00 on Monday, 7 December 2026.*\n\n"
                           + "**[36:46] John Doe:** Mm-hmm.\n\n**[37:02] John Doe:** Right. Mm.\n\n**[37:59] John Doe:** Shall we stop there?\n",
                           meta: #"{"title":"Launch review","startedAt":"2026-11-30T10:00:00.000Z","recording":"call-a","#
                           + #""carriedOn":[{"recording":"call-b","startedAt":"2026-11-30T10:25:00.000Z","at":1200},"#
                           + #"{"recording":"call-c","startedAt":"2026-12-07T22:00:00.000Z","at":2200}]}"#)
        // The second part's heading as this Mac writes it, in its time zone and by its clock: the third
        // part is given the second's section by it.
        let second = carriedOnHeading(try #require(carriedOnWords(try Meetings(root: meetings.root).read(rel).meta, part: 1)))
        let summary = "## Engineering Status\n- The iOS build is feature complete [01:16].\n\n\(second)\n\n\(partTwo)\n"
        try meetings.write(rel, .summary, summary)
        try meetings.write(rel, .todo, "- [ ] Fix the sync bug — Joe Bloggs — [28:38]\n")
        let server = try await StandIn.model { [copied] request in
            request.json["response_format"] == nil ? copied : #"{"todos":[{"task":"Book the retrospective room","owner":"John Doe","due":null,"at":"[37:59]"}]}"#
        }
        var config = server.config
        config.outputDir = meetings.root.path
        let library = Meetings(root: meetings.root)

        let draft = try #require(try await draftCarriedOn(config, meeting: rel, part: "call-c"))
        #expect(server.requests[0].messages.user.contains(carriedOnSummaryTask) && carriedOnSummaryTask.hasSuffix("reply with only the words: Nothing new."))
        #expect(draft.summary.trimmed.isEmpty && draft.nothingNew && draft.todo == "- [ ] Book the retrospective room — John Doe — [37:59]\n")
        try writeCarriedOn(draft, config: config, meeting: rel, part: "call-c")
        var files = try library.read(rel)
        #expect(files.summary == summary && !hasOwnSection(files.summary, meta: files.meta, part: "call-c"))
        #expect(files.todo == "- [ ] Fix the sync bug — Joe Bloggs — [28:38]\n- [ ] Book the retrospective room — John Doe — [37:59]\n")

        // The part has a section, and is written again (a voice left out of it).
        let uk = Locale(identifier: "en_GB")
        let heading = carriedOnHeading(try #require(carriedOnWords(files.meta, part: 2, locale: uk)))
        let withSection = summary + "\n\(heading)\n\n### Wrap-up\n- Stopped there [37:59].\n"
        try library.write(rel, .summary, withSection)
        // A reply that went wrong (here, all of it under a "Your notes" heading of the model's, which is
        // dropped) leaves nothing, but isn't "nothing new": that's said, and the section stays.
        let wrong = try await StandIn.model { _ in "## Your notes\n- [36:46] Mm-hmm.\n" }
        config.llm = wrong.config.llm
        let failed = try #require(try await draftCarriedOn(config, meeting: rel, part: "call-c", only: .summary))
        #expect(failed.summary.trimmed.isEmpty && !failed.nothingNew)
        #expect(throws: OatcakeError("The model returned an empty summary.")) {
            try writeCarriedOn(failed, config: config, meeting: rel, part: "call-c", only: .summary, locale: uk)
        }
        #expect(try library.read(rel).summary == withSection)
        // Asked to say so, the model says there's nothing new: the section it had goes.
        let nothing = try await StandIn.model { _ in "Nothing new." }
        config.llm = nothing.config.llm
        let none = try #require(try await draftCarriedOn(config, meeting: rel, part: "call-c", only: .summary))
        #expect(none.summary.trimmed.isEmpty && none.nothingNew)
        try writeCarriedOn(none, config: config, meeting: rel, part: "call-c", only: .summary, locale: uk)
        files = try library.read(rel)
        #expect(files.summary == summary && files.todo.components(separatedBy: "\n").count == 3)
        // Only the words themselves are nothing: a point that starts with them and goes on is something.
        #expect(withoutRepeats("## Wrap-up\n- Nothing new to add [37:59].\n", of: partTwo) == "" && withoutRepeats("Nothing further.", of: partTwo) == "")
        let short = "- Nothing new on Android; the beta moves to January 5th [37:02]."
        #expect(withoutRepeats(short, of: partTwo) == short && withoutRepeats("Nothing new was decided about pricing.", of: partTwo) != "")
    }

    /// Of a part's summary, only what the summary before it doesn't say stays: a point with a word that
    /// summary's points haven't (a new decision, a date or a name that changed) is kept, under its
    /// heading; one whose every word is in a point before it goes, with the points under it.
    @Test func onlyWhatsNewStays() {
        let earlier = withoutTimes(partTwo)
        let mixed = """
            ## Engineering Status
            *   Joe Bloggs committed to fixing the bug by Friday, December 4th, treating it as a blocker for the launch if unresolved [36:46].
            *   Joe Bloggs now expects the fix by Monday, December 7th, so it is still a blocker [37:02].

            ## Next Steps
            *   John Doe scheduled a launch retrospective for Friday, December 11th [37:59].
                *   For Friday, December 11th [37:59].
            """
        #expect(withoutRepeats(mixed, of: earlier) == """
            ## Engineering Status
            *   Joe Bloggs now expects the fix by Monday, December 7th, so it is still a blocker [37:02].
            """)
        // The same points put a little differently are still the same points.
        #expect(withoutRepeats("- Joe Bloggs is doubling the database server's capacity on Monday, December 7th, based on the expected traffic increase [37:02].\n", of: earlier) == "")
        #expect(withoutRepeats(copied, of: earlier) == "")
    }

    /// A part's summary that repeats nothing from the summary before it is kept as the model wrote it,
    /// a decision turned round and a date moved included.
    @Test func whatsNewIsKeptAsItIs() {
        let new = """
            ## Android Launch
            - John Doe moved the Android beta launch to Tuesday, December 22nd [36:46].

            ## Engineering Status
            ### Sync Bug
            - Joe Bloggs committed to fixing the bug by Monday, December 7th, treating it as a blocker for the launch if unresolved [37:02].
            - Jane Roe will hold the press release until the fix is in [37:59].

            Richard Roe is to book a room for the retrospective [37:59].
            """
        #expect(withoutRepeats(new, of: withoutTimes(partTwo)) == new)
        // With no summary before it to repeat, there's nothing to leave out.
        #expect(withoutRepeats(copied, of: "") == copied)
    }

    /// A meeting carried on at each of `starts` (call-a, then call-b and so on), with one line said in
    /// each part, and a summary with a section for the first part and for each later part given one in
    /// `sections` (nil: it added nothing). The later parts' headings, in order.
    @discardableResult
    private func launchReview(_ meetings: TestMeetings, _ rel: String, carriedOn starts: [String], sections: [String?]) throws -> [String] {
        let said = ["Jane Smith:** The budget is approved for the third quarter.", "John Doe:** Okay, thanks everyone.",
                    "Jane Smith:** The launch moves to March the ninth.", "Jane Smith:** Hiring is frozen until April."]
        let later = starts.enumerated().map { i, start in #"{"recording":"call-\#(["b", "c", "d"][i])","startedAt":"\#(start)","at":\#((i + 1) * 600)}"# }
        let meta = #"{"title":"Launch review","startedAt":"2026-11-30T10:00:00.000Z","participants":["John Doe","Jane Smith"],"#
            + #""recording":"call-a","carriedOn":[\#(later.joined(separator: ","))]}"#
        let decoded = try JSONDecoder().decode(MeetingMeta.self, from: Data(meta.utf8))
        let words = try starts.indices.map { try #require(carriedOnWords(decoded, part: $0 + 1)) }
        let parts = ["**[00:05] \(said[0])"] + words.indices.map { "\(carriedOnLine(words[$0]))\n\n**[\($0 + 1)0:05] \(said[$0 + 1])" }
        try meetings.write(rel, .transcript, parts.joined(separator: "\n\n") + "\n", meta: meta)
        let headed = zip(words, sections).compactMap { words, section in section.map { carriedOnHeading(words) + "\n\n" + $0 } }
        try meetings.write(rel, .summary, (["## Budget\n- Jane Smith said the budget is approved for the third quarter [00:05]."] + headed).joined(separator: "\n\n") + "\n")
        return words.map(carriedOnHeading)
    }

    private let launch = "### Launch\n- Jane Smith said the launch moves to March the ninth [20:05]."

    /// A part's summary written again (a voice left out of it) is given the summary of the parts
    /// before it, and never its own section. A part before it that added nothing has no section, so
    /// the sections can't be counted off: given its own, a reply that says the same again would be
    /// left out as a repeat of it, and the section would go.
    @Test func writtenAgainAfterAPartThatAddedNothing() async throws {
        for thanks in [nil, "### Thanks\n- John Doe thanked everyone [10:05]."] {
            let meetings = TestMeetings()
            defer { meetings.remove() }
            let rel = "Team/2026-11-30 1000 Launch review"
            try launchReview(meetings, rel, carriedOn: ["2026-11-30T10:30:00.000Z", "2026-11-30T11:00:00.000Z"], sections: [thanks, launch])
            let library = Meetings(root: meetings.root)
            let summary = try library.read(rel).summary
            // The model says what the part's section says already.
            let server = try await StandIn.model { request in
                request.messages.user.contains("List the main topics") ? #"{"chapters":[]}"# : "## Launch\n- Jane Smith said the launch moves to March the ninth [20:05].\n"
            }
            var config = server.config
            config.outputDir = meetings.root.path
            let draft = try #require(try await draftCarriedOn(config, meeting: rel, part: "call-c", only: .summary))
            let given = server.requests[0].messages.user
            #expect(given.contains("said the budget is approved") && given.contains("thanked everyone") == (thanks != nil))
            #expect(!given.contains("said the launch moves") && !draft.nothingNew)
            try writeCarriedOn(draft, config: config, meeting: rel, part: "call-c", only: .summary)
            #expect(try library.read(rel).summary == summary)
        }
    }

    /// A part still owed its summary at launch, after a part that added nothing and before one that
    /// has its section: it's given the first part's summary and not the later part's, and its own
    /// section goes above that part's.
    @Test func owedBeforeAPartThatHasItsSection() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let record = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-carried-on-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: record) }
        let rel = "Team/2026-11-30 1000 Launch review"
        let hiring = "### Hiring\n- Jane Smith said hiring is frozen until April [30:05]."
        let headings = try launchReview(meetings, rel, carriedOn: ["2026-11-30T10:30:00.000Z", "2026-11-30T11:00:00.000Z", "2026-11-30T11:30:00.000Z"],
                                        sections: [nil, nil, hiring])
        try expectCarriedOnSummary(part: "call-c", file: record)
        #expect(carriedOnSummariesOwed(meetingsRoot: meetings.root, file: record).map(\.part) == ["call-c"])
        let server = try await StandIn.model { request in
            request.messages.user.contains("List the main topics") ? #"{"chapters":[]}"# : "## Launch\n- Jane Smith said the launch moves to March the ninth [20:05].\n"
        }
        var config = server.config
        config.outputDir = meetings.root.path
        config.todosEnabled = false
        let draft = try #require(try await draftCarriedOn(config, meeting: rel, part: "call-c"))
        let given = server.requests[0].messages.user
        #expect(given.contains("said the budget is approved") && !given.contains("said hiring is frozen"))
        try writeCarriedOn(draft, config: config, meeting: rel, part: "call-c")
        #expect(try Meetings(root: meetings.root).read(rel).summary == "## Budget\n- Jane Smith said the budget is approved for the third quarter [00:05].\n\n"
            + "\(headings[1])\n\n\(launch)\n\n\(headings[2])\n\n\(hiring)\n")
    }

    /// Two parts carried on in the same minute have the same heading, and with one section under it
    /// nothing says whose it is: it may be the part's own, so it isn't given as the summary before it.
    @Test func aSectionThatMayBeItsOwnIsntGiven() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-30 1000 Launch review"
        let headings = try launchReview(meetings, rel, carriedOn: ["2026-11-30T10:30:05.000Z", "2026-11-30T10:30:40.000Z"], sections: [nil, launch])
        #expect(headings[0] == headings[1])
        let server = try await StandIn.model { request in
            request.messages.user.contains("List the main topics") ? #"{"chapters":[]}"# : "## Launch\n- Jane Smith said the launch moves to March the ninth [20:05].\n"
        }
        var config = server.config
        config.outputDir = meetings.root.path
        let draft = try #require(try await draftCarriedOn(config, meeting: rel, part: "call-c", only: .summary))
        let given = server.requests[0].messages.user
        #expect(given.contains("said the budget is approved") && !given.contains("said the launch moves") && !draft.nothingNew)
    }

    /// With Keep call audio on, a part carried on goes on the end of the meeting's audio, where the
    /// transcript's times say it is. A meeting whose first part's audio wasn't kept gets silence until then.
    @Test func audioCarriesOn() throws {
        let place = Place()
        defer { place.remove() }
        var config = place.config
        config.keepAudio = true
        let first = try place.recording("2026-11-10T14-00-00-000Z", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:00:02.000Z",
                                        lines: [Line(speaker: me, start: 0, end: 1, text: "One.")], tone: (2, 440, 0.25))
        let rel = try place.save(config, first)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        let audio = place.meetings.appendingPathComponent(rel).appendingPathComponent("audio.m4a")
        #expect(abs(try duration(audio) - 2) < 0.2)
        let second = try place.recording("2026-11-10T14-10-00-000Z", from: "2026-11-10T14:10:00.000Z", to: "2026-11-10T14:10:01.000Z",
                                         lines: [Line(speaker: me, start: 0, end: 1, text: "Two.")],
                                         carriesOn: CarryOn(meeting: rel, recording: first.id), tone: (1, 880, 0.5))
        try place.save(config, second)
        // The first part's audio runs to the 2 seconds the call did: the part starts at the next whole
        // second, where its audio can be joined onto it as it is (audioTakesAPartFrom).
        #expect(try Meetings(root: place.meetings).read(rel).meta.carriedOn?.first?.at == 3)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        #expect(abs(try duration(audio) - 4) < 0.2)
        // The first part's sound, then the second's, louder.
        let (one, two) = (try loudness(audio, 0.5, 1.5), try loudness(audio, 3.2, 3.8))
        #expect(one > 0.1 && two > one * 1.5)
        #expect(!FileManager.default.fileExists(atPath: place.recordings.appendingPathComponent(second.id).path))

        // Its first part's audio wasn't kept: silence until the part starts.
        try FileManager.default.removeItem(at: audio)
        let third = try place.recording("2026-11-10T14-20-00-000Z", from: "2026-11-10T14:20:00.000Z", to: "2026-11-10T14:20:01.000Z",
                                        lines: [Line(speaker: me, start: 0, end: 1, text: "Three.")],
                                        carriesOn: CarryOn(meeting: rel, recording: first.id), tone: (1, 880, 0.5))
        try place.save(config, third)
        #expect(try Meetings(root: place.meetings).read(rel).meta.carriedOn?.last?.at == 4)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        let (silence, three) = (try loudness(audio, 0.5, 3.5), try loudness(audio, 4.2, 4.8))
        #expect(abs(try duration(audio) - 5) < 0.2 && silence < 0.01 && three > 0.2)
    }

    /// A part saved before the audio of the part before it is in the meeting's folder (the tidy after
    /// that part's save hasn't run, or couldn't keep it and tries again) starts where it would with that
    /// audio there: where it can be joined on, which is where that audio's packets will end. Started
    /// too close to them, the whole file was made again.
    @Test func aPartStartsAfterAudioStillToCome() throws {
        let place = Place()
        defer { place.remove() }
        var config = place.config
        config.keepAudio = true
        let first = try place.recording("2026-11-10T14-00-00-000Z", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:00:02.000Z",
                                        lines: [Line(speaker: me, start: 0, end: 1, text: "One.")], tone: (2, 440, 0.25))
        let rel = try place.save(config, first)
        let audio = place.meetings.appendingPathComponent(rel).appendingPathComponent("audio.m4a")
        let second = try place.recording("2026-11-10T14-10-00-000Z", from: "2026-11-10T14:10:00.000Z", to: "2026-11-10T14:10:01.000Z",
                                         lines: [Line(speaker: me, start: 0, end: 1, text: "Two.")],
                                         carriesOn: CarryOn(meeting: rel, recording: first.id), tone: (1.6, 880, 0.5))
        try place.save(config, second)
        // The first part's audio runs to the 2 seconds the call did, and isn't in the folder yet: as in
        // audioCarriesOn, where it is, the part starts at the next whole second.
        #expect(!FileManager.default.fileExists(atPath: audio.path))
        #expect(try Meetings(root: place.meetings).read(rel).meta.carriedOn?.first?.at == 3)
        // And a third part, saved before either's audio is there, starts after the second's.
        let third = try place.recording("2026-11-10T14-20-00-000Z", from: "2026-11-10T14:20:00.000Z", to: "2026-11-10T14:20:01.000Z",
                                        lines: [Line(speaker: me, start: 0, end: 1, text: "Three.")],
                                        carriesOn: CarryOn(meeting: rel, recording: first.id), tone: (1, 660, 0.5))
        try place.save(config, third)
        #expect(try Meetings(root: place.meetings).read(rel).meta.carriedOn?.map(\.at) == [3, 5])

        // Each part can be joined onto the audio before it where it starts, as it is. At 2 seconds,
        // where the second part started before, it couldn't be.
        let soFar = place.tmp.appendingPathComponent("so-far.m4a")
        try exportAudio(recording: first.dir, to: soFar)
        let tooSoon = place.tmp.appendingPathComponent("too-soon.m4a")
        try FileManager.default.copyItem(at: soFar, to: tooSoon)
        #expect(try !joinAudio(recording: second.dir, to: tooSoon, at: 2))
        #expect(try joinAudio(recording: second.dir, to: soFar, at: 3))
        // Where the audio would end was where it does.
        #expect(audioTakesAPartFrom(soFar) == audioTakesAPartFrom(after: second.dir, at: 3))
        #expect(try joinAudio(recording: third.dir, to: soFar, at: 5))
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        #expect(abs(try duration(audio) - 6) < 0.2)
        let (one, two, three) = (try loudness(audio, 0.5, 1.5), try loudness(audio, 3.2, 4.4), try loudness(audio, 5.2, 5.8))
        #expect(one > 0.1 && two > one * 1.5 && three > one * 1.5)
    }

    /// A meeting.json that's JSON, with a key that isn't as Oatcake writes it (changed by hand, or by
    /// another tool): what can be read of it is read, and what can't isn't written over. Its parts are
    /// still found, so a part's audio goes on the end of the meeting's; naming its voices later, or
    /// carrying it on, stops and says so, rather than writing the file again without the key or
    /// saving the part as a meeting of its own.
    @Test func aKeyThatCantBeReadIsKept() throws {
        let place = Place()
        defer { place.remove() }
        var config = place.config
        config.keepAudio = true
        let first = try place.recording("2026-11-10T14-00-00-000Z", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:00:02.000Z",
                                        lines: [Line(speaker: me, start: 0, end: 1, text: "One.")], tone: (2, 440, 0.25))
        let rel = try place.save(config, first)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        let file = place.meetings.appendingPathComponent(rel).appendingPathComponent("meeting.json")
        let audio = place.meetings.appendingPathComponent(rel).appendingPathComponent("audio.m4a")
        func breakIt() throws {
            var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            json["tags"] = "launch, pricing"
            try JSONSerialization.data(withJSONObject: json).write(to: file)
        }

        // A part carried on, saved, and the file changed before its audio is kept with the meeting's.
        let second = try place.recording("2026-11-10T14-10-00-000Z", from: "2026-11-10T14:10:00.000Z", to: "2026-11-10T14:10:01.000Z",
                                         lines: [Line(speaker: "A", start: 0, end: 1, text: "Two.")], speakers: [speaker("A", 60)],
                                         carriesOn: CarryOn(meeting: rel, recording: first.id), tone: (1, 880, 0.5))
        try place.save(config, second, ["A": .name("")], unchecked: true)
        try breakIt()
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        // Two seconds, then the part from the next whole second its audio can be joined on at, the third.
        #expect(abs(try duration(audio) - 4) < 0.2)
        let broken = try Data(contentsOf: file)
        let transcript = try Meetings(root: place.meetings).read(rel).transcript

        // Its voices named later.
        let named = try #require(Recordings.get(second.id, recordings: place.recordings))
        #expect { try place.save(config, named, ["A": .name("Jane Smith")], into: rel) } throws: { error in
            error.localizedDescription.contains("“tags” in meeting.json can’t be read")
        }
        // More of it carried on.
        let third = try place.recording("2026-11-10T14-20-00-000Z", from: "2026-11-10T14:20:00.000Z", to: "2026-11-10T14:20:01.000Z",
                                        lines: [Line(speaker: me, start: 0, end: 1, text: "Three.")],
                                        carriesOn: CarryOn(meeting: rel, recording: first.id))
        #expect(throws: (any Error).self) { try place.save(config, third) }
        #expect(try Data(contentsOf: file) == broken && Meetings(root: place.meetings).read(rel).transcript == transcript)
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.meetings.appendingPathComponent("Team").path).count == 1)
    }

    /// While meeting.json can't say which of its parts a recording is, the recording's audio stays where
    /// it is, the only copy, and that's said: taken for the first part's, which the meeting has already,
    /// it would be deleted. Once the file is put right, it goes on the end of the meeting's.
    @Test func audioWaitsForAMeetingThatCantSayItsParts() throws {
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
        let file = place.meetings.appendingPathComponent(rel).appendingPathComponent("meeting.json")
        let audio = place.meetings.appendingPathComponent(rel).appendingPathComponent("audio.m4a")
        let track = second.dir.appendingPathComponent(RecorderFile.micTrack)
        let (asSaved, kept, recorded) = (try Data(contentsOf: file), try Data(contentsOf: audio), try Data(contentsOf: track))

        // Its list of parts changed by hand to something that isn't one, and a file that isn't JSON at all.
        var json = try #require(try JSONSerialization.jsonObject(with: asSaved) as? [String: Any])
        json["carriedOn"] = "yes"
        for broken in [try JSONSerialization.data(withJSONObject: json), Data("{".utf8)] {
            try broken.write(to: file)
            #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings)
                == ["The call audio of “Weekly sync” couldn’t be kept with its meeting: its meeting.json can’t be read."])
            #expect(try Data(contentsOf: track) == recorded)
            #expect(try Data(contentsOf: audio) == kept)
        }

        try asSaved.write(to: file)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        #expect(abs(try duration(audio) - 4) < 0.2)
        #expect(!FileManager.default.fileExists(atPath: second.dir.path))
    }

    /// Only a call Oatcake recorded can be carried on: an import (from a file, or from Granola) has no
    /// call to record more of, and from now on a file's meeting says it was imported.
    @Test func onlyACallRecordedCanBeCarriedOn() throws {
        let place = Place()
        defer { place.remove() }
        let file = try place.recording("2026-11-10T14-00-00-000Z", title: "Imported talk", from: "2026-11-10T14:00:00.000Z", to: "2026-11-10T14:10:00.000Z",
                                       lines: [Line(speaker: "A", start: 0, end: 1, text: "Hello.")], speakers: [speaker("A", 60)], imported: true)
        let imported = try place.save(place.config, file, ["A": .name("Jane Smith")])
        let call = try place.recording("2026-11-10T15-00-00-000Z", from: "2026-11-10T15:00:00.000Z", to: "2026-11-10T15:10:00.000Z",
                                       lines: [Line(speaker: me, start: 0, end: 1, text: "Hello.")])
        let recorded = try place.save(place.config, call)
        let granola = "Granola/2026-11-09 1000 Planning"
        try FileManager.default.createDirectory(at: place.meetings.appendingPathComponent(granola), withIntermediateDirectories: true)
        try writeAtomic(place.meetings.appendingPathComponent(granola).appendingPathComponent("meeting.json"), #"{"title":"Planning","source":"granola"}"#)
        let tree = Meetings(root: place.meetings).tree()
        #expect(try Meetings(root: place.meetings).read(imported).meta.imported == true)
        #expect(tree.find(imported)?.recording == nil && tree.find(granola)?.recording == nil && tree.find(recorded)?.recording == call.id)
    }

    private func duration(_ file: URL) throws -> Double {
        let audio = try AVAudioFile(forReading: file)
        return Double(audio.length) / audio.processingFormat.sampleRate
    }

    /// How loud a stretch of a file is: the root mean square of its samples.
    private func loudness(_ file: URL, _ from: Double, _ to: Double) throws -> Double {
        let audio = try AVAudioFile(forReading: file)
        let rate = audio.processingFormat.sampleRate
        audio.framePosition = AVAudioFramePosition(from * rate)
        let count = AVAudioFrameCount((to - from) * rate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: count))
        try audio.read(into: buffer, frameCount: count)
        let samples = try #require(buffer.floatChannelData?[0])
        let n = Int(buffer.frameLength)
        return n == 0 ? 0 : (0..<n).reduce(0.0) { $0 + Double(samples[$1] * samples[$1]) } .squareRoot() / Double(n).squareRoot()
    }
}
