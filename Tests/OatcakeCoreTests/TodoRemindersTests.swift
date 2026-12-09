import Foundation
@testable import OatcakeCore
import Testing

/// Stands in for the Reminders app: it keeps what it's given, or fails as told.
private final class FakeReminders: ReminderStore {
    var added: [(list: String, reminders: [NewReminder])] = []
    var failure: OatcakeError?
    func add(_ reminders: [NewReminder], toList list: String) throws {
        if let failure { throw failure }
        added.append((list, reminders))
    }
    var titles: [String] { added.flatMap(\.reminders).map(\.title) }
}

/// A Meetings folder with one meeting saved from a recording, and a record of which meetings' to-dos
/// are still to go, in a folder of their own.
private struct SavedMeeting {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-reminders-\(UUID().uuidString)")
    var record: URL { tmp.appendingPathComponent("data/todo-reminders.json") }
    var config = Config.defaults()
    let meeting = "2026-12-01 1200 Weekly sync"
    let recording = "2026-12-01T12-00-00-000Z"

    init(on: Bool = true) throws {
        config.myName = "Jane Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        config.todosToReminders = on
        config.remindersList = "list-1"
        let dir = config.meetingsRoot.appendingPathComponent(meeting)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try writeAtomic(dir.appendingPathComponent("meeting.json"),
                        #"{"title":"Weekly sync","startedAt":"\#(localISO("2026-12-01 12:00"))","recording":"\#(recording)"}"#)
    }

    /// The meeting has just been saved, with the setting as `config` has it.
    func saved() throws { try expectTodosForReminders(recording: recording, config: config, file: record) }

    func send(_ todo: String, to store: FakeReminders, config: Config? = nil) -> String? {
        sendTodosToReminders(todo, meeting: meeting, config: config ?? self.config, store: store, file: record)
    }

    func remove() { try? FileManager.default.removeItem(at: tmp) }
}

@Suite struct TodoRemindersTests {
    /// A record of the meetings waiting that's there and can't be read is an error, not "none
    /// waiting": a meeting saved isn't noted in it, to-dos written aren't sent and that's said, and
    /// the file is left byte for byte as it was. With the setting off nothing was to go, so nothing's said.
    @Test func aRecordThatCannotBeReadIsLeftAsItIs() throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        try FileManager.default.createDirectory(at: library.record.deletingLastPathComponent(), withIntermediateDirectories: true)
        let damaged = #"{"waiting":{"2026-11-30T09-00-00-000Z":"#
        try damaged.write(to: library.record, atomically: true, encoding: .utf8)
        let why = "Oatcake couldn’t read todo-reminders.json, in its data folder, so it has left it as it is. Fix the file, or move it out of that folder to start afresh."
        #expect(throws: OatcakeError(why)) { try library.saved() }
        let store = FakeReminders()
        #expect(library.send("- [ ] Send the deck — Jane Doe", to: store) == "Your to-dos from “Weekly sync” couldn’t be added to Reminders: \(why)")
        #expect(library.send("- [ ] Send the deck — Jane Doe", to: store, config: with(library.config) { $0.todosToReminders = false }) == nil)
        #expect(store.added.isEmpty && readText(library.record) == damaged)
    }

    /// Yours are the ones the To-dos page lists under Mine: your name or first name as the owner, and open.
    @Test func onlyYourOpenTodosAreSent() throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        try library.saved()
        let store = FakeReminders()
        let todo = """
            - [ ] Send the deck — Jane Doe — due Fri, Dec 4
            - [ ] Book the room — jane
            - [ ] Draft the brief — John Smith
            - [ ] Tidy the notes
            - [x] Share the recording — Jane Doe
            - [ ] Compare A — B pricing — Jane Doe
            """
        #expect(library.send(todo, to: store) == nil)
        #expect(store.added.map(\.list) == ["list-1"])
        // The owner isn't in the title: they're all yours. A dash of the task's own stays.
        #expect(store.titles == ["Send the deck", "Book the room", "Compare A — B pricing"])
    }

    /// The first time a meeting's to-dos are written is the only time they go: writing them again
    /// (Write summary, Regenerate to-dos), the same to-dos or others, after a relaunch or not, sends nothing.
    @Test func nothingIsSentTwice() throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        try library.saved()
        let store = FakeReminders()
        #expect(library.send("- [ ] Send the deck — Jane Doe\n", to: store) == nil)
        #expect(library.send("- [ ] Send the deck — Jane Doe\n", to: store) == nil)
        #expect(library.send("- [ ] Send the slides instead — Jane Doe\n", to: store) == nil)
        #expect(store.titles == ["Send the deck"])
        // The record is the file, so a relaunch reads the same.
        let record = try String(contentsOf: library.record, encoding: .utf8)
        #expect(!record.contains(library.recording))
        // Nor when a first send failed: the to-dos aren't tried again behind your back.
        let other = try SavedMeeting()
        defer { other.remove() }
        try other.saved()
        let failing = FakeReminders()
        failing.failure = OatcakeError("the list you chose isn’t in Reminders any more. Choose another in Settings › To-dos")
        #expect(other.send("- [ ] Send the deck — Jane Doe\n", to: failing)
                == "Your to-dos from “Weekly sync” couldn’t be added to Reminders: the list you chose isn’t in Reminders any more. Choose another in Settings › To-dos.")
        failing.failure = nil
        #expect(other.send("- [ ] Send the deck — Jane Doe\n", to: failing) == nil && failing.added.isEmpty)
        // And the meeting is as it was.
        #expect(try Meetings(root: other.config.meetingsRoot).read(other.meeting).todo.isEmpty)
    }

    /// A due date goes with its reminder as a day with no time of day, read as the To-dos page reads it:
    /// a day said in the call counts from the meeting's day. Words that aren't a day go in the notes.
    @Test func dueDatesAreCarriedOver() throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        try library.saved()
        let store = FakeReminders()
        let todo = """
            - [ ] Send the deck — Jane Doe — due Fri, Dec 4
            - [ ] Book the room — Jane Doe — due tomorrow
            - [ ] Plan the launch — Jane Doe — due next sprint
            - [ ] Tidy the notes — Jane Doe
            """
        #expect(library.send(todo, to: store) == nil)
        let sent = store.added.flatMap(\.reminders)
        #expect(sent.map(\.due) == [DateComponents(year: 2026, month: 12, day: 4), DateComponents(year: 2026, month: 12, day: 2), nil, nil])
        #expect(sent[2].notes.hasSuffix("\nDue: next sprint") && !sent[3].notes.contains("Due:"))
    }

    /// The meeting's name, its day and when in the call it was agreed are in the reminder's notes.
    @Test func theMeetingIsNamed() throws {
        let started = try #require(parseISO(localISO("2026-12-01 12:00")))
        let made = reminders(from: "- [ ] Send the deck — Jane Doe — [12:34]\n- [ ] Book the room — Jane Doe\n", meeting: "Weekly sync",
                             startedAt: started, myName: "Jane Doe", locale: Locale(identifier: "en_GB"))
        // The day as the meeting's page writes it over the meeting, in the Mac's region.
        let day = longDay(started, locale: Locale(identifier: "en_GB"))
        #expect(day.contains("Tuesday") && day.contains("1 December 2026"))
        #expect(made.map(\.notes) == ["From “Weekly sync” on \(day). Agreed at 12:34 in the call.", "From “Weekly sync” on \(day)."])
        // Through the record, under the meeting's title as it is when the to-dos are written.
        let library = try SavedMeeting()
        defer { library.remove() }
        try library.saved()
        let renamed = try Meetings(root: library.config.meetingsRoot).retitle(library.meeting, to: "Weekly sync with John")
        let store = FakeReminders()
        #expect(sendTodosToReminders("- [ ] Send the deck — Jane\n", meeting: renamed, config: library.config, store: store, file: library.record) == nil)
        #expect(store.added.first?.reminders.first?.notes.hasPrefix("From “Weekly sync with John” on ") == true)
    }

    /// Off, nothing goes: a meeting saved while it's off never does, and one saved while it was on
    /// whose to-dos are written after it's turned off doesn't either, even once it's back on. Nor do
    /// to-dos when none are collected, or with no list chosen.
    @Test func turningItOffStopsIt() throws {
        let off = try SavedMeeting(on: false)
        defer { off.remove() }
        try off.saved()
        #expect(!FileManager.default.fileExists(atPath: off.record.path))
        let store = FakeReminders()
        #expect(off.send("- [ ] Send the deck — Jane Doe\n", to: store, config: with(off.config) { $0.todosToReminders = true }) == nil)
        #expect(store.added.isEmpty)

        let library = try SavedMeeting()
        defer { library.remove() }
        try library.saved()
        #expect(library.send("- [ ] Send the deck — Jane Doe\n", to: store, config: with(library.config) { $0.todosToReminders = false }) == nil)
        #expect(library.send("- [ ] Send the deck — Jane Doe\n", to: store) == nil)
        #expect(store.added.isEmpty)

        var config = Config.defaults()
        config.todosToReminders = true
        #expect(!config.sendsTodosToReminders)
        config.remindersList = "list-1"
        #expect(config.sendsTodosToReminders)
        config.todosEnabled = false
        #expect(!config.sendsTodosToReminders)
    }

    /// A call saved with it on is noted when it's saved, by its recording; naming its voices later
    /// isn't a new meeting. Its to-dos go once the summary is written.
    @Test func savingNotesTheMeeting() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("oatcake-reminders-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let record = tmp.appendingPathComponent("data/todo-reminders.json")
        let id = "2026-12-01T12-00-00-000Z"
        let dir = tmp.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let analysis = Analysis(title: "Weekly sync", startedAt: "2026-12-01T12:00:00.000Z", endedAt: "2026-12-01T12:30:00.000Z",
                                lines: [Line(speaker: me, start: 1, end: 3, text: "I’ll send the deck.")],
                                speakers: [], echoLinesRemoved: 0, me: nil, warnings: [], embeddingModel: voiceprintModel)
        try encodeJSON(analysis).write(to: dir.appendingPathComponent("analysis.json"), atomically: true, encoding: .utf8)
        let rec = Recording(id: id, dir: dir, title: "Weekly sync", folder: "", startedAt: Date(), state: .processed)
        var config = Config.defaults()
        config.myName = "Jane Doe"
        config.outputDir = tmp.appendingPathComponent("Meetings").path
        try FileManager.default.createDirectory(at: config.meetingsRoot, withIntermediateDirectories: true)
        config.keepAudio = true
        config.todosToReminders = true
        config.remindersList = "list-1"

        let path = try saveMeeting(config, rec, decisions: [:], folder: "", voiceprints: tmp.appendingPathComponent("voiceprints.json"),
                                   todoReminders: record, afterSave: tmp.appendingPathComponent("after-save.json"))
        #expect(tryJSON(WaitingMeetings.self, record)?.waiting.keys.sorted() == [id])
        try writeSummary(SummaryDraft(summary: "## Deck\nJane sends it.\n", todo: "- [ ] Send the deck — Jane Doe\n"), config: config, meeting: path)
        let store = FakeReminders()
        #expect(sendTodosToReminders("- [ ] Send the deck — Jane Doe\n", meeting: path, config: config, store: store, file: record) == nil)
        #expect(store.titles == ["Send the deck"])
        #expect(tryJSON(WaitingMeetings.self, record)?.waiting.isEmpty == true)

        // Saved again into the same meeting (its voices named later): not noted again.
        try saveMeeting(config, rec, decisions: [:], folder: "", into: path, voiceprints: tmp.appendingPathComponent("voiceprints.json"),
                        todoReminders: record, afterSave: tmp.appendingPathComponent("after-save.json"))
        #expect(tryJSON(WaitingMeetings.self, record)?.waiting.isEmpty == true)
    }

    /// A meeting whose to-dos still haven't been written 30 days after its save is forgotten, so the
    /// record doesn't keep meetings that were deleted or never got their to-dos.
    @Test func aLongWaitIsForgotten() throws {
        let library = try SavedMeeting()
        defer { library.remove() }
        let saved = Date(timeIntervalSince1970: 1_780_000_000)
        try expectTodosForReminders(recording: library.recording, config: library.config, file: library.record, now: saved)
        let store = FakeReminders()
        #expect(sendTodosToReminders("- [ ] Send the deck — Jane Doe\n", meeting: library.meeting, config: library.config, store: store,
                                     file: library.record, now: saved + todoRemindersWait + 1) == nil)
        #expect(store.added.isEmpty)
        #expect(tryJSON(WaitingMeetings.self, library.record)?.waiting.isEmpty == true)

        try expectTodosForReminders(recording: library.recording, config: library.config, file: library.record, now: saved)
        #expect(sendTodosToReminders("- [ ] Send the deck — Jane Doe\n", meeting: library.meeting, config: library.config, store: store,
                                     file: library.record, now: saved + todoRemindersWait - 60) == nil)
        #expect(store.titles == ["Send the deck"])
    }

    /// Off to start with, and off for settings saved before there was a switch. (Kept as set:
    /// ConfigTests.everySettingIsSavedAndReadBack.)
    @Test func offToStartWith() throws {
        #expect(!Config.defaults().todosToReminders && Config.defaults().remindersList == nil)
        let older = try JSONDecoder().decode(Config.self, from: Data(#"{"myName":"Jane Doe"}"#.utf8))
        #expect(!older.todosToReminders && older.remindersList == nil && !older.sendsTodosToReminders)
    }
}
