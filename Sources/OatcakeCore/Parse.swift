// Reading the meeting files for the rendered views. Each format Oatcake has written, plus Granola's
// imports, is understood.

import Foundation

/// "0:20" → "00:20", so every timestamp reads the same way.
public func padStamp(_ stamp: String) -> String {
    stamp.range(of: #"^\d:\d\d$"#, options: .regularExpression) != nil ? "0" + stamp : stamp
}

/// "12:34" or "1:02:03" → seconds.
public func seconds(_ stamp: String) -> Double {
    let p = stamp.split(separator: ":").map { Double($0) ?? 0 }
    return p.count == 3 ? p[0] * 3600 + p[1] * 60 + p[2] : p.count == 2 ? p[0] * 60 + p[1] : 0
}

/// "03:09", or "1:02:09" past an hour.
public func clock(_ seconds: Double) -> String {
    // A time that isn't one (from a damaged import) reads as the start, and none runs past 99 hours.
    let s = seconds.isFinite ? Int(min(max(0, seconds), 359_999).rounded(.down)) : 0
    let mmss = String(format: "%02d:%02d", (s % 3600) / 60, s % 60)
    return s >= 3600 ? "\(s / 3600):\(mmss)" : mmss
}

public struct TranscriptLine: Equatable, Sendable {
    public var stamp: String
    public var at: Double
    public var speaker: String
    public var text: String
}

/// A time into a call as it's written, "12:34" or "1:02:03": the one pattern for it, used wherever one is looked for.
let stampForm = #"\d{1,2}:\d\d(?::\d\d)?"#
private let stampPattern = "(\(stampForm))"
private let transcriptFormats: [NSRegularExpression] = [
    // **[12:34] Name:** text   (Oatcake)
    #"^\*\*\[\#(stampPattern)\]\s+(.+?):\*\*\s*(.*)$"#,
    // [12:34] **Name:** text
    #"^\[\#(stampPattern)\]\s+\*\*(.+?):\*\*\s*(.*)$"#,
    // [12:34] System audio (Name): text   /   [12:34] Microphone: text   (Granola)
    #"^\[\#(stampPattern)\]\s+([^:]{1,80}?):\s+(.*)$"#,
].map { try! NSRegularExpression(pattern: $0) }

func groups(_ match: NSTextCheckingResult, in text: String) -> [String?] {
    (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
}

func firstMatch(_ regex: NSRegularExpression, _ text: String) -> [String?]? {
    regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)).map { groups($0, in: text) }
}

public func parseTranscript(_ markdown: String) -> [TranscriptLine] {
    markdown.components(separatedBy: "\n").compactMap(transcriptLine)
}

/// One line of a transcript as something someone said at a time, in any of the forms above; nil for a line in none of them.
private func transcriptLine(_ raw: String) -> TranscriptLine? {
    let line = raw.trimmed
    for format in transcriptFormats {
        if let g = firstMatch(format, line), let stamp = g[1], let speaker = g[2] {
            let name = speaker.replacingOccurrences(of: #"^System audio \((.+)\)$"#, with: "$1", options: .regularExpression)
            return TranscriptLine(stamp: padStamp(stamp), at: seconds(stamp), speaker: name, text: g[3] ?? "")
        }
    }
    return nil
}

/// A line of a transcript as the Transcript tab shows it.
public enum TranscriptRow: Equatable, Sendable {
    /// Said by someone at a time, as parseTranscript reads it.
    case said(TranscriptLine)
    /// Any other line, trimmed: one without a time or a name (a Granola import's, or one added by hand),
    /// or the line a part carried on starts with (isCarriedOnLine).
    case plain(String)
}

/// Every line of a transcript that has anything on it, in order: nothing in the file is left out of
/// view, whichever of its lines can be read as said by someone at a time.
public func transcriptRows(_ markdown: String) -> [TranscriptRow] {
    markdown.components(separatedBy: "\n").compactMap { raw in
        if let said = transcriptLine(raw) { return .said(said) }
        let line = raw.trimmed
        return line.isEmpty ? nil : .plain(line)
    }
}

public struct NoteLine: Equatable, Sendable {
    /// nil for a prep note written before the call, and for a line added after it.
    public var stamp: String?
    public var text: String
    /// Added after the call, by an app Oatcake lets add to meetings: "- [added] …" (addNote).
    public var added = false
}

/// What marks a line added to a meeting's notes after the call, where a time would be.
let addedNoteMark = "added"

private let noteFormat = try! NSRegularExpression(pattern: #"^\s*[-*]\s+(?:\[(?:\#(stampPattern)|(\#(addedNoteMark)))\]\s+)?(.*)$"#)

public func parseNotes(_ markdown: String) -> [NoteLine] {
    markdown.components(separatedBy: "\n").compactMap(noteLine)
}

/// A line of notes.md read as a note: a point, with its time or its mark if it has one. Nil for any
/// other line, and for a point whose text starts like a transcript line (`**Name:**`).
private func noteLine(_ line: String) -> NoteLine? {
    guard let g = firstMatch(noteFormat, line), let text = g[3]?.trimmed, !text.isEmpty, !startsLikeSaid(text) else { return nil }
    return NoteLine(stamp: g[1].map(padStamp), text: text, added: g[2] != nil)
}

/// Text that starts like a line of a transcript (`**Name:**`).
private func startsLikeSaid(_ text: String) -> Bool {
    text.range(of: #"^\*\*[^*]+:\*\*"#, options: .regularExpression) != nil
}

/// A line of notes.md as My notes shows it.
public enum NoteRow: Equatable, Sendable {
    /// A note, as parseNotes reads it.
    case note(NoteLine)
    /// A markdown heading (`## Action items`, as a Granola import's notes can have), without its marks.
    case heading(String)
    /// Any other line, trimmed: a paragraph typed in, say.
    case plain(String)
}

/// A markdown heading: its marks, and any it closes with, either side of its words (group 1).
private let noteHeading = try! NSRegularExpression(pattern: #"^#{1,6}(?:[ \t]+(.*?))?(?:[ \t]+#+)?[ \t]*$"#)
/// A line that's only a rule (`---`, `***`, `___`, spaced or not): markdown's, not words.
private let noteRule = try! NSRegularExpression(pattern: #"^([-*_])(?:[ \t]*\1){2,}[ \t]*$"#)

/// Every line of notes.md that has anything on it, in order: nothing in the file is left out of view,
/// whichever of its lines are notes. A heading is shown without its marks. An older file's title
/// block is left out, as from any file (stripHeader), and so are a rule, an empty heading and a
/// point with nothing after its dash.
public func noteRows(_ markdown: String) -> [NoteRow] {
    stripHeader(markdown).components(separatedBy: "\n").compactMap { raw in
        let line = raw.trimmed
        // Before the points: "- - -" is a rule, not a point that says "- -".
        if firstMatch(noteRule, line) != nil { return nil }
        if let note = noteLine(raw) { return .note(note) }
        if let heading = firstMatch(noteHeading, line) { return heading[1].map(\.trimmed).flatMap { $0.isEmpty ? nil : .heading($0) } }
        return line.isEmpty || line == "-" || line == "*" ? nil : .plain(line)
    }
}

/**
 * What the summary's model is given of notes.md: every line My notes shows (noteRows), in order, each
 * note as it is, and a paragraph or a heading's words as a note with no time, as a prep note written
 * before the call has none. A line that starts like a transcript line (`**Name:**`), point or not, is
 * left out, as it isn't a note: My notes shows it as written, but the model would take it for a line
 * someone said.
 */
func notesForSummary(_ markdown: String) -> [NoteLine] {
    noteRows(markdown).compactMap { row in
        switch row {
        case .note(let note): note
        case .heading(let words): NoteLine(stamp: nil, text: words)
        case .plain(let line):
            // A point's text after its dash and any time or mark, as noteLine reads it.
            startsLikeSaid(firstMatch(noteFormat, line)?[3]?.trimmed ?? line) ? nil : NoteLine(stamp: nil, text: line)
        }
    }
}

public struct Todo: Equatable, Hashable, Sendable {
    /// Line number in todo.md, for ticking it off.
    public var line: Int
    public var done: Bool
    public var text: String
    public var owner: String
    public var due: String
    public var stamp: String
}

private let todoFormat = try! NSRegularExpression(pattern: #"^\s*[-*]\s+\[( |x|X)\]\s+(.*)$"#)
private let lonelyStamp = try! NSRegularExpression(pattern: #"^\[\#(stampPattern)\]$"#)

/**
 * "- [ ] Task — Owner — due 30 Oct — [12:34]" (owner, due date and time optional). Only the
 * last piece that isn't the due date or the time is the owner: a task can have a spaced dash of its
 * own ("Compare A — B pricing — John"), and that part stays in the task.
 */
public func parseTodos(_ markdown: String) -> [Todo] {
    markdown.components(separatedBy: "\n").enumerated().compactMap { index, line in
        guard let g = firstMatch(todoFormat, line), let box = g[1], let body = g[2] else { return nil }
        let pieces = body.replacingOccurrences(of: #"\s+—\s+"#, with: "\u{0}", options: .regularExpression).components(separatedBy: "\u{0}")
        var todo = Todo(line: index, done: box != " ", text: pieces[0], owner: "", due: "", stamp: "")
        var words: [String] = []
        for p in pieces.dropFirst() {
            if let stamp = firstMatch(lonelyStamp, p)?[1] ?? nil {
                todo.stamp = padStamp(stamp)
            } else if p.range(of: #"^due\s+"#, options: [.regularExpression, .caseInsensitive]) != nil {
                todo.due = p.replacingOccurrences(of: #"^due\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            } else {
                words.append(p)
            }
        }
        todo.owner = words.popLast() ?? ""
        todo.text = ([pieces[0]] + words).joined(separator: " — ")
        return todo
    }
}

/// todo.md with one item ticked or unticked.
public func toggleTodo(_ markdown: String, line: Int) -> String {
    var lines = markdown.components(separatedBy: "\n")
    guard lines.indices.contains(line), let range = lines[line].range(of: #"\[( |x|X)\]"#, options: .regularExpression) else { return markdown }
    lines[line].replaceSubrange(range, with: lines[line][range] == "[ ]" ? "[x]" : "[ ]")
    return lines.joined(separator: "\n")
}

/// todo.md with `todo`, as the list on screen read it, ticked or unticked where it is now (findTodo).
/// nil when it can't be told which to-do that is any more.
public func toggleTodo(_ markdown: String, _ todo: Todo) -> String? {
    findTodo(markdown, todo).map { toggleTodo(markdown, line: $0.line) }
}

/**
 * `known`, a to-do as a list on screen read it, in todo.md as it is now, which may have changed since:
 * the one at its line when that's still it, otherwise the only other one that says the same
 * (sameTodo). nil when none does, or several do and there's no telling which it was: one with the same
 * task and another owner is someone else's to-do, never taken for it.
 */
private func findTodo(_ markdown: String, _ known: Todo) -> Todo? {
    let todos = parseTodos(markdown)
    if let there = todos.first(where: { $0.line == known.line }), sameTodo(there, known) { return there }
    let alike = todos.filter { sameTodo($0, known) }
    return alike.count == 1 ? alike[0] : nil
}

/// Whether two readings of a to-do say the same: its task, owner, due date and time. Not its tick:
/// ticking it doesn't make it another to-do, and ⌘Z finds it ticked.
private func sameTodo(_ a: Todo, _ b: Todo) -> Bool {
    a.text == b.text && a.owner == b.owner && a.due == b.due && a.stamp == b.stamp
}

/// Whether `todo` (found as toggleTodo finds it) is ticked in todo.md. nil when it can't be told which
/// to-do that is any more.
public func isTicked(_ markdown: String, _ todo: Todo) -> Bool? { findTodo(markdown, todo)?.done }

/// todo.md with `todo` (found as toggleTodo finds it) written as `body` instead, its tick kept, or
/// taken out when `body` is nil. nil when it can't be told which to-do that is any more.
public func editTodo(_ markdown: String, _ todo: Todo, to body: String?) -> String? {
    guard let found = findTodo(markdown, todo) else { return nil }
    var lines = markdown.components(separatedBy: "\n")
    if let body {
        guard let box = lines[found.line].range(of: #"^\s*[-*]\s+\[( |x|X)\]\s+"#, options: .regularExpression) else { return nil }
        lines[found.line] = lines[found.line][..<box.upperBound] + body.trimmed
    } else {
        lines.remove(at: found.line)
    }
    return lines.joined(separator: "\n")
}

/// A to-do as it would be typed to make it again: "Send the deck - Jane - due 6 Nov", for editing it.
public func typedForm(_ todo: Todo) -> String {
    [todo.text, todo.owner, todo.due.isEmpty ? "" : "due \(todo.due)", todo.stamp.isEmpty ? "" : "[\(todo.stamp)]"]
        .filter { !$0.isEmpty }.joined(separator: " - ")
}

/**
 * A typed to-do in todo.md's form. " - " and " -- " count as the separator (an em dash is awkward
 * to type), and `owner` fills in when none is given: "Send the deck - due 6 Nov" with owner
 * "John" becomes "Send the deck — John — due 6 Nov". As in parseTodos, only the last piece that
 * isn't a field is the owner: "Send the deck - draft two - Jane" keeps "Send the deck - draft two".
 */
public func typedTodo(_ text: String, owner: String? = nil) -> String {
    // The pieces, with the separators typed between them (pieces at even places, separators at odd).
    let parts = text.trimmed.replacingOccurrences(of: #"\s+(?:—|--|-)\s+"#, with: "\u{0}$0\u{0}", options: .regularExpression).components(separatedBy: "\u{0}")
    let pieces = stride(from: 0, to: parts.count, by: 2).map { parts[$0] }
    let isField = { (p: String) in
        p.range(of: #"^due\s"#, options: [.regularExpression, .caseInsensitive]) != nil
            || p.range(of: "^\\[\(stampForm)\\]$", options: .regularExpression) != nil
    }
    let named = pieces.indices.dropFirst().last { !isField(pieces[$0]) }
    var task = pieces[0]
    for i in pieces.indices.dropFirst() where !isField(pieces[i]) && i != named { task += parts[2 * i - 1] + pieces[i] }
    let who = named.map { pieces[$0] } ?? owner.flatMap { $0.isEmpty ? nil : $0 }
    return ([task] + (who.map { [$0] } ?? []) + pieces.filter(isField)).joined(separator: " — ")
}

/**
 * A due date for the examples of a to-do to type: a week from `now` ("8 Jan"), so it isn't one that's
 * gone by, and always one dueDate reads. A date rather than "Friday": your own list has no meeting to
 * count from, so a day's name there is always the next one, and the to-do is never overdue.
 */
public func exampleDue(now: Date = Date()) -> String {
    let due = gregorian.date(byAdding: .day, value: 7, to: now) ?? now
    // In dueDate's month names, whatever this Mac's language.
    return due.formatted(Date.VerbatimFormatStyle(format: "\(day: .defaultDigits) \(month: .abbreviated)", locale: Locale(identifier: "en_US_POSIX"),
                                                  timeZone: gregorian.timeZone, calendar: gregorian))
}

/// todo.md with a new open to-do at the end.
public func addTodo(_ markdown: String, _ text: String) -> String {
    let base = markdown.replacingOccurrences(of: #"\s*$"#, with: "", options: .regularExpression)
    return "\(base.isEmpty ? "" : base + "\n")- [ ] \(text.trimmed)\n"
}

/**
 * todo.md with the to-do `text` ticked (`done`) or unticked, for an app that knows a to-do by what
 * list_todos gives over MCP: its text and, when several have that, its `owner` ("" for nobody's). As
 * it's written there if one is, and otherwise however it's spelt. Asked twice, the second tick is a
 * no-op rather than an untick or another to-do's tick. nil when no to-do has that text (and owner).
 *
 * When several do, it throws, listing them, rather than choose: one of them ticked already doesn't
 * mean another was meant. But not when there's nothing to choose: every one is as asked already, or
 * they're the same in all that list_todos gives and only one of them isn't.
 */
func markTodo(_ markdown: String, text: String, owner: String? = nil, done: Bool) throws -> String? {
    var found = parseTodos(markdown).filter { $0.text == text }
    if let owner {
        let exact = found.filter { $0.owner == owner }
        found = exact.isEmpty ? found.filter { personKey($0.owner) == personKey(owner) } : exact
    }
    guard !found.isEmpty else { return nil }
    let left = found.filter { $0.done != done }
    if left.isEmpty { return markdown }
    let alike = found.allSatisfy { $0.owner == found[0].owner && $0.due == found[0].due }
    if left.count == 1, alike { return toggleTodo(markdown, line: left[0].line) }
    let listed = found.map { todo in
        "- \(todo.text); \(todo.owner.isEmpty ? "no owner" : "owner: \(todo.owner)"); \(todo.due.isEmpty ? "no due date" : "due: \(todo.due)"); \(todo.done ? "ticked" : "open")"
    }
    let verb = done ? "tick" : "untick"
    let next = Set(found.map(\.owner)).count > 1
        ? "Ask the user which one they mean, then give its owner as it’s written here (\"\" for no owner)."
        : "Their owner doesn’t tell them apart, so the user has to \(verb) the one they mean in Oatcake."
    throw OatcakeError("More than one to-do matches, so nothing was \(verb)ed:\n\(listed.joined(separator: "\n"))\n\(next)")
}

/// notes.md with a new line at the end, marked "[added]" where a time would be: an app adding to the
/// notes after the call wasn't there to give one, and a line without either is a prep note.
func addNote(_ markdown: String, _ text: String) -> String {
    let base = markdown.replacingOccurrences(of: #"\s*$"#, with: "", options: .regularExpression)
    return "\(base.isEmpty ? "" : base + "\n")- [\(addedNoteMark)] \(text.trimmed)\n"
}

/// A day said the way it is in a call ("tomorrow", "Friday", "next week", "end of the month"), worked
/// out from the day of the meeting. A weekday is the next one, the meeting's own day included.
private func relativeDue(_ due: String, from met: Date) -> Date? {
    let calendar = gregorian
    let day = calendar.startOfDay(for: met)
    let text = due.trimmed.lowercased().replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    func adding(_ days: Int) -> Date? { calendar.date(byAdding: .day, value: days, to: day) }
    /// Days from the meeting to the next `weekday` (1 = Sunday), none when it's that day.
    func until(_ weekday: Int) -> Int { (weekday - calendar.component(.weekday, from: day) + 7) % 7 }
    switch text {
    case "today": return day
    case "tomorrow": return adding(1)
    case "next week": return adding(until(2) == 0 ? 7 : until(2))
    case "end of week", "end of the week": return adding(until(6))
    case "end of month", "end of the month":
        return calendar.dateInterval(of: .month, for: day).flatMap { calendar.date(byAdding: .day, value: -1, to: $0.end) }
    default: break
    }
    let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    let name = text.replacingOccurrences(of: #"^(this|next|on|by) "#, with: "", options: .regularExpression)
    guard let index = weekdays.firstIndex(where: { $0 == name || $0.prefix(3) == name }) else { return nil }
    return adding(until(index + 1))
}

/// An item on the combined To-dos page.
public struct TodoItem: Identifiable, Equatable, Sendable {
    public var todo: Todo
    public var meeting: MeetingTodos
    public var dueDate: Date?
    public var id: String { "\(meeting.path):\(todo.line)" }

    /// Whether this is the to-do `known` was when it was read, a row kept while its list is read again
    /// (the one being edited on the To-dos page): the one a tick or an edit of `known` would change in
    /// this item's list (findTodo). Not whichever is on its line now: a line above taken out of the
    /// file moves it up, and the to-do under it takes its line.
    public func isSame(as known: TodoItem) -> Bool {
        meeting.path == known.meeting.path && sameTodo(todo, known.todo) && findTodo(meeting.todo, known.todo)?.line == todo.line
    }

    public func isOverdue(today: Date = Calendar.current.startOfDay(for: Date())) -> Bool {
        !todo.done && dueDate.map { $0 < today } == true
    }

    /**
     * Its group on the To-dos page grouped by due date. Weeks are calendar weeks: "This week" runs
     * to Sunday, "Next week" the seven days after. They're counted in days on the calendar, not in
     * steps of 24 hours, which in a week the clocks change in end the week an hour out, putting next
     * week's Sunday under Later.
     */
    public func dueGroup(today: Date, calendar: Calendar = gregorian) -> DueGroup {
        guard let due = dueDate else { return .noDate }
        let today = calendar.startOfDay(for: today)
        if due < today { return todo.done ? .dueEarlier : .overdue }
        if calendar.isDate(due, inSameDayAs: today) { return .today }
        let weekday = calendar.component(.weekday, from: today)
        guard let sunday = calendar.date(byAdding: .day, value: (8 - weekday) % 7, to: today),
              let nextSunday = calendar.date(byAdding: .day, value: 7, to: sunday) else { return .later }
        return due <= sunday ? .thisWeek : due <= nextSunday ? .nextWeek : .later
    }
}

/// The order to-dos are listed in: earliest due first, those with no date last, and of two due the
/// same day, the newer meeting's first.
public func dueFirst(_ a: TodoItem, _ b: TodoItem) -> Bool {
    let da = a.dueDate ?? .distantFuture, db = b.dueDate ?? .distantFuture
    return da != db ? da < db : (a.meeting.startedAt ?? .distantPast) > (b.meeting.startedAt ?? .distantPast)
}

/// When a to-do is due, as the To-dos page says it: "Today", "Tomorrow", "Fri 6 Nov", or "No date".
public func dueLabel(_ item: TodoItem, today: Date) -> String {
    guard let due = item.dueDate else { return "No date" }
    // Days on the calendar: a day the clocks change on is still one day.
    let d = gregorian.dateComponents([.day], from: gregorian.startOfDay(for: today), to: due).day ?? 0
    return d == 0 ? "Today" : d == 1 ? "Tomorrow" : shortDay(due, now: today)
}

/// The To-dos page's groups by due date, in the order they're listed.
public enum DueGroup: Int, CaseIterable, Comparable, Sendable {
    case overdue, dueEarlier, today, thisWeek, nextWeek, later, noDate

    public var title: String {
        switch self {
        case .overdue: "Overdue"
        case .dueEarlier: "Was due earlier"
        case .today: "Today"
        case .thisWeek: "This week"
        case .nextWeek: "Next week"
        case .later: "Later"
        case .noDate: "No due date"
        }
    }

    public static func < (a: DueGroup, b: DueGroup) -> Bool { a.rawValue < b.rawValue }
}

/**
 * Every to-do as an item, with its due date worked out. Those of a meeting whose todo.md (and title
 * and date) are as they were in `previous` are taken from there: a tick changes one file, and the
 * rest of the library needn't be worked out again. Your own list's are always worked out again: with
 * no meeting to count from, "due tomorrow" counts from today, which changes at midnight.
 */
public func allTodoItems(_ meetings: [MeetingTodos], reusing previous: [TodoItem] = []) -> [TodoItem] {
    let before = Dictionary(grouping: previous, by: \.meeting.path)
    return meetings.flatMap { m in
        if m.startedAt != nil, let items = before[m.path], items.first?.meeting == m { return items }
        return parseTodos(m.todo).map { TodoItem(todo: $0, meeting: m, dueDate: dueDate($0.due, meetingDate: m.startedAt)) }
    }
}

/// The formats a due date is read in, each made once: making a formatter is most of the cost of reading one.
private final class DueFormatters: @unchecked Sendable {
    private let lock = NSLock()
    private let formatters: [DateFormatter] = ["MMM d yyyy", "MMMM d yyyy", "MMM d, yyyy", "MMMM d, yyyy", "d MMM yyyy", "d MMMM yyyy", "yyyy-MM-dd", "M/d/yyyy"].map {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.isLenient = true
        // The day alone is wanted, so it's read as a day in UTC and made a day here below, whatever zone this Mac is in now.
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = $0
        return f
    }

    /**
     * The year, month and day of the first format that reads one of `texts` as the day written in it.
     * A lenient format reads many spellings of a date, and also makes a date of text that isn't in
     * its form ("2026-12-18" read as month, day, year is a day in the year 186) or isn't a day at all
     * ("Feb 30" is the 2nd of March). So a reading counts only when its numbers are the ones written:
     * a day and a year beside a month's name, or in numbers alone, month first or year first.
     */
    func day(_ texts: [String]) -> DateComponents? {
        lock.withLock {
            for formatter in formatters {
                for text in texts {
                    guard let read = formatter.date(from: text) else { continue }
                    let day = formatter.calendar.dateComponents(in: formatter.timeZone, from: read)
                    guard let y = day.year, let m = day.month, let d = day.day else { continue }
                    // Digits of any script, as the formats read them. A run too long for an Int wraps round rather than trapping.
                    let written = text.split(whereSeparator: { !$0.isWholeNumber }).map { $0.reduce(0) { $0 &* 10 &+ ($1.wholeNumberValue ?? 0) } }
                    if written.sorted() == [y, d].sorted() || written == [m, d, y] || written == [y, m, d] { return day }
                    // Day first: the formats come to this reading only once month first has failed, so "18/12/2026" and never "5/6/2026".
                    if written == [d, m, y] { return day }
                }
            }
            return nil
        }
    }
}
private let dueFormatters = DueFormatters()

/**
 * "Fri, Oct 30" → a date. To-dos give no year, so it's the meeting's year, or the next one when that
 * would put it well before the meeting (a December call agreeing something for January).
 */
public func dueDate(_ due: String, meetingDate: Date? = nil) -> Date? {
    guard !due.trimmed.isEmpty else { return nil }
    let met = meetingDate ?? Date()
    let calendar = gregorian
    if let day = relativeDue(due, from: met) { return day }
    let text = due.replacingOccurrences(of: #"^[A-Za-z]+,\s*"#, with: "", options: .regularExpression).trimmed
    let hasYear = text.range(of: #"\d{4}"#, options: .regularExpression) != nil
    let candidates = hasYear ? [text] : ["\(text) \(calendar.component(.year, from: met))"]
    guard let day = dueFormatters.day(candidates), let year = day.year,
          // A year a century or more from the meeting is a slip of the hand, and no day to group by or be reminded on.
          abs(year - calendar.component(.year, from: met)) < 100,
          var date = calendar.date(from: DateComponents(year: year, month: day.month, day: day.day)) else { return nil }
    if !hasYear, date < met.addingTimeInterval(-60 * 86_400) { date = calendar.date(byAdding: .year, value: 1, to: date)! }
    return calendar.startOfDay(for: date)
}
