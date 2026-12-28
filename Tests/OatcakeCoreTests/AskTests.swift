import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct AskTests {
    /// When the questions are asked, and where: a link to a meeting writes its date for the region.
    let november = gregorian.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12))!
    let american = Locale(identifier: "en_US")
    let british = Locale(identifier: "en_GB")

    /// Ask: the open meeting whole, then (only when the model says the question reaches beyond it)
    /// what a search of the others finds. The model's tags become links to the meetings and times.
    @Test func ask() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let sync = "Team/2026-11-09 1000 Weekly sync", earlier = "Team/2026-11-02 1000 Weekly sync", review = "Design/2026-11-06 1400 Design review"
        try meetings.write(sync, .transcript, "**[00:00] John Doe:** Morning.\n\n**[12:34] Jane Doe:** I will book the café for the offsite.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"\#(localISO("2026-11-09 10:00"))","participants":["John Doe","Jane Doe"]}"#)
        try meetings.write(sync, .todo, "- [x] Book the café — Jane Doe\n")
        var config = Config.defaults()
        config.outputDir = meetings.root.path

        // On its own: one request, and a bare time can only be in this meeting.
        let alone = try await StandIn.model { _ in "Jane Doe said she would book it [M1 12:34], which is done [M1]. See also [00:00]. A link: [x](https://example.com)." }
        config.llm = alone.config.llm
        let first = try await OatcakeCore.ask(config, meeting: sync, question: "Who is booking the café?", now: november, locale: american)
        let here = "Team/2026-11-09%201000%20Weekly%20sync"
        #expect(first == "Jane Doe said they would book it [12:34](\(here)#12:34), which is done [Weekly sync · Nov 9](\(here)). See also [00:00](\(here)#00:00). A link: [x](https://example.com).")
        #expect(alone.requests.count == 1 && alone.requests[0].leavesSampling)
        let only = alone.requests[0].messages
        #expect(only.system.contains("[M1 12:34]") && only.user.hasPrefix("[M1] Weekly sync · Mon, Nov 9, 2026 (the meeting "))
        #expect(only.user.contains("To-dos ([x] = done):\n- [x] Book the café — Jane Doe") && only.user.contains("**[12:34] Jane Doe:** I will book the café"))
        #expect(only.user.hasSuffix("Question: Who is booking the café?"))

        // With other meetings: the model is asked first whether the question reaches them.
        try meetings.write(earlier, .summary, "## Offsite\n- The offsite is in March.\n", meta: #"{"title":"Weekly sync","startedAt":"\#(localISO("2026-11-02 10:00"))"}"#)
        try meetings.write(earlier, .transcript, "**[03:10] Jane Doe:** The offsite budget is five thousand.\n\n**[04:00] John Doe:** Fine.\n")
        try meetings.write(review, .summary, "## Colours\n- New tokens agreed.\n", meta: #"{"title":"Design review","startedAt":"\#(localISO("2026-11-06 14:00"))"}"#)
        let stays = try await StandIn.model { $0.json["response_format"] != nil ? #"{"beyond":false,"search":[]}"# : "Jane Doe [M1 12:34]." }
        config.llm = stays.config.llm
        config.llm.reasoning.ask = false
        _ = try await OatcakeCore.ask(config, meeting: sync, question: "Who is booking the café?")
        #expect(stays.requests.count == 2 && !stays.requests[1].messages.user.contains("[M2]"))
        #expect(stays.requests.allSatisfy { $0.leavesSampling })

        let reaches = try await StandIn.model {
            $0.json["response_format"] != nil ? #"{"beyond":true,"search":["offsite budget","zebra"]}"#
                : "The budget is five thousand [M2 03:10], and Jane Doe is booking the café [M1, 12:34]. Nothing on colours [M3]. Not [M7]."
        }
        config.llm = reaches.config.llm
        let history = [AskExchange(question: "Who is booking the café?", answer: "Jane Doe [12:34](\(here)#12:34).")]
        let second = try await OatcakeCore.ask(config, meeting: sync, question: "What was the budget for the offsite?", history: history, now: november, locale: american)
        let before = "Team/2026-11-02%201000%20Weekly%20sync"
        #expect(second == "The budget is five thousand [Weekly sync · Nov 2 · 03:10](\(before)#03:10), and Jane Doe is booking the café [12:34](\(here)#12:34). Nothing on colours [M3]. Not [M7].")
        let route = reaches.requests[0].messages.user, answer = reaches.requests[1].messages.user
        // Both begin with the open meeting, word for word: read once, kept for the answer and the next question.
        let open = try #require(route.range(of: "I will book the café for the offsite.")).upperBound
        #expect(answer.hasPrefix(route[..<open]) && route.hasSuffix("when \"beyond\" is false."))
        // The earlier meeting in the series was found by the search; the design review, which has neither phrase, wasn't.
        #expect(answer.contains("[M2] Weekly sync · Mon, Nov 2, 2026\n") && answer.contains("- The offsite is in March."))
        #expect(answer.contains("**[03:10] Jane Doe:** The offsite budget is five thousand.") && !answer.contains("**[04:00]") && !answer.contains("Design review"))
        #expect(answer.contains("Earlier in this conversation:\nQuestion: Who is booking the café?\nAnswer: Jane Doe 12:34."))
        #expect(answer.hasSuffix("Question: What was the budget for the offsite?"))
    }

    /// The open meeting's notes are given to the model once, as notes: its summary comes without its
    /// "Your notes" section. A meeting the search finds is given without its notes, as before.
    @Test func yourNotesAreGivenOnce() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let sync = "Team/2026-11-09 1000 Weekly sync", earlier = "Team/2026-11-02 1000 Weekly sync"
        try meetings.write(sync, .transcript, "**[12:34] Jane Doe:** I will book the café for the offsite.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"\#(localISO("2026-11-09 10:00"))","participants":["John Doe","Jane Doe"]}"#)
        try meetings.write(sync, .summary, "## Offsite\n- Jane Doe books the café. [12:34]\n\n## Your notes\n\n- Ask about the giraffe\n")
        try meetings.write(sync, .notes, "- Ask about the giraffe\n")
        try meetings.write(earlier, .summary, "## Offsite\n- The offsite is in March. [03:10]\n\n## Your notes\n\n- Zebra budget?\n",
                           meta: #"{"title":"Weekly sync","startedAt":"\#(localISO("2026-11-02 10:00"))"}"#)
        try meetings.write(earlier, .notes, "- Zebra budget?\n")
        try meetings.write(earlier, .transcript, "**[03:10] Jane Doe:** The offsite is in March.\n")
        let server = try await StandIn.model { $0.json["response_format"] != nil ? #"{"beyond":true,"search":["offsite"]}"# : "In March [M2 03:10]." }
        var config = server.config
        config.outputDir = meetings.root.path
        _ = try await OatcakeCore.ask(config, meeting: sync, question: "When is the offsite?")
        let given = try #require(server.requests.last).messages.user
        #expect(given.contains("Summary:\n## Offsite\n- Jane Doe books the café. [12:34]\n\nJohn Doe's own notes:\n- Ask about the giraffe\n\n"))
        #expect(given.components(separatedBy: "Ask about the giraffe").count == 2)
        // Another meeting's notes weren't given before summaries carried them, and still aren't.
        #expect(given.contains("[M2] Weekly sync") && given.contains("- The offsite is in March. [03:10]") && !given.contains("Zebra") && !given.contains("Your notes"))
    }

    @Test func askFromHome() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        var config = Config.defaults()
        config.outputDir = meetings.root.path
        let empty = try await OatcakeCore.ask(config, meeting: nil, question: "What did we decide?")
        #expect(empty == "There are no saved meetings to search yet.")

        let planning = "Team/2026-11-09 1000 Offsite planning"
        let unrelated = "Team/2026-11-10 1000 Design review"
        try meetings.write(planning, .transcript, "**[12:34] Jane Doe:** The café booking is confirmed.\n",
                           meta: #"{"title":"Offsite planning","startedAt":"\#(localISO("2026-11-09 10:00"))"}"#)
        try meetings.write(unrelated, .summary, "New colours agreed.")
        let server = try await StandIn.model {
            $0.json["response_format"] != nil ? #"{"beyond":true,"search":["offsite"]}"#
                : "The café booking is confirmed [M1 12:34]."
        }
        config.llm = server.config.llm
        let history = [AskExchange(question: "What about the offsite?", answer: "We discussed booking a café.")]
        let answer = try await OatcakeCore.ask(config, meeting: nil, question: "Was it confirmed?", history: history, now: november, locale: american)
        #expect(answer == "The café booking is confirmed [Offsite planning · Nov 9 · 12:34](Team/2026-11-09%201000%20Offsite%20planning#12:34).")
        let requests = server.requests
        try #require(requests.count == 2)
        #expect(requests[0].messages.user.contains("No meeting is open."))
        #expect(requests[0].messages.user.contains("Question: What about the offsite?"))
        #expect(requests[1].messages.user.hasPrefix("[M1] Offsite planning"))
        #expect(requests[1].messages.user.contains("The café booking is confirmed."))
        #expect(!requests[1].messages.user.contains("Design review"))

        let noMatch = try await StandIn.model { _ in #"{"beyond":true,"search":["zebra"]}"# }
        config.llm = noMatch.config.llm
        let missing = try await OatcakeCore.ask(config, meeting: nil, question: "What about the zebra?")
        #expect(missing.contains("I couldn’t find a saved meeting"))
        #expect(noMatch.requests.count == 1)
    }

    /// What Ask looks through besides the open meeting: every meeting, one folder's (and those of the
    /// folders inside it) or one person's. A scope with nothing in it is said, from Home, without
    /// asking the model.
    @Test func askScope() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let kickoff = "Clients/2026-11-09 1000 Kickoff", pricing = "Clients/Acme/2026-11-10 1000 Pricing"
        let archived = "Clients archive/2026-11-01 1000 Old pricing", sync = "Team/2026-11-11 1000 Weekly sync"
        try meetings.write(kickoff, .summary, "- Pricing comes later.\n",
                           meta: #"{"title":"Kickoff","startedAt":"\#(localISO("2026-11-09 10:00"))","participants":["John Doe","Jane Smith"]}"#)
        try meetings.write(pricing, .transcript, "**[02:00] Jane Smith:** The pricing is nine thousand.\n",
                           meta: #"{"title":"Pricing","startedAt":"\#(localISO("2026-11-10 10:00"))","participants":["John Doe"," jane smith ","Joe Bloggs"]}"#)
        try meetings.write(archived, .summary, "- The old pricing was five thousand.\n", meta: #"{"title":"Old pricing","participants":["John Doe","Richard Roe"]}"#)
        try meetings.write(sync, .transcript, "**[01:00] Richard Roe:** Pricing is on the agenda.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"\#(localISO("2026-11-11 10:00"))","participants":["John Doe","Richard Roe"]}"#)
        let lib = Meetings(root: meetings.root)
        let all = lib.tree().allMeetings
        func paths(_ scope: AskScope) -> Set<String> { Set(scope.narrowed(all).map(\.path)) }
        #expect(paths(.everything).count == 4 && paths(.folder("")).count == 4)
        // A folder takes in the folders inside it, and not one whose name only starts the same.
        #expect(paths(.folder("Clients")) == [kickoff, pricing] && paths(.folder("Clients/Acme")) == [pricing] && paths(.folder("Nowhere")).isEmpty)
        // A person, whatever the capitals and the space around the name, here or in meeting.json; not part of a name.
        #expect(paths(.person(" JANE SMITH ")) == [kickoff, pricing] && paths(.person("Jane")).isEmpty && paths(.person(" ")).isEmpty)
        #expect(AskScope.everything.label == "All meetings" && AskScope.folder("Clients/Acme").label == "Folder: Acme")
        #expect(AskScope.person(" Jane Smith ").label == "Person: Jane Smith")

        // From Home, only the folder's meetings are searched, though every meeting has the word.
        let server = try await StandIn.model { $0.json["response_format"] != nil ? #"{"beyond":true,"search":["pricing"]}"# : "Nine thousand [M1 02:00]." }
        var config = server.config
        config.outputDir = meetings.root.path
        let question = "What is the pricing?"
        let inFolder = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, scope: .folder("Clients"), now: november, locale: american)
        #expect(inFolder == "Nine thousand [Pricing · Nov 10 · 02:00](Clients/Acme/2026-11-10%201000%20Pricing#02:00).")
        var read = try #require(server.requests.last).messages.user
        #expect(read.hasPrefix("[M1] Pricing") && read.contains("[M2] Kickoff") && !read.contains("Old pricing") && !read.contains("Weekly sync"))
        // And only the person's: the one with the word in its title as well first.
        _ = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, scope: .person("richard roe"))
        read = try #require(server.requests.last).messages.user
        #expect(read.hasPrefix("[M1] Old pricing") && read.contains("[M2] Weekly sync") && !read.contains("Kickoff") && !read.contains("nine thousand"))

        // The open meeting is read first whatever is chosen: the rest come from the scope.
        _ = try await OatcakeCore.ask(config, meeting: sync, question: question, meetings: lib, scope: .folder("Clients/Acme"))
        read = try #require(server.requests.last).messages.user
        #expect(read.hasPrefix("[M1] Weekly sync") && read.contains("Pricing is on the agenda.") && read.contains("[M2] Pricing"))
        #expect(!read.contains("Kickoff") && !read.contains("Old pricing"))
        // With nothing else in the scope, it's answered from the open meeting alone, in one request.
        var asked = server.requests.count
        _ = try await OatcakeCore.ask(config, meeting: sync, question: question, meetings: lib, scope: .person("Jane Doe"))
        read = try #require(server.requests.last).messages.user
        #expect(server.requests.count == asked + 1 && read.hasPrefix("[M1] Weekly sync") && !read.contains("[M2]"))

        // From Home there's nothing to read then, and the model isn't asked.
        asked = server.requests.count
        let noFolder = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, scope: .folder("Nowhere"))
        #expect(noFolder == "There are no saved meetings in the “Nowhere” folder. Choose All meetings to look through everything.")
        let noPerson = try await OatcakeCore.ask(config, meeting: nil, question: question, meetings: lib, scope: .person("Jane Doe"))
        #expect(noPerson == "There are no saved meetings that Jane Doe took part in. Choose All meetings to look through everything.")
        #expect(server.requests.count == asked)
        // Meetings in the scope, and none with the words: it says where it looked.
        let noMatch = try await StandIn.model { _ in #"{"beyond":true,"search":["zebra"]}"# }
        config.llm = noMatch.config.llm
        let missing = try await OatcakeCore.ask(config, meeting: nil, question: "What about the zebra?", meetings: lib, scope: .folder("Clients"))
        #expect(missing.hasPrefix("I couldn’t find a meeting in the “Clients” folder that matches.") && noMatch.requests.count == 1)
    }

    /// This meeting: only the open meeting is read, in one request, though other meetings have what's
    /// asked about and the model would reach for them. It's what a conversation starts on beside a
    /// meeting, and it widens to All meetings once none is open.
    @Test func thisMeetingScope() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let sync = "Team/2026-11-09 1000 Weekly sync", earlier = "Team/2026-11-02 1000 Weekly sync"
        try meetings.write(sync, .transcript, "**[12:34] Jane Doe:** I will book the café for the offsite.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"\#(localISO("2026-11-09 10:00"))","participants":["John Doe","Jane Doe"]}"#)
        try meetings.write(earlier, .transcript, "**[03:10] Jane Doe:** The offsite budget is five thousand.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"\#(localISO("2026-11-02 10:00"))","participants":["John Doe","Jane Doe"]}"#)
        let lib = Meetings(root: meetings.root)
        #expect(AskScope.thisMeeting.narrowed(lib.tree().allMeetings).isEmpty && AskScope.thisMeeting.label == "This meeting")

        let server = try await StandIn.model {
            $0.json["response_format"] != nil ? #"{"beyond":true,"search":["offsite budget"]}"# : "Jane Doe is booking it [M1 12:34]."
        }
        var config = server.config
        config.outputDir = meetings.root.path
        let answer = try await OatcakeCore.ask(config, meeting: sync, question: "What was the offsite budget?", meetings: lib, scope: .thisMeeting)
        #expect(answer == "Jane Doe is booking it [12:34](Team/2026-11-09%201000%20Weekly%20sync#12:34).")
        let read = try #require(server.requests.last).messages.user
        #expect(server.requests.count == 1 && read.hasPrefix("[M1] Weekly sync") && read.contains("I will book the café"))
        #expect(!read.contains("[M2]") && !read.contains("five thousand"))

        // From Home there's nothing it could read, and the model isn't asked.
        let fromHome = try await OatcakeCore.ask(config, meeting: nil, question: "What was the offsite budget?", meetings: lib, scope: .thisMeeting)
        #expect(fromHome.hasPrefix("There’s no meeting open to ask about.") && server.requests.count == 1)

        // Where a conversation starts, and what each choice becomes away from a meeting.
        #expect(AskScope.starting(meetingOpen: true) == .thisMeeting && AskScope.starting(meetingOpen: false) == .everything)
        // On a folder's page, that folder; All meetings has no page.
        #expect(AskScope.starting(meetingOpen: false, folder: "Clients/Acme") == .folder("Clients/Acme"))
        #expect(AskScope.starting(meetingOpen: false, folder: "") == .everything)
        #expect(AskScope.thisMeeting.withoutOpenMeeting == .everything && AskScope.everything.withoutOpenMeeting == .everything)
        #expect(AskScope.folder("Team").withoutOpenMeeting == .folder("Team") && AskScope.person("Jane Doe").withoutOpenMeeting == .person("Jane Doe"))
    }

    /// The people Ask's pop-up offers: those in the most meetings first, then A–Z, without you. A
    /// name twice in a meeting counts once, whatever its capitals. For one meeting, its participants.
    /// A label that isn't one person ("Voice 2", "Several people") is someone different in each
    /// meeting, so it isn't offered, and takes no one's place.
    @Test func peopleToAskAbout() {
        func meeting(_ number: Int, _ people: [String]?) -> TreeNode {
            TreeNode(name: "Call \(number)", path: "Team/Call \(number)", kind: .meeting, participants: people ?? [])
        }
        let meetings = [meeting(1, ["John Doe", "Jane Doe", "Joe Bloggs", "Voice 2"]), meeting(2, ["John Doe", " jane doe ", "JANE DOE", "Richard Roe", "Voice 2"]),
                        meeting(3, ["Jane Doe", "Jane Smith", " ", "Voice 2", "Several people", "Unknown"]), meeting(4, nil)]
        #expect(askPeople(meetings, besides: " john doe") == ["Jane Doe", "Jane Smith", "Joe Bloggs", "Richard Roe"])
        #expect(askPeople(meetings, besides: "John Doe", limit: 2) == ["Jane Doe", "Jane Smith"])
        #expect(askPeople([meetings[0]], besides: "John Doe") == ["Jane Doe", "Joe Bloggs"] && askPeople([], besides: "John Doe").isEmpty)
        #expect(peopleByMeetings([meetings[2]], besides: "John Doe") == [PersonCount(name: "Jane Doe", meetings: 1), PersonCount(name: "Jane Smith", meetings: 1)])
    }

    /// To-dos turned off: Ask isn't given them, in the open meeting or in the others it looks through.
    @Test func askWithoutTodos() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let sync = "Team/2026-11-09 1000 Weekly sync", review = "Design/2026-11-06 1400 Design review"
        try meetings.write(sync, .transcript, "**[12:34] Jane Doe:** I will book the café.\n", meta: #"{"title":"Weekly sync"}"#)
        try meetings.write(sync, .todo, "- [x] Book the café — Jane Doe\n")
        var config = Config.defaults()
        config.outputDir = meetings.root.path
        config.todosEnabled = false
        let server = try await StandIn.model { _ in "Jane Doe [M1 12:34]." }
        config.llm = server.config.llm
        _ = try await OatcakeCore.ask(config, meeting: sync, question: "Who is booking the café?")
        #expect(server.requests.count == 1)
        #expect(!server.requests[0].messages.user.contains("To-dos") && !server.requests[0].messages.user.contains("Book the café"))

        // Another meeting whose only mention of the deck is a to-do isn't found, and isn't given its to-dos.
        try meetings.write(review, .summary, "## Colours\n- New tokens agreed.\n", meta: #"{"title":"Design review"}"#)
        try meetings.write(review, .todo, "- [ ] Send the deck — Jane\n")
        let lib = Meetings(root: meetings.root)
        let others = lib.tree().allMeetings.filter { $0.path != sync }
        #expect(otherMeetings(lib, others: others, besides: sync, phrases: ["deck"], tokens: 2_000).map(\.path) == [review])
        #expect(otherMeetings(lib, others: others, besides: sync, phrases: ["deck"], tokens: 2_000, todos: false).isEmpty)
        let found = otherMeetings(lib, others: others, besides: sync, phrases: ["tokens"], tokens: 2_000, todos: false)
        #expect(found.map(\.path) == [review] && !found[0].text.contains("To-dos"))
    }

    /// What a search finds is ranked by how well it matches, not by how many phrases match: a word few
    /// meetings have counts for more than one most of them have, and a meeting that says it more
    /// often comes first. Ties still go to the newest.
    @Test func otherMeetingsRanking() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        // Six newer meetings match "budget review"; only the oldest has the venue, once.
        for day in 2...7 {
            try meetings.write("Team/2026-11-0\(day) 1000 Sync", .summary, "- The budget review is next week.\n", meta: #"{"title":"Sync"}"#)
        }
        let venue = "Events/2026-11-01 1000 Offsite"
        try meetings.write(venue, .summary, "- The offsite is at the Zeppelin Hall.\n", meta: #"{"title":"Offsite"}"#)
        let lib = Meetings(root: meetings.root)
        let all = lib.tree().allMeetings
        // Each phrase matched counted the same before, so the newest five were read and the venue wasn't.
        let found = otherMeetings(lib, others: all, besides: nil, phrases: ["budget review", "Zeppelin"], tokens: 2_000).map(\.path)
        #expect(found.count == 5 && found.first == venue)
        // Matching equally, the newest first.
        #expect(otherMeetings(lib, others: all, besides: nil, phrases: ["budget review"], tokens: 2_000).map(\.path)
            == (3...7).reversed().map { "Team/2026-11-0\($0) 1000 Sync" })

        // Said three times beats said once, in meetings the same length.
        let once = "Design/2026-11-08 1000 Review", thrice = "Design/2026-10-30 1000 Review"
        try meetings.write(once, .summary, "- Zeppelin, then the brochure, then the tickets.\n", meta: #"{"title":"Review"}"#)
        try meetings.write(thrice, .summary, "- Zeppelin, then Zeppelin, then the Zeppelin.\n", meta: #"{"title":"Review"}"#)
        let design = lib.tree().allMeetings.filter { $0.path.hasPrefix("Design/") }
        #expect(otherMeetings(lib, others: design, besides: nil, phrases: ["zeppelin"], tokens: 2_000).map(\.path) == [thrice, once])
    }

    /// With a meeting open, its folder's meetings count for more, and come after every match when
    /// they match nothing, as a series' meetings did before.
    @Test func otherMeetingsFavourTheFolder() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let open = "Team/2026-11-09 1000 Weekly sync", series = "Team/2026-11-02 1000 Weekly sync"
        let elsewhere = "Design/2026-11-08 1000 Review", planning = "Team/2026-11-01 1000 Planning"
        try meetings.write(open, .summary, "- Nothing yet.\n", meta: #"{"title":"Weekly sync"}"#)
        try meetings.write(series, .summary, "- The budget is set.\n", meta: #"{"title":"Weekly sync"}"#)
        try meetings.write(elsewhere, .summary, "- The budget is set.\n", meta: #"{"title":"Review"}"#)
        try meetings.write(planning, .summary, "- Hiring comes first.\n", meta: #"{"title":"Planning"}"#)
        let lib = Meetings(root: meetings.root)
        let others = lib.tree().allMeetings.filter { $0.path != open }
        #expect(otherMeetings(lib, others: others, besides: open, phrases: ["budget"], tokens: 2_000).map(\.path) == [series, elsewhere, planning])
        // A meeting found only inside a word ("plain" in "explain") scores nothing, and still comes
        // before a newer one in the folder that wasn't found at all.
        let explained = "Design/2026-10-20 1000 Walkthrough"
        try meetings.write(explained, .summary, "- We explain the colours.\n", meta: #"{"title":"Walkthrough"}"#)
        let withExplained = Meetings(root: meetings.root).tree().allMeetings.filter { $0.path != open }
        #expect(otherMeetings(lib, others: withExplained, besides: open, phrases: ["plain"], tokens: 2_000).map(\.path).prefix(2) == [explained, series])
        // From Home no folder is favoured, and a meeting that matches nothing isn't read.
        #expect(otherMeetings(lib, others: others, besides: nil, phrases: ["budget"], tokens: 2_000).map(\.path) == [elsewhere, series])
    }

    /**
     * Ask looks for every phrase and counts their words in one pass over the meetings, where it used
     * to search for each phrase and then read every meeting again to count (beforeOnePass, below).
     * For the same question it gives the model the same meetings, in the same order, with the same
     * text: here over many made-up questions on a made-up library, from Home and beside a meeting,
     * with to-dos on and off.
     */
    @Test func otherMeetingsAsBeforeOnePass() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        var seed: UInt64 = 322
        func next(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % n
        }
        // Some words come up in most meetings and some in a few, as in a real library.
        let common = ["the", "budget", "launch", "plan", "we", "agreed", "deck", "pricing", "review", "team"]
        let rare = ["zeppelin", "café", "Lumière", "warehouse", "lease", "Zoë", "naïve", "explain", "planning", "offsite", "rota", "invoice"]
        let names = ["John Doe", "Jane Doe", "Jane Smith", "John Smith", "Joe Bloggs", "Richard Roe"]
        let word = { next(4) == 0 ? rare[next(rare.count)] : common[next(common.count)] }
        let sentence = { (n: Int) in (0..<n).map { _ in word() }.joined(separator: " ") + "." }
        let folders = ["Team", "Team/Leads", "Clients/Acme", "Clients/Globex", "Design", "Hiring", ""]
        let titles = ["Weekly sync", "Budget review", "Launch plan", "Pricing", "Offsite", "Kickoff"]
        for i in 0..<60 {
            let folder = folders[next(folders.count)], title = titles[next(titles.count)]
            let rel = (folder.isEmpty ? "" : folder + "/") + String(format: "2026-%02d-%02d 1000 %@", 1 + i / 28, 1 + i % 28, title)
            // Some on the same day, so ties are broken as before too.
            let day = String(format: "2026-%02d-%02dT10:00:00.000Z", 1 + i / 28, 1 + (i % 28) / 2 * 2)
            let people = (0..<2).map { _ in names[next(names.count)] }
            try meetings.write(rel, .transcript, (0..<12).map { t in "**[\(String(format: "%02d", t)):10] \(people[t % 2]):** \(sentence(6 + next(10)))" }.joined(separator: "\n\n") + "\n",
                               meta: #"{"title":"\#(title)","startedAt":"\#(day)","participants":["\#(people[0])","\#(people[1])"]}"#)
            if next(5) > 0 { try meetings.write(rel, .summary, "## \(word())\n" + (0..<4).map { _ in "- \(sentence(8))\n" }.joined()) }
            if next(2) == 0 { try meetings.write(rel, .todo, (0..<2).map { _ in "- [\(next(3) == 0 ? "x" : " ")] \(sentence(4)) — \(people[0])\n" }.joined()) }
            if next(3) == 0 { try meetings.write(rel, .notes, "- \(sentence(5))\n") }
        }
        let lib = Meetings(root: meetings.root)
        let all = lib.tree().allMeetings
        let phrase = { () -> String in
            switch next(12) {
            case 0: return "\"\(word()) \(word())\""
            case 1: return names[next(names.count)]
            case 2: return titles[next(titles.count)]
            case 3: return "with:jane"
            case 4: return "nothing here"
            default: return (0...next(2)).map { _ in word() }.joined(separator: " ")
            }
        }
        var answered = 0
        for _ in 0..<100 {
            let phrases = (0...next(4)).map { _ in phrase() }
            let open = next(3) == 0 ? nil : all[next(all.count)].path
            let others = all.filter { $0.path != open }
            let tokens = next(2) == 0 ? 2_000 : 6_000, todos = next(4) > 0
            // Each reads the whole made-up library: on a thread of its own, not one of the few Swift's tasks share.
            let (now, before) = await offTaskThreads {
                (otherMeetings(lib, others: others, besides: open, phrases: phrases, tokens: tokens, todos: todos),
                 beforeOnePass(lib, others: others, besides: open, phrases: phrases, tokens: tokens, todos: todos))
            }
            #expect(now.map { "\($0.path)\n\($0.text)" } == before.map { "\($0.path)\n\($0.text)" }, "\(phrases), open: \(open ?? "none")")
            if !now.isEmpty { answered += 1 }
        }
        // Most questions find something, so the meetings chosen and their order are what's compared.
        #expect(answered > 60)
    }

    @Test func wordStartsCounted() {
        #expect(wordStarts("plan", in: "explain the plan, then planning") == 2)
        // A dash or a curly quote before a word doesn't join onto it.
        #expect(wordStarts("plan", in: "—plan “plan”") == 2)
        // Without spaces between words, every time it's there.
        #expect(wordStarts("予算", in: "来年度の予算と予算案") == 2)
        #expect(wordStarts("", in: "plan") == 0 && wordStarts("plan", in: "") == 0 && wordStarts("planning", in: "plan") == 0)
        #expect(matchScores([:]).isEmpty)
        // A word every meeting has still counts for a little; one meeting without any word scores 0.
        let scores = matchScores(["a": ([1, 0], 100), "b": ([1, 2], 100), "c": ([0, 0], 100)])
        #expect(scores["c"] == 0 && scores["b"]! > scores["a"]! && scores["a"]! > 0)
    }

    /// Each other meeting's share of the room is counted in bytes, as the model's tokens are, so it
    /// holds in Chinese and Japanese, where a character is three bytes; and it's cut after a whole line.
    @Test func otherMeetingsInChineseAndJapanese() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let phrases = ["预算", "予算"]
        var lines: [String] = []
        for (i, line) in ["我们讨论了明年的预算和招聘计划。", "来年度の予算と採用計画について話し合いました。"].enumerated() {
            lines += (0..<200).map { "- \(line) 第\($0)項" }
            try meetings.write("Team/2026-11-0\(i + 1) 1000 Sync", .summary, lines.suffix(200).map { $0 + "\n" }.joined(), meta: #"{"title":"Sync"}"#)
        }
        let lib = Meetings(root: meetings.root)
        let tokens = 600
        let found = otherMeetings(lib, others: lib.tree().allMeetings, besides: nil, phrases: phrases, tokens: tokens)
        #expect(found.count == 2)
        let share = LocalModels.bytes(forTokens: tokens / found.count)
        let longest = lines.map(\.utf8.count).max()!
        for meeting in found {
            #expect(meeting.text.utf8.count <= share && meeting.text.utf8.count > share - longest - 1)
            #expect(meeting.text.contains("预算") || meeting.text.contains("予算"))
            #expect(lines.contains(meeting.text.components(separatedBy: "\n").last!))
        }
        // A whole character, however many bytes it takes: a family emoji is one.
        #expect("ab👨‍👩‍👧".prefix(utf8: 5) == "ab" && "ab👨‍👩‍👧".prefix(utf8: 100) == "ab👨‍👩‍👧" && "日本語".prefix(utf8: 7) == "日本")
    }

    // MARK: Earlier meetings as long as real ones

    /// Five made-up earlier meetings of a weekly series, newest first, by their days. Each is as long
    /// as a 35-minute call's: a summary of about 720 words (longSummary), four open to-dos and two
    /// done, and three lines about the warehouse lease among twenty that aren't.
    let leaseDays = [6, 5, 4, 3, 2]
    let weekdays = [2: "Mon", 3: "Tue", 4: "Wed", 5: "Thu", 6: "Fri"]
    let leasePoints = [4, 11, 17]

    func leaseMeeting(_ day: Int) -> String { "Team/2026-11-0\(day) 1000 Weekly sync" }

    func leaseTodos(_ day: Int) -> String {
        """
        - [x] Book the meeting room for the Nov \(day) review — John Doe — [02:10]
        - [ ] Send the signed warehouse lease for the Nov \(day) site to the landlord — Jane Smith — due Fri, Nov 13 — [05:20]
        - [ ] Ask the landlord about the deposit for the Nov \(day) site — John Doe — due Mon, Nov 16 — [11:05]
        - [x] Share the Nov \(day) budget figures with the team — Joe Bloggs — [14:40]
        - [ ] Check the loading bay hours for the Nov \(day) site — Richard Roe — due Wed, Nov 18 — [21:30]
        - [ ] Draft the move plan for the Nov \(day) site — Jane Smith — due Fri, Nov 20 — [28:15]
        """
    }

    func leaseLines(_ day: Int) -> [String] {
        leasePoints.map { "**[\(clock(Double($0) * 90))] Jane Smith:** The warehouse lease for the Nov \(day) site runs to March, and the landlord wants the deposit before we sign the renewal." }
    }

    func writeLeaseMeetings(_ meetings: TestMeetings, days: [Int]) throws {
        for day in days {
            let transcript = (0..<20).map { i in
                leasePoints.contains(i) ? leaseLines(day)[leasePoints.firstIndex(of: i)!]
                    : "**[\(clock(Double(i) * 90))] John Doe:** We went through item \(i) of the agenda from Nov \(day) and agreed to come back to it next time."
            }.joined(separator: "\n\n")
            try meetings.write(leaseMeeting(day), .transcript, transcript + "\n",
                               meta: #"{"title":"Weekly sync","startedAt":"\#(localISO("2026-11-0\(day) 10:00"))","participants":["John Doe","Jane Smith","Joe Bloggs","Richard Roe"]}"#)
            try meetings.write(leaseMeeting(day), .summary, longSummary("Nov \(day)"))
            try meetings.write(leaseMeeting(day), .todo, leaseTodos(day) + "\n")
        }
    }

    /// One of them as the model has always been given it, tagged [M`tag`], when there's room for all of it.
    func leaseMeetingText(_ tag: Int, _ day: Int) -> String {
        "[M\(tag)] Weekly sync · \(weekdays[day]!), Nov \(day), 2026\nParticipants: John Doe, Jane Smith, Joe Bloggs, Richard Roe\n\n"
            + "Summary:\n\(longSummary("Nov \(day)").trimmed)\n\nTo-dos ([x] = done):\n\(leaseTodos(day))\n\n"
            + "Transcript lines that match the search ([mm:ss] is the time into that call):\n\(leaseLines(day).joined(separator: "\n\n"))"
    }

    /// What a prompt has of the meeting tagged [M`tag`]: from its heading to the next meeting's, or to
    /// what follows the meetings.
    func givenMeeting(_ prompt: String, _ tag: Int) -> String? {
        guard let start = prompt.range(of: "[M\(tag)] ") else { return nil }
        let rest = prompt[start.lowerBound...]
        let end = rest.range(of: "\n\n[M\(tag + 1)] ")?.lowerBound ?? rest.range(of: "\n\nToday is ")?.lowerBound ?? rest.endIndex
        return String(rest[..<end])
    }

    /// Five earlier meetings as long as 35-minute calls, asked about from Home. A summary alone is
    /// about a meeting's share of the room (6,000 tokens between five), so the transcript lines that
    /// match and the to-dos are given room first and the summary has what's left, cut after a whole
    /// line. A large window has more room: there, each is given whole, as it always was.
    @Test func earlierMeetingsKeepTheirTodosAndLines() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try writeLeaseMeetings(meetings, days: leaseDays)
        for day in leaseDays { try #require((670...750).contains(wordCount(longSummary("Nov \(day)")))) }
        let server = try await StandIn.model { $0.json["response_format"] != nil ? #"{"beyond":true,"search":["warehouse lease"]}"# : "By March [M1 06:00]." }
        var config = server.config
        config.outputDir = meetings.root.path
        let question = "What's still open on the warehouse lease?"
        _ = try await OatcakeCore.ask(config, meeting: nil, question: question)
        let given = try #require(server.requests.last).messages.user
        for (index, day) in leaseDays.enumerated() {
            let meeting = try #require(givenMeeting(given, index + 1))
            #expect(meeting.hasPrefix("[M\(index + 1)] Weekly sync · \(weekdays[day]!), Nov \(day), 2026\n"))
            for todo in leaseTodos(day).components(separatedBy: "\n") { #expect(meeting.contains(todo)) }
            for line in leaseLines(day) { #expect(meeting.contains(line)) }
            let summary = longSummary("Nov \(day)").trimmed
            let start = try #require(meeting.range(of: "\n\nSummary:\n")).upperBound
            let end = try #require(meeting.range(of: "\n\nTo-dos ([x] = done):\n")).lowerBound
            let kept = meeting[start..<end]
            #expect(!kept.isEmpty && kept.count < summary.count && summary.hasPrefix(kept) && summary.dropFirst(kept.count).hasPrefix("\n"))
            #expect(meeting.utf8.count <= LocalModels.bytes(forTokens: 6_000 / 5))
        }

        config.llm.own.context = 131_072
        _ = try await OatcakeCore.ask(config, meeting: nil, question: question)
        let large = try #require(server.requests.last).messages.user
        for (index, day) in leaseDays.enumerated() { #expect(large.contains(leaseMeetingText(index + 1, day))) }
    }

    /// An earlier meeting with room for all of it is given as it always was: its heading, summary,
    /// to-dos and the lines that match, whole and in that order.
    @Test func earlierMeetingThatFitsIsUnchanged() throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try writeLeaseMeetings(meetings, days: [2])
        let lib = Meetings(root: meetings.root)
        let found = otherMeetings(lib, others: lib.tree().allMeetings, besides: nil, phrases: ["warehouse lease"], tokens: 2_000)
        #expect(found.map(\.text) == [leaseMeetingText(1, 2)])
    }

    /// The room for other meetings grows with the window, from the 6,000 tokens every window had to
    /// 10,000 at most. A meeting that doesn't fit its share loses the end of its summary first, then
    /// its to-dos that are done; the open ones and the lines that match share what's left.
    @Test func earlierMeetingsRoom() {
        #expect([8_192, 32_768, 49_152, 60_000, 65_536, 98_304, 131_072, 262_144].map(otherMeetingsTokens)
                == [6_000, 6_000, 6_000, 6_000, 6_553, 9_830, 10_000, 10_000])
        let summary = "## Offsite\n- The offsite is in March.\n- The venue holds forty people.\n\n## Budget\n- Five thousand, agreed."
        let todos = "- [x] Book the café — Jane Doe\n- [ ] Send the deck — John Doe\n- [ ] Call the venue — Jane Smith"
        let lines = "**[03:10] Jane Doe:** The offsite budget is five thousand.\n\n**[04:00] John Doe:** Fine, five thousand."
        let sections = [GivenSection.summary(summary), .todos("To-dos", todos), .transcript("Lines", lines)].compactMap { $0 }
        let whole = "[M1] Sync\n\nSummary:\n\(summary)\n\nTo-dos:\n\(todos)\n\nLines:\n\(lines)"
        #expect(fitted("[M1] Sync", sections, bytes: whole.utf8.count) == whole)
        // A byte short: the summary's last line goes, whole.
        #expect(fitted("[M1] Sync", sections, bytes: whole.utf8.count - 1)
                == "[M1] Sync\n\nSummary:\n## Offsite\n- The offsite is in March.\n- The venue holds forty people.\n\n## Budget\n\nTo-dos:\n\(todos)\n\nLines:\n\(lines)")
        // Room for the open to-dos and the lines only: the done one goes, though it's first, and so does the summary.
        let open = "[M1] Sync\n\nTo-dos:\n- [ ] Send the deck — John Doe\n- [ ] Call the venue — Jane Smith\n\nLines:\n\(lines)"
        #expect(fitted("[M1] Sync", sections, bytes: open.utf8.count) == open)
        // A byte less: the open to-dos want less than half, so they're all given, and the lines have
        // the rest, which holds the first whole. What the second would have had is enough for the done to-do.
        #expect(fitted("[M1] Sync", sections, bytes: open.utf8.count - 1)
                == "[M1] Sync\n\nTo-dos:\n\(todos)\n\nLines:\n**[03:10] Jane Doe:** The offsite budget is five thousand.")
        // An open to-do that doesn't fit isn't passed over for a done one that would.
        let tight = [GivenSection.todos("To-dos", "- [x] Paid — Jane Doe\n- [ ] Send the long deck to everyone on the launch list — John Doe")].compactMap { $0 }
        #expect(fitted("[M1] Sync", tight, bytes: 60) == "[M1] Sync")
        // Not even room for the heading: cut at a whole character, as everything was before.
        #expect(fitted("[M1] Sync", sections, bytes: 5) == "[M1] ")
        #expect(GivenSection.summary(" \n ") == nil)
    }

    @Test func askPieces() {
        // A tag with several times, a time past the hour, and a path that needs encoding.
        let odd = "Board (Q4)/2026-10-29 1630 Budget & plan #2"
        #expect(citationLinks("See [M1 1:02:03, 12:34].", sources: [odd]) == "See [1:02:03](Board%20%28Q4%29/2026-10-29%201630%20Budget%20%26%20plan%20%232#1:02:03), [12:34](Board%20%28Q4%29/2026-10-29%201630%20Budget%20%26%20plan%20%232#12:34).")
        // With more than one meeting in front of the model, a bare time is left alone: it could be in any of them.
        #expect(citationLinks("At [12:34].", sources: ["a/2026-10-29 1630 X", "b/2026-10-30 1630 Y"]) == "At [12:34].")
        #expect(citationLinks("Already [M1](x) a link.", sources: ["a/2026-10-29 1630 X"]) == "Already [M1](x) a link.")
        // With one meeting, several bare times in one pair of brackets are each linked, as a tag's are.
        // Words with them say something (that it's a note): they stay, in their brackets, with the time linked.
        #expect(citationLinks("By [12:01, 12:25] and [02:05, notes]; not [the notes].", sources: ["a/2026-10-29 1630 X"])
                == "By [12:01](a/2026-10-29%201630%20X#12:01), [12:25](a/2026-10-29%201630%20X#12:25) and \\[[02:05](a/2026-10-29%201630%20X#02:05), notes\\]; not [the notes].")
        #expect(citationLinks("Agreed [1:02:03 and 1:04:00, from the notes].", sources: ["a/2026-10-29 1630 X"])
                == "Agreed \\[[1:02:03](a/2026-10-29%201630%20X#1:02:03) and [1:04:00](a/2026-10-29%201630%20X#1:04:00), from the notes\\].")
        // A link to a meeting writes its date as the Mac's region does, with the year once it isn't this one.
        let two = ["a/2026-10-29 1630 X", "b/2025-10-30 1630 Y"]
        #expect(citationLinks("See [M1] and [M2 01:15].", sources: two, hasOpenMeeting: false, now: november, locale: british)
                == "See [X · 29 Oct](a/2026-10-29%201630%20X) and [Y · 30 Oct 2025 · 01:15](b/2025-10-30%201630%20Y#01:15).")
        #expect(meetingLinkText("a/2026-10-29 1630 X", now: november, locale: american) == "X · Oct 29")
        #expect(meetingLinkText("a/2026-10-29 X", now: november, locale: british) == "X · 29 Oct")
        // Not a meeting's folder, or not a day there has been: no date to write.
        #expect(meetingLinkText("a/Notes") == nil && meetingLinkText("a/2026-13-01 1630 X") == nil && meetingLinkText("a/2026-02-30 1630 X") == nil)
        // A transcript that fits is given whole; one that doesn't, as the parts that share a word with the question.
        let turns = (0..<60).map { "**[\(clock(Double($0) * 60))] Jane:** " + ($0 == 40 ? "The zebra budget is nine thousand." : String(repeating: "filler ", count: 80).trimmed) }
        let whole = turns.joined(separator: "\n\n")
        #expect(transcriptFor(whole, question: "anything", tokens: 100_000) == (whole, true))
        let near = transcriptFor(whole, question: "What was the zebra budget?", tokens: 2_000)
        #expect(!near.whole && near.text == turns[39...41].joined(separator: "\n\n"))
        let start = transcriptFor(whole, question: "What happened?", tokens: 2_000)
        #expect(!start.whole && start.text.hasPrefix(turns[0]) && LocalModels.tokens(in: start.text) <= 2_000)
        #expect(questionWords("What did Joe Bloggs say about the Café budget?") == ["bloggs", "cafe", "budget"])
        // During a call, with nothing that matches, it's the latest lines that are kept.
        let latest = transcriptFor(whole, question: "What happened?", tokens: 2_000, latest: true)
        #expect(!latest.whole && latest.text.hasSuffix(turns[59]) && !latest.text.contains(turns[0]) && LocalModels.tokens(in: latest.text) <= 2_000)
        #expect(transcriptFor(whole, question: "What was the zebra budget?", tokens: 2_000, latest: true).text == near.text)
    }

    // MARK: During a call

    let callStart = gregorian.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 14))!

    /// A made-up call 14 minutes in: two lines from the other side (one named, one not), one of
    /// yours, a note typed during it and a prep note.
    func supplierCall(lines: [LiveTranscriptLine]? = [
        LiveTranscriptLine(track: .system, start: 724.2, end: 731, text: "The tables arrive on the fourteenth of January.", speaker: "John Smith"),
        LiveTranscriptLine(track: .mic, start: 750, end: 754, text: "Can you send the quote by Friday?"),
        LiveTranscriptLine(track: .system, start: 780, end: 786, text: "Two hundred and forty units at eighteen pounds each."),
    ], notes: [Note] = [Note(at: nil, text: "Ask about the deposit"), Note(at: 125, text: "Leeds warehouse")]) -> CallSoFar {
        CallSoFar(recording: "2026-12-03T14-00-00-000Z", title: "Supplier call", startedAt: callStart, attendees: ["John Smith"],
                  elapsed: 845, lines: lines, notes: notes)
    }

    /// Ask during a call: the transcript so far and the notes, Ask's rules, and the times cited
    /// linking to the call. A server of your own needs no loading.
    @Test func askDuringACall() async throws {
        let model = try await StandIn.model { _ in "John Smith said the tables arrive on 14 January [12:04], and she noted the Leeds warehouse [02:05]." }
        var config = model.config
        config.myName = "Jane Doe"
        let loaded = Locked(0)
        let history = [AskExchange(question: "Who is on the call?", answer: "John Smith [12:04](.call/2026-12-03T14-00-00-000Z#12:04).")]
        let answer = try await askDuringCall(config, call: supplierCall(), question: "When do the tables arrive?", history: history, now: callStart,
                                             loading: { loaded.value += 1 })
        let call = ".call/2026-12-03T14-00-00-000Z"
        #expect(answer == "John Smith said the tables arrive on 14 January [12:04](\(call)#12:04), and they noted the Leeds warehouse [02:05](\(call)#02:05).")
        #expect(loaded.value == 0 && model.requests.count == 1 && model.requests[0].leavesSampling)
        let (system, user) = model.requests[0].messages
        #expect(system.hasPrefix("You answer Jane Doe's questions during a call that is still going") && system.contains("check who is speaking")
                && system.contains("like [12:34]"))
        #expect(user.hasPrefix("Supplier call · Thu, Dec 3, 2026 (the call Jane Doe is on now, still going)\nInvited: John Smith\n\nTranscript so far ("))
        // Each line is put down to whoever the screen says, and the transcript comes before the notes,
        // so the next question, with more said, reads only what's new.
        let transcript = "**[12:04] John Smith:** The tables arrive on the fourteenth of January.\n\n**[12:30] Jane Doe:** Can you send the quote by Friday?\n\n**[13:00] Someone on the call:** Two hundred and forty units at eighteen pounds each."
        let notes = "Jane Doe's own notes ([mm:ss] is when each was started):\n- Ask about the deposit\n- [02:05] Leeds warehouse"
        #expect(user.contains(transcript + "\n\n" + notes + "\n\n"))
        #expect(user.hasSuffix("Earlier in this conversation:\nQuestion: Who is on the call?\nAnswer: John Smith 12:04.\n\nToday is Thu, Dec 3, 2026, and the call is 14:05 in.\nQuestion: When do the tables arrive?"))

        // Several people on the microphone: its lines aren't put down to you.
        var room = supplierCall()
        room.severalOnMic = true
        _ = try await askDuringCall(config, call: room, question: "Anything?", now: callStart)
        #expect(model.requests[1].messages.user.contains("**[12:30] Someone in the room:** Can you send the quote by Friday?"))
    }

    /// With the live transcript off, the notes are all there is, and the model is told so. With
    /// nothing heard and no notes, it's said without asking the model (so without loading it).
    @Test func askDuringACallWithLittleToGoOn() async throws {
        let model = try await StandIn.model { _ in "From the notes: the Leeds warehouse [02:05]." }
        var config = model.config
        config.myName = "Jane Doe"
        _ = try await askDuringCall(config, call: supplierCall(lines: nil), question: "Where do they deliver?", now: callStart)
        let user = model.requests[0].messages.user
        #expect(user.contains("There's no transcript: the live transcript is turned off, so only the notes are given.") && !user.contains("**["))
        #expect(user.contains("- [02:05] Leeds warehouse"))
        // Nothing transcribed yet, but a note: the model reads the note.
        _ = try await askDuringCall(config, call: supplierCall(lines: []), question: "Where?", now: callStart)
        #expect(model.requests[1].messages.user.contains("Nothing has been transcribed yet."))

        let blank = Note(at: 30, text: "  ")
        let off = try await askDuringCall(config, call: supplierCall(lines: nil, notes: [blank]), question: "Where?", now: callStart)
        #expect(off.hasPrefix("There’s nothing to ask about yet: the live transcript is off"))
        let early = try await askDuringCall(config, call: supplierCall(lines: [], notes: []), question: "Where?", now: callStart)
        #expect(early.hasPrefix("Nothing has been transcribed yet."))
        #expect(model.requests.count == 2)
    }

    /// A long call keeps what's nearest the question, or else the latest of it.
    @Test func longCallDuringIt() {
        var config = Config.defaults()
        config.myName = "Jane Doe"
        let lines = (0..<400).map { LiveTranscriptLine(track: .system, start: Double($0) * 10, end: Double($0) * 10 + 8,
                                                         text: $0 == 100 ? "The zebra budget is nine thousand." : "Line \($0) " + String(repeating: "filler ", count: 30)) }
        let call = supplierCall(lines: lines, notes: [])
        let zebra = callText(config, call, question: "What was the zebra budget?", tokens: 3_000)
        #expect(zebra.contains("the parts nearest the question") && zebra.contains("zebra budget") && !zebra.contains("Line 399 "))
        let latest = callText(config, call, question: "What happened?", tokens: 3_000)
        #expect(latest.contains("Line 399 ") && !latest.contains("Line 0 ") && LocalModels.tokens(in: latest) <= 3_100)
    }

    /// A long call where more lines match the question than there's room for keeps the latest of
    /// them, as said, in the order they were said: a question during a call is most often about
    /// what was just said.
    @Test func longCallKeepsTheLatestThatMatch() throws {
        var config = Config.defaults()
        config.myName = "Jane Doe"
        // The deposit comes up every 20 lines, from line 19 to line 399: more than 3,000 tokens of them
        // with the lines either side.
        let lines = (0..<400).map { i in
            LiveTranscriptLine(track: .system, start: Double(i) * 10, end: Double(i) * 10 + 8,
                               text: "Line \(i) " + (i % 20 == 19 ? "The deposit is now \(i) pounds. " : "") + String(repeating: "filler ", count: 30))
        }
        let text = callText(config, supplierCall(lines: lines, notes: []), question: "What's the deposit?", tokens: 3_000)
        #expect(text.contains("the parts nearest the question") && LocalModels.tokens(in: text) <= 3_100)
        #expect(text.contains("The deposit is now 399 pounds.") && text.contains("The deposit is now 379 pounds."))
        #expect(!text.contains("The deposit is now 19 pounds.") && !text.contains("Line 0 "))
        let earlier = try #require(text.range(of: "Line 379 ")), later = try #require(text.range(of: "Line 399 "))
        #expect(earlier.lowerBound < later.lowerBound)
    }

    /// The times in an answer during a call link to the call; once it's saved, to the meeting.
    @Test func callLinks() {
        let call = callPath("2026-12-03T14-00-00-000Z")
        #expect(callRecording(inPath: call) == "2026-12-03T14-00-00-000Z" && callRecording(inPath: "Team/2026-12-03 1400 Supplier call") == nil)
        let answer = "Friday [12:30](\(call)#12:30), the call [Supplier call](\(call)), elsewhere [01:00](Team/x#01:00)."
        let saved = pointCallLinks(answer, from: "2026-12-03T14-00-00-000Z", to: "Suppliers/2026-12-03 1400 Supplier call")
        #expect(saved == "Friday [12:30](Suppliers/2026-12-03%201400%20Supplier%20call#12:30), the call [Supplier call](Suppliers/2026-12-03%201400%20Supplier%20call), elsewhere [01:00](Team/x#01:00).")
        // Another call's links are left alone.
        #expect(pointCallLinks(answer, from: "2026-12-04T09-00-00-000Z", to: "x") == answer)
        // More of a meeting (Carry On Recording): its times are on from where it carried on, the time
        // shown with them; a link with words of its own keeps its words.
        let later = "Friday [12:30](\(call)#12:30), as [said then](\(call)#02:00), the call [Supplier call](\(call))."
        #expect(pointCallLinks(later, from: "2026-12-03T14-00-00-000Z", to: "Team/x", after: 2100)
            == "Friday [47:30](Team/x#47:30), as [said then](Team/x#37:00), the call [Supplier call](Team/x).")
        // A time with words in the same brackets, as citationLinks writes it, says the later time as well.
        let noted = citationLinks("Friday [02:05, notes] and [02:10 and 03:00, from the notes].", sources: [call])
        #expect(pointCallLinks(noted, from: "2026-12-03T14-00-00-000Z", to: "Team/x", after: 2100)
            == "Friday \\[[37:05](Team/x#37:05), notes\\] and \\[[37:10](Team/x#37:10) and [38:00](Team/x#38:00), from the notes\\].")
    }

    /// The model is loaded at the first question that needs it, and whatever is waiting is told so.
    @Test func loadingIsSaid() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-loading-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // No model file here, nor llama.cpp's server in a test: it's told, then the start fails.
        let server = ModelServer(data: dir, models: dir, ollama: OllamaModels(directory: dir, notes: dir))
        let loaded = Locked(0)
        await #expect(throws: (any Error).self) {
            try await withModel(LlmConfig(model: "qwen3.5-4b"), tokens: 100, server: server, loading: { loaded.value += 1 }) { _, _ in "" }
        }
        #expect(loaded.value == 1)
    }
}

/// otherMeetings as it was before it looked for every phrase in one pass: a search for each phrase,
/// then another read of every meeting to count the words (wordCounts, below). Kept for
/// otherMeetingsAsBeforeOnePass to hold the one pass to.
private func beforeOnePass(_ meetings: Meetings, others: [TreeNode], besides rel: String?, phrases: [String], tokens: Int, todos: Bool = true) -> [(path: String, text: String)] {
    let phrases = phrases.map(\.trimmed).filter { !$0.isEmpty }.prefix(4)
    let folderOf = { (path: String) in (path as NSString).deletingLastPathComponent }
    let listed = others.map { (path: $0.path, label: "\($0.title ?? $0.name) \(folderOf($0.path))") }
    var matched: [String: [String]] = [:]
    for phrase in phrases {
        for hit in meetings.search(phrase, in: listed, todos: todos) { matched[hit.path, default: []].append(phrase) }
    }
    let folder = rel.map(folderOf) ?? ""
    let inFolder = { (path: String) in !folder.isEmpty && folderOf(path) == folder }
    let candidates = others.filter { matched[$0.path] != nil || inFolder($0.path) }
    guard !candidates.isEmpty else { return [] }
    var words: [String] = []
    for word in phrases.flatMap({ foldedForSearch($0).split(whereSeparator: \.isWhitespace).map(String.init) }) where !words.contains(word) {
        words.append(word)
    }
    var score = matchScores(wordCounts(meetings, words, in: listed, todos: todos))
    for node in candidates where inFolder(node.path) { score[node.path, default: 0] *= 1.3 }
    let order = { (node: TreeNode) in (score[node.path] ?? 0, matched[node.path] == nil ? 0 : 1, node.startedAt ?? .distantPast) }
    let ranked = candidates.sorted { order($0) > order($1) }.prefix(5)

    let each = tokens / ranked.count
    var found: [(path: String, text: String)] = []
    for node in ranked {
        guard let files = try? meetings.read(node.path) else { continue }
        let lines = files.transcript.components(separatedBy: "\n\n").filter { paragraph in
            let folded = foldedForSearch(paragraph)
            return (matched[node.path] ?? []).contains { phrase in
                foldedForSearch(phrase).split(whereSeparator: \.isWhitespace).allSatisfy { folded.contains($0) }
            }
        }.prefix(8).map { $0.trimmed.prefix(utf8: 700) }
        let transcript: GivenSection?
        if rel == nil, lines.isEmpty {
            let excerpt = transcriptFor(files.transcript, question: phrases.joined(separator: " "), tokens: min(600, each / 2))
            transcript = .transcript("Transcript excerpt ([mm:ss] is the time into that call)", excerpt.text)
        } else {
            transcript = .transcript("Transcript lines that match the search ([mm:ss] is the time into that call)", lines.joined(separator: "\n\n"))
        }
        let summary = GivenSection.summary(withoutYourNotes(forReading(files.summary)))
        let top = [heading(found.count + (rel == nil ? 1 : 2), node.path, files.meta), summary == nil ? "Summary: none was written." : nil]
        let sections: [GivenSection?] = [summary, todos ? .todos("To-dos ([x] = done)", files.todo) : nil, transcript]
        found.append((node.path, fitted(top.compactMap { $0 }.joined(separator: "\n\n"), sections.compactMap { $0 }, bytes: LocalModels.bytes(forTokens: each))))
    }
    return found
}

/// Meetings.wordCounts as it was, each file's text folded as search folds it.
private func wordCounts(_ meetings: Meetings, _ words: [String], in listed: [(path: String, label: String)], todos: Bool) -> [String: (counts: [Int], length: Int)] {
    let words = words.map(foldedForSearch)
    let order: [MeetingFile] = todos ? [.summary, .todo, .notes, .transcript] : [.summary, .notes, .transcript]
    var counts: [String: (counts: [Int], length: Int)] = [:]
    for meeting in listed {
        guard !Task.isCancelled, let dir = try? resolveInside(meetings.root, meeting.path) else { continue }
        let files = order.map { fileInside(meetings.root, dir, $0.rawValue).map { foldedForSearch(readText($0)) } ?? "" }
        let label = foldedForSearch(meeting.label)
        counts[meeting.path] = (words.map { word in files.reduce(wordStarts(word, in: label)) { $0 + wordStarts(word, in: $1) } },
                                files.reduce(0) { $0 + $1.utf8.count })
    }
    return counts
}
