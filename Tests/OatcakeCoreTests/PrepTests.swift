import AVFoundation
import Foundation
@testable import OatcakeCore
import Testing

@Suite struct PrepTests {
    @Test func prepNotes() throws {
        // A pasted agenda comes in as its points, without what they were listed with.
        #expect(prepLines("Pricing\n\n- Renewal terms\n  * Who signs?\n3. Timeline\n4) Budget\n• Risks\n- [ ] Send the deck\n[x] Done already\n   \n") ==
            ["Pricing", "Renewal terms", "Who signs?", "Timeline", "Budget", "Risks", "Send the deck", "Done already"])
        // What only looks like a list marker is part of the point.
        #expect(prepLines("-5% on renewal\r\n2026 plan\n3.5x growth") == ["-5% on renewal", "2026 plan", "3.5x growth"])
        #expect(prepLines(" \n") == [])

        // Kept per calendar event (or for a call that isn't from the calendar) until it's recorded.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-prep-\(UUID().uuidString)/prep.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(try PrepNotes.load("a@2026-11-12T10:00:00.000Z", from: file) == [])
        let then = Date(timeIntervalSince1970: 1_800_000_000)
        try PrepNotes.save("a@2026-11-12T10:00:00.000Z", [" Pricing ", "", "Who signs?"], to: file, now: then)
        try PrepNotes.save(nil, ["Ask about the rota"], to: file, now: then.addingTimeInterval(86_400))
        #expect(try PrepNotes.load("a@2026-11-12T10:00:00.000Z", from: file) == ["Pricing", "Who signs?"])
        #expect(try PrepNotes.load(nil, from: file) == ["Ask about the rota"])
        #expect(try PrepNotes.load("b@2026-11-12T10:00:00.000Z", from: file) == [])
        // Prep for a call that was never recorded goes after a month, when something else is saved.
        try PrepNotes.save("b@2026-11-12T10:00:00.000Z", ["Budget"], to: file, now: then.addingTimeInterval(30.5 * 86_400))
        #expect(try PrepNotes.load("a@2026-11-12T10:00:00.000Z", from: file) == [])
        #expect(try PrepNotes.load(nil, from: file) == ["Ask about the rota"])
        // Saving none forgets it, and the file goes with the last of them.
        try PrepNotes.save(nil, [], to: file, now: then.addingTimeInterval(31 * 86_400))
        try PrepNotes.save("b@2026-11-12T10:00:00.000Z", [], to: file, now: then.addingTimeInterval(31 * 86_400))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// New recording changes prep as it's saved now, not as the screen last showed it: a point an app
    /// added over MCP meanwhile stays when the screen adds one, and when it removes one by its text.
    @Test func changesKeepAPointAddedMeanwhile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-prep-\(UUID().uuidString)/prep.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let call = "weekly@example.com@2026-12-03T10:00:00.000Z"
        try PrepNotes.save(call, ["Pricing", "Who signs?"], to: file)
        // The screen shows Pricing and Who signs?; an app adds Timeline.
        #expect(try PrepNotes.add(call, ["Timeline"], to: file) == ["Pricing", "Who signs?", "Timeline"])
        // Removed by its text from the file as it is now, so Timeline stays.
        #expect(try PrepNotes.remove(call, "Who signs?", from: file) == ["Pricing", "Timeline"])
        // Added on the screen after the app's point, which stays.
        #expect(try PrepNotes.add(call, [" Budget ", ""], to: file) == ["Pricing", "Timeline", "Budget"])
        #expect(try PrepNotes.load(call, from: file) == ["Pricing", "Timeline", "Budget"])
        // A point removed meanwhile (or never there) leaves the rest; of two the same, one goes.
        #expect(try PrepNotes.remove(call, "Who signs?", from: file) == ["Pricing", "Timeline", "Budget"])
        try PrepNotes.add(call, ["Pricing"], to: file)
        #expect(try PrepNotes.remove(call, "Pricing", from: file) == ["Timeline", "Budget", "Pricing"])
        // The last one gone, the call's prep is forgotten, and so is the file with nothing else in it.
        for point in ["Timeline", "Budget", "Pricing"] { try PrepNotes.remove(call, point, from: file) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // A recording that isn't from the calendar keeps its prep under "".
        #expect(try PrepNotes.add(nil, ["Ask about the rota"], to: file) == ["Ask about the rota"] && PrepNotes.load(nil, from: file) == ["Ask about the rota"])
    }

    /// A prep.json that's there and can't be read (damaged, or changed by hand) is an error, not no
    /// prep: reading it says so, and nothing that changes it writes it back without what it held.
    @Test func prepThatCannotBeReadIsLeftAsItIs() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-prep-\(UUID().uuidString)/prep.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let damaged = #"{"weekly@example.com@2026-12-03T10:00:00.000Z": {"notes": ["Pricing"], "saved": "#
        try damaged.write(to: file, atomically: true, encoding: .utf8)
        let said = OatcakeError("Oatcake couldn’t read prep.json, in its data folder, so it has left it as it is. Fix the file, or move it out of that folder to start afresh.")
        let call = "other@example.com@2026-12-04T10:00:00.000Z"
        #expect(throws: said) { try PrepNotes.load(call, from: file) }
        #expect(throws: said) { try PrepNotes.add(call, ["Timeline"], to: file) }
        #expect(throws: said) { try PrepNotes.remove(call, "Timeline", from: file) }
        #expect(throws: said) { try PrepNotes.save(call, [], to: file) }
        #expect(readText(file) == damaged)
    }

    /// Prep follows its call when the call moves within its day, and prep saved by an earlier version is still found.
    @Test func prepFollowsACallThatMoves() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-prep-\(UUID().uuidString)/prep.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        // An event's id is its UID and its start. Midday here, so an hour later is the same day wherever this runs.
        let noon = gregorian.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 12))!
        let id = { (uid: String, start: Date) in "\(uid)@\(isoString(start))" }
        try PrepNotes.save(id("weekly@google.com", noon), ["Pricing"], to: file)
        #expect(try PrepNotes.load(id("weekly@google.com", noon.addingTimeInterval(3600)), from: file) == ["Pricing"])
        // Next week's occurrence, and another event at the same time, have their own.
        #expect(try PrepNotes.load(id("weekly@google.com", noon.addingTimeInterval(7 * 86_400)), from: file) == [])
        #expect(try PrepNotes.load(id("other@google.com", noon), from: file) == [])
        // Saved again after the move: still one entry for that call.
        try PrepNotes.save(id("weekly@google.com", noon.addingTimeInterval(3600)), ["Pricing", "Timeline"], to: file)
        #expect(try PrepNotes.load(id("weekly@google.com", noon), from: file) == ["Pricing", "Timeline"])
        #expect(try readJSON([String: PrepNotes.Entry].self, file).count == 1)

        // As 0.4.1 kept it: under the whole id.
        let old = id("old@google.com", noon)
        try encodeJSON([old: PrepNotes.Entry(notes: ["From before"], savedAt: isoString(Date()))]).write(to: file, atomically: true, encoding: .utf8)
        #expect(try PrepNotes.load(old, from: file) == ["From before"])
        try PrepNotes.save(old, ["From before", "And now"], to: file)
        #expect(try PrepNotes.load(old, from: file) == ["From before", "And now"])
        #expect(try readJSON([String: PrepNotes.Entry].self, file).keys.map { $0 } == [PrepNotes.key(old)])
        // Something that isn't an event's id is kept under itself.
        #expect(PrepNotes.key(nil) == "" && PrepNotes.key("just-a-name") == "just-a-name")
    }

    /// A call whose recorder never started gives its notes to the call that takes its place, under a
    /// line that names it. The line is a prep note like the rest, so notes.md, My notes and the notes
    /// read back from notes.md all have it as it was written.
    @Test func notesOfACallThatWasNotRecordedAreUnderItsName() {
        #expect(notesFromUnrecordedCall(title: "Weekly sync", notes: ["Ask about the budget", " ", " Jane to send the deck "]) ==
            ["Notes from “Weekly sync”, which wasn’t recorded:", "Ask about the budget", "Jane to send the deck"])
        // A call without a title is a call; a title on two lines is one line.
        #expect(notesFromUnrecordedCall(title: "  ", notes: ["Budget"]) == ["Notes from a call that wasn’t recorded:", "Budget"])
        #expect(notesFromUnrecordedCall(title: untitledMeeting, notes: ["Budget"]).first == "Notes from a call that wasn’t recorded:")
        #expect(notesFromUnrecordedCall(title: "Weekly\n sync ", notes: ["Budget"]).first == "Notes from “Weekly sync”, which wasn’t recorded:")
        // No notes, no line.
        #expect(notesFromUnrecordedCall(title: "Weekly sync", notes: ["", "  "]) == [])

        // A title that looks like a transcript line's speaker doesn't make the line any less a note.
        let moved = notesFromUnrecordedCall(title: "**John Doe:** 1:1", notes: ["Budget"])
        let notes = [Note(at: nil, text: "Pricing")] + moved.map { Note(at: nil, text: $0) } + [Note(at: 65, text: "Kick-off")]
        let markdown = notesMarkdown(notes)
        #expect(parseNotes(markdown) == [NoteLine(stamp: nil, text: "Pricing"), NoteLine(stamp: nil, text: moved[0]),
                                         NoteLine(stamp: nil, text: "Budget"), NoteLine(stamp: "01:05", text: "Kick-off")])
        #expect(noteRows(markdown) == parseNotes(markdown).map(NoteRow.note))
    }

    /// If audio turns up in that call after all as it's put away, it's kept with its notes, and they
    /// leave the new call's: found only as they were moved, together, in order and still prep notes.
    /// Once one has been changed there, they're left where they are.
    @Test func movedNotesAreFoundOnlyAsTheyWereMoved() {
        let moved = notesFromUnrecordedCall(title: "Weekly sync", notes: ["Budget", "Deck"])
        let asPrep = moved.map { (text: $0, prep: true) }
        let own = [(text: "Pricing", prep: true)]
        let typed = [(text: "Kick-off", prep: false), (text: "", prep: false)]
        #expect(findMovedNotes(moved, in: own + asPrep + typed) == 1..<4)
        #expect(findMovedNotes(moved, in: asPrep.map { (text: " \($0.text) ", prep: true) }) == 0..<3)
        // One edited, one taken out, a line added between them, or typed during the call: not as moved.
        #expect(findMovedNotes(moved, in: own + [asPrep[0], (text: "Budget, and the rota", prep: true), asPrep[2]] + typed) == nil)
        #expect(findMovedNotes(moved, in: [asPrep[0], asPrep[2]]) == nil)
        #expect(findMovedNotes(moved, in: [asPrep[0], asPrep[1], (text: "", prep: false), asPrep[2]]) == nil)
        #expect(findMovedNotes(moved, in: moved.map { (text: $0, prep: false) }) == nil)
        // Nothing moved, nothing to find.
        #expect(findMovedNotes([], in: own) == nil)
    }
}
