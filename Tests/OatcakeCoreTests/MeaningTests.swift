// Search by meaning (#181): the pieces a meeting is read in, the index that follows the Meetings
// folder, the mix of words and meaning Ask ranks by, and what happens while the model isn't there.
// The model is a stand-in (themed): one number for each theme a text touches, so words that mean the
// same thing land together.

import Foundation
@testable import OatcakeCore
import Testing

@Suite struct MeaningTests {
    /// The stand-in model's themes: a text has one of the numbers for each theme it has a word of.
    static let themes = [["holiday", "time off", "day off", "leave"], ["budget", "money", "spend", "cost"],
                         ["venue", "hall", "rooms", "offsite"], ["hiring", "interview", "candidate"]]

    /// The stand-in model's numbers for a text, and a little of one more that every text has, so
    /// nothing is unrelated to anything.
    static func themed(_ text: String) -> [Float] {
        let text = text.lowercased()
        return themes.map { words in words.contains(where: text.contains) ? 1 : 0 } + [0.2]
    }

    /// The stand-in model, which notes every text it's given. With `refusing`, a request with a text
    /// that has it fails, as llama.cpp's server fails one with a text too long for it.
    final class Model: @unchecked Sendable {
        private let lock = NSLock()
        private var given: [String] = []
        private let refusing: String?
        private var stopped = false
        init(refusing: String? = nil) { self.refusing = refusing }
        var texts: [String] { lock.withLock { given } }
        func forget() { lock.withLock { given = [] } }
        /// As a server that has stopped: nothing is answered until it's started again.
        func stop(_ stop: Bool = true) { lock.withLock { stopped = stop } }
        var embed: MeaningIndex.Embed {
            { texts, _ in
                try self.lock.withLock {
                    if self.stopped { throw URLError(.cannotConnectToHost) }
                    self.given += texts
                    if let refusing = self.refusing, texts.contains(where: { $0.contains(refusing) }) {
                        throw OatcakeError("The model at http://127.0.0.1:8080/v1 returned 500: input is too large to process")
                    }
                }
                return texts.map(MeaningTests.themed)
            }
        }
    }

    func search(_ model: Model, file: URL, there: Bool = true) -> MeaningSearch {
        MeaningSearch(index: MeaningIndex(file: file, model: "stand-in"), embed: model.embed, available: { there })
    }

    var indexFile: URL { FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-meaning-\(UUID().uuidString).bin") }

    /// A summary is read section by section, small ones together and without your notes; a transcript
    /// turn by turn, without times or bold, a turn longer than a piece cut between sentences. Each
    /// piece of the transcript keeps its turns as written, for Ask.
    @Test func piecesFollowSectionsAndTurns() {
        let summary = "# Weekly sync\n- **Date:** Mon\n\n## Budget\n- The **budget** is set. [00:12]\n\n## Hiring\n- Two interviews.\n\n## Your notes\n\n- Private thought\n"
        let long = (1...30).map { "Sentence number \($0) is here." }.joined(separator: " ")
        let transcript = "**[00:12] Jane Doe:** The budget is set.\n\n**[00:20] John Doe:** Good.\n\n**[01:00] Jane Doe:** \(long)\n"
        let chunks = meaningChunks(summary: summary, transcript: transcript, size: 200)
        let summaries = chunks.filter { $0.file == .summary }, turns = chunks.filter { $0.file == .transcript }
        #expect(summaries.map(\.text) == ["## Budget\n- The budget is set.\n\n## Hiring\n- Two interviews."])
        #expect(!chunks.contains { $0.text.contains("Private thought") || $0.text.contains("Date:") })
        #expect(turns.first?.text == "Jane Doe: The budget is set.\nJohn Doe: Good.")
        #expect(turns.first?.lines == ["**[00:12] Jane Doe:** The budget is set.", "**[00:20] John Doe:** Good."])
        // The long turn: cut between sentences, every piece within the size, nothing lost.
        let cut = turns.dropFirst()
        #expect(cut.count > 1 && cut.allSatisfy { $0.text.count <= 200 && $0.text.hasSuffix(".") })
        #expect(cut.map(\.text).joined(separator: " ") == "Jane Doe: \(long)")
        #expect(cut.allSatisfy { $0.lines == ["**[01:00] Jane Doe:** \(long)"] })
        // Each piece is read with its meeting's title; a question as a search for what answers it.
        #expect(meaningInput(title: "Weekly sync", summaries[0]).hasPrefix("title: Weekly sync | text: ## Budget"))
        #expect(meaningQuery("Who is hiring?") == "task: search result | query: Who is hiring?")
    }

    /// The index follows the Meetings folder: an edit has only its new pieces worked out, a meeting
    /// moved to another folder none, a new title all of its own, and a meeting that has gone goes
    /// from it. What's worked out is kept on the disk for the next launch.
    @Test func theIndexFollowsTheFolder() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let file = indexFile
        defer { try? FileManager.default.removeItem(at: file) }
        let sync = "Team/2026-11-09 1000 Weekly sync", lunch = "Team/2026-11-10 1200 Lunch", review = "Design/2026-11-11 1400 Review"
        try meetings.write(sync, .summary, "## Budget\n- The budget is set.\n", meta: #"{"title":"Weekly sync"}"#)
        try meetings.write(sync, .transcript, "**[00:12] Jane Doe:** The budget is set.\n\n**[00:20] John Doe:** Good.\n")
        try meetings.write(lunch, .summary, "## Holiday\n- Jane Smith is on holiday next week.\n", meta: #"{"title":"Lunch"}"#)
        try meetings.write(review, .summary, "## Hiring\n- Two interviews.\n", meta: #"{"title":"Review"}"#)
        let lib = Meetings(root: meetings.root)
        let model = Model()
        let meaning = search(model, file: file)
        func update() async throws { try await meaning.update(lib, meetings: lib.tree().allMeetings) }

        try await update()
        let indexed = await meaning.index.count
        #expect(model.texts.count == 4 && indexed == 3)
        model.forget()
        try await update()
        #expect(model.texts.isEmpty)

        // An edit: only the piece that changed is worked out again, not the transcript's.
        try meetings.write(sync, .summary, "## Budget\n- The budget is set at ten thousand.\n")
        try await update()
        #expect(model.texts == ["title: Weekly sync | text: ## Budget\n- The budget is set at ten thousand."])
        model.forget()

        // Moved to another folder, as Finder would: nothing to work out, and it's found where it is now.
        let moved = "Archive/2026-11-10 1200 Lunch"
        try FileManager.default.createDirectory(at: meetings.root.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: meetings.root.appendingPathComponent(lunch), to: meetings.root.appendingPathComponent(moved))
        try await update()
        #expect(model.texts.isEmpty)
        let away = try #require(await meaning.scores(for: "Who is taking time off?", among: [moved, lunch, sync, review]))
        #expect(away.closeness[lunch] == nil && away.closeness.max { $0.value < $1.value }?.key == moved)
        model.forget()

        // A new title is part of what each piece is read with: they're worked out again.
        try #"{"title":"Team lunch"}"#.write(to: meetings.root.appendingPathComponent(moved).appendingPathComponent("meeting.json"), atomically: true, encoding: .utf8)
        try await update()
        #expect(model.texts == ["title: Team lunch | text: ## Holiday\n- Jane Smith is on holiday next week."])
        model.forget()

        // Gone to the Trash: gone from the index, and from what's kept on the disk.
        try FileManager.default.removeItem(at: meetings.root.appendingPathComponent(review))
        try await update()
        #expect(await meaning.index.count == 2)
        let again = search(model, file: file)
        #expect(await again.index.count == 2)
        let kept = try #require(await again.scores(for: "Who is taking time off?", among: [moved, sync]))
        #expect(kept.closeness.keys.sorted() == [moved, sync] && model.texts == [meaningQuery("Who is taking time off?")])
        // Only this account can read what's kept: it's worked out from what was said on calls.
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        // Numbers from another model mean nothing here: its file is as good as none.
        #expect(await MeaningIndex(file: file, model: "another").count == 0)
    }

    /// A Meetings folder that isn't there (on a drive that isn't plugged in), or that can't be listed,
    /// reads as empty: its meetings haven't gone, so the index keeps them, on the disk too, and nothing
    /// is worked out again when the folder is back.
    @Test func aFolderThatIsAwayKeepsItsIndex() async throws {
        let meetings = TestMeetings()
        let away = meetings.root.deletingLastPathComponent().appendingPathComponent(meetings.root.lastPathComponent + " away")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: meetings.root.path)
            try? FileManager.default.removeItem(at: away)
            meetings.remove()
        }
        let file = indexFile
        defer { try? FileManager.default.removeItem(at: file) }
        try meetings.write("Team/2026-11-09 1000 Weekly sync", .summary, "## Budget\n- The budget is set.\n", meta: #"{"title":"Weekly sync"}"#)
        try meetings.write("Team/2026-11-10 1200 Lunch", .summary, "## Holiday\n- Jane Smith is on holiday next week.\n", meta: #"{"title":"Lunch"}"#)
        let lib = Meetings(root: meetings.root)
        let model = Model()
        let meaning = search(model, file: file)
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(await meaning.index.count == 2)
        model.forget()

        try FileManager.default.moveItem(at: meetings.root, to: away)
        #expect(lib.tree().allMeetings.isEmpty)
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(await meaning.index.count == 2)
        #expect(await search(model, file: file).index.count == 2)
        try FileManager.default.moveItem(at: away, to: meetings.root)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: meetings.root.path)
        #expect(lib.tree().allMeetings.isEmpty)
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: meetings.root.path)
        #expect(await meaning.index.count == 2)

        // Back: nothing to work out again.
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(model.texts.isEmpty)
        #expect(await meaning.index.count == 2)
    }

    /// A folder inside the Meetings folder that can't be listed reads as empty too: the meetings under
    /// it stay in the index, while one that has really gone from a folder beside it still goes.
    @Test func aSubfolderThatCantBeListedKeepsItsMeetings() async throws {
        let meetings = TestMeetings()
        let team = meetings.root.appendingPathComponent("Team")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: team.path)
            meetings.remove()
        }
        let file = indexFile
        defer { try? FileManager.default.removeItem(at: file) }
        try meetings.write("Team/2026-11-09 1000 Weekly sync", .summary, "## Budget\n- The budget is set.\n", meta: #"{"title":"Weekly sync"}"#)
        try meetings.write("Team/Launches/2026-11-10 1200 Lunch", .summary, "## Holiday\n- Jane Smith is on holiday next week.\n", meta: #"{"title":"Lunch"}"#)
        try meetings.write("Design/2026-11-11 1400 Review", .summary, "## Icon\n- The darker icon is kept.\n", meta: #"{"title":"Review"}"#)
        let lib = Meetings(root: meetings.root)
        let model = Model()
        let meaning = search(model, file: file)
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(await meaning.index.count == 3)
        model.forget()

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: team.path)
        try FileManager.default.removeItem(at: meetings.root.appendingPathComponent("Design/2026-11-11 1400 Review"))
        #expect(lib.tree().allMeetings.isEmpty)
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: team.path)
        #expect(await meaning.index.count == 2)

        // Back: nothing to work out again.
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(model.texts.isEmpty)
        #expect(await meaning.index.count == 2)
    }

    /// While search by meaning's model isn't on this Mac nothing can be worked out, but a meeting moved
    /// to the Trash still goes from the index, on the disk too. Not while the Meetings folder isn't
    /// there, as its meetings haven't gone. A meeting moved meanwhile keeps its numbers: once the model
    /// is back, it has nothing to work out.
    @Test func aMeetingThatHasGoneGoesWithoutTheModel() async throws {
        let meetings = TestMeetings()
        let away = meetings.root.deletingLastPathComponent().appendingPathComponent(meetings.root.lastPathComponent + " away")
        defer {
            try? FileManager.default.removeItem(at: away)
            meetings.remove()
        }
        let file = indexFile
        defer { try? FileManager.default.removeItem(at: file) }
        let sync = "Team/2026-11-09 1000 Weekly sync", lunch = "Team/2026-11-10 1200 Lunch", review = "Design/2026-11-11 1400 Review"
        try meetings.write(sync, .summary, "## Budget\n- The budget is set.\n", meta: #"{"title":"Weekly sync"}"#)
        try meetings.write(lunch, .summary, "## Holiday\n- Jane Smith is on holiday next week.\n", meta: #"{"title":"Lunch"}"#)
        try meetings.write(review, .summary, "## Hiring\n- Two interviews.\n", meta: #"{"title":"Review"}"#)
        let lib = Meetings(root: meetings.root)
        let model = Model()
        let meaning = search(model, file: file)
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        model.forget()

        try FileManager.default.removeItem(at: meetings.root.appendingPathComponent(review))
        let moved = "Archive/2026-11-10 1200 Lunch"
        try FileManager.default.createDirectory(at: meetings.root.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: meetings.root.appendingPathComponent(lunch), to: meetings.root.appendingPathComponent(moved))
        await meaning.index.leaveOutGone(lib, meetings: lib.tree().allMeetings)
        #expect(await meaning.index.count == 1)
        #expect(await search(model, file: file).index.count == 1)

        try FileManager.default.moveItem(at: meetings.root, to: away)
        await meaning.index.leaveOutGone(lib, meetings: lib.tree().allMeetings)
        #expect(await meaning.index.count == 1)
        try FileManager.default.moveItem(at: away, to: meetings.root)

        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(model.texts.isEmpty)
        #expect(await meaning.index.count == 2)
    }

    /// A piece the model refuses is left without numbers: the meetings after it are still read, one
    /// that has gone still takes its numbers with it, and the piece isn't sent again until its meeting
    /// changes. A server that isn't answering at all still stops the update, to be tried again later,
    /// and nothing is taken as refused for it.
    @Test func aPieceTheModelRefusesIsLeftOut() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let file = indexFile
        defer { try? FileManager.default.removeItem(at: file) }
        func meta(_ title: String, _ at: String) -> String { #"{"title":"\#(title)","startedAt":"\#(localISO(at))"}"# }
        let odd = String(repeating: "👨‍👩‍👧‍👦", count: 3)
        let trashed = "Team/2026-11-08 0900 Kick-off", review = "Team/2026-11-12 1000 Review"
        let lunch = "Team/2026-11-10 1200 Lunch", sync = "Team/2026-11-09 1000 Sync"
        try meetings.write(trashed, .summary, "## Hiring\n- Two interviews.\n", meta: meta("Kick-off", "2026-11-08 09:00"))
        let lib = Meetings(root: meetings.root)
        let model = Model(refusing: odd)
        let meaning = search(model, file: file)
        try await meaning.update(lib, meetings: lib.tree().allMeetings)

        // The newest meeting, read first, has a piece the model refuses, beside one it doesn't.
        try FileManager.default.removeItem(at: meetings.root.appendingPathComponent(trashed))
        try meetings.write(review, .summary, "## Budget\n- The budget is set.\n", meta: meta("Review", "2026-11-12 10:00"))
        try meetings.write(review, .transcript, "**[00:05] Jane Doe:** \(odd)\n")
        try meetings.write(lunch, .summary, "## Holiday\n- Jane Smith is on holiday next week.\n", meta: meta("Lunch", "2026-11-10 12:00"))
        try meetings.write(sync, .summary, "## Venue\n- The offsite is at the hall.\n", meta: meta("Sync", "2026-11-09 10:00"))
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(await meaning.index.count == 3)
        let close = try #require(await meaning.scores(for: "Who is on time off?", among: [review, lunch, sync]))
        #expect(close.closeness.keys.sorted() == [lunch, review, sync].sorted())
        // On the disk: the three meetings, and numbers for their pieces but the one refused, and none of the one that's gone.
        let kept = try #require(MeaningIndex.decode(try Data(contentsOf: file), model: "stand-in"))
        #expect(kept.meetings.keys.sorted() == [lunch, review, sync].sorted() && kept.vectors.count == 3)

        // Not sent again while its meeting is as it was; sent again once it changes (here, still refused).
        model.forget()
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(model.texts.isEmpty)
        try meetings.write(review, .transcript, "**[00:05] Jane Doe:** \(odd) again\n")
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(model.texts.contains("title: Review | text: Jane Doe: \(odd) again"))
        model.forget()
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(model.texts.isEmpty)

        // A server that has stopped: the update stops, the meeting it was reading isn't taken as read,
        // and it's read once the server is back.
        try meetings.write(review, .transcript, "**[00:05] Jane Doe:** The hiring plan is on track.\n")
        model.stop()
        await #expect(throws: URLError.self) { try await meaning.update(lib, meetings: lib.tree().allMeetings) }
        model.stop(false)
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(model.texts == ["title: Review | text: Jane Doe: The hiring plan is on track."])
    }

    /// A transcript that's there and can't be read (an access-control entry stands in for an iCloud
    /// file that isn't downloaded) isn't taken for an empty one: its meeting is left for a later update,
    /// which reads it once it can be read, though nothing that the files' stamp is made of has changed.
    @Test func aFileThatCantBeReadIsReadLater() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let file = indexFile
        defer { try? FileManager.default.removeItem(at: file) }
        let lunch = "Team/2026-11-10 1200 Lunch", sync = "Team/2026-11-09 1000 Sync"
        try meetings.write(lunch, .summary, "## Food\n- Soup again.\n", meta: #"{"title":"Lunch"}"#)
        try meetings.write(lunch, .transcript, "**[03:10] Jane Smith:** I'm on holiday from Friday.\n")
        try meetings.write(sync, .summary, "## Budget\n- The budget is set.\n", meta: #"{"title":"Sync"}"#)
        let transcript = meetings.root.appendingPathComponent(lunch).appendingPathComponent(MeetingFile.transcript.rawValue).path
        func acl(_ change: String) async throws {
            _ = try await offTaskThreads { Result { try runCapturing("/bin/chmod", [change, "everyone deny read", transcript]) } }.get()
        }
        // It doesn't stop the test's folder going at the end: only reading is denied.
        try await acl("+a")
        #expect(throws: (any Error).self) { try Data(contentsOf: URL(fileURLWithPath: transcript)) }
        let lib = Meetings(root: meetings.root)
        let model = Model()
        let meaning = search(model, file: file)
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(await meaning.index.count == 1)

        try await acl("-a")
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        #expect(await meaning.index.count == 2)
        #expect(model.texts.contains("title: Lunch | text: Jane Smith: I'm on holiday from Friday."))
    }

    /// Ask's mix: a meeting with none of the words can be read when it's close in meaning, and one
    /// with a rare word that's searched for stays first though another is closer in meaning.
    @Test func wordsAndMeaningTogether() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let hall = "Events/2026-11-01 1000 Offsite", awayDay = "Events/2026-11-02 1000 Away day"
        try meetings.write(hall, .summary, "- The offsite is at the Zeppelin Hall.\n", meta: #"{"title":"Offsite"}"#)
        try meetings.write(awayDay, .summary, "- We talked about where the away day could be and which rooms were free.\n", meta: #"{"title":"Away day"}"#)
        var others = [hall, awayDay]
        for day in 3...8 {
            let path = "Team/2026-11-0\(day) 1000 Sync"
            try meetings.write(path, .summary, "- Hiring comes first.\n", meta: #"{"title":"Sync"}"#)
            others.append(path)
        }
        let lib = Meetings(root: meetings.root)
        let all = lib.tree().allMeetings
        var close = MeaningScores()
        close.closeness = [awayDay: 0.62, hall: 0.5]
        for path in others.dropFirst(2) { close.closeness[path] = 0.2 }

        // By words alone, only the hall's meeting.
        #expect(otherMeetings(lib, others: all, besides: nil, phrases: ["Zeppelin"], tokens: 2_000).map(\.path) == [hall])
        // With meaning, the hall's first and the away day's next, which hasn't the word.
        let found = otherMeetings(lib, others: all, besides: nil, phrases: ["Zeppelin"], tokens: 2_000, meaning: close).map(\.path)
        #expect(found.count == 5 && Array(found.prefix(2)) == [hall, awayDay])
        // The mix itself: 0.3 of a share of the best words, 0.7 of a share of the way from least to most close.
        let scores = weightedScores(words: [hall: 2.5], closeness: close.closeness, of: others)
        #expect(abs(scores[hall]! - (0.3 + 0.7 * 0.3 / 0.42)) < 1e-9 && abs(scores[awayDay]! - 0.7) < 1e-9 && scores[others[2]] == 0)
        // A meeting not looked at for its meaning yet is placed by its words.
        #expect(weightedScores(words: [hall: 1], closeness: [:], of: [hall, awayDay]) == [hall: 1, awayDay: 0])
        // While the index is part-built, the best word match that isn't in it yet still comes before
        // one that is in it, close in meaning but without the words.
        let partly = weightedScores(words: [hall: 2.5], closeness: [awayDay: 0.62, others[2]: 0.2], of: [hall, awayDay, others[2]])
        #expect(partly[hall] == 1 && abs(partly[awayDay]! - 0.7) < 1e-9 && partly[others[2]] == 0)
    }

    /// Ask from Home finds a meeting by the question's meaning when no meeting has the words, and is
    /// given the part of that meeting's call nearest the question. With search by meaning's model not
    /// on this Mac (or not asked for), it's as before: nothing matches.
    @Test func askFindsByMeaning() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let file = indexFile
        defer { try? FileManager.default.removeItem(at: file) }
        let lunch = "Team/2026-11-10 1200 Lunch", sync = "Team/2026-11-09 1000 Sync"
        try meetings.write(lunch, .transcript, "**[00:05] John Doe:** Soup again.\n\n**[03:10] Jane Smith:** I'm on holiday from Friday.\n",
                           meta: #"{"title":"Lunch","startedAt":"\#(localISO("2026-11-10 12:00"))"}"#)
        try meetings.write(sync, .summary, "## Budget\n- The budget is set.\n", meta: #"{"title":"Sync","startedAt":"\#(localISO("2026-11-09 10:00"))"}"#)
        let lib = Meetings(root: meetings.root)
        let model = Model()
        let server = try await StandIn.model { $0.json["response_format"] != nil ? #"{"beyond":true,"search":["time off"]}"# : "From Friday [M1 03:10]." }
        var config = server.config
        config.outputDir = meetings.root.path
        let question = "Who is away soon on time off?"

        for unhelpful in [nil, search(model, file: file, there: false)] {
            let answer = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, meaning: unhelpful)
            #expect(answer.contains("I couldn’t find a saved meeting"))
        }
        #expect(server.requests.count == 2 && model.texts.isEmpty)

        let meaning = search(model, file: file)
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        _ = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, meaning: meaning)
        let given = try #require(server.requests.last).messages.user
        #expect(given.hasPrefix("[M1] Lunch"))
        #expect(given.contains("Transcript lines nearest the question ([mm:ss] is the time into that call):\n**[00:05] John Doe:** Soup again.\n\n**[03:10] Jane Smith:** I'm on holiday from Friday."))
        #expect(model.texts.last == meaningQuery(question))
    }

    /// A conversation's first question from Home, with meaning to go on, is ranked by its own words
    /// and its meaning: the model isn't asked what to search for first. A follow-up, a question
    /// beside a meeting, and one that meaning can't help with still ask it.
    @Test func aFirstQuestionFromHomeSkipsTheModelsSearch() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let file = indexFile
        defer { try? FileManager.default.removeItem(at: file) }
        let lunch = "Team/2026-11-10 1200 Lunch", sync = "Team/2026-11-09 1000 Sync", review = "Team/2026-11-08 0900 Review"
        try meetings.write(lunch, .transcript, "**[03:10] Jane Smith:** I'm on holiday from Friday.\n",
                           meta: #"{"title":"Lunch","startedAt":"\#(localISO("2026-11-10 12:00"))"}"#)
        try meetings.write(sync, .summary, "## Budget\n- The budget is set.\n", meta: #"{"title":"Sync","startedAt":"\#(localISO("2026-11-09 10:00"))"}"#)
        try meetings.write(review, .summary, "## Gizmo\n- The gizmo ships in March.\n", meta: #"{"title":"Review","startedAt":"\#(localISO("2026-11-08 09:00"))"}"#)
        let lib = Meetings(root: meetings.root)
        let model = Model()
        // What the model would search for is the review, which the question has nothing to do with.
        let server = try await StandIn.model { $0.json["response_format"] != nil ? #"{"beyond":true,"search":["gizmo"]}"# : "Jane Smith [M2 03:10]." }
        var config = server.config
        config.outputDir = meetings.root.path
        let meaning = search(model, file: file)
        try await meaning.update(lib, meetings: lib.tree().allMeetings)
        let question = "Who is on time off while the budget is tight?"
        let searchAsked = { (after: Int) in server.requests.dropFirst(after).contains { $0.json["response_format"] != nil } }

        _ = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, meaning: meaning)
        #expect(!searchAsked(0) && server.requests.count == 1)
        // The question's own word finds the sync, which comes first; its meaning, the lunch, with the
        // lines nearest it.
        let given = try #require(server.requests.last).messages.user
        #expect(given.hasPrefix("[M1] Sync"))
        #expect(given.contains("[M2] Lunch") && given.contains("**[03:10] Jane Smith:** I'm on holiday from Friday."))

        let failing = MeaningSearch(index: MeaningIndex(file: file, model: "stand-in"), embed: { _, _ in throw URLError(.cannotConnectToHost) },
                                    available: { true })
        let earlier = [AskExchange(question: "What did the sync decide?", answer: "The budget is set [M1].")]
        let asks: [(rel: String?, history: [AskExchange], meaning: MeaningSearch?)] = [
            (nil, [], nil), (nil, [], search(model, file: file, there: false)), (nil, [], failing), (nil, earlier, meaning), (review, [], meaning),
        ]
        for each in asks {
            let before = server.requests.count
            _ = try await OatcakeCore.ask(config, meeting: each.rel, question: question, history: each.history, meetings: lib, meaning: each.meaning)
            #expect(searchAsked(before))
        }
    }

    // MARK: The lines a first question from Home is given

    static let acme = "Clients/2026-11-12 1400 Acme review"
    static let acmeQuestion = "Remind me what Jane Smith agreed to send about costs after the Acme review"
    static let acmeAnswer = "**[31:40] Jane Smith:** I'll send the revised cost breakdown and the discount table to John by Friday."

    /// A made-up library for acmeQuestion: three weekly syncs and the Acme review, where Jane Smith
    /// makes small talk for ten minutes and says what she'll send half an hour in. With `long`, each
    /// of those early turns is a long one that says one of the question's words ("agreed"). With
    /// `opening`, the call starts with those turns, a minute each, and the small talk follows.
    func writeAcmeLibrary(_ meetings: TestMeetings, summary: String, long: Bool = false, opening: [String] = []) throws {
        let more = long ? String(repeating: " As we agreed, we should catch up properly about all of that some other time when things are calmer.", count: 6) : ""
        var turns = opening
        for n in 0..<10 {
            let minute = String(format: "%02d", opening.count + n)
            turns.append("**[\(minute):10] Jane Smith:** Small talk number \(n + 1) about the weekend, the weather and the football.\(more)")
            turns.append("**[\(minute):40] John Doe:** Yes, quite.")
        }
        turns += ["**[31:20] John Doe:** So where did we land on the new tiers?", Self.acmeAnswer, "**[31:55] John Doe:** Good, that settles it."]
        try meetings.write(Self.acme, .summary, summary,
                           meta: #"{"title":"Acme review","startedAt":"\#(localISO("2026-11-12 14:00"))","participants":["Jane Smith","John Doe"]}"#)
        try meetings.write(Self.acme, .transcript, turns.joined(separator: "\n\n") + "\n")
        for day in 1...3 {
            let sync = "Team/2026-11-0\(day) 1000 Weekly sync"
            try meetings.write(sync, .summary, "## Hiring\n- Two interviews this week.\n", meta: #"{"title":"Weekly sync","startedAt":"\#(localISO("2026-11-0\(day) 10:00"))"}"#)
            try meetings.write(sync, .transcript, "**[00:05] John Doe:** Two interviews this week.\n\n**[00:20] Richard Roe:** The hiring plan is on track.\n")
        }
    }

    /// What the model is given of the Acme review when acmeQuestion is a conversation's first, from
    /// Home. With `indexed` false, the review isn't in the index yet, as while the index is being built.
    func givenOfAcme(_ meetings: TestMeetings, indexed: Bool = true) async throws -> String {
        let file = indexFile
        defer { try? FileManager.default.removeItem(at: file) }
        let lib = Meetings(root: meetings.root)
        let server = try await StandIn.model { _ in "The cost breakdown [M1 31:40]." }
        var config = server.config
        config.outputDir = meetings.root.path
        let meaning = search(Model(), file: file)
        try await meaning.update(lib, meetings: lib.tree().allMeetings.filter { indexed || $0.path != Self.acme })
        _ = try await OatcakeCore.ask(config, meeting: nil, question: Self.acmeQuestion, meetings: lib, meaning: meaning)
        let given = try #require(server.requests.last).messages.user
        let rest = given[try #require(given.range(of: #"\[M\d\] Acme review"#, options: .regularExpression)).lowerBound...]
        let end = rest.range(of: #"\n\n(\[M\d\] |Today is )"#, options: .regularExpression)?.lowerBound ?? rest.endIndex
        return String(rest[..<end])
    }

    /// A first question from Home that names someone on the call isn't answered from that person's
    /// opening turns: their name on a line isn't one of the question's words being said. The meeting
    /// is given the part of its call nearest the question, which is where the answer is.
    @Test func aFirstQuestionFromHomeIsGivenTheNearestLines() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try writeAcmeLibrary(meetings, summary: "## Tiers\n- The new tiers were talked through.\n")
        let given = try await givenOfAcme(meetings)
        #expect(given.contains("Transcript lines nearest the question ([mm:ss] is the time into that call):\n"))
        #expect(given.contains(Self.acmeAnswer))
        #expect(!given.contains("**[00:10] Jane Smith:**") && !given.contains("Transcript lines that match the search"))
    }

    /// Lines that say one of the question's words are given as well as the nearest ones, but share
    /// the room with the summary rather than going before it: here they're long and early, and the
    /// summary's last point, which answers the question, is still given.
    @Test func aFirstQuestionFromHomeKeepsTheSummary() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let background = (1...12).map { "- Background point \($0) about the account's history and how the relationship has gone so far this year.\n" }.joined()
        let point = "- Jane Smith will send the revised cost breakdown by Friday."
        try writeAcmeLibrary(meetings, summary: "## Background\n\(background)\n## Next steps\n\(point)\n", long: true)
        let given = try await givenOfAcme(meetings)
        #expect(given.contains(point))
        #expect(given.contains(Self.acmeAnswer))
        #expect(given.contains("Transcript lines that match the search ([mm:ss] is the time into that call):\n**[00:10] Jane Smith:** Small talk number 1"))
    }

    /// A meeting the index hasn't reached has no nearest part to give. When no line says one of the
    /// question's words either, the excerpt it's given is the call's start: the name the question
    /// has doesn't choose that person's turns here either.
    @Test func aFirstQuestionFromHomeBeforeTheIndexReachesAMeeting() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        // Longer than the excerpt has room for, before Jane Smith says anything.
        let opening = (0..<8).map { minute in
            "**[0\(minute):05] \(minute % 2 == 0 ? "Richard Roe" : "John Doe"):** Item \(minute + 1) on the agenda is the office move: the lift is booked for the first week, "
                + "the desks go up in the second, and whoever needs a parking permit for the new building should ask at the front desk by the end of the month."
        }
        try writeAcmeLibrary(meetings, summary: "## Tiers\n- The new tiers were talked through.\n", opening: opening)
        let given = try await givenOfAcme(meetings, indexed: false)
        #expect(given.contains("Transcript excerpt ([mm:ss] is the time into that call):\n\(opening[0])"))
        #expect(!given.contains("Jane Smith:**"))
    }

    /// Search's line for a meeting found by its meaning: the start of its closest piece, the file it's
    /// in and the time of its first turn. Only meetings the words didn't find, close enough, the
    /// closest first and a handful at most.
    @Test func searchFieldCloseInMeaning() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let lunch = "Team/2026-11-10 1200 Lunch"
        try meetings.write(lunch, .summary, "## Food\n- **Soup** again.\n", meta: #"{"title":"Lunch"}"#)
        try meetings.write(lunch, .transcript, "**[00:05] John Doe:** Soup again.\n\n**[03:10] Jane Smith:** I'm on holiday from Friday.\n")
        let lib = Meetings(root: meetings.root)
        #expect(meaningHit(lib, path: lunch, at: MeaningPlace(file: .transcript, index: 0))
            == SearchHit(path: lunch, file: .transcript, line: "John Doe: Soup again.", stamp: "00:05"))
        #expect(meaningHit(lib, path: lunch, at: MeaningPlace(file: .summary, index: 0)) == SearchHit(path: lunch, file: .summary, line: "Soup again."))
        #expect(meaningHit(lib, path: lunch, at: MeaningPlace(file: .summary, index: 3)) == nil)

        var scores = MeaningScores()
        scores.closeness = ["a": 0.9, "b": 0.3, "c": 0.7, "d": 0.8, "e": 0.65, "f": 0.6, "g": 0.55]
        #expect(closeInMeaning(scores, besides: ["a"], limit: 4, floor: 0.5) == ["d", "c", "e", "f"])
        #expect(closeInMeaning(scores, besides: [], floor: 0.85) == ["a"])
    }

    /// Search by meaning's server is a second one, with its own note of its process and its own
    /// log: starting it (which first stops one of its own left behind) leaves the language model's
    /// running. Its numbers come back in the order the texts were given.
    @Test func aServerOfItsOwn() async throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake servers \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }
        // A program that waits, named as llama.cpp's is: only a process of that name is ever stopped by its note.
        let program = data.appendingPathComponent("llama-server")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: program)
        try runCapturing("/usr/bin/codesign", ["--force", "--sign", "-", program.path])
        let standIn = try await StandIn { request in
            let texts = request.json["input"] as? [String] ?? []
            // In another order than asked, as nothing promises theirs.
            let items = texts.indices.reversed().map { ["index": $0, "embedding": MeaningTests.themed(texts[$0])] as [String: Any] }
            return StandIn.Response(body: try! JSONSerialization.data(withJSONObject: ["data": items]))
        }
        let chat = LocalChat(baseUrl: standIn.address + "/v1", model: "stand-in")
        let language = ModelServer(data: data, standIn: { _, _ in (program, ["120"], chat) })
        let embedding = ModelServer(data: data, standIn: { _, _ in (program, ["120"], chat) }, name: "embedding-server")
        // Each note of a process is written by the shell its server runs under, a moment after it starts.
        func noted(_ name: String) async throws {
            let giveUp = Date().addingTimeInterval(60)
            while !FileManager.default.fileExists(atPath: data.appendingPathComponent(name).path), Date() < giveUp {
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        _ = try await language.lease(standInModel, context: 8_192)
        await language.release()
        try await noted("model-server.pid")
        let numbers = try await serverEmbedding(embedding, model: standInModel)(["a holiday", "the budget"], true)
        #expect(numbers == [MeaningTests.themed("a holiday"), MeaningTests.themed("the budget")])
        try await noted("embedding-server.pid")
        let languageRuns = await language.isRunning, embeddingRuns = await embedding.isRunning
        #expect(languageRuns && embeddingRuns)
        let notes: Set = ["model-server.pid", "model-server.log", "embedding-server.pid", "embedding-server.log"]
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: data.path)).isSuperset(of: notes))
        await embedding.stop()
        await language.stop()
    }

    /// The embedding model's server reads each text whole in one step, as big as its window.
    @Test func embeddingServerArguments() throws {
        let file = URL(fileURLWithPath: "/models/embeddinggemma-2-Q8_0.gguf")
        let arguments = ModelServer.arguments(LocalModels.embedding, file: file, port: 8080, context: 2_048)
        #expect(arguments.contains("--embedding") && arguments.contains(file.path) && !arguments.contains("--jinja"))
        for flag in ["-c", "-b", "-ub"] {
            let at = try #require(arguments.firstIndex(of: flag))
            #expect(arguments[at + 1] == "2048")
        }
        #expect(LocalModels.find(LocalModels.embedding.id) == nil && LocalModels.embedding.downloadSize == "0.3 GB")
    }

    /// What's kept on the disk is read once, and whatever asks while it's being read (a search just
    /// after launch) waits for it rather than finding the index empty. The file is as big as a
    /// library of 150 meetings makes it, so reading it takes long enough for the others to ask.
    @Test func whatAsksWhileTheIndexIsReadWaitsForIt() async throws {
        let file = indexFile
        defer { try? FileManager.default.removeItem(at: file) }
        var entries: [String: MeaningIndex.Entry] = [:], vectors: [String: [Float]] = [:]
        let numbers = [Float](repeating: 0.5, count: 768)
        for meeting in 0..<150 {
            let keys = (0..<20).map { "\(meeting)-\($0)" }
            entries["Team/Meeting \(meeting)"] = MeaningIndex.Entry(files: "1 2 3", summary: keys, transcript: [])
            for key in keys { vectors[key] = numbers }
        }
        try #require(MeaningIndex.encode(meetings: entries, vectors: vectors, model: "stand-in")).write(to: file)
        let index = MeaningIndex(file: file, model: "stand-in")
        let asking = (0..<4).map { _ in Task { await index.count } }
        for each in asking { #expect(await each.value == 150) }
    }

    /// What's kept on the disk reads back as it was written.
    @Test func keptAsWritten() throws {
        let entry = MeaningIndex.Entry(files: "1 2 3", summary: ["k1"], transcript: ["k2", "k1"])
        let vectors: [String: [Float]] = ["k1": [0.5, -0.25, 1], "k2": [0, 1, 0]]
        let data = try #require(MeaningIndex.encode(meetings: ["Team/x": entry], vectors: vectors, model: "m"))
        let back = try #require(MeaningIndex.decode(data, model: "m"))
        #expect(back.meetings == ["Team/x": entry] && back.vectors == vectors)
        #expect(MeaningIndex.decode(data, model: "other") == nil && MeaningIndex.decode(data.dropLast(), model: "m") == nil)
    }
}
