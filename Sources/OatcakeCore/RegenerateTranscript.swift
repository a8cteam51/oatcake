// Regenerate Transcript…: a saved meeting's transcript written again from the audio kept with it, with
// the speech-to-text model picked for it. The audio is made a recording, as a file that's imported is
// (importRecording), which says which meeting it's of. It's transcribed and its voices are told apart
// like any recording's, and when it's saved it takes the place of that meeting's transcript
// (saveMeeting). Until then the meeting is as it was: one that fails, or is discarded, changes nothing.

import Foundation

/// What call.json holds for a recording made to regenerate a saved meeting's transcript.
public struct Regenerates: Codable, Equatable, Hashable, Sendable {
    /// The meeting, relative to the Meetings folder: where it was when this started, or where it has
    /// been moved or renamed to since, when Oatcake was told (Recordings.folderMoved).
    public var meeting: String
    /// The recording the meeting was saved from (its meeting.json's `recording`): how it's found
    /// wherever it is now. nil for a meeting no recording of Oatcake's was saved from (one imported
    /// from Quill, with its audio), which is only known by where it is.
    public var recording: String?
    public init(meeting: String, recording: String?) {
        self.meeting = meeting
        self.recording = recording
    }
}

/// Where the meeting a transcript is being regenerated for is now, relative to the Meetings folder.
/// nil when it can't be found (it was moved to the Trash meanwhile, say).
func meetingPath(of asked: Regenerates, meetingsRoot: URL) -> String? {
    if let id = asked.recording { return Recordings.meetingPath(of: id, near: asked.meeting, meetingsRoot: meetingsRoot) }
    // Still a meeting that names no recording: another one saved there since isn't taken for it.
    guard let dir = try? resolveInside(meetingsRoot, asked.meeting), let read = try? readMeetingJSON(dir, in: meetingsRoot),
          read.meta.recording == nil else { return nil }
    return asked.meeting
}

/// The same for a recording, for the app: nil for one that regenerates nothing.
public func meetingRegenerated(by rec: Recording, meetingsRoot: URL) -> String? {
    rec.regenerates.flatMap { meetingPath(of: $0, meetingsRoot: meetingsRoot) }
}

/**
 * Why the transcript of the meeting at `rel` can't be regenerated just now, in words for whoever
 * asked; nil when it can. It takes the meeting's audio, so not one whose audio wasn't kept (Settings ›
 * Storage › Keep call audio after saving was off, or it was imported without any), nor one whose audio
 * isn't all in its folder yet. And one at a time: not while a recording made for it is still waiting,
 * being transcribed or in Who's who.
 */
public func whyNotRegenerated(_ rel: String, meetingsRoot: URL, recordings: URL = Paths.recordings) -> String? {
    // As the save will need it (requireReadable): found out now, not once it has been transcribed.
    guard let dir = try? resolveInside(meetingsRoot, rel), let read = try? readMeetingJSON(dir, in: meetingsRoot), read.unreadable.isEmpty else {
        return "This meeting’s details (its meeting.json) can’t be read, so its transcript can’t be regenerated."
    }
    let meta = read.meta
    let waiting = Recordings.list(recordings: recordings)
    // Audio that was kept is put into the meeting's folder a little after the save (tidySaved).
    if waiting.contains(where: { $0.state == .saved && meta.recordings.contains($0.id) && Recordings.hasAudio($0) }) {
        return "This meeting’s audio is still being put with it. Try again in a moment."
    }
    guard Meetings(root: meetingsRoot).recordingAudio(rel) != nil else {
        switch meta.source {
        case "granola": return "This meeting was imported from Granola, and no audio came with it. Without its audio there’s nothing to transcribe again."
        case "quill": return "This meeting was imported from Quill without its recording. Without its audio there’s nothing to transcribe again."
        default: return "This meeting’s audio wasn’t kept, so there’s nothing to transcribe again. Oatcake keeps a call’s audio with its meeting "
            + "only when Settings › Storage › Keep call audio after saving is on as the call is saved."
        }
    }
    let underWay = waiting.contains { rec in
        guard rec.state != .saved, let asked = rec.regenerates else { return false }
        return asked.recording.map { $0 == meta.recording } ?? (asked.meeting == rel)
    }
    return underWay ? "This meeting’s transcript is already being regenerated. It’s under Who’s who: it’s saved from there, or discarded." : nil
}

/**
 * Makes a recording of a saved meeting's own audio, to regenerate its transcript: under the meeting's
 * title and start, saying which meeting it's of, and with the speech-to-text model (and the language,
 * for a model that's told one) it's to be transcribed with, which are for it alone. Nothing of the
 * meeting is changed. Refused, with nothing left behind, when whyNotRegenerated says why.
 */
public func regenerateTranscript(of rel: String, asrModel: String, asrLanguage: String, meetingsRoot: URL, recordings: URL = Paths.recordings,
                                 freeSpace: @escaping @Sendable (URL) -> Int64? = freeSpace(at:), now: Date = Date(),
                                 progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Recording {
    if let why = whyNotRegenerated(rel, meetingsRoot: meetingsRoot, recordings: recordings) { throw OatcakeError(why) }
    guard let audio = Meetings(root: meetingsRoot).recordingAudio(rel),
          let meta = try readMeetingJSON(resolveInside(meetingsRoot, rel), in: meetingsRoot)?.meta else {
        throw OatcakeError("This meeting’s audio can’t be read.")
    }
    let folder = rel.split(separator: "/").dropLast().joined(separator: "/")
    let call = CallInfo(title: titleOfMeeting(rel, meta), folder: folder, startedAt: meta.startedAt ?? "", imported: true,
                        regenerates: Regenerates(meeting: rel, recording: meta.recording), asrModel: asrModel, asrLanguage: asrLanguage)
    // As long as it is: it was one meeting already.
    return try await importRecording(audio, recordings: recordings, longest: .infinity, freeSpace: freeSpace, now: now, progress: progress) { _ in call }
}

extension Config {
    /// Settings as a recording is transcribed with them: the speech-to-text model and language chosen
    /// for it alone (Regenerate Transcript…) in place of those in Settings, which stay as they are.
    func transcribing(asrModel: String?, asrLanguage: String?) -> Config {
        var config = self
        if let asrModel { config.asrModel = asrModel }
        if let asrLanguage { config.asrLanguage = asrLanguage }
        return config
    }
}

extension Recording {
    /// The speech-to-text model this recording is transcribed with: its own, or the one in Settings.
    public func asrModel(_ config: Config) -> String { config.transcribing(asrModel: asrModel, asrLanguage: asrLanguage).asrModel }
}

// MARK: - The transcript in its parts

/**
 * The transcript of a meeting transcribed again, in the parts it was recorded in (Carry On Recording):
 * the meeting's audio is one recording now, so each part's paragraphs are what was said from where
 * that part starts (meeting.json's `carriedOn`) to where the next does, under the line saying when it
 * carried on, as it was. `heard` are the lines of the whole of it and `named` gives each the name it's
 * saved under, or nil for a voice that's left out. A part nothing was heard in keeps the paragraphs
 * it had in `old`: its audio may never have reached the meeting's (Keep call audio was off for it).
 */
func regeneratedParts(_ heard: [Line], named: (Line) -> Line?, of meta: MeetingMeta, from old: [(line: String?, text: String)]) -> [(line: String?, text: String)] {
    (0...(meta.carriedOn ?? []).count).map { index in
        let span = meta.span(ofPart: index)
        let said = heard.filter { $0.start >= span.from && $0.start < span.to }
        let before = old.indices.contains(index) ? old[index] : (line: nil, text: "")
        let line = index == 0 ? nil : before.line ?? carriedOnWords(meta, part: index).map(carriedOnLine)
        // Each part by itself: a paragraph never runs from the end of one into the start of the next.
        return (line, said.isEmpty ? before.text : transcriptText(mergeRuns(said.compactMap(named))))
    }
}

extension Meetings {
    /// A meeting's transcript has been written again: what was written from the one before goes, to be
    /// written again from this one (the summary and its chapters, the draft for sharing, and the to-dos
    /// while they're collected), so none of it is read as being of the new transcript meanwhile, or
    /// if that fails. A file that's there and can't be read stops it.
    func clearWrittenFromTranscript(_ rel: String, todos: Bool) throws {
        for file in [MeetingFile.summary, .chapters, .draft] + (todos ? [.todo] : []) { try update(rel, file) { _ in "" } }
    }
}

/// The same, for the app: after a summary that was being written from the transcript before.
public func clearWrittenFromTranscript(_ config: Config, meeting rel: String) throws {
    try Meetings(root: config.meetingsRoot).clearWrittenFromTranscript(rel, todos: config.todosEnabled)
}

// MARK: - Names from the transcript as it was

/// How much of what a voice said has to have been said while one person was talking, by the
/// transcript as it was, for the voice to be given that person's name. The same audio was told apart
/// twice, so a voice that's one person lines up with them nearly all the time; one that lines up with
/// two people is one the two transcripts split differently, and nobody's name is put to that unasked.
/// As sure as a voice match has to be to name a voice with nobody checking (unattendedMatch).
public let earlierNameShare = 0.8

/// And for at least this many seconds. A voice that said less can sit wholly inside someone else's
/// paragraph (a few words while they were talking), which the times alone can't tell from them.
public let earlierNameSeconds = 20.0

/// The transcript gives when a paragraph starts, not when it ends: it's taken to run until the next
/// one starts, and never longer than this. A paragraph is about this long at most (mergeRuns), so
/// what was said later than that, with no paragraph of its own, wasn't heard the first time.
private let earlierParagraphAtMost = 30.0

/**
 * Who the voices of a meeting transcribed again are, by the transcript it had: the meeting's audio
 * is the same and so are its times, so a voice that talks when the old transcript says one person
 * did is that person. `lines` are the new ones, `transcript` is the meeting's transcript.md as it
 * is, and `partsAt` is where each part carried on starts (a paragraph ends with its part). Returns
 * the name for each voice that has one: earlierNameShare of its talking, and earlierNameSeconds, in
 * that person's paragraphs. Only a person's name is carried, never a label ("Voice 2", "Several
 * people": isAPerson). Two voices can come out as one person, where the new transcript split them.
 */
func namesFromBefore(_ lines: [Line], transcript: String, partsAt: [Double] = []) -> [String: String] {
    var paragraphs: [(name: String, from: Double, to: Double)] = []
    for (index, part) in transcriptParts(transcript).enumerated() {
        let said = parseTranscript(part.text)
        let partEnds = index < partsAt.count ? partsAt[index] : .infinity
        for (i, paragraph) in said.enumerated() {
            // Times are written in whole seconds, rounded down: the next paragraph started within a
            // second of the time it has, and that second is taken to be either's.
            let next = i + 1 < said.count ? said[i + 1].at + 1 : .infinity
            paragraphs.append((paragraph.speaker.trimmed, paragraph.at, min(next, paragraph.at + earlierParagraphAtMost, partEnds)))
        }
    }
    var talked: [String: Double] = [:]
    var during: [String: [String: Double]] = [:]
    for line in lines where line.speaker != me && line.end > line.start {
        talked[line.speaker, default: 0] += line.end - line.start
        var shared: [String: Double] = [:]
        for paragraph in paragraphs where paragraph.from < line.end && paragraph.to > line.start {
            shared[paragraph.name, default: 0] += min(line.end, paragraph.to) - max(line.start, paragraph.from)
        }
        // A second that's two paragraphs' counts once for a name they share.
        for (name, seconds) in shared { during[line.speaker, default: [:]][name, default: 0] += min(seconds, line.end - line.start) }
    }
    var names: [String: String] = [:]
    for (voice, total) in talked {
        guard let most = during[voice]?.max(by: { $0.value < $1.value }), isAPerson(most.key),
              most.value >= earlierNameSeconds, most.value / total >= earlierNameShare else { continue }
        names[voice] = most.key
    }
    return names
}

/**
 * The app's part of analysing a recording that regenerates a meeting's transcript, before the
 * language model is asked for names: the voices that namesFromBefore can name get those names in
 * analysis.json, as suggestions that say where they came from (Suggestion.How.earlier). Such a name
 * takes the place of a voice match: you (or a voice match that was sure) put it to those words when
 * the meeting was saved, and it's for this very audio. Nothing changes when the meeting, its
 * transcript or the analysis can't be read.
 */
public func nameVoicesFromBefore(_ rec: Recording, meetingsRoot: URL) {
    let file = rec.dir.appendingPathComponent("analysis.json")
    guard let asked = rec.regenerates, let rel = meetingPath(of: asked, meetingsRoot: meetingsRoot),
          let files = try? Meetings(root: meetingsRoot).read(rel), var analysis = try? readJSON(Analysis.self, file) else { return }
    let names = namesFromBefore(analysis.lines, transcript: files.transcript, partsAt: (files.meta.carriedOn ?? []).map(\.at))
    guard !names.isEmpty else { return }
    for i in analysis.speakers.indices {
        if let name = names[analysis.speakers[i].id] { analysis.speakers[i].suggestion = Suggestion(name: name, how: .earlier, detail: "") }
    }
    // The recording may have been discarded meanwhile.
    guard FileManager.default.exists(file), let text = try? encodeJSON(analysis) else { return }
    try? writeAtomic(file, text)
}
