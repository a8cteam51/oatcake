// Carry On Recording: more of a call that's saved already, recorded into its meeting. The later part is
// recorded and analysed on its own, like any call, and saved into the meeting rather than a folder of
// its own. Its transcript goes after the meeting's, its times carrying on from where the meeting's
// recording ended, with a line between the two saying when it carried on. A summary of it goes below
// the meeting's, under a heading of its own, and its to-dos below the meeting's. What was there stays.

import Foundation

/// What call.json holds for a recording that carries on a saved meeting.
public struct CarryOn: Codable, Equatable, Hashable, Sendable {
    /// The meeting, relative to the Meetings folder, when recording started: where it's looked for first.
    public var meeting: String
    /// The recording the meeting was saved from (its meeting.json's `recording`): how it's found
    /// wherever it has been moved or renamed to since.
    public var recording: String
    public init(meeting: String, recording: String) {
        self.meeting = meeting
        self.recording = recording
    }
}

/// A later part of a meeting, as meeting.json's `carriedOn` lists them, in order.
public struct CarriedOnPart: Codable, Equatable, Sendable {
    /// The recording it was saved from.
    public var recording: String
    /// When its recording started: what the line before it in the transcript, and its summary's heading, say.
    public var startedAt: String
    /// Seconds into the meeting it starts at: its transcript's times, and its audio in audio.m4a, start here.
    public var at: Double
    public init(recording: String, startedAt: String, at: Double) {
        self.recording = recording
        self.startedAt = startedAt
        self.at = at
    }
}

extension MeetingMeta {
    /// Every recording the meeting was saved from, in order: the first, then each it was carried on with.
    public var recordings: [String] { (recording.map { [$0] } ?? []) + (carriedOn ?? []).map(\.recording) }

    /// Where part `index` (0 for the first) starts and ends on the meeting's clock, in seconds.
    func span(ofPart index: Int) -> (from: Double, to: Double) {
        let later = carriedOn ?? []
        let from = index == 0 ? 0 : later.indices.contains(index - 1) ? later[index - 1].at : .infinity
        return (from, later.indices.contains(index) ? later[index].at : .infinity)
    }
}

// MARK: - The line that says when it carried on

/// "Carried on at 14:05" ("at 2:05 PM" on a 12-hour clock), with the day after it when that isn't the
/// day the meeting started: what the transcript's line and the summary's heading say. In the Mac's
/// region, as they're read rather than read back: neither is looked for by these words.
public func carriedOnWords(_ startedAt: Date, meetingStartedAt: Date?, locale: Locale = .autoupdatingCurrent) -> String {
    let sameDay = meetingStartedAt.map { gregorian.isDate($0, inSameDayAs: startedAt) } ?? true
    return "Carried on at \(timeOfDay(startedAt, locale: locale))" + (sameDay ? "" : " on \(longDay(startedAt, locale: locale))")
}

/// The line between two parts of a transcript: "*Carried on at 14:05.*". A paragraph of its own and in
/// italics, with no time in square brackets, so it's never read as a line someone said: the transcript
/// tab, search, Ask, the MCP server, chapters and the summary's times all pass over it as such.
func carriedOnLine(_ words: String) -> String { "*\(words).*" }

/// That line, as it's looked for: whatever the time in it looks like.
private let carriedOnPattern = try! NSRegularExpression(pattern: #"^\*Carried on at [^*\n]+\*$"#)

/// Whether a line of a transcript is the line a later part starts with.
public func isCarriedOnLine(_ line: String) -> Bool { firstMatch(carriedOnPattern, line.trimmed) != nil }

/// The heading a later part's summary goes under, at the level of the summary's own topics.
func carriedOnHeading(_ words: String) -> String { "## \(words)" }

private let carriedOnHeadingPattern = try! NSRegularExpression(pattern: #"^#{1,6}[ \t]+Carried on at\b"#)

/// The words a later part of a meeting is headed with, from meeting.json.
func carriedOnWords(_ meta: MeetingMeta, part index: Int, locale: Locale = .autoupdatingCurrent) -> String? {
    guard index > 0, let part = meta.carriedOn?.dropFirst(index - 1).first, let start = parseISO(part.startedAt) else { return nil }
    return carriedOnWords(start, meetingStartedAt: parseISO(meta.startedAt), locale: locale)
}

// MARK: - The transcript in parts

/// transcript.md in its parts: the first part's paragraphs, then for each later part the line it
/// starts with and its paragraphs. A transcript never carried on is one part. Put together again
/// (joinedParts), the parts are the transcript, give or take the blank lines between paragraphs.
public func transcriptParts(_ transcript: String) -> [(line: String?, text: String)] {
    var parts: [(line: String?, text: String)] = [(nil, "")]
    var lines: [String] = []
    for row in transcript.components(separatedBy: "\n") {
        if isCarriedOnLine(row) {
            parts[parts.count - 1].text = lines.joined(separator: "\n").trimmed
            parts.append((row.trimmed, ""))
            lines = []
        } else {
            lines.append(row)
        }
    }
    parts[parts.count - 1].text = lines.joined(separator: "\n").trimmed
    return parts
}

/// The parts as transcript.md has them: a blank line between each paragraph, and one newline at the end.
func joinedParts(_ parts: [(line: String?, text: String)]) -> String {
    let pieces = parts.flatMap { [$0.line ?? "", $0.text] }.filter { !$0.trimmed.isEmpty }
    return pieces.joined(separator: "\n\n") + "\n"
}

/// The highest "Voice N" in a transcript, or 0. A later part's unnamed voices are numbered on from it:
/// an unnamed voice can't be matched across parts, and each "Voice N" stands for one voice only, so
/// that naming one later, or Rename People, names nobody else.
func highestVoiceNumber(in transcript: String) -> Int {
    meetingSpeakers(transcript).compactMap { s in firstMatch(voiceNumber, s.name)?[1].flatMap { Int($0) } }.max() ?? 0
}

private let voiceNumber = try! NSRegularExpression(pattern: #"^Voice (\d+)$"#)

/// How far a recording's unnamed voices are numbered on, as saving it numbers them: for a part of a
/// meeting carried on, the highest "Voice N" in the parts before it (its first is "Voice 3" after a
/// part with two); 0 for any other recording. For Who's who, so its cards say what the transcript will.
public func voiceNumbersFrom(_ rec: Recording, meetingsRoot: URL) -> Int {
    let saved = rec.state == .saved ? Recordings.meetingPath(rec, meetingsRoot: meetingsRoot) : nil
    guard let rel = saved ?? rec.carriesOn.flatMap({ Recordings.meetingPath(of: $0.recording, near: $0.meeting, meetingsRoot: meetingsRoot) }),
          let files = try? Meetings(root: meetingsRoot).read(rel) else { return 0 }
    let recordings = files.meta.recordings
    let index = recordings.firstIndex(of: rec.id) ?? (rec.carriesOn == nil ? 0 : recordings.count)
    return highestVoiceNumber(in: transcriptParts(files.transcript).prefix(index).map(\.text).joined(separator: "\n\n"))
}

/**
 * Where a part carried on now starts, in seconds into the meeting: where its recording ended, as
 * meeting.json says (its `length`, which a call that was paused or carried on has; otherwise its end
 * less its start, which is about what its audio.m4a runs to), rounded up to a whole second. Never at or
 * before the transcript's last line, which a meeting.json that has lost its times would give. And,
 * with the meeting's audio kept, never before `afterAudio` (meetingAudioTakesAPartFrom, a moment after
 * its audio.m4a ends, or will once the parts' audio still to come is on it): the part's audio is then
 * joined onto what's there as it is (joinAudio), and audio that runs a little past the clock (the two
 * can differ) isn't cut to make way for the part.
 */
func carriedOnStart(_ meta: MeetingMeta, transcript: String, afterAudio: Double? = nil) -> Double {
    let recorded = meta.length ?? parseISO(meta.endedAt).flatMap { end in parseISO(meta.startedAt).map { end.timeIntervalSince($0) } }
    let last = parseTranscript(transcript).map(\.at).max().map { $0 + 1 } ?? 0
    return max(recorded ?? 0, last, afterAudio ?? 0).rounded(.up)
}

/**
 * Where a part carried on can start for its audio to be joined onto the meeting's (audioTakesAPartFrom),
 * once the audio of every part before it is there. The meeting's audio.m4a (`audio`) is what's there
 * now; a part's own waits in its recording's folder (in `recordings`) until the tidy after its save
 * puts it on the end, or tries again when it couldn't. A part saved meanwhile goes after where that
 * will end, rather than so close that the whole file has to be made again. Nil with no audio, kept
 * or waiting.
 */
func meetingAudioTakesAPartFrom(_ meta: MeetingMeta, audio: URL?, recordings: URL) -> Double? {
    let waiting = meta.recordings.enumerated().compactMap { index, id -> Double? in
        let start = meta.span(ofPart: index).from
        guard start.isFinite, let dir = try? Recordings.dir(id, recordings: recordings) else { return nil }
        return audioTakesAPartFrom(after: dir, at: start)
    }
    return (waiting + [audio.flatMap(audioTakesAPartFrom)].compactMap { $0 }).max()
}

// MARK: - The summary in parts

/// A summary's body (without "Your notes") in its parts: what's before its first carried-on heading,
/// then each later part's section, from its heading to the next one. Joined with a blank line between
/// each, they're the body again.
func summarySections(_ body: String) -> [String] {
    var sections: [[String]] = [[]]
    for row in body.components(separatedBy: "\n") {
        if firstMatch(carriedOnHeadingPattern, row) != nil { sections.append([]) }
        sections[sections.count - 1].append(row)
    }
    return sections.map { $0.joined(separator: "\n").replacingOccurrences(of: #"^(?:[ \t]*\n)+|\s+$"#, with: "", options: .regularExpression) }
}

/**
 * The summary of the meeting before part `index`, as the model is given it: the first part's, and the
 * sections of the parts carried on before this one. They're found by their headings, not counted
 * off: a part that added nothing has no section, so the first so many could take in this part's own
 * (and its summary, written again, would be left out as a repeat of itself) or a later part's. A
 * section under a heading this part or a later one has too (they carried on in the same minute) is
 * left out: nothing says whose it is.
 */
func summaryBefore(part index: Int, in body: String, meta: MeetingMeta) -> String {
    let sections = summarySections(body)
    let headings = meta.recordings.indices.map { carriedOnWords(meta, part: $0).map(carriedOnHeading) }
    let earlier = Set(headings.prefix(index).compactMap { $0 }).subtracting(headings.dropFirst(index).compactMap { $0 })
    let before = sections.dropFirst().filter { earlier.contains($0.components(separatedBy: "\n").first?.trimmed ?? "") }
    return (sections.prefix(1) + before).joined(separator: "\n\n")
}

private func joinedSections(_ sections: [String]) -> String {
    let kept = sections.filter { !$0.trimmed.isEmpty }
    return kept.isEmpty ? "" : kept.joined(separator: "\n\n") + "\n"
}

/// A summary's headings one level down ("## Pricing" becomes "### Pricing"), so a later part's topics
/// sit under its own heading rather than beside it.
func deeperHeadings(_ markdown: String) -> String {
    markdown.replacingOccurrences(of: #"(?m)^(#{1,5})([ \t])"#, with: "$1#$2", options: .regularExpression)
}

/**
 * A summary's body with part `index`'s section in place: the summary before the meeting was first
 * carried on for part 0, or under `heading` for a later part. A section already under that heading is
 * replaced (of several, the `nth`, for parts carried on in the same minute); a new one goes before
 * those of the parts after it (`later`, their headings), or at the end. An empty `summary` for a
 * later part is no section.
 */
func withSection(_ body: String, part index: Int, heading: String?, summary: String, nth: Int = 0, later: [String] = []) -> String {
    var sections = summarySections(body)
    guard let heading else {
        sections[0] = summary.trimmed
        return joinedSections(sections)
    }
    let section = heading + "\n\n" + deeperHeadings(summary.trimmed)
    let firstLine = { (s: String) in s.components(separatedBy: "\n").first?.trimmed ?? "" }
    let same = sections.indices.dropFirst().filter { firstLine(sections[$0]) == heading }
    if summary.trimmed.isEmpty {
        // Nothing for this part (it added nothing to the summary before it): no section, and one it had goes.
        if same.indices.contains(nth) { sections.remove(at: same[nth]) }
    } else if same.indices.contains(nth) {
        sections[same[nth]] = section
    } else {
        let at = sections.indices.dropFirst().first { later.contains(firstLine(sections[$0])) } ?? sections.endIndex
        sections.insert(section, at: at)
    }
    return joinedSections(sections)
}

/// Whether a meeting's summary has a section of its own for this part of it: the summary before it
/// was carried on, for its first part, or the one under the part's heading. Not once a summary of the
/// whole meeting (Regenerate) has taken their place: what it says of the part is in the whole.
public func hasOwnSection(_ summary: String, meta: MeetingMeta, part recording: String) -> Bool {
    guard let index = meta.recordings.firstIndex(of: recording) else { return false }
    let firstLines = summarySections(withoutYourNotes(forReading(summary))).dropFirst().map { $0.components(separatedBy: "\n").first?.trimmed ?? "" }
    guard index > 0 else { return !firstLines.isEmpty }
    let headings = meta.recordings.indices.map { carriedOnWords(meta, part: $0).map(carriedOnHeading) }
    let nth = headings[..<index].filter { $0 == headings[index] }.count
    return firstLines.filter { $0 == headings[index] }.count > nth
}

// MARK: - Finding the meeting

/// Where `recording` went in the meeting at `rel`, when it was saved there as a later part of it: how
/// many seconds into the meeting it starts, and the meeting's title as it is now (it may have been
/// renamed while the part was recorded). nil when it's a meeting of its own. One carried on from a
/// meeting that couldn't be found (it was moved to the Trash while it was recorded) is saved as any call is.
public func carriedOnInto(_ recording: String, in rel: String, meetingsRoot: URL) -> (at: Double, title: String)? {
    guard let dir = try? resolveInside(meetingsRoot, rel),
          let meta = fileInside(meetingsRoot, dir, "meeting.json").flatMap({ tryJSON(MeetingMeta.self, $0) }),
          let at = meta.carriedOn?.first(where: { $0.recording == recording })?.at else { return nil }
    return (at, titleOfMeeting(rel, meta))
}

// MARK: - Parts whose summary is still to be written

/**
 * A part has just been saved into its meeting, and its section of the summary and its to-dos are to
 * be written after it: noted, by its recording, until they are. Kept in Oatcake's data folder
 * (carried-on.json), as the meetings waiting for Reminders or a script are (WaitingMeetings), so a part
 * whose summary is waiting, being written or has failed when Oatcake quits, crashes or is updated is
 * written the next time it opens (carriedOnSummariesOwed). Nothing else on disk says so: meeting.json
 * lists every part, and a part with no section may have added nothing, been saved with the transcript
 * only or been put aside; the other records are kept only while their settings are on; and the
 * recording's saved.json goes with its working folder straight after the save.
 */
public func expectCarriedOnSummary(part: String, file: URL = Paths.carriedOnSummaries, now: Date = Date()) throws {
    try changeWaiting(file, now: now) { $0.waiting[part] = isoString(now) }
}

/// The part's summary has been written (or it had nothing in it to summarise), or it was put aside
/// with Dismiss: it's no longer owed. One that can't be crossed off is crossed off at the next launch,
/// as its section is there by then, or is written again if it isn't (a part that added nothing).
public func carriedOnSummaryDone(part: String, file: URL = Paths.carriedOnSummaries, now: Date = Date()) {
    _ = try? changeWaiting(file, now: now) { $0.waiting.removeValue(forKey: part) }
}

/// A summary of the whole meeting at `rel` has been written, first or again: it's of every part in it
/// so far, so none of them is owed one of its own, but for those in `later`, whose own are still to be
/// written after it.
public func carriedOnSummariesDone(meeting rel: String, later: Set<String> = [], meetingsRoot: URL,
                                   file: URL = Paths.carriedOnSummaries, now: Date = Date()) {
    guard let dir = try? resolveInside(meetingsRoot, rel),
          let meta = fileInside(meetingsRoot, dir, "meeting.json").flatMap({ tryJSON(MeetingMeta.self, $0) }) else { return }
    let parts = meta.recordings.dropFirst().filter { !later.contains($0) }
    guard !parts.isEmpty else { return }
    _ = try? changeWaiting(file, now: now) { record in for part in parts { record.waiting.removeValue(forKey: part) } }
}

/**
 * At launch: the parts still owed their summary, each with its meeting where it is now, in the order
 * they're to be written (a meeting's parts in its order). A part whose section is in the summary
 * already was written, and Oatcake went before it could cross it off: it's crossed off now rather
 * than written twice. One whose meeting can't be found (deleted, in the Trash, or the Meetings folder
 * isn't there) is left out, and stays owed until it's forgotten (todoRemindersWait). Blocking: a
 * part's meeting is looked for through the whole Meetings folder.
 */
public func carriedOnSummariesOwed(meetingsRoot: URL, file: URL = Paths.carriedOnSummaries, now: Date = Date()) -> [(meeting: String, part: String)] {
    guard let waiting = try? changeWaiting(file, now: now, { Array($0.waiting.keys) }), !waiting.isEmpty else { return [] }
    let meetings = Meetings(root: meetingsRoot)
    var owed: [(meeting: String, part: String, index: Int)] = []
    for part in waiting.sorted() {
        guard let rel = Recordings.meetingPath(of: part, near: nil, meetingsRoot: meetingsRoot),
              let files = try? meetings.read(rel), let index = files.meta.recordings.firstIndex(of: part), index > 0 else { continue }
        if hasOwnSection(files.summary, meta: files.meta, part: part) {
            carriedOnSummaryDone(part: part, file: file, now: now)
        } else {
            owed.append((rel, part, index))
        }
    }
    return owed.sorted { ($0.meeting, $0.index) < ($1.meeting, $1.index) }.map { ($0.meeting, $0.part) }
}

// MARK: - Summarising a later part

/// Said after the summary's instructions (yours, a template's or Oatcake's own) for a later part of a
/// meeting. The summary before it is given for context, and its section is to cover this part only.
let carriedOnSummaryTask = """
    The meeting was carried on after a break, and the summary above is of the meeting before it. Summarise only the part after it carried on, from its transcript. Where it comes back to something in that summary, say what moved on, was decided or changed, rather than repeating what the summary already says. If this part adds nothing to that summary, reply with only the words: Nothing new.
    """

// MARK: - What the summary before it says already

/// Words nearly every sentence has, which say nothing about what a point is about: left out when
/// points are compared. "Again", "also" and "still" are how a point said before is often said again.
private let commonWords: Set<String> = [
    "a", "an", "the", "and", "or", "but", "of", "to", "in", "on", "at", "for", "by", "with", "from", "as", "into",
    "is", "was", "were", "be", "been", "are", "am", "it", "its", "this", "that", "these", "those", "than", "then",
    "they", "them", "their", "there", "which", "who", "whom", "whose", "will", "would", "should", "could", "can",
    "may", "might", "has", "have", "had", "do", "does", "did", "so", "if", "about", "after", "before", "during",
    "while", "both", "all", "any", "each", "again", "also", "still", "further",
]

private let listMarker = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s+"#)
private let headingLine = try! NSRegularExpression(pattern: #"^(#{1,6})[ \t]"#)

/// The words a point of a summary is compared by: lowercased, without its time, Markdown or
/// punctuation, without the common words, and cut to their stems by taking off -ing, -ed, -es or -s
/// and then a last e ("doubling", "doubled" and "double" are all "doubl"), so a point put a little
/// differently is still the same words. The stems are only compared, never shown.
func pointWords(_ line: String) -> Set<String> {
    let text = listMarker.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: "")
        .lowercased()
        .replacingOccurrences(of: #"\[\#(stampForm)\]"#, with: " ", options: .regularExpression)
        .replacingOccurrences(of: #"['’]"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
    return Set(text.split(separator: " ").map(String.init).filter { !commonWords.contains($0) }.map { word in
        var stem = word
        if let ending = ["ing", "ed", "es", "s"].first(where: { stem.hasSuffix($0) && stem.count - $0.count >= 2 }) { stem.removeLast(ending.count) }
        while stem.count > 2, stem.hasSuffix("e") { stem.removeLast() }
        return stem
    })
}

/// A heading's level (2 for "## Pricing"), or nil for a line that isn't one.
private func headingLevel(_ line: String) -> Int? { firstMatch(headingLine, line)?[1]?.count }

/**
 * A later part's summary without what the summary before it says already. Given a part with little
 * in it (a few words, say), a model copies the summary it was given for context, with this part's
 * times, which pass the check that a time is a line's. So a point is left out when every word of it
 * but the common ones is in one point of `earlier`: it says nothing that point didn't. A point that
 * changes a date, a name or a decision has a word that point hasn't, and stays. The lines under a
 * point left out (its own points, the rest of it) go with it, and so does a heading left with nothing
 * under it. "" when nothing is left, or when all that's left is the words "Nothing new".
 */
func withoutRepeats(_ summary: String, of earlier: String) -> String {
    let said = earlier.components(separatedBy: "\n").filter { headingLevel($0) == nil }.map(pointWords).filter { !$0.isEmpty }
    var rows: [String] = []
    var leavingOut = false
    for row in summary.components(separatedBy: "\n") {
        if row.trimmed.isEmpty {
            rows.append(row)
        } else if row.first?.isWhitespace == true, headingLevel(row) == nil {
            // Under the point before it: it goes where that point goes.
            if !leavingOut { rows.append(row) }
        } else {
            let words = pointWords(row)
            leavingOut = headingLevel(row) == nil && !words.isEmpty && said.contains { words.isSubset(of: $0) }
            if !leavingOut { rows.append(row) }
        }
    }
    // A heading stays only with something under it before the next heading at its level or above.
    let kept = rows.indices.filter { i in
        guard let level = headingLevel(rows[i]) else { return true }
        for row in rows[(i + 1)...] {
            if let next = headingLevel(row) {
                if next <= level { return false }
            } else if !row.trimmed.isEmpty {
                return true
            }
        }
        return false
    }.map { rows[$0] }
    // What's left, as words: none, or only the words saying there's nothing new (as the model is asked
    // to say, or "nothing further to add"), is nothing. A point that starts that way and goes on ("Nothing
    // new on Android; the beta moves to January 5th") is something.
    let rest = kept.filter { headingLevel($0) == nil }.joined(separator: " ").lowercased()
        .replacingOccurrences(of: #"\[\#(stampForm)\]"#, with: " ", options: .regularExpression)
        .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression).trimmed
    let nothingNew = rest.range(of: #"^nothing (?:(?:new|more|further)(?: to add)?|to add)$"#, options: .regularExpression) != nil
    if rest.isEmpty || nothingNew { return "" }
    return kept.joined(separator: "\n").replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression).trimmed
}

/// What the model is given, besides the transcript, for a later part: the meeting before it, which
/// its summary and to-dos aren't to repeat, and where on the meeting's clock it starts.
struct EarlierParts {
    /// The summary of the parts before it, without your notes or its times.
    var summary: String
    /// The meeting's to-dos, as todo.md has them.
    var todos: [Todo]
    var from: Double
}

/// The to-dos that are there already, for the model not to list again.
func earlierTodosBlock(_ todos: [Todo]) -> String {
    guard !todos.isEmpty else { return "" }
    let items = todos.map { "- " + [$0.text, $0.owner].filter { !$0.isEmpty }.joined(separator: " — ") }
    return (["Action items already collected from earlier in the meeting. Don't list these again:"] + items).joined(separator: "\n") + "\n\n"
}

/**
 * Asks the model for the summary and to-dos of one part of a meeting that was carried on, from that
 * part's lines only. A later part is given the summary of the parts before it, so it says what moved
 * on, and the meeting's to-dos, so they aren't listed again. With `only`, just that is asked for (a
 * part's summary written again when a voice in it was left out). nil when the part has nothing anyone
 * said in it: there's nothing to summarise. Nothing is written.
 */
public func draftCarriedOn(_ config: Config, meeting rel: String, part recording: String, only: SummaryPart? = nil) async throws -> SummaryDraft? {
    let files = try Meetings(root: config.meetingsRoot).read(rel)
    guard let index = files.meta.recordings.firstIndex(of: recording) else { throw OatcakeError("This part of the meeting isn’t in it any more.") }
    let parts = transcriptParts(files.transcript)
    guard parts.indices.contains(index), !parseTranscript(parts[index].text).isEmpty else { return nil }
    let span = files.meta.span(ofPart: index)
    let notes = parseNotes(files.notes).compactMap { n -> Note? in
        guard let stamp = n.stamp, seconds(stamp) >= span.from, seconds(stamp) < span.to else { return nil }
        return Note(at: seconds(stamp), text: n.text)
    }
    let before = summaryBefore(part: index, in: withoutYourNotes(forReading(files.summary)), meta: files.meta)
    let earlier = index == 0 ? nil : EarlierParts(summary: withoutTimes(before).trimmed, todos: parseTodos(files.todo), from: span.from)
    let task = config.summaryTask(template: files.meta.template) + (earlier == nil ? "" : "\n" + carriedOnSummaryTask)
    // With to-dos turned off (Settings › To-dos), only the summary is asked for, so todo.md is left alone.
    return try await summarise(config, title: titleOfMeeting(rel, files.meta), participants: files.meta.participants ?? [config.myName],
                               notes: notes, transcript: parts[index].text, only: only ?? (config.todosEnabled ? nil : .summary),
                               summaryTask: task, earlier: earlier)
}

/**
 * Puts one part's summary and to-dos into a meeting that was carried on. A later part's summary goes
 * under its own heading below the summary of the parts before it, above your notes, and the notes
 * taken during it go at the end of "Your notes" (which starts if there isn't one). Its to-dos go below
 * the meeting's and its chapters among the meeting's. What's there stays, typing in the meantime
 * included. With `only: .summary`, the part's section is written again in place, and nothing else. A
 * later part that adds nothing to the summary before it (`nothingNew`) gets no section, and loses one
 * it had; an empty summary for it otherwise is a reply that went wrong, and nothing is written.
 */
public func writeCarriedOn(_ draft: SummaryDraft, config: Config, meeting rel: String, part recording: String,
                           only: SummaryPart? = nil, locale: Locale = .autoupdatingCurrent) throws {
    let meetings = Meetings(root: config.meetingsRoot)
    let files = try meetings.read(rel)
    let recordings = files.meta.recordings
    guard let index = recordings.firstIndex(of: recording) else { throw OatcakeError("This part of the meeting isn’t in it any more.") }
    let span = files.meta.span(ofPart: index)
    // An empty summary for a later part is right when it added nothing to the summary before it
    // (withoutRepeats): no section, and your notes from it are still copied in. Otherwise the model's
    // reply went wrong: that's said (with Try again), and the section the part has stays. An empty one
    // for the first part is never put in place of the one there.
    let empty = draft.summary.trimmed.isEmpty
    if only != .todos, index > 0, empty, !draft.nothingNew { throw OatcakeError("The model returned an empty summary.") }
    // To-dos that can't be read stop it before the part's section is written, not after.
    if only != .summary, !draft.todo.isEmpty { _ = try meetings.readIfThere(rel, .todo) }
    if only != .todos, index > 0 || !empty {
        let headings = recordings.indices.map { carriedOnWords(files.meta, part: $0, locale: locale).map(carriedOnHeading) }
        let heading = headings[index]
        let nth = headings[..<index].filter { $0 == heading }.count
        let later = headings[(index + 1)...].compactMap { $0 }.filter { $0 != heading }
        // Your notes from this part, word for word, as notes.md has them: if it can't be read, nothing is written.
        let notes = only != nil ? [] : try meetings.readIfThere(rel, .notes).components(separatedBy: "\n").filter { row in
            guard let stamp = parseNotes(row).first?.stamp else { return false }
            return seconds(stamp) >= span.from && seconds(stamp) < span.to
        }
        try meetings.update(rel, .summary) { now in
            let parts = summaryParts(now)
            let body = withSection(parts.body, part: index, heading: heading, summary: draft.summary, nth: nth, later: later)
            // Only those that aren't there already: a summary of the whole meeting written meanwhile has them.
            let there = Set(parts.yourNotes.components(separatedBy: "\n").map(\.trimmed))
            let missing = notes.filter { !there.contains($0.trimmed) }
            guard !parts.yourNotes.isEmpty else { return withYourNotes(body, notes: missing.joined(separator: "\n")) }
            let yours = parts.yourNotes.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
            return body + "\n" + yours + (missing.isEmpty ? "" : "\n" + missing.joined(separator: "\n")) + "\n"
        }
    }
    if only != .summary, !draft.todo.isEmpty {
        // As the file is now: the meeting's to-dos may have been ticked or added to meanwhile.
        try meetings.update(rel, .todo) { now in
            let existing = now.replacingOccurrences(of: #"\s*$"#, with: "", options: .regularExpression)
            return existing.isEmpty ? draft.todo : existing + "\n" + draft.todo
        }
    }
    // The part's chapters among the meeting's, in the order of their times, in place of any it had.
    // A chapters.md that can't be written doesn't make the summary's writing a failure.
    if only != .todos, !draft.chapters.isEmpty {
        try? meetings.update(rel, .chapters) { now in
            let kept = parseChapters(now).filter { $0.at < span.from || $0.at >= span.to }
            return chaptersMarkdown((kept + draft.chapters).sorted { $0.at < $1.at })
        }
    }
}
