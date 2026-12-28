import Foundation
@testable import OatcakeCore
import Testing

/// Where a summary's points come from: the time each rests on, and your notes under their own heading.
@Suite struct SummarySourcesTests {
    let transcript = "**[00:00] John Doe:** Morning. Jane, where are we with the deck?\n\n**[00:04] Jane Doe:** I will send the deck on Friday.\n\n**[01:05] John Doe:** And the budget is 4,000 pounds.\n"
    let rel = "Team/2026-11-09 1000 Weekly sync"
    let meta = #"{"title":"Weekly sync","startedAt":"2026-11-09T10:00:00.000Z","participants":["John Doe","Jane Doe"]}"#

    /// What the model sends is text from a stranger: a time stays only when a line of the transcript
    /// starts at it. Any other is taken out, and its point is kept where it was.
    @Test func timeIsKeptOnlyAsATranscriptLines() {
        // A line's time, written as the transcript writes it.
        #expect(checkedTimes("- Jane sends the deck on Friday. [0:04]", in: transcript) == "- Jane sends the deck on Friday. [00:04]")
        #expect(checkedTimes("- Agreed. [62:03]", in: transcript + "\n**[1:02:03] Jane Doe:** Agreed.\n") == "- Agreed. [1:02:03]")
        // A second later than a line: not moved back to that line, and the point stays.
        #expect(checkedTimes("- The budget is 4,000 pounds. [01:06]", in: transcript) == "- The budget is 4,000 pounds.")
        // What only held the time goes with it: brackets round it, the dash before it, its space.
        #expect(checkedTimes("- The budget ([09:59]) is 4,000 pounds — [09:59]", in: transcript) == "- The budget is 4,000 pounds")
        #expect(checkedTimes("[09:59] The budget.", in: transcript) == "The budget.")
        // Several in one pair of brackets are each checked.
        #expect(checkedTimes("- Deck and budget. [00:04, 01:05, 02:00]", in: transcript) == "- Deck and budget. [00:04] [01:05]")
        #expect(checkedTimes("- Deck. [00:04–00:09]", in: transcript) == "- Deck. [00:04]")
        // A link's text isn't a time, and a line that loses nothing is left exactly as it is.
        let untouched = "- See [09:59](https://example.com) — and (so) on -"
        #expect(checkedTimes(untouched, in: transcript) == untouched)
        // Change Summary…: a time the summary had already is yours, and stays as you typed it.
        #expect(checkedTimes("- Typed by hand. [0:30]\n- New. [00:31]", in: transcript, keeping: [30]) == "- Typed by hand. [0:30]\n- New.")
        // A transcript without times (some imports) has no line for any time.
        #expect(checkedTimes("- Deck. [00:04]", in: "Jane said the deck goes out on Friday.\n") == "- Deck.")

        #expect(times(in: "- A [00:04] and [1:05, 2:00]\n- B [09:59](x)") == [4, 65, 120])
    }

    /// For people who weren't on the call (Copy and Share with times turned off, a draft for sharing,
    /// a brief), a summary's times come out in every form they're written in, and so does what only
    /// held them, leaving the rest of the line as it was.
    @Test func timesComeOutWithWhatHeldThem() {
        // Plain, an hour in, and made a link of by the window.
        #expect(withoutTimes("## Deck\n- Acme want March. [00:09]\n- Agreed. [1:02:03]\n- Booked. [12:34](oatcake-stamp:12:34)\n")
                == "## Deck\n- Acme want March.\n- Agreed.\n- Booked.\n")
        // Several together: in one pair of brackets, side by side, as a range either way.
        #expect(withoutTimes("- Deck and budget. [00:04, 01:05]") == "- Deck and budget.")
        #expect(withoutTimes("- Pricing [12:34–15:00] took longest.") == "- Pricing took longest.")
        // A time ending one line and one opening the next aren't one group: the lines stay apart.
        #expect(withoutTimes("- Agreed. [00:09]\n[00:10] Jane Doe said yes.") == "- Agreed.\nJane Doe said yes.")
        #expect(withoutTimes("- Pricing. [12:34]–[15:00]; [16:00] and [17:00] [18:00]") == "- Pricing.")
        #expect(withoutTimes("- Pricing ran long. [12:34] to [15:00]") == "- Pricing ran long.")

        // Brackets with nothing else in them, a dash or a comma before it at the end.
        #expect(withoutTimes("- Acme want March ([00:09]).") == "- Acme want March.")
        #expect(withoutTimes("- Acme raised it ([00:09]) and again ( [00:20] ) later.") == "- Acme raised it and again later.")
        // Words are the writer's and stay, even one that only pointed at the time, and so do the
        // brackets round them: the model ends each point with its time, so only a line edited by hand
        // reads this way, and a word left over does less harm than one taken that was meant.
        #expect(withoutTimes("- Look at [12:34] for the detail.") == "- Look at for the detail.")
        #expect(withoutTimes("- The gap between [12:34] and [15:00] was lunch.") == "- The gap between was lunch.")
        #expect(withoutTimes("- Budget (see [01:05]) agreed — [01:05]") == "- Budget (see) agreed")
        #expect(withoutTimes("- Agreed, [00:09].\n- (Jane Doe, [00:10])") == "- Agreed.\n- (Jane Doe)")
        // A to-do keeps its box, owner and due date.
        #expect(withoutTimes("- [ ] Send Acme the deck — Jane Smith — due Fri, Nov 6 — [12:34]\n- [x] Book the room — [00:09]")
                == "- [ ] Send Acme the deck — Jane Smith — due Fri, Nov 6\n- [x] Book the room")
        // A time that opens a line (a note, a chapter) goes with the space or separator after it.
        #expect(withoutTimes("- [00:12] Acme want March\n  - [12:40] Voice 2 to check\n[12:41] Lunch\n1. [12:42] — Venue\n### [12:43] Pricing\n> [12:44]: Quote")
                == "- Acme want March\n  - Voice 2 to check\nLunch\n1. Venue\n### Pricing\n> Quote")
        #expect(withoutTimes("[00:09], Jane Doe said yes.") == "Jane Doe said yes.")

        // What isn't a summary's time stays: in code, a web link's text, a to-do's box, escaped, a
        // clock time, a link to another meeting at a time. A line that loses nothing is left as it is.
        let kept = "- `[12:34]` and ``[0:01]``, [12:34](https://example.com), \\[12:34\\] at 12:34, [Sync](Team/2026-11-05#12:34)\n"
            + "- [ ] Open  — and a dash -\n\n## Carried on at 15:10\n\n```\n[00:09] log line\n```\n"
        #expect(withoutTimes(kept) == kept)
        #expect(withoutTimes("- Pricing `[12:34]` came up. [12:35]") == "- Pricing `[12:34]` came up.")
    }

    /// The window's own text is cut the same way: there a time is a link's text without brackets,
    /// and a list's marker is drawn with a tab after it.
    @Test func timesComeOutOfTheWindowsText() {
        let shown = "•\t12:40 Voice 2 to check\nAcme want March. 00:09\nBudget (01:05) agreed\n◦\tPricing 12:34 15:00"
        let times = ["12:40", "00:09", "01:05", "12:34", "15:00"].map { (shown as NSString).range(of: $0) }
        let out = NSMutableString(string: shown)
        for cut in timeCuts(shown, at: times).reversed() { out.deleteCharacters(in: cut) }
        #expect(out as String == "•\tVoice 2 to check\nAcme want March.\nBudget agreed\n◦\tPricing")
        // A selection that starts at a time.
        #expect(timeCuts("12:40 Voice 2", at: [NSRange(location: 0, length: 5)]) == [NSRange(location: 0, length: 6)])
        #expect(timeCuts("Nothing to cut", at: []).isEmpty)
    }

    /// Your notes go at the end of a summary under their own heading, word for word, and come off
    /// again whole: everything from the heading on, whatever headings the notes have themselves.
    @Test func yourNotesSection() {
        let summary = "## Deck\n- Jane sends it. [00:04]\n"
        let whole = "## Deck\n- Jane sends it. [00:04]\n\n## Your notes\n\n- [00:03] Deck timing\n- Ask about the budget\n"
        #expect(withYourNotes(summary, notes: "- [00:03] Deck timing\n- Ask about the budget\n") == whole)
        #expect(withoutYourNotes(whole) == summary)
        let parts = summaryParts(whole)
        #expect(parts.body == "## Deck\n- Jane sends it. [00:04]\n\n" && parts.body + parts.yourNotes == whole)
        // No notes, no section, and none on a summary with nothing in it; a summary without one comes back as it is.
        #expect(withYourNotes(summary, notes: " \n") == summary)
        #expect(withYourNotes("\n", notes: "- Deck timing\n") == "\n")
        #expect(withoutYourNotes(summary) == summary && summaryParts(summary).yourNotes.isEmpty)

        // Notes with headings of their own, an indented line and blank lines round them.
        let headed = withYourNotes(summary, notes: "\n# Prep\n- Ask about the budget\n\n## During\n\n  - Indented\n\n")
        #expect(headed == "## Deck\n- Jane sends it. [00:04]\n\n## Your notes\n\n# Prep\n- Ask about the budget\n\n## During\n\n  - Indented\n")
        #expect(withoutYourNotes(headed) == summary)
        // The title block older versions opened notes.md with isn't your notes.
        #expect(withYourNotes(summary, notes: "# Weekly sync\n- **Date:** 9 Nov\n\n- Deck timing\n") == "## Deck\n- Jane sends it. [00:04]\n\n## Your notes\n\n- Deck timing\n")

        // The heading restyled by hand is still your notes; under another name it's part of the summary.
        #expect(withoutYourNotes("## Deck\n- A.\n\n### **Your Notes:**\n- Mine\n") == "## Deck\n- A.\n")
        #expect(withoutYourNotes("## Deck\n- A.\n\n## My notes\n- Mine\n") == "## Deck\n- A.\n\n## My notes\n- Mine\n")
        #expect(withoutYourNotes("- Your notes were a help.\n") == "- Your notes were a help.\n")
        #expect(withoutYourNotes("## Your notes\n\n- Only these\n") == "")

        // Renaming speakers changes what's outside the section and nothing in it.
        #expect(outsideYourNotes("## Deck\n- Jane sends it.\n\n## Your notes\n\n- Jane was late\n") { $0.replacingOccurrences(of: "Jane", with: "Jane Doe") }
                == "## Deck\n- Jane Doe sends it.\n\n## Your notes\n\n- Jane was late\n")

        // A section the model headed "Your notes" itself goes, up to its next heading of that level:
        // under that heading are your own words or nothing.
        #expect(withoutNotesSectionOfModels("## Deck\n- A.\n\n## Your notes\n- Reworded.\n### More\n- Reworded too.\n\n## Budget\n- B.\n") == "## Deck\n- A.\n\n## Budget\n- B.\n")
        #expect(withoutNotesSectionOfModels("## Deck\n- A.\n\n### Your notes\n- Reworded.\n") == "## Deck\n- A.\n")
        #expect(withoutNotesSectionOfModels(summary) == summary)
    }

    /// A summary is asked for with each point's time whatever its instructions are (a template of
    /// your own here), comes back with only the times that are a line's, and is written with your
    /// notes as they are at that moment. Regenerate writes the section afresh.
    @Test func summaryIsWrittenWithTimesAndYourNotes() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try meetings.write(rel, .transcript, transcript, meta: meta)
        try meetings.write(rel, .notes, "- [00:03] Deck timing\n")
        let server = try await StandIn.model { _ in
            "## Deck\n- Jane Doe will send the deck on Friday. [0:04]\n- A draft exists already. [00:07]\n\n## Your notes\n- Deck timing came up.\n\n## Budget\n- The budget is 4,000 pounds. [01:05] [12:00]\n"
        }
        var config = server.config
        config.outputDir = meetings.root.path
        config.todosEnabled = false
        config.summaryTemplates = [SummaryTemplate(name: "Mine", instructions: "Write one paragraph, in French.")]
        let store = Meetings(root: meetings.root)

        let draft = try await draftSummary(config, meeting: rel, template: .picked("Mine"))
        let written = "## Deck\n- Jane Doe will send the deck on Friday. [00:04]\n- A draft exists already.\n\n## Budget\n- The budget is 4,000 pounds. [01:05]\n"
        #expect(draft.summary == written)
        #expect(server.requests.count == 1)
        let asked = server.requests[0].messages.user
        #expect(asked.hasSuffix("Write one paragraph, in French.\n" + summaryTimesFormat))
        #expect(summaryTimesFormat.contains("[12:34]") && summaryTimesFormat.contains("no time rather than guess"))
        // The model has the notes to steer by, and is told the section isn't its to write.
        #expect(asked.contains("[00:03] Deck timing") && asked.contains("write a section for them"))
        #expect(!asked.contains("added after the call"))
        // A prep note is from before the call, and a line another app added afterwards (addNote) is
        // said to be that, not taken for prep.
        try meetings.write(rel, .notes, addNote("- Ask about the rota\n- [00:03] Deck timing\n", "Jane booked the room"))
        _ = try await draftSummary(config, meeting: rel, only: .summary)
        let marked = server.requests[1].messages.user
        #expect(marked.contains("[before the call] Ask about the rota") && marked.contains("[added after the call] Jane booked the room"))
        #expect(marked.contains("\"added after the call\" = added later"))

        // Edited while the model wrote: the notes as they are when the summary is written.
        try store.write(rel, .notes, "- [00:03] Deck timing\n- Budget!\n")
        try writeSummary(draft, config: config, meeting: rel)
        let section = "\n## Your notes\n\n- [00:03] Deck timing\n- Budget!\n"
        #expect(try store.read(rel).summary == written + section)
        // Written again over a summary that's there (a save tried twice): still one section, at the end.
        try writeSummary(draft, config: config, meeting: rel)
        #expect(try store.read(rel).summary == written + "\n" + written + section)

        // The section taken out by hand stays out, until Regenerate, which replaces the summary.
        let edited = "## Deck\n- Friday.\n"
        try store.write(rel, .summary, edited)
        try store.write(rel, .notes, "## Prep\n- Ask about the budget\n")
        let again = try await draftSummary(config, meeting: rel, only: .summary)
        // A heading in the notes steers the model too, with no time, as a prep note does.
        #expect(server.requests.last?.messages.user.contains("[before the call] Prep\n[before the call] Ask about the budget") == true)
        #expect(try store.read(rel).summary == edited)
        try writeRegenerated(.summary, again, config: config, meeting: rel, previous: edited)
        #expect(try store.read(rel).summary == written + "\n## Your notes\n\n## Prep\n- Ask about the budget\n")
        // A meeting with no notes has no section.
        try store.write(rel, .notes, "")
        try writeRegenerated(.summary, again, config: config, meeting: rel, previous: try store.read(rel).summary)
        #expect(try store.read(rel).summary == written)

        // A transcript without times (some imports): none are asked for, and none the model gives are kept.
        try store.write(rel, .transcript, "Jane said the deck goes out on Friday.\n")
        let plain = try await draftSummary(config, meeting: rel, only: .summary)
        #expect(server.requests.last?.messages.user.hasSuffix(defaultSummaryInstructions) == true)
        #expect(plain.summary == "## Deck\n- Jane Doe will send the deck on Friday.\n- A draft exists already.\n\n## Budget\n- The budget is 4,000 pounds.\n")
    }

    /// Change Summary…: the model isn't shown the "Your notes" section, so it can't reword it, and
    /// the section goes back exactly as it was, hand edits and all. A time is checked unless the
    /// summary had it already.
    @Test func changeSummaryLeavesYourNotesAndYourTimes() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        try meetings.write(rel, .transcript, transcript, meta: meta)
        try meetings.write(rel, .notes, "- [00:03] Deck timing\n")
        // The section as it was edited by hand since, and a time typed by hand that no line starts at.
        let section = "## Your notes\n\n- [00:03] Deck timing\n- Added by hand later\n"
        let body = "## Deck\n- Jane Doe will send the deck on Friday. [00:04]\n- Checked by mail. [00:30]\n"
        let before = body + "\n\n" + section
        try meetings.write(rel, .summary, before)
        let server = try await StandIn.model { _ in
            body + "- The budget is 4,000 pounds. [01:05]\n- It was agreed quickly. [01:07]\n\n## Your notes\n- Deck timing, as the model would put it.\n"
        }
        var config = server.config
        config.outputDir = meetings.root.path
        let store = Meetings(root: meetings.root)

        let change = try await changeSummary(config, meeting: rel, request: "Add the budget")
        let changed = body + "- The budget is 4,000 pounds. [01:05]\n- It was agreed quickly.\n\n\n" + section
        #expect(change.summary == changed)
        let sent = try #require(server.requests.first).messages.user
        // Your notes as notes, and the summary without its copy of them.
        #expect(sent.contains("John Doe's own notes ([mm:ss] is the time into the call):\n- [00:03] Deck timing\n\n"))
        #expect(sent.contains("The summary as it stands:\n\(body)\n\(changeTask)\n\(changeTimesFormat)\n\n"))
        #expect(!sent.contains("Your notes") && !sent.contains("Added by hand later"))
        // Put in place as it is: notes.md, changed since, isn't copied in again.
        try store.write(rel, .notes, "- Changed since\n")
        try writeRegenerated(.summary, change.draft, config: config, meeting: rel, previous: before)
        #expect(try store.read(rel).summary == changed)

        // Sent back as it was, the summary is the file as it was.
        let same = try await StandIn.model { _ in body }
        config.llm = same.config.llm
        try store.write(rel, .summary, before)
        #expect(try await changeSummary(config, meeting: rel, request: "Shorter").summary == before)
        // A section taken out by hand isn't put back, and a time the summary didn't have is checked.
        try store.write(rel, .summary, "## Deck\n- Friday.\n")
        #expect(try await changeSummary(config, meeting: rel, request: "Longer").summary
                == "## Deck\n- Jane Doe will send the deck on Friday. [00:04]\n- Checked by mail.\n")
        // Nothing but your notes: there's no summary for the model to change.
        try store.write(rel, .summary, section)
        await #expect(throws: OatcakeError("This meeting has no summary to change.")) {
            try await changeSummary(config, meeting: rel, request: "Shorter")
        }
        #expect(same.requests.count == 2)
    }

    /// A change to a summary leaves the reply its room and 200 to spare with everything it sends
    /// counted, the system message too, however nearly the call fills the window: here calls a few
    /// words longer each time, from one given whole to one too long for that. The system message
    /// wasn't counted, so the longest given whole took it out of the spare.
    @Test func changeCountsTheSystemMessage() async throws {
        let meetings = TestMeetings()
        defer { meetings.remove() }
        let rel = "2026-11-09 1000 Planning"
        try meetings.write(rel, .summary, "## Plan\n- Agreed.\n", meta: #"{"title":"Planning","participants":["Jane Doe"]}"#)
        let server = try await StandIn.model { _ in "## Plan\n- Agreed.\n" }
        var config = server.config
        config.outputDir = meetings.root.path
        let window = 16_384
        config.llm.own.context = window
        var whole = Set<Bool>()
        let turns = (0..<39).map { "**[\(clock(Double($0) * 60))] Jane Doe:** " + String(repeating: "plan ", count: 120) }
        for words in stride(from: 0, to: 400, by: 10) {
            try meetings.write(rel, .transcript, (turns + ["**[39:00] Jane Doe:** Agreed." + String(repeating: " plan", count: words)]).joined(separator: "\n\n") + "\n")
            whole.insert(try await changeSummary(config, meeting: rel, request: "Shorter").wholeTranscript)
            let (system, user) = try #require(server.requests.last).messages
            // The words over the transcript come out of the 200.
            let heading = LocalModels.tokens(in: String(user[try #require(user.range(of: "Transcript (")).lowerBound...].prefix { $0 != "\n" }))
            #expect(windowTokens(for: system, user, reply: replyTokens) <= window + heading + 5, "\(words) words")
        }
        #expect(whole == [true, false])
    }
}
