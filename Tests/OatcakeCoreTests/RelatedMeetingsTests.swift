// Related meetings during a call (#381): the window of what's being said, when a look is made,
// which meeting a card is for (rule F: the one the words match best, if it's close enough in
// meaning), how the cards come and go, and the server held for the call. The model is the stand-in
// MeaningTests uses (themed).

import Foundation
@testable import OatcakeCore
import Testing

@Suite struct RelatedMeetingsTests {
    func line(_ start: Double, _ end: Double, _ text: String, _ track: LiveTranscriptLine.Track = .system) -> LiveTranscriptLine {
        LiveTranscriptLine(track: track, start: start, end: end, text: text)
    }

    /// The window is what was said in the last minute (a line counts while any of it is in that
    /// minute), in order, without names; at most its newest 1,500 characters, cut between words.
    @Test func theWindowIsTheLastMinute() {
        let lines = [line(0, 20, "Hello all."), line(30, 50, "The venue is booked."), line(70, 95, "The budget is tight.", .mic), line(96, 100, "  ")]
        #expect(relatedWindow(lines, at: 100) == "The venue is booked. The budget is tight.")
        #expect(relatedWindow(lines, at: 200) == "")
        #expect(relatedWindow([], at: 10) == "")
        let long = (1...400).map { "word\($0)" }.joined(separator: " ")
        let window = relatedWindow([line(50, 59, long)], at: 60)
        #expect(window.count <= RelatedMeetings.characters && window.hasSuffix("word400"))
        #expect(!window.hasPrefix(" ") && long.hasSuffix(window) && long.contains(" " + window))
    }

    /// A look is made each tick, unless the call is paused, it's too soon after the last card,
    /// nothing has been said, or nothing new has been said since the last look.
    @Test func whenALookIsMade() {
        var cards = RelatedCards()
        func look(_ window: String, at now: Double, paused: Bool = false) -> Bool { cards.shouldLook(window, at: now, paused: paused) }
        #expect(!look("", at: 10))
        #expect(!look("The budget.", at: 10, paused: true))
        #expect(look("The budget.", at: 20))
        #expect(!look("The budget.", at: 30))
        #expect(look("The budget. The venue.", at: 40))
        cards.show(RelatedCard(path: "Team/Sync", title: "Sync", at: 40, closeness: 0.85))
        // Two minutes between cards: no look until then, whatever is said.
        #expect(!look("Hiring.", at: 50))
        #expect(!look("Hiring. Interviews.", at: 159))
        #expect(look("Hiring. Interviews. Candidates.", at: 160))
    }

    /// Newest first, two at most: a third takes the oldest's place. A meeting is offered once a
    /// call: shown, dismissed or replaced, it doesn't come back.
    @Test func cardsComeAndGo() {
        var cards = RelatedCards()
        cards.show(RelatedCard(path: "A", title: "A", at: 10, closeness: 0.9))
        cards.show(RelatedCard(path: "B", title: "B", at: 200, closeness: 0.9))
        cards.show(RelatedCard(path: "C", title: "C", at: 400, closeness: 0.9))
        #expect(cards.shown.map(\.path) == ["C", "B"])
        #expect(cards.offered == ["A", "B", "C"])
        cards.dismiss("C")
        #expect(cards.shown.map(\.path) == ["B"] && cards.offered.contains("C"))
        cards.show(RelatedCard(path: "A", title: "A", at: 600, closeness: 0.9))
        #expect(cards.shown.map(\.path) == ["B"])
    }

    /// A meeting renamed or moved during the call keeps its card, which opens it where it is now, and
    /// isn't offered again there. One that's gone takes its card with it.
    @Test func cardsFollowTheirMeetings() {
        func tree(_ meetings: [(path: String, title: String)]) -> TreeNode {
            var root = TreeNode(name: "Meetings", path: "", kind: .folder)
            root.children = meetings.map { path, title in
                var node = TreeNode(name: path, path: path, kind: .meeting)
                node.title = title
                return node
            }
            return root
        }
        var cards = RelatedCards()
        cards.show(RelatedCard(path: "Budget", title: "Budget", at: 10, closeness: 0.9))
        cards.show(RelatedCard(path: "Venue", title: "Venue", at: 200, closeness: 0.9))
        let before = tree([("Budget", "Budget"), ("Venue", "Venue")])

        cards.moved { remapped($0, from: "Budget", to: "Budget 2027") }
        #expect(cards.shown.map(\.path) == ["Venue", "Budget 2027"] && cards.offered == ["Budget 2027", "Venue"])
        // Not in the tree yet, as its read is on its way: left.
        cards.follow(before, previous: before)
        #expect(cards.shown.map(\.title) == ["Venue", "Budget"])
        let renamed = tree([("Budget 2027", "Budget 2027"), ("Venue", "Venue")])
        cards.follow(renamed, previous: before)
        #expect(cards.shown.map(\.title) == ["Venue", "Budget 2027"])
        cards.show(RelatedCard(path: "Budget 2027", title: "Budget 2027", at: 400, closeness: 0.9))
        #expect(cards.shown.count == 2 && cards.shown.first?.path == "Venue")

        cards.follow(tree([("Budget 2027", "Budget 2027")]), previous: renamed)
        #expect(cards.shown.map(\.path) == ["Budget 2027"] && cards.offered.contains("Venue"))
    }

    /// The meeting the words match best, of those not left out; none when no meeting has any of them.
    @Test func bestByWords() {
        let scores = ["A": 2.0, "B": 3.5, "C": 3.5, "D": 0]
        #expect(relatedByWords(scores, excluding: []) == "B")
        #expect(relatedByWords(scores, excluding: ["B"]) == "C")
        #expect(relatedByWords(scores, excluding: ["B", "C", "A"]) == nil)
        #expect(relatedByWords([:], excluding: []) == nil)
    }

    /// Left out: the meetings the call's brief was written from, the meeting it carries on, where it
    /// was when the call started and wherever it has gone since, and any meeting saved from the call
    /// itself.
    @Test func leftOut() throws {
        let call = "2026-11-20T10-00-00-000Z"
        let root = TreeNode(name: "", path: "", kind: .folder, children: [
            TreeNode(name: "Sync", path: "Archive/Sync", kind: .meeting, recording: "2026-11-02T10-00-00-000Z"),
            TreeNode(name: "Lunch", path: "Team/Lunch", kind: .meeting),
            TreeNode(name: "Now", path: "Team/Now", kind: .meeting, recording: call)
        ])
        let carried = CarryOn(meeting: "Team/Sync", recording: "2026-11-02T10-00-00-000Z")
        #expect(relatedLeftOut(briefSources: ["Team/Lunch"], carriesOn: carried, recording: call, among: root.allMeetings)
                == ["Team/Lunch", "Team/Sync", "Archive/Sync", "Team/Now"])
        #expect(relatedLeftOut(briefSources: [], carriesOn: nil, recording: call, among: root.allMeetings) == ["Team/Now"])
        #expect(relatedLeftOut(briefSources: [], carriesOn: nil, recording: "2026-11-21T10-00-00-000Z", among: root.allMeetings).isEmpty)
    }

    /// The words a call's looks count in each meeting, kept for the call (RelatedWordCounts), are what
    /// Meetings.matches counts reading every meeting each time: words starting longer ones ("plan" in
    /// "planning"), in the label (title and folder), summary, to-dos, notes and transcript, in other
    /// scripts, and after a meeting changes, comes or goes. Only a meeting that changed is read again.
    @Test func wordCountsKeptForTheCall() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        let plans = "Team/2026-11-02 1000 Plans", launch = "Launch/2026-11-04 1000 Pricing"
        try folder.write(plans, .summary, "## Planning\n- Plan the offsite; planned for May.\n- Replanning: no.\n", meta: #"{"title":"Roadmap planning"}"#)
        try folder.write(plans, .todo, "- [ ] Jane Doe: book the venue (planner)\n")
        try folder.write(plans, .notes, "Plans, plans, PLANS.\n")
        try folder.write(plans, .transcript, "**[00:10] John Doe:** We’ll plan it.2plan x-plan plan_b planplan\n")
        try folder.write(launch, .summary, "## Pricing\n- Launch pricing for customers.\n", meta: #"{"title":"Pricing review"}"#)
        try folder.write(launch, .transcript, "**[00:05] Jane Smith:** Le café est fermé. План: запланировать планирование. 会議室予約の会議室\n")
        try folder.write("Team/2026-11-06 1000 Coffee", .notes, "Naïve plan.\n", meta: #"{"title":"Coffee"}"#)
        let meetings = Meetings(root: folder.root)
        func listed() -> [(path: String, label: String)] {
            meetings.tree().allMeetings.map { (path: $0.path, label: "\(meetingTitle($0)) \(($0.path as NSString).deletingLastPathComponent)") }
        }
        let words = ["plan", "planning", "launch", "team", "pricing", "venue", "cafe", "naive", "2026", "план", "ание", "会議室", "missing"]
        let kept = RelatedWordCounts()
        func same(_ listed: [(path: String, label: String)]) -> Bool {
            let want = meetings.matches(of: [], counting: words, in: listed).counts
            let got = kept.counts(of: words, in: meetings, listed)
            return got.keys.sorted() == want.keys.sorted() && want.allSatisfy { got[$0.key]?.counts == $0.value.counts && got[$0.key]?.length == $0.value.length }
        }
        #expect(same(listed()) && kept.reads == 3)
        // "plan" starts the label's "planning", the summary's three, the to-do's "planner", the notes'
        // "plans" and four in the transcript (not "2plan", or the second of "planplan").
        #expect(kept.counts(of: ["Plan"], in: meetings, listed())[plans]?.counts == [12])
        #expect(same(listed()) && kept.reads == 3)
        try folder.write(plans, .transcript, "**[00:10] John Doe:** No more planning, and a longer transcript.\n")
        #expect(same(listed()) && kept.reads == 4)
        try folder.write("Team/2026-11-08 1000 Next", .summary, "Plan B.\n", meta: #"{"title":"Next"}"#)
        #expect(same(listed()) && kept.reads == 5)
        // A file that can't be read is read again at the next look, as search does, not kept as empty.
        let notes = folder.root.appendingPathComponent(plans).appendingPathComponent(MeetingFile.notes.rawValue).path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: notes)
        #expect(same(listed()) && kept.reads == 6)
        #expect(same(listed()) && kept.reads == 7)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: notes)
        #expect(same(listed()) && kept.reads == 8)
        #expect(same(listed()) && kept.reads == 8)
        let before = listed()
        try FileManager.default.removeItem(at: folder.root.appendingPathComponent(launch))
        #expect(same(before) && same(listed()))
    }

    /// A library of four meetings, indexed by the stand-in model.
    func library() async throws -> (folder: TestMeetings, meetings: Meetings, index: MeaningIndex, file: URL) {
        let folder = TestMeetings()
        try folder.write(offsite, .summary, "## Venue\n- The offsite venue has rooms for everyone.\n", meta: #"{"title":"Offsite planning"}"#)
        try folder.write(offsite, .transcript, "**[03:10] Jane Doe:** The venue hall is booked for the offsite.\n\n**[03:40] John Doe:** Good.\n")
        try folder.write(visit, .summary, "## Venue\n- The venue visit went well.\n", meta: #"{"title":"Venue visit"}"#)
        try folder.write(budget, .summary, "## Budget\n- The budget for Pebble is set, money is tight.\n", meta: #"{"title":"Budget review"}"#)
        try folder.write("Team/2026-11-16 1000 Hiring", .summary, "## Hiring\n- Two interviews with a candidate.\n", meta: #"{"title":"Hiring sync"}"#)
        let meetings = Meetings(root: folder.root)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-related-\(UUID().uuidString).bin")
        let index = MeaningIndex(file: file, model: "stand-in")
        try await index.update(meetings, meetings: meetings.tree().allMeetings, embed: MeaningTests.Model().embed)
        return (folder, meetings, index, file)
    }
    let offsite = "Team/2026-11-02 1000 Offsite", visit = "Team/2026-11-05 1000 Visit", budget = "Team/2026-11-09 1000 Budget"

    /// Rule F: the meeting the window's words match best gets a card when it's close enough in
    /// meaning too, with the passage it's closest at. Words alone, or meaning alone, aren't enough.
    @Test func ruleF() async throws {
        let (folder, meetings, index, file) = try await library()
        defer { folder.remove(); try? FileManager.default.removeItem(at: file) }
        let model = MeaningTests.Model()
        let finder = RelatedFinder(meetings: meetings, index: index, counted: RelatedWordCounts(), todos: true, embed: { try await model.embed($0, true) })
        let nodes = meetings.tree().allMeetings
        let said = "We still need rooms at the venue for the offsite hall."

        let card = try #require(try await finder.find(said, among: nodes, excluding: [], at: 300))
        #expect(card.path == offsite && card.title == "Offsite planning" && card.at == 300 && card.closeness >= relatedMeetingsFloor)
        #expect(card.passage?.file == .summary && card.passage?.heading == "Venue")
        // The words said that the passage has: the meeting opens with them marked.
        #expect(card.words == ["rooms", "venue", "offsite"])
        #expect(model.texts == [meaningQuery(said)])

        // Left out (the brief's sources, the meeting a call carries on, those already offered): the
        // next best by words, which is close enough too.
        #expect(try await finder.find(said, among: nodes, excluding: [offsite], at: 300)?.path == visit)

        // "Pebble" is only in the budget review, so the words match it best (the stand-in model takes
        // "offsites" for the venue; no meeting has the word); but it isn't close in meaning: no card,
        // though the offsite is close.
        #expect(try await finder.find("Pebble offsites", among: nodes, excluding: [], at: 300) == nil)

        // Nothing any meeting has: the model isn't asked.
        model.forget()
        #expect(try await finder.find("Yes, okay. Thanks.", among: nodes, excluding: [], at: 300) == nil)
        #expect(try await finder.find("", among: nodes, excluding: [], at: 300) == nil)
        #expect(model.texts.isEmpty)
    }

    /// With Collect to-dos off, words found only in a meeting's to-dos don't choose it, as Ask and
    /// search leave to-dos out. Turned on or off during a call, the next look goes by the switch as it is.
    @Test func todosTurnedOff() async throws {
        let (folder, meetings, index, file) = try await library()
        defer { folder.remove(); try? FileManager.default.removeItem(at: file) }
        try folder.write(visit, .todo, "- [ ] Marquee: ask the marquee people for a marquee quote — Jane Doe\n- [ ] Marquee deposit\n")
        let nodes = meetings.tree().allMeetings, said = "The marquee for the offsite."
        let counted = RelatedWordCounts()
        func found(todos: Bool) async throws -> RelatedCard? {
            try await RelatedFinder(meetings: meetings, index: index, counted: counted, todos: todos, embed: { try await MeaningTests.Model().embed($0, true) })
                .find(said, among: nodes, excluding: [], at: 300)
        }
        #expect(try await found(todos: true)?.path == visit)
        #expect(try await found(todos: false)?.path == offsite)
        #expect(try await found(todos: true)?.path == visit)
        let listed = nodes.map { (path: $0.path, label: "") }
        // A word that isn't ASCII letters alone is counted by Meetings.matches, which leaves them out too.
        try folder.write(visit, .todo, "- [ ] Order the crêpes and 会議室\n")
        #expect(counted.counts(of: ["crepes", "会議室"], in: meetings, listed)[visit]?.counts == [1, 1])
        #expect(counted.counts(of: ["crepes", "会議室"], in: meetings, listed, todos: false)[visit]?.counts == [0, 0])
    }

    /// A meeting the index hasn't read yet (it waits while a call is recorded) can't be close enough:
    /// matching the words best, it gets no card until it has been read.
    @Test func notYetRead() async throws {
        let (folder, meetings, index, file) = try await library()
        defer { folder.remove(); try? FileManager.default.removeItem(at: file) }
        try folder.write("Team/2026-11-20 1000 Hire", .summary, "## Venue\n- The hall rooms for the offsite.\n", meta: #"{"title":"Hall hire"}"#)
        let finder = RelatedFinder(meetings: meetings, index: index, counted: RelatedWordCounts(), todos: true, embed: { try await MeaningTests.Model().embed($0, true) })
        let said = "The hall rooms for the offsite."
        #expect(try await finder.find(said, among: meetings.tree().allMeetings, excluding: [offsite, visit], at: 300) == nil)
        try await index.update(meetings, meetings: meetings.tree().allMeetings, embed: MeaningTests.Model().embed)
        #expect(try await finder.find(said, among: meetings.tree().allMeetings, excluding: [offsite, visit], at: 300)?.path == "Team/2026-11-20 1000 Hire")
    }

    /// The words said that a card's meeting opens with marked in Find: those its section has, or
    /// those the transcript turn it opens at has, as Find steps through the lines with them all.
    @Test func whatOpensMarked() {
        let said = ["rooms", "venue", "hall"]
        let turns = RelatedPassage(file: .transcript, heading: nil, stamp: "03:10", text: "Jane Doe: The venue hall is booked.\nJohn Doe: Rooms are fine.")
        #expect(relatedMarks(turns, of: said) == ["venue", "hall"])
        let other = RelatedPassage(file: .transcript, heading: nil, stamp: "03:40", text: "John Doe: Good.\nJane Doe: Rooms for everyone.")
        #expect(relatedMarks(other, of: said).isEmpty)
        let section = RelatedPassage(file: .summary, heading: "Venue", stamp: nil, text: "Rooms for everyone.\nBooked for June.")
        #expect(relatedMarks(section, of: said) == ["rooms", "venue"])
        #expect(relatedMarks(nil, of: said) == said)
    }

    /// The passage a card shows: a summary's section with its heading, or transcript turns with
    /// the time the first starts at.
    @Test func passages() throws {
        let folder = TestMeetings()
        defer { folder.remove() }
        try folder.write("Team/Sync", .summary, "## Budget\n- The **budget** is set. [00:12]\n- Money is tight.\n")
        try folder.write("Team/Sync", .transcript, "**[03:10] Jane Doe:** The venue is booked.\n\n**[03:40] John Doe:** Good.\n")
        let meetings = Meetings(root: folder.root)
        let summary = try #require(relatedPassage(meetings, path: "Team/Sync", at: MeaningPlace(file: .summary, index: 0)))
        #expect(summary.file == .summary && summary.heading == "Budget" && summary.stamp == nil)
        #expect(summary.text == "The budget is set.\nMoney is tight.")
        let turns = try #require(relatedPassage(meetings, path: "Team/Sync", at: MeaningPlace(file: .transcript, index: 0)))
        #expect(turns.file == .transcript && turns.heading == nil && turns.stamp == "03:10")
        #expect(turns.text == "Jane Doe: The venue is booked.\nJohn Doe: Good.")
        #expect(relatedPassage(meetings, path: "Team/Sync", at: MeaningPlace(file: .transcript, index: 4)) == nil)
        // Short sections are read together, as one piece: the card shows the one with most of the words said.
        try folder.write("Team/Launch", .summary, "## Launch date\n- The launch moves to Tuesday.\n\n## Pricing\n- Pro goes up for new customers.\n")
        let packed = MeaningPlace(file: .summary, index: 0)
        #expect(relatedPassage(meetings, path: "Team/Launch", at: packed)?.heading == "Launch date")
        let pricing = try #require(relatedPassage(meetings, path: "Team/Launch", at: packed, words: ["pricing", "customers", "launch"]))
        #expect(pricing.heading == "Pricing" && pricing.text == "Pro goes up for new customers.")
        // A heading that comes twice, as a call carried on can give: the card shows the section it
        // matched, not the first one of that name.
        let first = Array(repeating: "- The venue is booked for the spring offsite in the main hall.", count: 30).joined(separator: "\n")
        try folder.write("Team/Twice", .summary, "## Decisions\n\(first)\n\n## Carried on at 15:10\n\n## Decisions\n- Pro goes up for new customers in March.\n")
        let files = try meetings.read("Team/Twice")
        let chunks = meaningChunks(summary: files.summary, transcript: files.transcript).filter { $0.file == .summary }
        let second = try #require(chunks.firstIndex { $0.text.contains("March") })
        #expect(second > 0)
        let later = try #require(relatedPassage(meetings, path: "Team/Twice", at: MeaningPlace(file: .summary, index: second), words: ["pro", "customers", "march"]))
        #expect(later.heading == "Decisions" && later.text == "Pro goes up for new customers in March.")
    }

    /// A stand-in for search by meaning's server, its model answering with `answer`.
    func standInServer(_ data: URL, answer: @escaping @Sendable ([String]) -> StandIn.Response) async throws -> (ModelServer, StandIn) {
        let program = data.appendingPathComponent("llama-server")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: program)
        try runCapturing("/usr/bin/codesign", ["--force", "--sign", "-", program.path])
        let standIn = try await StandIn { answer($0.json["input"] as? [String] ?? []) }
        let chat = LocalChat(baseUrl: standIn.address + "/v1", model: "stand-in")
        return (ModelServer(data: data, standIn: { _, _ in (program, ["120"], chat) }, name: "embedding-server"), standIn)
    }

    func dataFolder() throws -> URL {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake related \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        return data
    }

    /// Looks are made every tick until the call's cards end. Search by meaning's server is held for
    /// the call from the first look that needs it: kept while it's held, though nothing is asked of
    /// it for a while, and let go of at the end. During a call, the half-minute check keeps a server
    /// the cards may use until it has had nothing to do for ten minutes; without cards, it stops it.
    @Test func theServerIsHeldForTheCall() async throws {
        let data = try dataFolder()
        defer { try? FileManager.default.removeItem(at: data) }
        let (server, standIn) = try await standInServer(data) { texts in
            let items = texts.indices.map { ["index": $0, "embedding": MeaningTests.themed(texts[$0])] as [String: Any] }
            return StandIn.Response(body: try! JSONSerialization.data(withJSONObject: ["data": items]))
        }
        _ = standIn
        let lookout = RelatedLookout(server: server, model: standInModel, every: .milliseconds(20))

        let looks = Locked(0)
        await lookout.start { looks.value += 1 }
        let giveUp = Date().addingTimeInterval(60)
        while looks.value < 3, Date() < giveUp { try await Task.sleep(for: .milliseconds(10)) }
        #expect(looks.value >= 3)

        #expect(try await lookout.embed(["the venue"]) == [MeaningTests.themed("the venue")])
        // Held: what stops a server with nothing to do leaves it be.
        await server.stopIfIdle(for: 0)
        #expect(await server.isRunning)

        await lookout.end()
        let after = looks.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(looks.value == after)
        // Cards on: kept, as it was used a moment ago. Off: stopped, as it always was during a call.
        await serverDuringCall(server, cards: true)
        #expect(await server.isRunning)
        await serverDuringCall(server, cards: false)
        #expect(await !server.isRunning)
        // Once the cards have ended, nothing takes the server again.
        await #expect(throws: CancellationError.self) { try await lookout.embed(["the venue"]) }
        #expect(await !server.isRunning)
    }

    /// A server that fails is let go of and asked again at the next look, three times; then the
    /// call goes on without cards rather than asking every ten seconds.
    @Test func aServerThatFailsIsGivenUpOn() async throws {
        let data = try dataFolder()
        defer { try? FileManager.default.removeItem(at: data) }
        let asked = Locked(0)
        let (server, standIn) = try await standInServer(data) { _ in
            asked.value += 1
            return StandIn.Response(status: 500, body: Data("no".utf8))
        }
        _ = standIn
        let lookout = RelatedLookout(server: server, model: standInModel)
        for _ in 0..<4 { _ = try? await lookout.embed(["the venue"]) }
        #expect(asked.value == 3)
        await server.stopIfIdle(for: 0)
        #expect(await !server.isRunning)
    }
}
