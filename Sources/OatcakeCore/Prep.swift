import Foundation

/**
 * Prep notes written on New recording, kept until the call is recorded: you can write them hours
 * ahead, go and look at something else, and find them there when you come back. They're kept per
 * calendar event (one occurrence of it), or under "" for a recording that isn't from the calendar.
 * Once the call starts they become the first lines of its notes and are forgotten here.
 *
 * An occurrence is known by the event's UID and its day, not its start time: a call moved from two
 * o'clock to three keeps its prep.
 */
public enum PrepNotes {
    struct Entry: Codable, Equatable {
        var notes: [String]
        var savedAt: String
    }

    /// Prep for a call that never got recorded isn't kept for ever.
    static let keptFor: TimeInterval = 30 * 86_400

    /// An event's prep. Throws when prep.json is there and can't be read (readJSONIfThere).
    public static func load(_ event: String?, from file: URL = Paths.prep) throws -> [String] {
        let entries = try all(file)
        // Prep saved by an earlier version is under the event's whole id.
        return (entries[key(event)] ?? entries[event ?? ""])?.notes ?? []
    }

    /// What an event's prep is kept under: "<uid>@2026-11-05" for the id "<uid>@2026-11-05T14:00:00.000Z"
    /// (the day in your own time zone). Anything that isn't such an id is its own key.
    public static func key(_ event: String?) -> String {
        guard let event, let at = event.lastIndex(of: "@"), let start = parseISO(String(event[event.index(after: at)...])) else { return event ?? "" }
        let day = gregorian.dateComponents([.year, .month, .day], from: start)
        return "\(event[..<at])@" + String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    /// Saving none forgets the event's prep.
    public static func save(_ event: String?, _ notes: [String], to file: URL = Paths.prep, now: Date = Date()) throws {
        try change(event, in: file, now: now) { _ in notes }
    }

    /// Adds points after an event's prep as it's saved now, and returns all of it. As saved now, not as
    /// a screen last read it: an app may have added to it over MCP meanwhile, or New recording may be
    /// open on it while an app adds.
    @discardableResult
    public static func add(_ event: String?, _ notes: [String], to file: URL = Paths.prep, now: Date = Date()) throws -> [String] {
        try change(event, in: file, now: now) { $0 + notes }
    }

    /// Takes a point out of an event's prep as it's saved now, by its text (the first with that text),
    /// and returns the rest: a point added meanwhile, which moves the others along, stays.
    @discardableResult
    public static func remove(_ event: String?, _ point: String, from file: URL = Paths.prep) throws -> [String] {
        try change(event, in: file, now: Date()) { notes in
            var rest = notes
            if let index = rest.firstIndex(of: point) { rest.remove(at: index) }
            return rest
        }
    }

    /// Only one change to prep.json at a time in this process; the folder's lock (holdingFolderLock)
    /// keeps the MCP server's out from between reading the file and writing it back.
    private static let changing = NSLock()

    /// Reads an event's prep as it's saved now, writes back what `edit` makes of it (blank points left
    /// out), and returns that. Prep that has been kept too long goes as anything is saved.
    @discardableResult
    private static func change(_ event: String?, in file: URL, now: Date, _ edit: ([String]) -> [String]) throws -> [String] {
        try changing.withLock {
            try holdingFolderLock(file.deletingLastPathComponent()) {
                // A file that can't be read stops the change: written back, it would lose every other call's prep.
                let saved = try all(file)
                // Prep saved by an earlier version is under the event's whole id.
                let before = (saved[key(event)] ?? saved[event ?? ""])?.notes ?? []
                var entries = saved.filter { now.timeIntervalSince(parseISO($0.value.savedAt) ?? .distantPast) < keptFor }
                let kept = edit(before).map(\.trimmed).filter { !$0.isEmpty }
                entries[event ?? ""] = nil
                entries[key(event)] = kept.isEmpty ? nil : Entry(notes: kept, savedAt: isoString(now))
                if entries.isEmpty {
                    try? FileManager.default.removeItem(at: file)
                } else {
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try writeAtomic(file, try encodeJSON(entries) + "\n")
                }
                return kept
            }
        }
    }

    private static func all(_ file: URL) throws -> [String: Entry] {
        do { return try readJSONIfThere([String: Entry].self, file) ?? [:] } catch {
            logFailure(.files, "Reading prep notes", error, once: true)
            throw error
        }
    }
}

/**
 * Typed or pasted text as prep notes, one per line: an agenda pasted from an email or a document
 * comes in as its points, without the bullets, numbers or tick boxes they were listed with.
 */
public func prepLines(_ text: String) -> [String] {
    text.components(separatedBy: .newlines).compactMap { line in
        let point = line.replacingOccurrences(of: #"^\s*(?:(?:[-*•–—·▪◦‣]|\d{1,3}[.)])\s+)?(?:\[[ xX]?\]\s+)?"#, with: "", options: .regularExpression).trimmed
        return point.isEmpty ? nil : point
    }
}

/**
 * The notes of a call whose recorder never started, as they go to the call that takes its place:
 * prep notes there, after its own, under a line that names the call they're from, so they're easy
 * to tell apart and to move. The line is a prep note too, a point in notes.md like the rest
 * ("- Notes from “Weekly sync”, which wasn’t recorded:"), so nothing that reads the notes needs to
 * know about it. None when the call had no notes.
 */
public func notesFromUnrecordedCall(title: String, notes: [String]) -> [String] {
    let points = notes.map(\.trimmed).filter { !$0.isEmpty }
    guard !points.isEmpty else { return [] }
    // On one line whatever the title has in it: a line break would end the point in notes.md.
    let name = title.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmed
    let line = name.isEmpty || name == untitledMeeting ? "Notes from a call that wasn’t recorded:" : "Notes from “\(name)”, which wasn’t recorded:"
    return [line] + points
}

/**
 * Where notes moved by notesFromUnrecordedCall are in the notes of the call they went to: together,
 * in order, each still a prep note with its words as they were moved. nil when they aren't: one has
 * been changed, taken out or added to since, and they're left for you to sort out.
 */
public func findMovedNotes(_ moved: [String], in notes: [(text: String, prep: Bool)]) -> Range<Int>? {
    guard !moved.isEmpty, notes.count >= moved.count else { return nil }
    return (0...(notes.count - moved.count)).lazy.map { $0..<($0 + moved.count) }.first { range in
        zip(notes[range], moved).allSatisfy { $0.prep && $0.text.trimmed == $1 }
    }
}
