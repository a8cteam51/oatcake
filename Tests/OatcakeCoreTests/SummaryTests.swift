import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct SummaryTests {
    /// A summary is two requests about the same transcript: the summary, following the instructions
    /// in Settings, then the to-dos as JSON. The second begins exactly as the first did, which is what
    /// lets the model answer it without reading the transcript again.
    @Test func summaryAndTodos() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, "**[00:00] John Doe:** Morning. Jane, where are we with the deck?\n\n**[00:04] Jane Doe:** I will send the deck on Friday.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"2026-11-09T10:00:00.000Z","participants":["John Doe","Jane Doe"]}"#)
        try meetings.write(rel, .notes, "- [00:03] Deck timing\n")
        let server = try await StandIn.model { request in
            request.json["response_format"] == nil
                ? "Here is the summary.\n\n## Deck\n- Jane Doe will send the deck on Friday.\n"
                : #"{"todos":[{"task":"send the deck","owner":"Jane Doe","due":"Friday","at":"[00:04]"},{"task":"Book a room","owner":"null","due":null,"at":null}]}"#
        }
        var config = server.config
        config.outputDir = meetings.root.path
        config.jargon = ["WooCommerce"]
        config.summaryInstructions = "Write three bullet points, in French."
        config.todoInstructions = "List only what John Doe agreed to do."

        let draft = try await draftSummary(config, meeting: rel)
        #expect(draft.summary == "## Deck\n- Jane Doe will send the deck on Friday.\n")
        #expect(draft.todo == "- [ ] Send the deck — Jane Doe — due Friday — [00:04]\n- [ ] Book a room\n" && draft.todoProblem == nil)
        let sent = server.requests.map(\.messages)
        #expect(sent.count == 2 && sent[0].system == sent[1].system)
        #expect(sent[0].user.hasSuffix("Write three bullet points, in French.\n" + summaryTimesFormat) && !sent[0].user.contains("Cover every topic"))
        #expect(sent[1].user.contains(#"{"todos": ["#) && server.requests[0].json["response_format"] == nil)
        #expect(sent[1].user.contains("\n\nList only what John Doe agreed to do.\nFor each: task") && !sent[1].user.contains("small talk"))
        let shared = try #require(sent[0].user.range(of: "I will send the deck on Friday.\n\n")).upperBound
        #expect(sent[1].user.hasPrefix(sent[0].user[..<shared]))
        #expect(sent[0].user.hasPrefix("Meeting: Weekly sync\nParticipants: John Doe, Jane Doe\n") && sent[0].user.contains("WooCommerce") && sent[0].user.contains("[00:03] Deck timing"))
        // A server of your own keeps its own sampling, whatever the reasoning switches say: each request
        // says only how long the reply may be and, for the to-dos, the shape it must fit.
        #expect(server.requests.allSatisfy { $0.leavesSampling && $0.json["max_tokens"] as? Int == replyTokens })
        #expect(server.requests[1].json["response_format"] != nil)

        // Oatcake's own instructions when there are none of yours.
        config.summaryInstructions = ""
        config.todoInstructions = ""
        config.llm.reasoning.summary = false
        config.llm.reasoning.todos = true
        _ = try await draftSummary(config, meeting: rel)
        #expect(server.requests[2].messages.user.hasSuffix(defaultSummaryInstructions + "\n" + summaryTimesFormat))
        #expect(server.requests[3].messages.user.hasSuffix(defaultTodoInstructions + "\n" + todosFormat))
        #expect(server.requests[2...].allSatisfy { $0.leavesSampling })

        // A server that doesn't hold the model to the shape asked for: the summary is still written,
        // and the draft says the to-dos couldn't be read rather than passing for a call with none.
        let loose = try await StandIn.model { $0.json["response_format"] == nil ? "## Deck\n- Friday.\n" : "Sure! Jane will send the deck." }
        config.llm = loose.config.llm
        let unread = try await draftSummary(config, meeting: rel)
        #expect(unread == SummaryDraft(summary: "## Deck\n- Friday.\n", todo: "", todoProblem: todosUnreadMessage))
    }

    /// Regenerate asks the model only for the part being written again, with the instructions in Settings now.
    @Test func regenerateAsksForOnePart() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, "**[00:00] John:** We agreed to ship on Friday.\n")
        let server = try await StandIn.model { request in
            request.json["response_format"] == nil
                ? "## Replacement\nShip on Friday.\n"
                : #"{"todos":[{"task":"ship it","owner":"John","due":"Friday","at":"[00:00]"}]}"#
        }
        var config = server.config
        config.outputDir = meetings.root.path
        config.summaryInstructions = "Write in Italian."
        let summary = try await draftSummary(config, meeting: rel, only: .summary)
        #expect(server.requests.count == 1 && server.requests[0].json["response_format"] == nil)
        #expect(server.requests[0].messages.user.hasSuffix("Write in Italian.\n" + summaryTimesFormat))
        #expect(summary.summary == "## Replacement\nShip on Friday.\n" && summary.todo.isEmpty && summary.todoProblem == nil)
        config.todoInstructions = "List only what John agreed to do."
        let todos = try await draftSummary(config, meeting: rel, only: .todos)
        #expect(server.requests.count == 2 && server.requests[1].json["response_format"] != nil)
        #expect(server.requests[1].messages.user.contains("List only what John agreed to do."))
        #expect(todos.todo == "- [ ] Ship it — John — due Friday — [00:00]\n")
    }

    /// Write summary on a meeting whose summary was emptied but whose to-dos are there asks for the
    /// summary alone, and leaves the to-dos as they are: asked for again, they'd be put under those,
    /// said another way. Regenerate to-dos still asks for them.
    @Test func writeSummaryKeepsTheToDosThere() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, "**[00:00] John Doe:** I will send the deck on Friday.\n",
                           meta: #"{"title":"Weekly sync","participants":["John Doe","Jane Doe"]}"#)
        let todo = "- [x] Send the deck — John Doe — due Friday — [00:00]\n"
        try meetings.write(rel, .todo, todo)
        try meetings.write(rel, .summary, "")
        let server = try await StandIn.model { request in
            request.json["response_format"] == nil
                ? "## Deck\n- John Doe will send the deck on Friday.\n"
                : #"{"todos":[{"task":"Deliver the deck","owner":"John Doe","due":"Friday","at":"[00:00]"}]}"#
        }
        var config = server.config
        config.outputDir = meetings.root.path
        try await writeSummary(config, meeting: rel)
        #expect(server.requests.count == 1 && server.requests[0].json["response_format"] == nil)
        let files = try Meetings(root: meetings.root).read(rel)
        #expect(files.summary == "## Deck\n- John Doe will send the deck on Friday.\n" && files.todo == todo)

        let todos = try await draftSummary(config, meeting: rel, only: .todos)
        #expect(server.requests.count == 2 && server.requests[1].json["response_format"] != nil)
        #expect(todos.todo == "- [ ] Deliver the deck — John Doe — due Friday — [00:00]\n")
    }

    /// A request for the to-dos that fails once the summary is back (the reply out of room, a status
    /// that isn't 2xx, a server that has gone) doesn't take the summary with it: it's written, the
    /// to-dos there stay as they were, and the meeting is told why there are no new ones. The chapters
    /// asked for after them fail as quietly as they always have. Regenerate to-dos has no summary to
    /// keep, so it still fails, and once the model answers it writes the to-dos.
    @Test func summaryKeptWhenTodosFail() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, "**[00:00] John Doe:** Morning. Jane, where are we with the deck?\n\n**[10:04] Jane Doe:** I will send the deck on Friday.\n",
                           meta: #"{"title":"Weekly sync","participants":["John Doe","Jane Doe"]}"#)
        let typed = "- [ ] Typed during the call — John Doe\n"
        try meetings.write(rel, .todo, typed)
        let summary = "## Deck\n- Jane Doe will send the deck on Friday.\n"
        let store = Meetings(root: meetings.root)
        // Each failure, and what the meeting says of it given the server's address.
        let failures: [(StandIn.Response, (String) -> String)] = [
            (StandIn.Response(body: Data(#"{"choices":[{"message":{"content":"{\"todos\":[{\"task\":\"Send the"},"finish_reason":"length"}]}"#.utf8)), { _ in outOfRoomMessage }),
            (StandIn.Response(status: 500, body: Data(#"{"error":{"message":"out of memory"}}"#.utf8)),
             { #"The model at \#($0)/v1 returned 500: {"error":{"message":"out of memory"}}"# }),
            (StandIn.Response(hangsUp: true), { _ in "The model couldn’t be reached. If it’s a server of your own, check that it’s running." }),
        ]
        for (failure, said) in failures {
            // Each time as the first summary written: an empty summary.md would be one emptied since.
            try? FileManager.default.removeItem(at: meetings.root.appendingPathComponent(rel).appendingPathComponent(MeetingFile.summary.rawValue))
            let server = try await StandIn { $0.json["response_format"] == nil ? .chat("Here is the summary.\n\n" + summary) : failure }
            var config = server.config
            config.outputDir = meetings.root.path
            let why = said(server.address)
            let draft = try await draftSummary(config, meeting: rel)
            #expect(draft == SummaryDraft(summary: summary, todo: "", todoProblem: todosFailedMessage(why)))
            #expect(server.requests.count == 3 && server.requests[2].messages.user.contains(#"{"chapters":"#))
            try writeSummary(draft, config: config, meeting: rel)
            let files = try store.read(rel)
            #expect(files.summary == summary && files.todo == typed)

            let regenerating = await #expect(throws: (any Error).self) { try await draftSummary(config, meeting: rel, only: .todos) }
            #expect(regenerating.map { explainModelError($0.localizedDescription) } == why)
        }

        let server = try await StandIn.model { _ in #"{"todos":[{"task":"send the deck","owner":"Jane Doe","due":"Friday","at":"[10:04]"}]}"# }
        var config = server.config
        config.outputDir = meetings.root.path
        let todos = try await draftSummary(config, meeting: rel, only: .todos)
        try writeRegenerated(.todos, todos, config: config, meeting: rel, previous: typed)
        #expect(try store.read(rel).todo == "- [ ] Send the deck — Jane Doe — due Friday — [10:04]\n")
    }

    /// A call summarised in parts keeps every part's summary when a part's to-dos can't be had: the
    /// parts' notes are still joined into the meeting's summary, the to-dos that came back are kept,
    /// and the meeting is told why some may be missing.
    @Test func partsKeptWhenTodosFail() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-09 1000 Planning"
        let turns = (0..<200).map { "**[\(clock(Double($0) * 30))] Jane Doe:** " + String(repeating: "We went through the plan for the quarter in detail. ", count: 12) }
        try meetings.write(rel, .transcript, turns.joined(separator: "\n\n") + "\n", meta: #"{"title":"Planning","participants":["Jane Doe"]}"#)
        let failure = #"{"error":{"message":"out of memory"}}"#
        let server = try await StandIn { request in
            let user = request.messages.user
            if user.contains("Notes on part 1 of 2:") { return .chat("## Plan\n- Agreed for both quarters.\n") }
            if request.json["response_format"] == nil { return .chat(user.contains("part 1 of 2") ? "## This quarter\n- Agreed.\n" : "## Next quarter\n- Agreed.\n") }
            if user.contains(#"{"chapters":"#) { return .chat(#"{"chapters":[]}"#) }
            // The last part's to-dos fail, once every part's summary but the joined one is back.
            return user.contains("part 2 of 2") ? StandIn.Response(status: 500, body: Data(failure.utf8))
                : .chat(#"{"todos":[{"task":"send the plan","owner":"Jane Doe","due":null,"at":"[00:30]"}]}"#)
        }
        var config = server.config
        config.outputDir = meetings.root.path
        let draft = try await draftSummary(config, meeting: rel)
        #expect(draft.summary == "## Plan\n- Agreed for both quarters.\n" && draft.todo == "- [ ] Send the plan — Jane Doe — [00:30]\n")
        // The server's own words (its address, its JSON) stay out of the notice, which has no Details.
        #expect(draft.todoProblem == "The to-dos couldn’t be written. The model returned an error (500). To ask for them again, choose Regenerate To-dos in the ⋯ menu.")
        // Each part's summary, to-dos and chapters, then the parts' notes joined.
        #expect(server.requests.count == 7)
        #expect(server.requests[6].messages.user.contains("Notes on part 1 of 2:\n## This quarter\n- Agreed.\n\nNotes on part 2 of 2:\n## Next quarter\n- Agreed."))
    }

    /// A call summarised in parts keeps every part's notes and to-dos when the notes can't be joined
    /// into one summary. A request to join them that fails (refused as too long for the window, out
    /// of room, a server that has gone) leaves the summary as the parts' notes, one after another in
    /// the order of the call. One the window can't hold with even a short reply, by Oatcake's own
    /// count, isn't sent at all, and gives the same. Notes the model can join are joined, as before:
    /// those too long to leave a reply its whole room are still asked for, since a summary seldom
    /// needs it all.
    @Test func partsKeptWhenTheyCannotBeJoined() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-09 1000 Planning"
        let turns = (0..<200).map { "**[\(clock(Double($0) * 30))] Jane Doe:** " + String(repeating: "We went through the plan for the quarter in detail. ", count: 12) }
        try meetings.write(rel, .transcript, turns.joined(separator: "\n\n") + "\n", meta: #"{"title":"Planning","participants":["Jane Doe","John Doe"]}"#)
        // A request about one part says which part it is, just before that part's first line and its time.
        let partAsked = try NSRegularExpression(pattern: #", part (\d+) of \d+:\n\*\*\[([0-9:]+)\]"#)
        // The model's notes on a part: a point with the time of the part's first line, then `more` points.
        @Sendable func notes(_ part: String, from time: String, more: Int) -> String {
            "## Topic \(part)\n- Jane Doe agreed item \(part). [\(time)]\n" + String(repeating: "- The figures need checking before the launch.\n", count: more)
        }
        let joined = "## Plan\n- Jane Doe agreed every item.\n"
        let refused = #"{"error":{"code":400,"message":"the request exceeds the available context size, try increasing it","type":"exceed_context_size_error","n_prompt_tokens":20000,"n_ctx":16384}}"#
        let cut = ###"{"choices":[{"message":{"content":"## Plan\n- Jane Doe agreed"},"finish_reason":"length"}]}"###
        let window = 16_384
        // How long each part's notes are, what the request to join them gets, and whether it's sent
        // and its reply is the summary.
        let cases: [(more: Int, reply: StandIn.Response, sent: Bool, joins: Bool)] = [
            (0, .chat(joined), true, true),
            (0, StandIn.Response(status: 400, body: Data(refused.utf8)), true, false),
            (0, StandIn.Response(body: Data(cut.utf8)), true, false),
            (0, StandIn.Response(hangsUp: true), true, false),
            // Notes that pass the window with the reply's whole room, but not without it: joined when
            // the reply is short enough, and kept as they are when it's cut off.
            (150, .chat(joined), true, true),
            (150, StandIn.Response(body: Data(cut.utf8)), true, false),
            // Notes that pass the window by themselves: there's no asking for these to be joined.
            (400, .chat(joined), false, false),
        ]
        for (more, reply, sent, joins) in cases {
            let server = try await StandIn { request in
                let user = request.messages.user
                if user.contains("Notes on part 1 of ") { return reply }
                guard let asked = firstMatch(partAsked, user), let part = asked[1], let time = asked[2] else { return StandIn.Response(status: 500) }
                if request.json["response_format"] == nil { return .chat(notes(part, from: time, more: more)) }
                // One to-do of the part's own, and one every part gives.
                return .chat(#"{"todos":[{"task":"send the notes on item \#(part)","owner":"Jane Doe","due":null,"at":"[\#(time)]"},{"task":"book the room","owner":"John Doe","due":"Friday","at":null}]}"#)
            }
            var config = server.config
            config.outputDir = meetings.root.path
            config.chaptersEnabled = false
            config.llm.own.context = window
            let draft = try await draftSummary(config, meeting: rel)

            let parts = server.requests.filter { $0.json["response_format"] == nil }.compactMap { firstMatch(partAsked, $0.messages.user) }
            #expect(parts.count > 2 && parts.map { $0[1] } == (1...parts.count).map { "\($0)" })
            #expect(server.requests.filter { $0.messages.user.contains("Notes on part 1 of ") }.count == (sent ? 1 : 0))
            #expect(server.requests.count == parts.count * 2 + (sent ? 1 : 0))
            let kept = parts.map { notes($0[1] ?? "", from: $0[2] ?? "", more: more).trimmed }.joined(separator: "\n\n") + "\n"
            #expect(more == 0 || LocalModels.tokens(in: kept) + replyTokens > window)
            #expect(sent || LocalModels.tokens(in: kept) > window)
            #expect(draft.summary == (joins ? joined : kept))
            // Every part's to-dos, with the one they all gave listed once, whatever became of the summary.
            let todos = ["- [ ] Send the notes on item 1 — Jane Doe — [00:00]", "- [ ] Book the room — John Doe — due Friday"]
                + parts.dropFirst().map { "- [ ] Send the notes on item \($0[1] ?? "") — Jane Doe — [\($0[2] ?? "")]" }
            #expect(draft.todo == todos.joined(separator: "\n") + "\n" && draft.todoProblem == nil)

            guard !sent else { continue }
            // And they're written as any summary and its to-dos are.
            try writeSummary(draft, config: config, meeting: rel)
            let files = try Meetings(root: meetings.root).read(rel)
            #expect(files.summary == kept && files.todo == draft.todo)
            #expect(parseTodos(files.todo).map(\.owner) == ["Jane Doe", "John Doe"] + Array(repeating: "Jane Doe", count: parts.count - 1))
        }
    }

    /// Stopped while the parts' notes are being joined: the summary stops, rather than coming back as
    /// the parts' notes as if the request to join them had failed.
    @Test func stoppedWhileJoiningTheParts() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-09 1000 Planning"
        let turns = (0..<200).map { "**[\(clock(Double($0) * 30))] Jane Doe:** " + String(repeating: "We went through the plan for the quarter in detail. ", count: 12) }
        try meetings.write(rel, .transcript, turns.joined(separator: "\n\n") + "\n", meta: #"{"title":"Planning","participants":["Jane Doe"]}"#)
        let held = DispatchSemaphore(value: 0)
        let server = try await StandIn { request in
            // The parts' notes aren't joined until the summary has been stopped.
            if request.messages.user.contains("Notes on part 1 of 2:") { _ = held.wait(timeout: .now() + 30) }
            return .chat(request.json["response_format"] == nil ? "## Plan\n- Agreed.\n" : #"{"todos":[]}"#)
        }
        defer { held.signal() }
        var config = server.config
        config.outputDir = meetings.root.path
        config.chaptersEnabled = false
        let summary = Task { [config] in try await draftSummary(config, meeting: rel) }
        let giveUp = Date().addingTimeInterval(10)
        while server.requests.count < 5, Date() < giveUp { try await Task.sleep(for: .milliseconds(10)) }
        #expect(server.requests.count == 5 && server.requests[4].messages.user.contains("Notes on part 1 of 2:"))
        summary.cancel()
        let stopped = await #expect(throws: (any Error).self) { try await summary.value }
        #expect(stopped.map(isCancellation) == true)
    }

    /// Stopped while the to-dos are being written: the summary stops too, rather than coming back
    /// without them as if they had failed, and nothing more is asked for.
    @Test func stoppedWhileWritingTodos() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, "**[00:00] John Doe:** Morning. Jane, where are we with the deck?\n\n**[10:04] Jane Doe:** I will send the deck on Friday.\n",
                           meta: #"{"title":"Weekly sync","participants":["John Doe","Jane Doe"]}"#)
        let held = DispatchSemaphore(value: 0)
        let server = try await StandIn { request in
            if request.json["response_format"] == nil { return .chat("## Deck\n- Jane Doe will send the deck on Friday.\n") }
            // The to-dos aren't answered until the summary has been stopped.
            _ = held.wait(timeout: .now() + 30)
            return .chat(#"{"todos":[]}"#)
        }
        defer { held.signal() }
        var config = server.config
        config.outputDir = meetings.root.path
        let summary = Task { [config] in try await draftSummary(config, meeting: rel) }
        let giveUp = Date().addingTimeInterval(10)
        while server.requests.count < 2, Date() < giveUp { try await Task.sleep(for: .milliseconds(10)) }
        #expect(server.requests.count == 2 && server.requests[1].json["response_format"] != nil)
        summary.cancel()
        let stopped = await #expect(throws: (any Error).self) { try await summary.value }
        #expect(stopped.map(isCancellation) == true)
        #expect(server.requests.count == 2)
    }

    /// A template picked for Regenerate summary is what the model is told, and the meeting keeps it
    /// once the summary is written: later summaries of it use it too. The default, a template that
    /// has gone, or one with no instructions, means the summary instructions.
    @Test func summaryTemplates() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 One-to-one"
        try meetings.write(rel, .transcript, "**[00:00] John:** We agreed to ship on Friday.\n",
                           meta: #"{"title":"One-to-one","recording":"2026-11-09T10-00-00-000Z"}"#)
        try meetings.write(rel, .summary, "## Old\n")
        let server = try await StandIn.model { _ in "## New\nShip on Friday.\n" }
        var config = server.config
        config.outputDir = meetings.root.path
        config.summaryInstructions = "Write in Italian."
        config.summaryTemplates = [SummaryTemplate(name: "1:1 I lead", instructions: "  List wins and blockers.\n"),
                                   SummaryTemplate(name: "Empty", instructions: " ")]
        let store = Meetings(root: meetings.root)
        let asked = { server.requests.last?.messages.user ?? "" }

        let draft = try await draftSummary(config, meeting: rel, only: .summary, template: .picked("1:1 I lead"))
        #expect(asked().hasSuffix("List wins and blockers.\n" + summaryTimesFormat) && !asked().contains("Italian"))
        // Not kept until the summary is written, and not when it can't be (changed meanwhile).
        #expect(try store.read(rel).meta.template == nil)
        #expect(throws: (any Error).self) {
            try writeRegenerated(.summary, draft, config: config, meeting: rel, previous: "## Something else\n", template: .picked("1:1 I lead"))
        }
        #expect(try store.read(rel).meta.template == nil)
        try writeRegenerated(.summary, draft, config: config, meeting: rel, previous: "## Old\n", template: .picked("1:1 I lead"))
        var meta = try store.read(rel).meta
        #expect(meta.template == "1:1 I lead" && meta.recording == "2026-11-09T10-00-00-000Z" && meta.title == "One-to-one")

        // Written again later (Write summary, names put right): the meeting's own template.
        _ = try await draftSummary(config, meeting: rel)
        #expect(server.requests.dropLast().last?.messages.user.hasSuffix("List wins and blockers.\n" + summaryTimesFormat) == true)
        // Regenerating to-dos leaves it alone.
        try writeRegenerated(.todos, SummaryDraft(summary: "", todo: ""), config: config, meeting: rel, previous: "", template: .picked(nil))
        #expect(try store.read(rel).meta.template == "1:1 I lead")

        // Back to the default.
        let plain = try await draftSummary(config, meeting: rel, only: .summary, template: .picked(nil))
        #expect(asked().hasSuffix("Write in Italian.\n" + summaryTimesFormat))
        try writeRegenerated(.summary, plain, config: config, meeting: rel, previous: draft.summary, template: .picked(nil))
        meta = try store.read(rel).meta
        #expect(meta.template == nil && meta.recording == "2026-11-09T10-00-00-000Z")

        // A template that has gone since, or has no instructions: the summary instructions, and none is kept.
        try store.setSummaryTemplate(rel, "Deleted since")
        _ = try await draftSummary(config, meeting: rel, only: .summary)
        #expect(asked().hasSuffix("Write in Italian.\n" + summaryTimesFormat))
        _ = try await draftSummary(config, meeting: rel, only: .summary, template: .picked("Empty"))
        #expect(asked().hasSuffix("Write in Italian.\n" + summaryTimesFormat))
        try writeRegenerated(.summary, plain, config: config, meeting: rel, previous: plain.summary, template: .picked("Empty"))
        #expect(try store.read(rel).meta.template == nil)
    }

    /// Change Summary…: the model is given the transcript, your notes, the summary as it stands and
    /// what was asked, and what it sends back takes the summary's place and nothing else's.
    @Test func changeSummaryByAsking() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        let edited = "## Launch\n- Jane Doe ships on Friday (confirmed by mail).\n"
        try meetings.write(rel, .transcript, "**[00:00] John Doe:** Morning. Jane, what did we agree for the launch?\n\n**[00:04] Jane Doe:** A budget of 4,000 pounds, and I ship on Friday.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"2026-11-09T10:00:00.000Z","participants":["John Doe","Jane Doe"]}"#)
        try meetings.write(rel, .notes, "- [00:03] Launch budget\n")
        try meetings.write(rel, .summary, edited)
        try meetings.write(rel, .todo, "- [x] Book a room — John Doe\n")
        try meetings.write(rel, .draft, "## For the team\n- Friday.\n")
        // Everything in the meeting's folder but its summary, a file Oatcake doesn't write among them.
        let folder = meetings.root.appendingPathComponent(rel)
        try "Kept beside the meeting.\n".write(to: folder.appendingPathComponent("chapters.md"), atomically: true, encoding: .utf8)
        func others() throws -> [String: String] {
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0 != MeetingFile.summary.rawValue }
            return Dictionary(uniqueKeysWithValues: try names.map { ($0, try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8)) })
        }
        let before = try others()
        #expect(before.count == 6)
        let server = try await StandIn.model { _ in
            "Here is the summary with the budget added.\n\n## Launch\n- Jane Doe ships on Friday (confirmed by mail).\n- The budget is 4,000 pounds, as she said.\n"
        }
        var config = server.config
        config.outputDir = meetings.root.path
        config.jargon = ["WooCommerce"]
        config.llm.own.reasoningControl = .ollama
        let store = Meetings(root: meetings.root)

        let change = try await changeSummary(config, meeting: rel, request: "  Add the numbers we agreed.  ")
        // Cleaned up as a written summary is: from its first heading, and everyone they/them.
        let changed = "## Launch\n- Jane Doe ships on Friday (confirmed by mail).\n- The budget is 4,000 pounds, as they said.\n"
        #expect(change == SummaryChange(summary: changed, wholeTranscript: true))
        let sent = try #require(server.requests.first).messages.user
        #expect(sent.hasPrefix("Meeting: Weekly sync\nParticipants: John Doe, Jane Doe\n") && sent.contains("WooCommerce"))
        #expect(sent.contains("John Doe's own notes ([mm:ss] is the time into the call):\n- [00:03] Launch budget\n\n"))
        #expect(sent.contains("Transcript ([mm:ss] is the time into the call):\n**[00:00] John Doe:** Morning.") && sent.contains("A budget of 4,000 pounds, and I ship on Friday.\n\n"))
        #expect(sent.hasSuffix("The summary as it stands:\n\(edited.trimmed)\n\n\(changeTask)\n\(changeTimesFormat)\n\nThe change asked for: Add the numbers we agreed."))
        #expect(changeTask.contains("only that change") && changeTask.contains("same '## ' headings") && changeTask.contains("Do not list action items"))
        // The summary's reasoning switch.
        #expect(server.requests[0].json["reasoning_effort"] as? String == "medium")
        // Nothing is written until the app puts it in place, as Regenerate does: the summary, and only that.
        #expect(try store.read(rel).summary == edited)
        try writeRegenerated(.summary, change.draft, config: config, meeting: rel, previous: edited)
        #expect(try store.read(rel).summary == changed)
        #expect(try others() == before)

        // Edited while the model was at it: the summary as it was edited stays.
        try store.write(rel, .summary, "## Launch\n- Typed meanwhile.\n")
        #expect(throws: OatcakeError("The summary was changed while a new one was being written.")) {
            try writeRegenerated(.summary, change.draft, config: config, meeting: rel, previous: changed)
        }
        #expect(try store.read(rel).summary == "## Launch\n- Typed meanwhile.\n")

        // A summary that opens with words of your own keeps them: nothing before its first heading is
        // taken off, only a code fence around the lot.
        let opening = "Written up for the board.\n\n## Launch\n- Friday.\n"
        try store.write(rel, .summary, opening)
        let fenced = try await StandIn.model { _ in "```markdown\nWritten up for the board.\n\n## Launch\n- Friday, for 4,000 pounds.\n```" }
        config.llm = fenced.config.llm
        config.llm.own.reasoningControl = .ollama
        config.llm.reasoning.summary = false
        let kept = try await changeSummary(config, meeting: rel, request: "Add the budget")
        #expect(kept.summary == "Written up for the board.\n\n## Launch\n- Friday, for 4,000 pounds.\n")
        #expect(fenced.requests[0].json["reasoning_effort"] as? String == "none")
    }

    /// Nothing asked for, or no summary to change: refused before the model is asked. A request that
    /// fails, or a reply with nothing in it, leaves the summary as it was.
    @Test func changeSummaryRefusedOrFailed() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, "**[00:00] John Doe:** We agreed to ship on Friday.\n")
        let store = Meetings(root: meetings.root)
        let server = try await StandIn { _ in StandIn.Response(status: 500, body: Data(#"{"error":{"message":"out of memory"}}"#.utf8)) }
        var config = server.config
        config.outputDir = meetings.root.path

        await #expect(throws: OatcakeError("This meeting has no summary to change.")) {
            try await changeSummary(config, meeting: rel, request: "Shorter")
        }
        try meetings.write(rel, .summary, "## Shipping\n- Friday.\n")
        await #expect(throws: OatcakeError(noChangeAskedMessage)) {
            try await changeSummary(config, meeting: rel, request: " \n ")
        }
        #expect(server.requests.isEmpty)

        await #expect(throws: (any Error).self) { try await changeSummary(config, meeting: rel, request: "Shorter") }
        #expect(server.requests.count == 1)
        // Nothing in it once it's cleaned up.
        let blank = try await StandIn.model { _ in "```\n\n```" }
        config.llm = blank.config.llm
        await #expect(throws: OatcakeError("The model returned an empty summary.")) {
            try await changeSummary(config, meeting: rel, request: "Shorter")
        }
        #expect(blank.requests.count == 1)
        #expect(try store.read(rel).summary == "## Shipping\n- Friday.\n")
    }

    /// A call too long for the model to take in beside its summary is given as Ask gives one: the
    /// parts of the transcript nearest what was asked, and the change says so.
    @Test func changeSummaryOfLongCall() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-09 1000 Planning"
        let line = "**[00:00] Jane Doe:** " + String(repeating: "We went through the plan for the quarter in detail. ", count: 12)
        var turns = Array(repeating: line, count: 200)
        turns[150] = "**[50:00] John Doe:** The zebra budget is 4,000 pounds."
        try meetings.write(rel, .transcript, turns.joined(separator: "\n\n") + "\n", meta: #"{"title":"Planning","participants":["John Doe","Jane Doe"]}"#)
        try meetings.write(rel, .summary, "## Plan\n- Agreed.\n")
        let server = try await StandIn.model { _ in "## Plan\n- Agreed, with a zebra budget of 4,000 pounds.\n" }
        var config = server.config
        config.outputDir = meetings.root.path

        // No window set for a server of your own: 32,768 tokens, which this call is longer than.
        let change = try await changeSummary(config, meeting: rel, request: "Add the zebra budget")
        #expect(change == SummaryChange(summary: "## Plan\n- Agreed, with a zebra budget of 4,000 pounds.\n", wholeTranscript: false))
        let sent = try #require(server.requests.first).messages.user
        #expect(sent.contains("these are the parts nearest the request):\n") && sent.contains("The zebra budget is 4,000 pounds."))
        #expect(LocalModels.tokens(in: sent) + replyTokens < 32_768)
        // With room for all of it, it's given whole.
        config.llm.own.context = 131_072
        #expect(try await changeSummary(config, meeting: rel, request: "Add the zebra budget").wholeTranscript)
        #expect(server.requests[1].messages.user.contains("Transcript ([mm:ss] is the time into the call):\n"))
    }

    @Test func recordingTemplateSurvivesReloadAndIsUsedForTheFirstSummary() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let recordings = meetings.root.appendingPathComponent(".recordings")
        let server = try await StandIn.model { _ in "## Decisions\nShip on Friday.\n" }
        var config = server.config
        config.outputDir = meetings.root.path
        config.keepAudio = true
        config.todosEnabled = false
        config.summaryInstructions = "Use the standard format."
        config.summaryTemplates = [SummaryTemplate(name: "Weekly update", instructions: "List decisions first.")]
        let store = Meetings(root: meetings.root)

        func saveCall(_ id: String, started: String, template: String?) throws -> String {
            let dir = recordings.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let call = CallInfo(title: "Weekly sync", folder: "", startedAt: started, summaryTemplate: template)
            try writeAtomic(dir.appendingPathComponent("call.json"), try encodeJSON(call))
            let analysis = Analysis(title: call.title, startedAt: started, endedAt: started,
                                    lines: [Line(speaker: me, start: 1, end: 3, text: "Ship on Friday.")],
                                    speakers: [], echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: nil)
            try writeAtomic(dir.appendingPathComponent("analysis.json"), try encodeJSON(analysis))
            let recording = try #require(Recordings.get(id, recordings: recordings))
            #expect(recording.summaryTemplate == template)
            return try saveMeeting(config, recording, decisions: [:], folder: "", data: recordings)
        }

        let first = try saveCall("first", started: "2026-11-10T14:00:00Z", template: "Weekly update")
        #expect(try store.read(first).summary.isEmpty)
        #expect(try store.read(first).meta.template == "Weekly update")
        // Not started from a recurring calendar event: there's no series to keep.
        #expect(!readText(store.root.appendingPathComponent(first).appendingPathComponent("meeting.json")).contains("series"))
        #expect(latestMeeting(titled: "Weekly Sync!", in: store.tree())?.summaryTemplate == "Weekly update")
        // What a recording of the next "Weekly sync" starts with, whichever way it's started: the
        // last one's template, unless that has gone from Settings since, or nothing has been read.
        #expect(suggestedSummaryTemplate(for: "Weekly Sync!", in: store.tree(), config: config) == "Weekly update")
        #expect(suggestedSummaryTemplate(for: "Weekly Sync!", in: store.tree(), config: with(config) { $0.summaryTemplates = [] }) == nil)
        #expect(suggestedSummaryTemplate(for: "Another call", in: store.tree(), config: config) == nil)
        #expect(suggestedSummaryTemplate(for: "Weekly sync", in: nil, config: config) == nil)
        try await writeSummary(config, meeting: first)
        #expect(server.requests.last?.messages.user.hasSuffix("List decisions first.\n" + summaryTimesFormat) == true)

        let second = try saveCall("second", started: "2026-11-17T14:00:00Z", template: nil)
        let latest = try #require(latestMeeting(titled: "Weekly Sync!", in: store.tree()))
        #expect(latest.path == second && latest.summaryTemplate == nil)
        #expect(suggestedSummaryTemplate(for: "Weekly sync", in: store.tree(), config: config) == nil)
        try await writeSummary(config, meeting: second)
        #expect(server.requests.last?.messages.user.hasSuffix("Use the standard format.\n" + summaryTimesFormat) == true)
    }

    /// A server of your own is sent as much of a call at once as its context holds, as you've set it:
    /// a long call that fits goes in one request, a smaller window splits it sooner, and with none set
    /// it's split as before. The prompt's own words and the room for the reply count against it too.
    @Test func ownServerContextDecidesParts() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-09 1000 Planning"
        let line = "**[00:00] Jane Doe:** " + String(repeating: "We went through the plan for the quarter in detail. ", count: 12)
        let transcript = Array(repeating: line, count: 200).joined(separator: "\n\n") + "\n"
        try meetings.write(rel, .transcript, transcript, meta: #"{"title":"Planning","startedAt":"2026-11-09T10:00:00.000Z","participants":["Jane Doe"]}"#)
        let server = try await StandIn.model { $0.json["response_format"] == nil ? "## Plan\n- Agreed.\n" : #"{"todos":[]}"# }
        var config = server.config
        config.outputDir = meetings.root.path
        let size = LocalModels.tokens(in: transcript)
        #expect(size > 32_768 && size < 65_536)

        var parts: [Int] = []
        for context in [nil, 65_536, 16_384, size + 1_000, size + replyTokens + 3_000] {
            config.llm.own.context = context
            let before = server.requests.count
            _ = try await draftSummary(config, meeting: rel)
            let summaries = server.requests[before...].filter { $0.json["response_format"] == nil && $0.messages.user.contains("Transcript ([mm:ss]") }
            parts.append(summaries.count)
        }
        // None set: 32,768, so two parts. Room for the whole call: one. A small window: more parts.
        // Just bigger than the call, with no room for the instructions and the reply: still two.
        #expect(parts[0] == 2 && parts[1] == 1 && parts[2] > parts[0] && parts[3] == 2 && parts[4] == 1)
    }

    /// The room a summary's requests need is what each one sends: the head once, with the transcript,
    /// and one task (each request has its own), with room for the reply and some to spare. A call
    /// that fits a window that way is sent in one request, where counting the head twice and both
    /// tasks split it, and no request needs more than the window.
    @Test func eachRequestCountedAsItIsSent() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-09 1000 Planning"
        let server = try await StandIn.model { $0.json["response_format"] == nil ? "## Plan\n- Agreed.\n" : #"{"todos":[]}"# }
        var config = server.config
        config.outputDir = meetings.root.path
        let window = 16_384
        config.llm.own.context = window
        // What the room was before: the head and both tasks, then the reply's room and 200 to spare.
        let head = "Meeting: Planning\nParticipants: Jane Doe"
        let before = window - (LocalModels.tokens(in: head + config.summaryTask + "\n" + summaryTimesFormat + config.todosTask) + replyTokens + 200)
        // A call (about 40 minutes) just too long for that: it was split in two.
        var turns: [String] = []
        while splitTranscript(turns.joined(separator: "\n\n"), tokens: before).count < 2 {
            turns.append("**[\(clock(Double(turns.count) * 30))] Jane Doe:** Turn \(turns.count). " + String(repeating: "We went through the plan for the quarter. ", count: 6))
        }
        try meetings.write(rel, .transcript, turns.joined(separator: "\n\n") + "\n", meta: #"{"title":"Planning","participants":["Jane Doe"]}"#)

        _ = try await draftSummary(config, meeting: rel)
        let summaries = server.requests.filter { $0.json["response_format"] == nil }
        #expect(summaries.count == 1 && summaries[0].messages.user.contains(turns.last!))
        // The summary, the to-dos and the chapters, each with the reply's room and 200 to spare.
        #expect(server.requests.count == 3)
        for request in server.requests {
            let (system, user) = request.messages
            let reply = try #require(request.json["max_tokens"] as? Int)
            #expect(LocalModels.tokens(in: system) + LocalModels.tokens(in: user) + reply + 200 <= window)
        }
    }

    /// The request that joins a long call's notes on each part is sized as the others are: the system
    /// message and the prompt it sends, with room for the reply and 200 to spare. Sized without the
    /// system message and the 200, the window started for one of Oatcake's own models could be too
    /// small for it.
    @Test func joiningThePartsIsSizedAsTheOthersAre() {
        let join = joinRequest(head: "Meeting: Planning\nParticipants: Jane Doe", notes: ["## This quarter\n- Agreed. [00:30]", "## Next quarter\n- Agreed. [40:00]"],
                               task: defaultSummaryInstructions + "\n" + mergeTimesFormat, room: replyTokens)
        #expect(join.messages.map(\.role) == ["system", "user"])
        #expect(join.messages[1].content.contains("Notes on part 1 of 2:\n## This quarter\n- Agreed. [00:30]\n\nNotes on part 2 of 2:\n## Next quarter"))
        let sent = LocalModels.tokens(in: join.messages[0].content) + LocalModels.tokens(in: join.messages[1].content)
        #expect(join.tokens == sent + replyTokens + 200)
    }

    /// One sum for every request's share of the window, coming to what each one's own did: a summary's
    /// and the joining of its parts' (the system message and the prompt, 200 to spare), and Ask's, a
    /// question's during a call and a brief's (their fixed texts as one, 300). A draft for sharing, a
    /// change to a summary and the names for voices left out their system message, and come to that
    /// much more.
    @Test func windowsShareIsWhatItWas() {
        let tokens = LocalModels.tokens(in:)
        let system = "You write meeting notes from a call's transcript.", prompt = String(repeating: "We went through the plan. ", count: 41)
        for room in [replyTokens, 16_384, 32_768] {
            #expect(windowTokens(for: system, prompt, reply: room) == tokens(system) + tokens(prompt) + room + 200)
            #expect(windowTokens(for: system + prompt, reply: room, spare: 300) == tokens(system + prompt) + room + 300)
            #expect(windowTokens(for: system, prompt, reply: room) - (tokens(prompt) + room + 200) == tokens(system))
        }
    }

    /// To-dos turned off: only the summary is asked for, and the meeting's todo.md is left as it was.
    @Test func noTodosWhenTurnedOff() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, "**[00:00] John:** I will ship it on Friday.\n")
        try meetings.write(rel, .todo, "- [x] Saved before — John\n")
        let server = try await StandIn.model { request in
            request.json["response_format"] == nil
                ? "## Shipping\n- Friday.\n"
                : #"{"todos":[{"task":"ship it","owner":"John","due":"Friday","at":"[00:00]"}]}"#
        }
        var config = server.config
        config.outputDir = meetings.root.path
        config.todosEnabled = false
        try await writeSummary(config, meeting: rel)
        #expect(server.requests.count == 1 && server.requests[0].json["response_format"] == nil)
        let files = try Meetings(root: meetings.root).read(rel)
        #expect(files.summary == "## Shipping\n- Friday.\n" && files.todo == "- [x] Saved before — John\n")
        // Regenerate to-dos (hidden while they're off) still asks for them if it's asked.
        _ = try await draftSummary(config, meeting: rel, only: .todos)
        #expect(server.requests.count == 2 && server.requests[1].json["response_format"] != nil)
    }

    /// What comes back from the model as a summary, to-dos, a draft for sharing or an answer calls
    /// everyone they/them: its he and she are guesses from a name.
    @Test func everyoneIsThey() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, "**[00:00] Andrea Doe:** I'm travelling next week.\n",
                           meta: #"{"title":"Weekly sync","participants":["John Smith","Andrea Doe"]}"#)
        let server = try await StandIn.model { request in
            request.json["response_format"] == nil
                ? "## Travel\n- Andrea Doe is travelling next week, so she is offline.\n- John Smith said he would cover.\n"
                : #"{"todos":[{"task":"Send him the plan","owner":"Andrea Doe","due":null,"at":"00:00"}]}"#
        }
        var config = server.config
        config.outputDir = meetings.root.path
        try await writeSummary(config, meeting: rel)
        let draft = try await draftForSharing(config, meeting: rel)
        let answer = try await OatcakeCore.ask(config, meeting: rel, question: "Who is travelling?")
        let neutral = "## Travel\n- Andrea Doe is travelling next week, so they are offline.\n- John Smith said they would cover.\n"
        let saved = try Meetings(root: meetings.root).read(rel)
        #expect(saved.summary == neutral && draft == neutral && answer == neutral.trimmed)
        #expect(saved.todo == "- [ ] Send them the plan — Andrea Doe — [00:00]\n")
    }

    /// A to-do's time past the last line of the transcript is one the model made up: it's left out and
    /// the to-do stays. One within the call stays as it is, whether or not a line starts at it.
    @Test func todoTimesPastTheCallAreLeftOut() async throws {
        let transcript = "**[00:00] John Doe:** Morning.\n\n**[29:10] Jane Doe:** I will send the deck.\n"
        let todos = ["- [ ] Send the deck — Jane Doe — [29:10]", "- [ ] Book the room — [12:34]", "- [ ] Call the venue — John Doe — due Friday — [45:00]", "- [ ] Plan [45:00] slots"]
        #expect(todosWithinCall(todos, transcript) == [todos[0], todos[1], "- [ ] Call the venue — John Doe — due Friday", todos[3]])
        // No times to go by (some imports): any the model gives is made up.
        #expect(todosWithinCall([todos[0]], "Morning. I will send the deck.") == ["- [ ] Send the deck — Jane Doe"])

        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "Team/2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, transcript)
        let server = try await StandIn.model { _ in #"{"todos":[{"task":"Send the deck","owner":"Jane Doe","due":null,"at":"45:00"}]}"# }
        var config = server.config
        config.outputDir = meetings.root.path
        #expect(try await draftSummary(config, meeting: rel, only: .todos).todo == "- [ ] Send the deck — Jane Doe\n")
    }

    @Test func summaryPieces() {
        // Anything before the first heading goes, and a code fence around the lot.
        #expect(summaryBody("Sure!\n\n## Launch\n- Done.\n") == "## Launch\n- Done.")
        #expect(summaryBody("```markdown\n## Launch\n- Done.\n```") == "## Launch\n- Done.")
        #expect(summaryBody("Three points, as asked.") == "Three points, as asked.")
        // To-dos: what the model didn't know is left out, however it said so.
        let lines = todoLines(#"Here: {"todos":[{"task":"email Joe Bloggs the figures","owner":"John","due":"none","at":"1:02:03"},{"task":"","owner":"Jane","due":null,"at":null},{"task":"Review — the plan","owner":"N/A","due":"Fri, Oct 30","at":"soon"}]}"#)
        #expect(lines == ["- [ ] Email Joe Bloggs the figures — John — [1:02:03]", "- [ ] Review, the plan — due Fri, Oct 30"])
        // A line break the model put in one stays inside it: a line of todo.md is a whole to-do.
        let broken = todoLines(#"{"todos":[{"task":"send the deck\nto finance","owner":"Jane\nSmith","due":"Fri,\r\nOct 30","at":"12:34"}]}"#)
        #expect(broken == ["- [ ] Send the deck to finance — Jane Smith — due Fri, Oct 30 — [12:34]"])
        // No to-dos is an answer; a reply that isn't the JSON asked for is no answer at all.
        #expect(todoLines(#"{"todos":[]}"#) == [] && todoLines("no JSON here") == nil)
        // A long call is cut between turns, and nothing is lost or repeated.
        let turns = (0..<40).map { "**[\(clock(Double($0) * 30))] Jane:** " + String(repeating: "word ", count: 60).trimmed }
        let whole = turns.joined(separator: "\n\n")
        let parts = splitTranscript(whole, tokens: 800)
        #expect(parts.count > 3 && parts.joined(separator: "\n\n") == whole)
        #expect(parts.allSatisfy { LocalModels.tokens(in: $0) <= 800 })
        #expect(splitTranscript(whole, tokens: 100_000) == [whole])
    }

    /// With a server of your own's reasoning switch chosen, each task's Reasoning switch goes with its
    /// own request: the summary's with the summary, the to-dos' with the to-dos.
    @Test func ownServerReasoningPerTask() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-09 1000 Weekly sync"
        try meetings.write(rel, .transcript, "**[00:04] Jane Doe:** I will send the deck on Friday.\n",
                           meta: #"{"title":"Weekly sync","startedAt":"2026-11-09T10:00:00.000Z","participants":["John Doe","Jane Doe"]}"#)
        let server = try await StandIn.model { $0.json["response_format"] == nil ? "## Deck\n- Friday.\n" : #"{"todos":[]}"# }
        var config = server.config
        config.outputDir = meetings.root.path
        config.llm.own.reasoningControl = .ollama
        _ = try await draftSummary(config, meeting: rel)
        // Summaries start with reasoning on and to-dos with it off.
        #expect(server.requests.map { $0.json["reasoning_effort"] as? String } == ["medium", "none"])
        config.llm.reasoning.summary = false
        config.llm.reasoning.todos = true
        _ = try await draftSummary(config, meeting: rel)
        #expect(server.requests[2...].map { $0.json["reasoning_effort"] as? String } == ["none", "medium"])
        // Left to the server: nothing about reasoning is sent, whatever the switches say.
        config.llm.own.reasoningControl = nil
        _ = try await draftSummary(config, meeting: rel)
        #expect(server.requests[4...].allSatisfy { $0.json["reasoning_effort"] == nil && $0.json["chat_template_kwargs"] == nil })
    }
}
