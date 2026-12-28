// Your to-dos from a call, added to a list in the Reminders app (Settings › To-dos › Add my
// to-dos to Reminders). One way: a reminder ticked in Reminders stays open in todo.md. The app adds
// them through EventKit (Sources/Oatcake/MacReminders.swift); which ones go, and when, is decided
// here against ReminderStore, so it can be tested without asking for access to Reminders.
//
// A meeting saved while the setting is on is noted as waiting (WaitingMeetings). Its to-dos go
// the first time they're written (the summary after the save, or Regenerate to-dos when the model's
// reply for them couldn't be read), and the note is crossed off before they're sent, so writing them
// again (Write summary on an emptied summary, Regenerate, a relaunch) never sends them twice, and a
// meeting saved before the setting was on is never sent at all.

import Foundation

/// A reminder to add.
public struct NewReminder: Equatable, Sendable {
    /// The task, as todo.md has it, without its owner (you).
    public var title: String
    /// Which meeting it's from, and when in the call it was agreed.
    public var notes: String
    /// The day it's due, with no time of day (a whole-day reminder): only for a to-do with a date.
    public var due: DateComponents?
}

/// Where reminders are added: Reminders, through EventKit, in the app; a stand-in in the tests.
public protocol ReminderStore {
    /// Adds all of them to the list with this identifier, or none, and throws saying why not.
    func add(_ reminders: [NewReminder], toList list: String) throws
}

/// Which saved meetings are still waiting for something to happen once they're ready, by the
/// recording each was saved from: their to-dos to go to Reminders (todo-reminders.json), or a script
/// or Shortcut to run (after-save.json, AfterSave.swift). In Oatcake's data folder rather than the
/// Meetings folder, which syncs and is copied to other Macs: a copy there could send the same to-dos
/// again, or run the same script, from another Mac. A part carried on still to have its summary
/// written is kept the same way (carried-on.json, CarryOn.swift), so another Mac doesn't write it too.
struct WaitingMeetings: Codable, Equatable {
    /// Recording ID → when its meeting was saved.
    var waiting: [String: String] = [:]
    /// In after-save.json only: those of them whose meeting is ready and whose run is waiting its turn,
    /// with where the meeting was then. Crossed off with `waiting` as the run starts, so one that a
    /// quit kept from starting still runs after the next launch (afterSaveOwed).
    var ready: [String: String]?
}

/// How long a saved meeting waits for its to-dos (or, for a script, its summary) to be written. One
/// whose to-dos never come (it was deleted first, or the model's reply for them couldn't be read and
/// they were never regenerated) is forgotten after this, so the record doesn't grow for ever.
let todoRemindersWait: TimeInterval = 30 * 24 * 60 * 60

/// Reads a record of waiting meetings, lets `change` change it, and writes it back if it did, holding
/// the data folder's lock: a call can be saved off the main thread while another's to-dos are being sent.
/// A record that's there and can't be read throws, and is left as it is: written back, it would lose
/// every other meeting that was waiting.
func changeWaiting<T>(_ file: URL, now: Date, _ change: (inout WaitingMeetings) -> T) throws -> T {
    // Logged here for all that keep such a record: most of them go on without a word.
    do { return try changeRecord(file, now: now, change) } catch {
        logFailure(.calls, "Noting what a meeting waits for (its summary, Reminders or a script)", error)
        throw error
    }
}

private func changeRecord<T>(_ file: URL, now: Date, _ change: (inout WaitingMeetings) -> T) throws -> T {
    let folder = file.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return try holdingFolderLock(folder) {
        var record = try readJSONIfThere(WaitingMeetings.self, file) ?? WaitingMeetings()
        let before = record
        record.waiting = record.waiting.filter { _, saved in parseISO(saved).map { now.timeIntervalSince($0) < todoRemindersWait } ?? false }
        let result = change(&record)
        // Ready only while it's waiting: one crossed off, or forgotten, goes from both.
        if let ready = record.ready {
            let kept = ready.filter { record.waiting[$0.key] != nil }
            record.ready = kept.isEmpty ? nil : kept
        }
        if record != before { try writeAtomic(file, try encodeJSON(record) + "\n") }
        return result
    }
}

/// A meeting has just been saved from `recording`: with the setting on, its to-dos are to go to
/// Reminders once they're written. Saved with it off, they never go.
func expectTodosForReminders(recording: String, config: Config, file: URL = Paths.todoReminders, now: Date = Date()) throws {
    guard config.sendsTodosToReminders else { return }
    try changeWaiting(file, now: now) { $0.waiting[recording] = isoString(now) }
}

/// The reminders for the to-dos in `todo` that are yours and open.
func reminders(from todo: String, meeting title: String, startedAt: Date?, myName: String,
               locale: Locale = .autoupdatingCurrent) -> [NewReminder] {
    parseTodos(todo).filter { !$0.done && isMe($0.owner, myName) }.map { t in
        let due = dueDate(t.due, meetingDate: startedAt)
        var notes = startedAt.map { "From “\(title)” on \(longDay($0, locale: locale))." } ?? "From “\(title)”."
        if !t.stamp.isEmpty { notes += " Agreed at \(t.stamp) in the call." }
        // Words that aren't a day ("ASAP", "next sprint") can't be a due date, but they're still what was agreed.
        if due == nil, !t.due.trimmed.isEmpty { notes += "\nDue: \(t.due.trimmed)" }
        return NewReminder(title: t.text, notes: notes, due: due.map { gregorian.dateComponents([.year, .month, .day], from: $0) })
    }
}

/**
 * A meeting's to-dos have just been written for it (`todo`, the ones the model wrote, not those
 * already there): if it's waiting, it stops waiting, and with the setting on, the ones that are yours
 * are added to your list. Returns what to say when they couldn't be; nil when they were, or when
 * there was nothing to send. Whatever happens, the meeting is left as it is. `part`: the to-dos are
 * those of a part of the meeting carried on, which waits under its own recording: only they go.
 */
public func sendTodosToReminders(_ todo: String, meeting rel: String, part: String? = nil, config: Config, store: ReminderStore,
                                 file: URL = Paths.todoReminders, now: Date = Date()) -> String? {
    // Only meeting.json: the transcript needn't be read for this.
    guard let dir = try? resolveInside(config.meetingsRoot, rel),
          let meta = fileInside(config.meetingsRoot, dir, "meeting.json").flatMap({ tryJSON(MeetingMeta.self, $0) }),
          let recording = part ?? meta.recording else { return nil }
    let title = titleOfMeeting(rel, meta)
    let failed = { (why: String) in
        "Your to-dos from “\(title)” couldn’t be added to Reminders: \(why.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))."
    }
    let wasWaiting: Bool
    do {
        wasWaiting = try changeWaiting(file, now: now) { $0.waiting.removeValue(forKey: recording) != nil }
    } catch {
        // Not sent: without the note crossed off, writing the to-dos again could send them twice. Said
        // only while they'd have gone: with the setting off, nothing was to be sent.
        guard config.sendsTodosToReminders else { return nil }
        return failed(error.localizedDescription)
    }
    guard wasWaiting, config.sendsTodosToReminders, let list = config.remindersList else { return nil }
    let yours = reminders(from: todo, meeting: title, startedAt: parseISO(meta.startedAt), myName: config.myName)
    guard !yours.isEmpty else { return nil }
    do {
        try store.add(yours, toList: list)
        return nil
    } catch {
        logFailure(.calls, "Adding to-dos to Reminders", error)
        return failed(error.localizedDescription)
    }
}
