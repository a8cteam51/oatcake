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

    /// The stand-in model, which notes every text it's given.
    final class Model: @unchecked Sendable {
        private let lock = NSLock()
        private var given: [String] = []
        var texts: [String] { lock.withLock { given } }
        func forget() { lock.withLock { given = [] } }
        var embed: MeaningIndex.Embed {
            { texts, _ in
                self.lock.withLock { self.given += texts }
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
