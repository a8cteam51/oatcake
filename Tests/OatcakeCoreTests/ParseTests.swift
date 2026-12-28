import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct ParseTests {
    @Test func todos() {
        let md = "- [ ] Send the deck — Jane — due Fri, Nov 6 — [12:34]\n- [x] Book room\nnot a todo\n* [X] Done — John"
        let todos = parseTodos(md)
        #expect(todos.count == 3)
        #expect(todos[0] == Todo(line: 0, done: false, text: "Send the deck", owner: "Jane", due: "Fri, Nov 6", stamp: "12:34"))
        #expect(todos[1].done && todos[1].text == "Book room")
        #expect(todos[2].line == 3 && todos[2].owner == "John")
        #expect(toggleTodo(md, line: 0).hasPrefix("- [x] Send the deck"))
        #expect(toggleTodo(md, line: 1).contains("- [ ] Book room"))
        // By what it says, when the file has changed since the list on screen was read: the line it was on is someone else's now.
        let shifted = "- [ ] New first\n" + md
        #expect(toggleTodo(shifted, todos[0]) == "- [ ] New first\n- [x] Send the deck — Jane — due Fri, Nov 6 — [12:34]\n- [x] Book room\nnot a todo\n* [X] Done — John")
        #expect(toggleTodo(shifted, with(todos[1]) { $0.text = "Gone since" }) == nil)
        // A spaced dash in the task itself: only the last piece that isn't a field is the owner.
        let dashed = parseTodos("- [ ] Compare A — B pricing — John — due Fri, Nov 6 — [01:15]\n- [ ] Compare A — B pricing — due Fri\n")
        #expect(dashed[0] == Todo(line: 0, done: false, text: "Compare A — B pricing", owner: "John", due: "Fri, Nov 6", stamp: "01:15"))
        #expect(dashed[1].text == "Compare A" && dashed[1].owner == "B pricing")
    }

    @Test func typedTodos() {
        #expect(typedTodo("Send the deck - due Fri, Nov 6", owner: "John") == "Send the deck — John — due Fri, Nov 6")
        #expect(typedTodo("Send the deck - Jane - due Fri, Nov 6", owner: "John") == "Send the deck — Jane — due Fri, Nov 6")
        // The task keeps a dash of its own, as it was typed.
        let typed = typedTodo("Send the deck - draft two -- Jane - due Fri", owner: "John")
        #expect(typed == "Send the deck - draft two — Jane — due Fri")
        #expect(parseTodos("- [ ] \(typed)").first.map { [$0.text, $0.owner, $0.due] } == ["Send the deck - draft two", "Jane", "Fri"])
        #expect(typedTodo("Send the deck") == "Send the deck" && typedTodo("Send the deck", owner: "") == "Send the deck")
        #expect(typedTodo("  Call Jane — [12:34]  ", owner: "John") == "Call Jane — John — [12:34]")
        #expect(addTodo("- [ ] One\n\n", "Two") == "- [ ] One\n- [ ] Two\n")
        #expect(addTodo("", "Two") == "- [ ] Two\n")
    }

    /// A to-do ticked over MCP, known by its text and, if given, its owner. Asking twice doesn't tick
    /// it back, and nil when there's none.
    @Test func markedTodos() throws {
        let md = "- [ ] Send the deck — Jane Smith\n- [ ] Send the deck — John Doe\n- [ ] Send the deck\n- [ ] Book room\n"
        #expect(try markTodo(md, text: "Book room", done: true) == md.replacingOccurrences(of: "[ ] Book", with: "[x] Book"))
        #expect(try markTodo("- [x] Book room\n", text: "Book room", done: true) == "- [x] Book room\n")
        #expect(try markTodo("- [x] Book room\n", text: "Book room", done: false) == "- [ ] Book room\n")
        #expect(try markTodo(md, text: "Send the", done: true) == nil && markTodo("", text: "Book room", done: true) == nil)

        // Whose it is tells them apart, however it's spelt; "" is the one that's nobody's.
        let johns = try #require(try markTodo(md, text: "Send the deck", owner: "John Doe", done: true))
        #expect(johns == md.replacingOccurrences(of: "[ ] Send the deck — John", with: "[x] Send the deck — John"))
        #expect(try markTodo(johns, text: "Send the deck", owner: "John Doe", done: true) == johns)
        #expect(try markTodo(md, text: "Send the deck", owner: "john doe", done: true) == johns)
        #expect(try markTodo(md, text: "Send the deck", owner: "", done: true) == md.replacingOccurrences(of: "[ ] Send the deck\n", with: "[x] Send the deck\n"))
        #expect(try markTodo(md, text: "Send the deck", owner: "Joe Bloggs", done: true) == nil)
        // As it's written first: a note in brackets can be all that tells two owners apart.
        let noted = "- [ ] Send the deck — Jane Doe\n- [ ] Send the deck — Jane Doe (Acme)\n"
        #expect(try markTodo(noted, text: "Send the deck", owner: "Jane Doe (Acme)", done: true) == "- [ ] Send the deck — Jane Doe\n- [x] Send the deck — Jane Doe (Acme)\n")
    }

    /// Several to-dos that `tick_todo` can't tell apart: none is ticked and they're listed, unless
    /// there's no choice to make.
    @Test func markedTodosAskWhichOne() throws {
        func problem(_ md: String, owner: String? = nil, done: Bool = true) -> String? {
            do { _ = try markTodo(md, text: "Send the deck", owner: owner, done: done); return nil } catch { return error.localizedDescription }
        }
        // One of them ticked already doesn't mean the other was meant.
        let md = "- [x] Send the deck — Jane Smith — due Friday\n- [ ] Send the deck — John Doe\n- [ ] Send the deck\n"
        let asked = try #require(problem(md))
        #expect(asked.contains("nothing was ticked") && asked.contains("give its owner"))
        #expect(asked.contains("""
            - Send the deck; owner: Jane Smith; due: Friday; ticked
            - Send the deck; owner: John Doe; no due date; open
            - Send the deck; no owner; no due date; open
            """))
        #expect(try #require(problem(md, done: false)).contains("nothing was unticked"))
        // One person's, due on two days: their owner doesn't tell them apart, so it isn't asked for.
        let twice = "- [ ] Send the deck — Jane Smith — due Friday\n- [ ] Send the deck — Jane Smith — due 6 Nov\n"
        let same = try #require(problem(twice, owner: "Jane Smith"))
        #expect(same.contains("due: 6 Nov") && !same.contains("give its owner") && same.contains("in Oatcake"))
        // Every one is as asked already: nothing to do, and nothing to ask.
        let done = "- [x] Send the deck — Jane Smith\n- [x] Send the deck — John Doe\n"
        #expect(try markTodo(done, text: "Send the deck", done: true) == done)

        // The same in every field: a done one beside it (the same thing to do as last month) leaves
        // one to tick, and asked again there's none.
        let again = "- [x] Send the deck — John Doe\n- [ ] Send the deck — John Doe\n"
        let ticked = "- [x] Send the deck — John Doe\n- [x] Send the deck — John Doe\n"
        #expect(try markTodo(again, text: "Send the deck", done: true) == ticked && markTodo(ticked, text: "Send the deck", done: true) == ticked)
        // Two of them still open: ticking one would tick the other when asked again.
        #expect(try #require(problem(again.replacingOccurrences(of: "[x]", with: "[ ]"))).contains("in Oatcake"))
    }

    /// Whether a to-do is ticked in its file now, for saying what a tick did: ⌘Z is given the to-do as
    /// it was before the tick.
    @Test func tickedNow() throws {
        let md = "- [ ] Book room\n- [ ] Send the deck — Jane\n", todo = parseTodos(md)[1]
        let ticked = try #require(toggleTodo(md, todo))
        #expect(isTicked(ticked, todo) == true)
        #expect(isTicked(try #require(toggleTodo(ticked, todo)), todo) == false)
        #expect(isTicked("- [ ] Book room\n", todo) == nil)
    }

    /// The due date in the examples of a to-do to type: always one that's read as a date, a week away,
    /// on any day of the year, on your own list and in a meeting that day.
    @Test func exampleDueDates() throws {
        let start = try #require(gregorian.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12)))
        #expect(exampleDue(now: start) == "8 Jan")
        for day in 0..<731 {
            let now = try #require(gregorian.date(byAdding: .day, value: day, to: start))
            let due = exampleDue(now: now)
            #expect(dueDate(due, meetingDate: now) == gregorian.date(byAdding: .day, value: 7, to: gregorian.startOfDay(for: now)), "\(due)")
        }
    }

    /// A line added to the notes after the call, by another app: at the end, marked "[added]" where a
    /// time would be, so it isn't taken for a prep note.
    @Test func addedNotes() {
        #expect(addNote("- [03:09] Budget agreed\n\n", " Ask about the rota ") == "- [03:09] Budget agreed\n- [added] Ask about the rota\n")
        #expect(addNote("", "Ask about the rota") == "- [added] Ask about the rota\n")
        #expect(parseNotes(addNote("- Prep question\n- [03:09] Budget agreed", "Ask about the rota")) == [
            NoteLine(stamp: nil, text: "Prep question"), NoteLine(stamp: "03:09", text: "Budget agreed"),
            NoteLine(stamp: nil, text: "Ask about the rota", added: true),
        ])
        // Only the mark itself: another word in brackets is the note's own.
        #expect(parseNotes("- [Added] Mine\n- [added later] Mine too\n") == [NoteLine(stamp: nil, text: "[Added] Mine"), NoteLine(stamp: nil, text: "[added later] Mine too")])
    }

    /// A to-do edited from the To-dos page: found as a tick finds it, its box kept, and typed back the way it was written.
    @Test func editedTodos() {
        let md = "- [ ] New first\n- [x] Send the deck — Jane — due Fri, Nov 6 — [12:34]\n"
        let todo = parseTodos(md)[1]
        // Read before "New first" was put above it.
        #expect(editTodo(md, with(todo) { $0.line = 0 }, to: " Send the slides — Jane ") == "- [ ] New first\n- [x] Send the slides — Jane\n")
        #expect(editTodo(md, todo, to: nil) == "- [ ] New first\n")
        #expect(editTodo(md, with(todo) { $0.text = "Gone since" }, to: "x") == nil)
        #expect(typedForm(todo) == "Send the deck - Jane - due Fri, Nov 6 - [12:34]")
        #expect(parseTodos("- [ ] " + typedTodo(typedForm(todo))).first.map { [$0.text, $0.owner, $0.due, $0.stamp] } == ["Send the deck", "Jane", "Fri, Nov 6", "12:34"])
    }

    /// A to-do being edited on the To-dos page stays the one it was opened on when its list is read
    /// again. A line above it taken out of the file outside Oatcake moves it up a line, and the to-do
    /// under it takes the line it was on: that one isn't it.
    @Test func editedTodoStaysTheOneOpened() {
        let item = { (todo: String, line: Int) in
            TodoItem(todo: parseTodos(todo).first { $0.line == line }!, meeting: MeetingTodos(path: "", title: "", startedAt: nil, todo: todo), dueDate: nil)
        }
        let opened = item("- [ ] Call the printer\n- [ ] Book the big room — Jane Smith\n- [ ] Order lunch\n", 1)
        let moved = "- [ ] Book the big room — Jane Smith\n- [ ] Order lunch\n"
        #expect(!item(moved, 1).isSame(as: opened))
        #expect(item(moved, 0).isSame(as: opened))
        #expect(editTodo(moved, opened.todo, to: "Book the small room — Jane Smith") == "- [ ] Book the small room — Jane Smith\n- [ ] Order lunch\n")
        // Taken out itself: no row is it, and what was typed is written to none of them.
        let gone = "- [ ] Call the printer\n- [ ] Order lunch\n"
        #expect(!item(gone, 0).isSame(as: opened) && !item(gone, 1).isSame(as: opened))
        #expect(editTodo(gone, opened.todo, to: "Book the small room — Jane Smith") == nil)
    }

    /// A to-do ticked or deleted from a list read before its file changed is found by all the list knew
    /// of it: two with the same task and different owners are two to-dos. Where there's no telling
    /// which it was, nothing is changed.
    @Test func todoFoundByAllItSays() {
        let shown = parseTodos("- [ ] Agenda\n- [ ] Send the deck — John Doe\n- [ ] Send the deck — Jane Smith\n")
        let (john, jane) = (shown[1], shown[2])
        // The agenda taken out in another editor: each moves up a line.
        let moved = "- [ ] Send the deck — John Doe\n- [ ] Send the deck — Jane Smith\n"
        #expect(toggleTodo(moved, jane) == "- [ ] Send the deck — John Doe\n- [x] Send the deck — Jane Smith\n")
        #expect(toggleTodo(moved, john) == "- [x] Send the deck — John Doe\n- [ ] Send the deck — Jane Smith\n")
        #expect(editTodo(moved, jane, to: nil) == "- [ ] Send the deck — John Doe\n")
        // A line put above them: John Doe's is on the line Jane Smith's was on.
        let pushed = "- [ ] Agenda\n- [ ] Budget\n- [ ] Send the deck — John Doe\n- [ ] Send the deck — Jane Smith\n"
        #expect(toggleTodo(pushed, jane) == "- [ ] Agenda\n- [ ] Budget\n- [ ] Send the deck — John Doe\n- [x] Send the deck — Jane Smith\n")
        // Hers taken out: John Doe's isn't taken for it.
        #expect(toggleTodo("- [ ] Send the deck — John Doe\n", jane) == nil)
        #expect(editTodo("- [ ] Agenda\n- [ ] Send the deck — John Doe\n", jane, to: nil) == nil)
        // Two that say what hers did, neither on its line: either could be it, so neither is ticked.
        #expect(toggleTodo("- [ ] Send the deck — Jane Smith\n- [ ] Send the deck — Jane Smith\n", jane) == nil)
        // On its line, it's that one, whatever else is in the list.
        #expect(toggleTodo("- [ ] Send the deck — Jane Smith\n- [ ] Agenda\n- [ ] Send the deck — Jane Smith\n", jane)
            == "- [ ] Send the deck — Jane Smith\n- [ ] Agenda\n- [x] Send the deck — Jane Smith\n")
        // Ticked since, as ⌘Z finds it: still hers, and unticked.
        #expect(toggleTodo("- [ ] Agenda\n- [ ] Send the deck — John Doe\n- [x] Send the deck — Jane Smith\n", jane)
            == "- [ ] Agenda\n- [ ] Send the deck — John Doe\n- [ ] Send the deck — Jane Smith\n")
    }

    /// When a to-do is due, in words for today and tomorrow, a day already gone included. Counted in
    /// days on the calendar, so the day the clocks change on is one day like any other.
    @Test func dueDayInWords() {
        func label(_ due: Date?, _ today: Date) -> String {
            dueLabel(TodoItem(todo: Todo(line: 0, done: false, text: "Send the deck", owner: "", due: "", stamp: ""),
                              meeting: MeetingTodos(path: "", title: "", startedAt: nil, todo: ""), dueDate: due), today: today)
        }
        func day(_ month: Int, _ day: Int, hour: Int = 0) -> Date { gregorian.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }
        #expect(label(nil, day(11, 5)) == "No date")
        // Every day of the year, so whichever two the clocks change on where the tests run, asked early and late.
        for n in 0..<365 {
            let today = gregorian.date(byAdding: .day, value: n, to: day(1, 1))!
            let tomorrow = gregorian.date(byAdding: .day, value: 1, to: today)!, after = gregorian.date(byAdding: .day, value: 2, to: today)!
            for now in [today, gregorian.date(bySettingHour: 23, minute: 30, second: 0, of: today)!] {
                #expect(label(today, now) == "Today" && label(tomorrow, now) == "Tomorrow" && label(after, now) == shortDay(after, now: now))
            }
        }
        #expect(label(day(11, 4), day(11, 5, hour: 9)) == shortDay(day(11, 4), now: day(11, 5)))
    }

    /// The To-dos page's groups by due date. Weeks are counted in calendar days: in New York the clocks
    /// go back on Sunday 1 November 2026, and next week's Sunday (the 8th) is still next week from Monday the 26th.
    @Test func dueGroups() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let day = { (month: Int, d: Int) in calendar.date(from: DateComponents(year: 2026, month: month, day: d))! }
        let monday = day(10, 26)
        let item = { (due: Date?, done: Bool) in
            TodoItem(todo: Todo(line: 0, done: done, text: "Send the deck", owner: "", due: "", stamp: ""),
                     meeting: MeetingTodos(path: "", title: "To-dos", startedAt: nil, todo: ""), dueDate: due)
        }
        let group = { (due: Date?) in item(due, false).dueGroup(today: monday.addingTimeInterval(15 * 3600), calendar: calendar) }
        #expect(group(day(10, 23)) == .overdue && item(day(10, 23), true).dueGroup(today: monday, calendar: calendar) == .dueEarlier)
        #expect(group(monday) == .today && group(day(10, 27)) == .thisWeek && group(day(11, 1)) == .thisWeek)
        #expect(group(day(11, 2)) == .nextWeek && group(day(11, 8)) == .nextWeek && group(day(11, 9)) == .later && group(nil) == .noDate)
        // Sunday's week is that day alone.
        #expect(item(day(11, 2), false).dueGroup(today: day(11, 1), calendar: calendar) == .nextWeek)
        #expect(DueGroup.allCases.sorted() == DueGroup.allCases && DueGroup.overdue.title == "Overdue")
    }

    @Test func transcripts() {
        let lines = parseTranscript("**[00:05] John Smith:** Hello there\n\n[1:02:03] **Jane:** Hi\n[0:20] System audio (Jane Roe): yes\n[0:21] Microphone: me")
        #expect(lines.map(\.speaker) == ["John Smith", "Jane", "Jane Roe", "Microphone"])
        #expect(lines[1].at == 3723)
        #expect(lines[2].stamp == "00:20")
    }

    /// The Transcript tab shows every line of the file that has anything on it, where it is: a line
    /// that isn't said by someone at a time (added by hand, or the one a part carried on starts with)
    /// as plain text, and a timed line among untimed ones as said.
    @Test func everyLineOfATranscriptIsShown() {
        let said = { (stamp: String, speaker: String, text: String) in
            TranscriptRow.said(TranscriptLine(stamp: stamp, at: seconds(stamp), speaker: speaker, text: text))
        }
        let edited = "Notes from the call, typed in.\n\n**[00:04] John Doe:** Morning all.\n\n  A line added by hand.  \n\n"
            + "**[00:09] Jane Smith:** Acme want March.\n\n*Carried on at 15:10.*\n\n**[1:05:02] Jane Smith:** Pricing.\n"
        #expect(transcriptRows(edited) == [.plain("Notes from the call, typed in."), said("00:04", "John Doe", "Morning all."),
                                           .plain("A line added by hand."), said("00:09", "Jane Smith", "Acme want March."),
                                           .plain("*Carried on at 15:10.*"), said("1:05:02", "Jane Smith", "Pricing.")])
        // What reads it as lines said is told of the same ones.
        #expect(parseTranscript(edited).map(\.text) == ["Morning all.", "Acme want March.", "Pricing."])
        // One timed line among untimed ones (a Granola import with a line typed in).
        #expect(transcriptRows("First thing.\n\nSecond thing.\n[00:30] Jane Smith: Third.\n") == [.plain("First thing."), .plain("Second thing."), said("00:30", "Jane Smith", "Third.")])
        #expect(transcriptRows("\n  \n").isEmpty)
    }

    @Test func notes() {
        let notes = parseNotes("- [03:09] Budget agreed\n- Prep question\n- **Date:** skip me\n")
        #expect(notes == [NoteLine(stamp: "03:09", text: "Budget agreed"), NoteLine(stamp: nil, text: "Prep question")])
    }

    /// My notes shows every line of notes.md with something on it, in order: a point as a note, and
    /// any other line (a paragraph typed in, say) as it's written. Only a file with nothing in it has
    /// no notes to show. An older file's title block isn't shown, as it isn't from any file.
    @Test func noteRowsKeepParagraphs() {
        let md = "Agreed to ship in March.\n\n- [03:09] Budget agreed\n  Jane Smith to send the deck.  \n- Prep question\n- **Date:** as written\n- \n"
        #expect(noteRows(md) == [.plain("Agreed to ship in March."), .note(NoteLine(stamp: "03:09", text: "Budget agreed")),
                                 .plain("Jane Smith to send the deck."), .note(NoteLine(stamp: nil, text: "Prep question")), .plain("- **Date:** as written")])
        #expect(noteRows("Only a paragraph, no points.") == [.plain("Only a paragraph, no points.")])
        #expect(noteRows("# Weekly sync\n- **Date:** 5 Nov 2026\n\n- [00:12] Acme want March\n") == [.note(NoteLine(stamp: "00:12", text: "Acme want March"))])
        #expect(noteRows("\n  \n- \n").isEmpty)
    }

    @Test func noteRowsShowHeadingsWithoutMarksAndLeaveOutRules() {
        // As a Granola import's notes can be: headings over their points, a rule between parts.
        let md = "## Action items\n- Jane Smith to send the deck\n\n---\n\n### Next time  ##\n- [04:10] Pricing\n***\n_ _ _\n#\n#hashtag, not a heading\n- - -\n"
        #expect(noteRows(md) == [.heading("Action items"), .note(NoteLine(stamp: nil, text: "Jane Smith to send the deck")),
                                 .heading("Next time"), .note(NoteLine(stamp: "04:10", text: "Pricing")),
                                 .plain("#hashtag, not a heading")])
        #expect(noteRows("---\n***\n## \n").isEmpty)
    }

    /// The summary's model is given what My notes shows: a paragraph or a heading's words as a note
    /// with no time, as a prep note has none. What My notes leaves out stays out (a title block, a
    /// rule, an empty heading), and so does a line that starts like a transcript line, point or not.
    @Test func notesForSummaryKeepParagraphsAndHeadings() {
        let md = "# Weekly sync\n- **Date:** 5 Nov 2026\n\nAgreed to ship in March.\n\n## Action items\n- [03:09] Budget agreed\n"
            + "  Jane Smith to send the deck.  \n---\n## \n- Prep question\n- **Jane Smith:** as said\n**John Doe:** as said\n- [04:10] **Jane Doe:** as said\n- [added] **John Smith:** as said\n- [added] Room booked\n"
        #expect(notesForSummary(md) == [
            NoteLine(stamp: nil, text: "Agreed to ship in March."), NoteLine(stamp: nil, text: "Action items"),
            NoteLine(stamp: "03:09", text: "Budget agreed"), NoteLine(stamp: nil, text: "Jane Smith to send the deck."),
            NoteLine(stamp: nil, text: "Prep question"), NoteLine(stamp: nil, text: "Room booked", added: true),
        ])
        #expect(notesForSummary("\n---\n- \n").isEmpty)
    }

    @Test func previews() {
        #expect(previewOf("# Title\n- **Date:** x\n\n## Summary\n- Updates \\& **Welcomes** [12:34] [link](http://x)") == "Updates & Welcomes link")
        #expect(forReading("## Summary\nBody") == "Body")
    }

    @Test func dueDates() {
        let met = parseISO("2026-12-14T10:00:00Z")!
        let jan = dueDate("Fri, Jan 8", meetingDate: met)!
        #expect(gregorian.component(.year, from: jan) == 2027)
        #expect(gregorian.component(.month, from: dueDate("Oct 30", meetingDate: parseISO("2026-10-01T10:00:00Z"))!) == 10)
        #expect(dueDate("whenever") == nil)
        // A day as it's said in a call, counted from the day of the meeting: Monday the 14th of December 2026, at noon here.
        let monday = gregorian.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12))!
        let day = { (said: String) in dueDate(said, meetingDate: monday).map { gregorian.dateComponents([.month, .day], from: $0) }.map { [$0.month!, $0.day!] } }
        #expect(day("today") == [12, 14] && day("Tomorrow") == [12, 15])
        #expect(day("Friday") == [12, 18] && day("next Friday") == [12, 18] && day("by Wed") == [12, 16] && day("Monday") == [12, 14])
        #expect(day("next week") == [12, 21] && day("end of the week") == [12, 18] && day("end of month") == [12, 31])
        #expect(day("soon") == nil && day("Fri, Jan 8") == [1, 8])
    }

    /// A due date is the day its own numbers say, in whichever form it's written, and text that isn't a
    /// day is kept as words. A date in numbers was once read as month, day, year whatever its form:
    /// "2026-12-18" came out as a day in the year 186, overdue from the start.
    @Test func dueDatesAreReadAsWritten() throws {
        // Counted from the day of the meeting: Friday the 18th of December 2026, at noon here.
        let met = try #require(gregorian.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12)))
        let day = { (said: String) in dueDate(said, meetingDate: met).map { gregorian.dateComponents([.year, .month, .day], from: $0) }.map { [$0.year!, $0.month!, $0.day!] } }
        // Read as they always were: a month by name, month first in numbers, a day as it's said.
        for said in ["Dec 18", "18 Dec", "December 18", "Fri, Dec 18", "Dec 18 2026", "Dec 18, 2026", "18 December 2026", "18 Dec, 2026", "18-Dec-2026",
                     "12/18", "12/18/2026", "12-18-2026", "Friday", "next Friday", "by Friday", "end of week"] {
            #expect(day(said) == [2026, 12, 18], "\(said)")
        }
        #expect(day("tomorrow") == [2026, 12, 19] && day("next Tuesday") == [2026, 12, 22] && day("Jan 8") == [2027, 1, 8])
        // A date that could be either way round is month first.
        #expect(day("5/6/2026") == [2026, 5, 6] && day("5/6") == [2027, 5, 6])
        // Year first.
        #expect(day("2026-12-18") == [2026, 12, 18] && day("2026/12/18") == [2026, 12, 18] && day("2027-01-15") == [2027, 1, 15])
        // Not a day, more than a day, or a year nobody meant: words, as "ASAP" is.
        for said in ["Feb 30", "2/30/2026", "13/13/2026", "2026-13-01", "Dec 18 0186", "12/18/2126", "December 18th", "Dec 18th", "18th December", "the 18th",
                     "EOD Friday", "COB Friday", "Fri 18 Dec", "2026-12-18T17:00", "in two weeks", "next month"] {
            #expect(day(said) == nil, "\(said)")
        }
        // On the To-dos page and in Reminders, a to-do due the day of the meeting is due that day.
        let todo = "- [ ] Send the deck — John Doe — due 2026-12-18\n"
        let items = allTodoItems([MeetingTodos(path: "Team/2026-12-18 1200 Weekly sync", title: "Weekly sync", startedAt: met, todo: todo)])
        #expect(items.map { $0.dueGroup(today: met) } == [.today])
        #expect(reminders(from: todo, meeting: "Weekly sync", startedAt: met, myName: "John Doe").map(\.due) == [DateComponents(year: 2026, month: 12, day: 18)])
    }

    /// A date in numbers whose first number is past 12 can only be day first, and is read so.
    @Test func dueDatesDayFirst() throws {
        let met = try #require(gregorian.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12)))
        for said in ["18/12/2026", "18.12.2026", "18-12-2026", "18/12"] {
            #expect(dueDate(said, meetingDate: met) == gregorian.date(from: DateComponents(year: 2026, month: 12, day: 18)), "\(said)")
        }
    }

    @Test func clocks() {
        #expect(clock(189) == "03:09")
        #expect(clock(3729) == "1:02:09")
        #expect(seconds("1:02:03") == 3723)
        // A time that isn't one (a damaged import) is still something to show.
        #expect(clock(-5) == "00:00" && clock(.infinity) == "00:00" && clock(.nan) == "00:00" && clock(1e300) == "99:59:59")
    }

    /// Only an older file's own header is taken off: a title with the lines older versions wrote
    /// under it (counted in a real Meetings folder: Date, Participants, Granola note, Granola folders).
    @Test func olderHeaders() {
        #expect(stripHeader("# Old\n- **Date:** 2026-10-29\n- **Participants:** John, Jane\n\n---\n\n## Summary\nBody") == "## Summary\nBody")
        #expect(stripHeader("\n# Imported\n- **Granola note:** https://notes.granola.ai/d/x\n- **Granola folders:** Team\nText") == "Text")
        // A summary written to your own instructions keeps its title and its bullets, bold or not.
        let own = "# Launch plan\n- **Decision:** ship on the 4th\n- **Owner:** John\n"
        #expect(stripHeader(own) == own && forReading(own) == own)
        #expect(stripHeader("# Launch plan\n\nWe agreed the dates.") == "# Launch plan\n\nWe agreed the dates.")
        #expect(previewOf("# Launch plan\n\nWe agreed the dates.") == "We agreed the dates.")
        #expect(previewOf(own) == "Decision: ship on the 4th")
        #expect(stripHeader("No heading\n- **Date:** x") == "No heading\n- **Date:** x")
    }

    /// The To-dos page: every meeting's to-dos, each with its due date worked out, and overdue once that day has passed.
    @Test func todosAcrossMeetings() {
        let day = { (d: Int) in gregorian.date(from: DateComponents(year: 2026, month: 11, day: d))! }
        let meeting = MeetingTodos(path: "Team/2026-11-02 1000 Sync", title: "Sync", startedAt: day(2).addingTimeInterval(36_000),
                                   todo: "- [ ] Send the deck — Jane — due Nov 4 — [12:34]\n- [x] Book the room — due Nov 3\nnot a to-do\n- [ ] Think about it\n- [ ] Call Jane — due Friday\n")
        let own = MeetingTodos(path: "", title: "To-dos", startedAt: nil, todo: "- [ ] Renew the domain — John\n")
        let items = allTodoItems([own, meeting])
        #expect(items.map(\.todo.text) == ["Renew the domain", "Send the deck", "Book the room", "Think about it", "Call Jane"])
        #expect(items.map(\.id) == [":0", "Team/2026-11-02 1000 Sync:0", "Team/2026-11-02 1000 Sync:1", "Team/2026-11-02 1000 Sync:3", "Team/2026-11-02 1000 Sync:4"])
        // The 2nd was a Monday: "Friday" is the 6th.
        #expect(items.map(\.dueDate) == [nil, day(4), day(3), nil, day(6)])
        // Due the 4th: not overdue on the day, overdue the day after. Done, or with no date: never.
        #expect(items.map { $0.isOverdue(today: day(4)) } == [false, false, false, false, false])
        #expect(items.map { $0.isOverdue(today: day(5)) } == [false, true, false, false, false])
        #expect(items.map { $0.isOverdue(today: day(7)) } == [false, true, false, false, true])

        // Read again after a tick in one meeting: the other's items are kept as they were worked out
        // (marked here, to tell), and only the changed one's are worked out afresh.
        var marked = items
        for i in marked.indices { marked[i].dueDate = day(30) }
        let ticked = with(meeting) { $0.todo = toggleTodo($0.todo, line: 0) }
        let again = allTodoItems([own, ticked], reusing: marked)
        #expect(again.map(\.dueDate) == [nil, day(4), day(3), nil, day(6)])
        #expect(again[1].todo.done && !items[1].todo.done)
        let unticked = allTodoItems([own, meeting], reusing: marked)
        #expect(unticked.map(\.dueDate) == [nil, day(30), day(30), day(30), day(30)])
        // Your own list's are always worked out again: "tomorrow" there counts from today, which moves on.
        let yours = with(own) { $0.todo = "- [ ] Renew the domain — John — due tomorrow\n" }
        let stale = allTodoItems([yours]).map { with($0) { $0.dueDate = day(3) } }
        #expect(allTodoItems([yours], reusing: stale).map(\.dueDate) == [dueDate("tomorrow")])
    }
}
