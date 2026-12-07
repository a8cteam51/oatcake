import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

/// Carry On Recording: more of a call that's saved already, recorded into its meeting (CarryOn.swift,
/// saveMeeting). Every meeting, recording and name here is made up.
@Suite struct CarryOnTests {
    /// A folder for one test: its Meetings folder and recordings, and the files saving writes besides
    /// (voiceprints, the to-dos waiting for Reminders), so nothing reaches the Mac's own.
    struct Place {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-carry-on-\(UUID().uuidString)")
        var meetings: URL { tmp.appendingPathComponent("Meetings") }
        var recordings: URL { tmp.appendingPathComponent("Recordings") }
        var voiceprints: URL { tmp.appendingPathComponent("voiceprints.json") }
        var todoReminders: URL { tmp.appendingPathComponent("todo-reminders.json") }
        var config: Config {
            var config = Config.defaults()
            config.myName = "John Doe"
            config.outputDir = meetings.path
            config.keepAudio = false
            config.llm = LlmConfig(model: LlmConfig.ownServer)
            return config
        }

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
                            voiceprints: voiceprints, todoReminders: todoReminders)
        }
    }

    private func speaker(_ id: String, _ seconds: Double) -> SpeakerInfo {
        SpeakerInfo(id: id, seconds: seconds, embedding: nil, suggestion: nil, quotes: [])
    }

    private func date(_ iso: String) throws -> Date { try #require(parseISO(iso)) }

    /// The line between two parts of a transcript is nobody's: every reader of a transcript passes
    /// over it as a line someone said, and the parts are found again by it.
    @Test func carriedOnLineIsNobodys() throws {
        let start = try date("2026-11-10T14:00:00.000Z"), later = start.addingTimeInterval(70 * 60)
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
        #expect(path == renamed && carriedOnAt(second.id, in: path, meetingsRoot: place.meetings) == 2100 && carriedOnAt(first.id, in: path, meetingsRoot: place.meetings) == nil)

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
        let waiting = try #require(tryJSON(TodoRemindersRecord.self, place.todoReminders)).waiting
        #expect(Set(waiting.keys) == [first.id, second.id])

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

        // A third part, the next day: on from where the second ended, its voices on from the parts
        // before it, and the line says which day.
        let third = try place.recording("2026-11-11T09-00-00-000Z", from: "2026-11-11T09:00:00.000Z", to: "2026-11-11T09:05:00.000Z",
                                        lines: [Line(speaker: "E", start: 2, end: 4, text: "One more thing.")], speakers: [speaker("E", 30)],
                                        carriesOn: CarryOn(meeting: rel, recording: first.id))
        try place.save(config, third, ["E": .name("")])
        files = try library.read(moved)
        let nextDay = carriedOnWords(try date("2026-11-11T09:00:00.000Z"), meetingStartedAt: try date("2026-11-10T14:00:00.000Z"))
        #expect(nextDay.hasSuffix(" on \(longDay(try date("2026-11-11T09:00:00.000Z")))"))
        #expect(files.transcript.hasSuffix("**[35:09] Richard Roe:** Agreed.\n\n*\(nextDay).*\n\n**[45:02] Voice 3:** One more thing.\n"))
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
        #expect(path != rel && path.hasPrefix("Team/") && carriedOnAt(second.id, in: path, meetingsRoot: place.meetings) == nil)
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
        #expect(draft.summary == "## Pricing\n- John Doe will send the numbers [35:05].\n" && draft.todo == "- [ ] Send the numbers — John Doe — [35:05]\n")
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
        #expect(try Meetings(root: place.meetings).read(rel).meta.carriedOn?.first?.at == 2)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        #expect(abs(try duration(audio) - 3) < 0.2)
        // The first part's sound, then the second's, louder.
        let (one, two) = (try loudness(audio, 0.5, 1.5), try loudness(audio, 2.2, 2.8))
        #expect(one > 0.1 && two > one * 1.5)
        #expect(!FileManager.default.fileExists(atPath: place.recordings.appendingPathComponent(second.id).path))

        // Its first part's audio wasn't kept: silence until the part starts.
        try FileManager.default.removeItem(at: audio)
        let third = try place.recording("2026-11-10T14-20-00-000Z", from: "2026-11-10T14:20:00.000Z", to: "2026-11-10T14:20:01.000Z",
                                        lines: [Line(speaker: me, start: 0, end: 1, text: "Three.")],
                                        carriesOn: CarryOn(meeting: rel, recording: first.id), tone: (1, 880, 0.5))
        try place.save(config, third)
        #expect(try Meetings(root: place.meetings).read(rel).meta.carriedOn?.last?.at == 3)
        #expect(Recordings.tidySaved(meetingsRoot: place.meetings, recordings: place.recordings).isEmpty)
        let (silence, three) = (try loudness(audio, 0.5, 2.5), try loudness(audio, 3.2, 3.8))
        #expect(abs(try duration(audio) - 4) < 0.2 && silence < 0.01 && three > 0.2)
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
