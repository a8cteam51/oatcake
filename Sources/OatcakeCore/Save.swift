import Foundation

/// What the user decided for one speaker in review.
public enum Decision: Sendable, Equatable {
    case name(String)
    case merge(into: String)
    case mixed
    case ignore
}

/// A voiceprint needs this much of one person's speech to be worth keeping.
private let minVoiceprintSeconds = 30.0

/// "Voice 1", "Voice 2"… in the order review lists them (most talking first). `after`: numbered on
/// from that, for a part of a meeting carried on, whose earlier parts have unnamed voices of their own.
public func voiceLabel(_ analysis: Analysis, _ id: String, after first: Int = 0) -> String {
    "Voice \((analysis.speakers.firstIndex { $0.id == id } ?? -1) + 1 + first)"
}

public func loadAnalysis(_ rec: Recording) throws -> Analysis {
    try readJSON(Analysis.self, rec.dir.appendingPathComponent("analysis.json"))
}

/// How close a voice match has to be for the voice to get that person's name with nobody checking.
/// Review suggests any match from 0.6 (Speakers.swift), where you see it and can say no. The same
/// person measured 0.85–0.95 there; a match in the 0.6s has been someone else in the background.
public let unattendedMatch = 0.8

/// Who's who as a meeting saved without checking gets it: a voice you named during the call, or one
/// Oatcake recognised from before and is sure of, under that person's name, and every other voice
/// unnamed ("Voice 1"…), whatever the model guessed from the conversation. A guess is a name that was
/// said on the call, so it's often someone else's; and each "Voice N" stands for one voice only, so it
/// can be given its name later wherever it's been written. A match that isn't sure enough is still
/// suggested when the voices are named.
public func suggestedDecisions(_ analysis: Analysis) -> [String: Decision] {
    Dictionary(uniqueKeysWithValues: analysis.speakers.map { s in
        (s.id, Decision.name(s.suggestion.flatMap { isSure($0) ? $0.name.trimmed : nil } ?? ""))
    })
}

/// A name Oatcake is sure enough of to save a voice under with nobody checking: one you gave during
/// the call (not when you gave the voice two people's: Suggestion.alsoNamed), a voice match of
/// unattendedMatch or closer, or the name the meeting's transcript had for whoever was talking then,
/// when it's regenerated (namesFromBefore, which is as strict).
private func isSure(_ suggestion: Suggestion) -> Bool {
    switch suggestion.how {
    case .live: suggestion.alsoNamed == nil
    case .earlier: true
    case .voice: (suggestion.score ?? 0) >= unattendedMatch
    case .transcript: false
    }
}

/**
 * A voice Oatcake recognised as you, from the fingerprint it keeps of you once you've merged your
 * own voice into you (see saveMeeting): Who's who starts with it merged into you. Only a voice
 * match counts, as a name the model guessed is never yours (namesIn). So does a voice that talks
 * where a meeting's transcript had your lines, when it's regenerated (namesFromBefore): those are
 * under your name, or "Me" when none was set in Settings.
 */
public func recognisedAsYou(_ speaker: SpeakerInfo, myName: String) -> Bool {
    guard let suggestion = speaker.suggestion else { return false }
    let mine = myName.trimmed.lowercased(), theirs = suggestion.name.trimmed.lowercased()
    if suggestion.how == .earlier, theirs == "me" { return true }
    return !mine.isEmpty && (suggestion.how == .voice || suggestion.how == .earlier) && theirs == mine
}

extension Analysis {
    /// Nothing was told apart as a voice: not on the call audio, nor on a microphone several people
    /// were on. Who's who says so ("No other voices were heard", or for a file "No voices were heard"),
    /// as the call audio may not have been allowed to be recorded, and such a call waits there to be seen.
    public var noOtherVoicesHeard: Bool { speakers.isEmpty }
}

/**
 * What Who's who would save, opened and saved as it is, when every voice in the call is accounted
 * for: each one named for sure, as a meeting saved without checking names it (suggestedDecisions: a
 * name you gave during the call, or a voice match of unattendedMatch or closer), or recognised as you
 * as surely, which Who's who starts merged into you (it does that at any match, but nobody checks
 * this). With After a call left to wait for Who's who, such a call is saved without stopping there.
 * nil when any voice would be saved as "Voice N" (named only by the model's guess, by a match that
 * isn't sure enough, as two people during the call, or not at all), when it's you by a match that
 * isn't sure enough, when nobody but you was heard (noOtherVoicesHeard), and when no speech was
 * found: that call waits as usual. So does
 * one with several people on your microphone and no call audio, in which the only voice told apart is
 * you, however sure: the voices in the room may not have been told apart. A file that was imported
 * is held to the same rule: nobody in it is you but a voice recognised as you.
 */
public func everyoneAccountedFor(_ analysis: Analysis, myName: String) -> [String: Decision]? {
    guard !analysis.lines.isEmpty, !analysis.noOtherVoicesHeard,
          !analysis.speakers.allSatisfy({ $0.microphone == true && recognisedAsYou($0, myName: myName) }) else { return nil }
    let sure = suggestedDecisions(analysis)
    var decisions: [String: Decision] = [:]
    for s in analysis.speakers {
        if recognisedAsYou(s, myName: myName) {
            guard s.suggestion.map(isSure) == true else { return nil }
            decisions[s.id] = .merge(into: me)
        } else if case .name(let name)? = sure[s.id], !name.isEmpty {
            decisions[s.id] = .name(name)
        } else {
            return nil
        }
    }
    return decisions
}

/// Whether these decisions leave out a voice that's in the meeting as it was saved without checking.
/// Its to-dos go with it when the meeting is saved again; what the summary says of it can only go by
/// writing the summary again, which is the app's to ask for.
public func leavesOutSavedVoice(_ rec: Recording, _ decisions: [String: Decision]) -> Bool {
    guard let before = Recordings.savedInfo(rec.dir)?.names else { return false }
    return decisions.contains { $0.value == .ignore && before[$0.key] != nil }
}

/**
 * Writes the meeting folder (transcript.md, notes.md, meeting.json) into `folder` (relative to the
 * Meetings folder) and saves confirmed voiceprints, with the email address the call's invite has
 * for anyone confirmed under their name on it. Returns the meeting's path. No model is involved:
 * the summary and to-dos are written afterwards (writeSummary), so nothing from the call waits on one.
 * `title` replaces the one the recording was started with.
 *
 * `unchecked`: saved without anyone checking who's who (Settings › General › After a call). No voices
 * are remembered, and the recording's analysis and clips are kept so they can be named later.
 * `existing`: naming them later. The meeting already saved from this recording, wherever it is now, is
 * written again in place: its transcript and meeting.json, with the new names carried into its
 * summary and to-dos. Its title and your notes stay as they are.
 *
 * A recording that carries on a saved meeting (Carry On Recording) goes into that meeting, wherever it
 * is now and under its title as it is now, rather than into `folder`: its lines after the meeting's,
 * after a line saying when it carried on, their times on from where the meeting's recording ended; its
 * notes after the meeting's, on the same clock; and its people among the meeting's. meeting.json lists
 * it in `carriedOn`, and says where the meeting ends now. Named again later, only its own lines are
 * written again. One whose meeting can't be found (moved to the Trash) is saved as any call is.
 *
 * A recording made of a saved meeting's own audio (Regenerate Transcript…) goes into that meeting too,
 * wherever it is now, in place of its transcript: every part of it again, in the parts it was recorded
 * in (regeneratedParts). The audio, your notes and meeting.json stay as they are, but for who was in
 * it; what was written from the transcript before (the summary, the to-dos, the draft for sharing) is
 * emptied, for the app to have written again. One whose meeting can't be found isn't saved at all: it
 * was never a meeting of its own.
 *
 * The three files it keeps besides the meeting have no defaults, so a test that forgets to name its
 * own doesn't build, rather than writing in the Mac's own data folder.
 */
@discardableResult
public func saveMeeting(_ config: Config, _ rec: Recording, decisions: [String: Decision], folder: String, title: String? = nil,
                        unchecked: Bool = false, into existing: String? = nil, voiceprints: URL, todoReminders: URL, afterSave: URL) throws -> String {
    // Not into a Meetings folder that has gone missing: writing the meeting would make it again, empty.
    try requireMeetingsFolder(config.meetingsRoot)
    let analysis = try loadAnalysis(rec)
    let notes = Recordings.notes(in: rec.dir)
    var title = title.map(\.trimmed).flatMap { $0.isEmpty ? nil : $0 } ?? analysis.title
    // With no name set in Settings, your lines still need one to be read back as yours.
    let myName = config.myName.trimmed.isEmpty ? "Me" : config.myName.trimmed

    var outRel: String
    var out: URL
    // Keep the recording's choice even if a summary is written later. When reviewing voices in
    // an already saved meeting, its own choice takes precedence (including a return to Default).
    var template = rec.summaryTemplate
    // The meeting as it is, when this recording goes into one that's there already (naming its voices
    // later, or a part carried on), and which of its parts this recording is: 0 for the first.
    var kept: MeetingMeta?
    var part = 0
    let regenerating = rec.regenerates != nil
    if let existing {
        outRel = existing
        out = try resolveInside(config.meetingsRoot, existing)
        let read = try readMeetingJSON(out, in: config.meetingsRoot)
        try requireReadable(read?.unreadable ?? [])
        guard let read, let index = read.meta.recordings.firstIndex(of: rec.id) else {
            throw OatcakeError("The meeting saved from this call couldn’t be found.")
        }
        part = index
        kept = read.meta
        if let keptTitle = kept?.title?.trimmed, !keptTitle.isEmpty { title = keptTitle }
        template = kept?.template
    } else if let carried = rec.carriesOn,
              let found = Recordings.meetingPath(of: carried.recording, near: carried.meeting, meetingsRoot: config.meetingsRoot),
              case let dir = try resolveInside(config.meetingsRoot, found),
              let read = try readMeetingJSON(dir, in: config.meetingsRoot) {
        try requireReadable(read.unreadable)
        let meta = read.meta
        outRel = found
        out = dir
        kept = meta
        // Saved again after a failure part-way: into its own place, not added a second time.
        part = meta.recordings.firstIndex(of: rec.id) ?? meta.recordings.count
        if let keptTitle = meta.title?.trimmed, !keptTitle.isEmpty { title = keptTitle }
        template = meta.template
    } else if let asked = rec.regenerates {
        guard let found = meetingPath(of: asked, meetingsRoot: config.meetingsRoot), case let dir = try resolveInside(config.meetingsRoot, found),
              let read = try readMeetingJSON(dir, in: config.meetingsRoot) else {
            throw OatcakeError("The meeting this transcript is for couldn’t be found. It may have been moved to the Trash: put it back and save again, or discard this.")
        }
        try requireReadable(read.unreadable)
        // Nothing to put in its place: the transcript it has is worth more than none.
        guard !analysis.lines.isEmpty else { throw OatcakeError("No speech was found in this meeting’s audio, so its transcript was left as it is.") }
        outRel = found
        out = dir
        kept = read.meta
        title = titleOfMeeting(found, read.meta)
    } else {
        let startedAt = parseISO(analysis.startedAt) ?? rec.startedAt
        var name = meetingFolderName(title: title, startedAt: startedAt)
        // A save tried again after a failure goes back into the meeting its first try wrote, under the
        // name a version before this one gave it too (earlierMeetingFolderName): a folder that's there
        // and is this recording's, or nobody's yet (the first try failed before it wrote meeting.json),
        // as the folder under today's name is taken below.
        let earlier = earlierMeetingFolderName(title: title, startedAt: startedAt)
        if earlier != name {
            let before = try resolveInside(config.meetingsRoot, folder.isEmpty ? earlier : folder + "/" + earlier)
            if FileManager.default.isDirectory(before), [nil, rec.id].contains(savedRecording(before, in: config.meetingsRoot)) { name = earlier }
        }
        // Another call with the same title in the same minute keeps its folder, and this one is numbered.
        // Saving this recording again (after a failure) goes back into its own folder.
        outRel = folder.isEmpty ? name : folder + "/" + name
        out = try resolveInside(config.meetingsRoot, outRel)
        var number = 2
        while let other = savedRecording(out, in: config.meetingsRoot), other != rec.id {
            let numbered = fittingName(name, then: " (\(number))")
            outRel = folder.isEmpty ? numbered : folder + "/" + numbered
            out = try resolveInside(config.meetingsRoot, outRel)
            number += 1
        }
    }
    // A later part: the transcript it goes into, in its parts, and where on the meeting's clock it
    // starts (where the meeting's recording ended, or for one saved before, where it was put then).
    // One that can't be read stops the save: written again from nothing, the parts before would be lost.
    let keptTranscript = kept == nil ? "" : try fileInside(config.meetingsRoot, out, MeetingFile.transcript.rawValue).map(readTextIfThere) ?? ""
    var pieces = kept == nil ? [(line: String?, text: String)]([(nil, "")]) : transcriptParts(keptTranscript)
    let keptPart = part > 0 ? kept?.carriedOn?.dropFirst(part - 1).first : nil
    let at = part == 0 ? 0 : keptPart?.at ?? carriedOnStart(kept ?? MeetingMeta(), transcript: keptTranscript, afterAudio: meetingAudioTakesAPartFrom(
        kept ?? MeetingMeta(), audio: fileInside(config.meetingsRoot, out, "audio.m4a"), recordings: rec.dir.deletingLastPathComponent()))
    // Its unnamed voices are numbered on from the parts before it, "Voice 1" there being someone else,
    // as Who's who numbers them (voiceNumbersFrom).
    let firstVoice = highestVoiceNumber(in: pieces.prefix(part).map(\.text).joined(separator: "\n\n"))

    /// The decision a voice ends up with once merges are followed (nil for your microphone).
    func settled(_ id: String, _ seen: Set<String> = []) -> (id: String, decision: Decision?)? {
        if id == me { return nil }
        let d = decisions[id]
        if case .merge(let into) = d, !seen.contains(id) { return settled(into, seen.union([id])) }
        return (id, d)
    }
    func nameOf(_ id: String) -> String? {
        guard let s = settled(id) else { return myName }
        switch s.decision {
        case .ignore: return nil
        case .mixed: return "Several people"
        case .name(let name) where !name.trimmed.isEmpty: return name.trimmed
        default:
            // Unnamed, or (shouldn't happen) no decision at all: keep the lines under a neutral label.
            return analysis.speakers.contains { $0.id == s.id } ? voiceLabel(analysis, s.id, after: firstVoice) : "Call audio"
        }
    }
    /// Only a name typed or accepted in review is worth remembering: not "Voice 2" or "Several people".
    /// Nor, as a rule, a voice merged into you: on a call that's the call audio, where you'd only be
    /// heard coming back through the call app. A voice merged into you from a track you share with
    /// others (the microphone with several people on it, or a file's sound) is your own, and is kept
    /// under your name, so you're recognised next time. With no name in Settings, there's nothing to
    /// keep it under.
    func rememberedName(_ id: String) -> String? {
        if case .name(let name)? = settled(id)?.decision, !name.trimmed.isEmpty { return name.trimmed }
        let yours = analysis.speakers.first { $0.id == id }.map { $0.microphone == true || rec.imported == true } ?? false
        if settled(id) == nil, yours, !config.myName.trimmed.isEmpty { return config.myName.trimmed }
        return nil
    }

    let named = analysis.lines.compactMap { line -> Line? in
        nameOf(line.speaker).map { Line(speaker: $0, start: line.start, end: line.end, text: line.text) }
    }
    let pauses = recordingPauses(rec.dir)
    let paragraphs = mergeRuns(named, pauses: pauses)
    let text = transcriptText(paragraphs, from: at)
    let startedAt = keptPart?.startedAt ?? analysis.startedAt
    if regenerating {
        pieces = regeneratedParts(analysis.lines, named: { line in nameOf(line.speaker).map { Line(speaker: $0, start: line.start, end: line.end, text: line.text) } },
                                  of: kept ?? MeetingMeta(), from: pieces)
    } else if pieces.indices.contains(part) {
        pieces[part].text = text
    } else {
        let words = carriedOnWords(parseISO(startedAt) ?? rec.startedAt, meetingStartedAt: parseISO(kept?.startedAt))
        pieces.append((carriedOnLine(words), text))
    }
    let transcript = joinedParts(pieces)
    // A meeting in parts, or about to be.
    let inParts = pieces.count > 1 || kept?.carriedOn?.isEmpty == false
    var participants: [String] = []
    // You recorded a call, so you were on it. A file that was imported may be of anyone: you're in it
    // when one of its voices was named, or merged, as you. A meeting in parts has everyone in any of them.
    // Not a label such as "Call audio", but a voice nobody named is kept, so it can be named later.
    let speakers = inParts ? meetingSpeakers(transcript).map(\.name) : paragraphs.map(\.speaker)
    // A meeting regenerated is made from one track, as a file is, but you were on the call it was
    // saved from if it says you were.
    let youWereThere = regenerating ? kept?.participants?.contains(myName) == true : rec.imported != true
    for name in (youWereThere ? [myName] : []) + speakers where isAPerson(name, orUnnamedVoice: true) && !participants.contains(name) {
        participants.append(name)
    }

    // The name each voice's lines are saved under, for naming them later.
    var savedNames: [String: String] = [:]
    for s in analysis.speakers { savedNames[s.id] = nameOf(s.id) }

    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let meetings = Meetings(root: config.meetingsRoot)
    // A meeting regenerated keeps its meeting.json too, whether or not it's in parts.
    if inParts || regenerating {
        if part > 0, keptPart == nil {
            // A part carried on goes on the meeting's list before its lines go in, so a save that's tried
            // again after a failure part-way puts them in its own place rather than adding them twice.
            try meetings.changeMeetingJSON(outRel) { meta in
                let length = recordedLength(rec.dir) ?? parseISO(analysis.endedAt).flatMap { end in parseISO(analysis.startedAt).map { end.timeIntervalSince($0) } }
                let entry = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(CarriedOnPart(recording: rec.id, startedAt: startedAt, at: at)))
                meta["carriedOn"] = (meta["carriedOn"] as? [Any] ?? []) + [entry]
                meta["endedAt"] = analysis.endedAt
                meta["length"] = ((at + (length ?? paragraphs.last?.end ?? 0)) * 1000).rounded() / 1000
                meta["participants"] = participants
                // On the meeting's clock, after those of the parts before it.
                if !pauses.isEmpty { meta["pauses"] = (meta["pauses"] as? [Any] ?? []) + pauses.map { (($0 + at) * 1000).rounded() / 1000 } }
            }
        } else {
            // Naming a part's voices later, or a transcript regenerated: only its people change. Where
            // the meeting ends, and its parts, stay as meeting.json has them.
            try meetings.changeMeetingJSON(outRel) { $0["participants"] = participants }
        }
        try writeAtomic(out.appendingPathComponent("transcript.md"), transcript)
        if regenerating {
            try meetings.clearWrittenFromTranscript(outRel, todos: config.todosEnabled)
            // A recording it was saved from without checking who's who has its voices to name later
            // from its own analysis, which would write its lines back over these: it's put aside.
            for id in kept?.recordings ?? [] {
                let dir = rec.dir.deletingLastPathComponent().appendingPathComponent(id, isDirectory: true)
                if let info = Recordings.savedInfo(dir), info.isUnchecked {
                    try writeAtomic(dir.appendingPathComponent("saved.json"), try encodeJSON(SavedInfo(meeting: info.meeting)) + "\n")
                }
            }
        }
        // A part's notes after the meeting's, timed on the meeting's clock: those that aren't there
        // already, for a save tried again. Naming its voices later leaves notes.md as it is.
        if existing == nil, part > 0, !notes.isEmpty {
            let shifted = notesMarkdown(notes.map { Note(at: $0.at.map { $0 + at }, text: $0.text) }).components(separatedBy: "\n").filter { !$0.isEmpty }
            try meetings.update(outRel, .notes) { now in
                let there = Set(now.components(separatedBy: "\n").map(\.trimmed))
                let missing = shifted.filter { !there.contains($0.trimmed) }
                guard !missing.isEmpty else { return now }
                let base = now.replacingOccurrences(of: #"\s*$"#, with: "", options: .regularExpression)
                return (base.isEmpty ? "" : base + "\n") + missing.joined(separator: "\n") + "\n"
            }
        }
    } else {
        try writeAtomic(out.appendingPathComponent("transcript.md"), transcript)
        // Naming voices later leaves notes.md as it is: it may have been edited since.
        if existing == nil, !notes.isEmpty { try writeAtomic(out.appendingPathComponent("notes.md"), notesMarkdown(notes)) }
        // A call that was paused ran longer by the clock than was recorded: how long it is, under its
        // title, is what was recorded. Saved again (naming voices later) after its tracks have gone, the
        // length it was saved with stays.
        let length = (pauses.isEmpty ? nil : recordedLength(rec.dir)) ?? kept?.length
        var meta = MeetingMeta()
        meta.title = title
        meta.startedAt = analysis.startedAt
        meta.endedAt = analysis.endedAt
        meta.participants = participants
        meta.recording = rec.id
        meta.template = template
        meta.calendarIDs = rec.calendarIDs
        meta.series = rec.series
        meta.length = length
        meta.pauses = pauses.isEmpty ? kept?.pauses : pauses
        // Naming its voices later: the meeting keeps the tags it was given meanwhile, and those suggested.
        meta.tags = kept?.tags
        meta.suggestedTags = kept?.suggestedTags
        // And its category as it is now, none included. A new meeting has its call's (Record a call).
        meta.category = kept == nil ? keptCategory(rec.category) : kept?.category
        // A file that was imported says so, as it can't be carried on: there's no call to record more of.
        meta.imported = rec.imported == true ? true : nil
        // The whole file, from what's known now: a key it had that Oatcake doesn't know goes. Under the
        // locks every change to meeting.json takes, and with the title, template, tags and category it has then:
        // one given since it was read above, while this was saved, isn't written over.
        try meetings.changingFiles {
            if kept != nil, let now = try readMeetingJSON(out, in: config.meetingsRoot) {
                try requireReadable(now.unreadable)
                if let nowTitle = now.meta.title?.trimmed, !nowTitle.isEmpty { meta.title = nowTitle }
                meta.template = now.meta.template
                meta.tags = now.meta.tags
                meta.suggestedTags = now.meta.suggestedTags
                meta.category = now.meta.category
            }
            try writeAtomic(out.appendingPathComponent("meeting.json"), try encodeJSON(meta) + "\n")
        }
    }

    // Naming voices later: the summary and to-dos say the new names where they said the old ones.
    if existing != nil, let before = Recordings.savedInfo(rec.dir)?.names {
        // A name two voices were saved under (both recognised as one person) that they no longer
        // share can't be told apart in a sentence: it's left as it is there.
        var after: [String: Set<String>] = [:]
        for (id, old) in before {
            if let new = savedNames[id] { after[old, default: []].insert(new) }
        }
        // In a meeting carried on, a name the other parts have is someone in them too, so it isn't
        // changed in what's written about the whole meeting: only this part's lines say who it was.
        let elsewhere = Set(meetingSpeakers(pieces.indices.filter { $0 != part }.map { pieces[$0].text }.joined(separator: "\n\n")).map(\.name))
        let renames = after.compactMapValues { $0.count == 1 ? $0.first : nil }.filter { $0.key != $0.value && !elsewhere.contains($0.key) }
        // A voice left out now takes its to-dos with it, unless a voice that stays was saved under the
        // same name. (The summary is written again without it: see leavesOutSavedVoice.)
        let gone = Set(before.filter { savedNames[$0.key] == nil }.values).subtracting(after.keys).subtracting(elsewhere)
        if !renames.isEmpty || !gone.isEmpty {
            // Read and written back under the locks every change to a meeting's files takes, so a
            // to-do ticked or added meanwhile (in the window, or over MCP) isn't written over.
            try meetings.changingFiles {
                let files = try meetings.read(outRel)
                for (file, text) in [(MeetingFile.summary, files.summary), (.todo, files.todo), (.draft, files.draft), (.chapters, files.chapters)] where !text.isEmpty {
                    // The summary's copy of your notes stays word for word, as notes.md does.
                    let renamed = file == .summary ? outsideYourNotes(text) { renamePeople($0, renames) }
                        : renamePeople(file == .todo ? withoutTodos(of: gone, in: text) : text, renames)
                    if renamed != text { try writeAtomic(out.appendingPathComponent(file.rawValue), renamed) }
                }
            }
        }
    }

    // Only now the meeting is written, so a save that's retried doesn't add the same voices twice.
    // Fingerprints from another model (an analysis made by the Electron version) aren't kept, and
    // neither are names nobody has checked.
    // A meeting regenerated is still the one call: its fingerprints go under the recording it was saved
    // from, which Rename People moves them by. Someone who has one from that call keeps it: it's from
    // the call's own track, and this one is from everyone mixed together. Only a voice with none from
    // it (yours, on a call you recorded) is remembered from here. From any part of it, for a meeting
    // carried on: a part's fingerprints are under that part's own recording. One imported from Quill
    // has no recording of Oatcake's: its fingerprints go under the Quill meeting it came from, as
    // Rename People finds them, and not under this copy of its audio, which goes once it's saved.
    let call = regenerating ? kept?.recording ?? kept?.quillMeeting ?? rec.id : rec.id
    let fromBefore = regenerating ? Set(kept?.recordings ?? []).union([call]) : []
    // A name put right in Who's who takes the call's fingerprint with it, as Rename People does
    // (moveCallVoiceprints): left under the name the transcript had, the one voice would be two
    // people, and recognised as neither. Only when every voice the old transcript gave that name has
    // the one new name, as for naming voices later; "Several people" is nobody's to take.
    if regenerating, !unchecked {
        var after: [String: Set<String>] = [:]
        for (id, old) in namesFromBefore(analysis.lines, transcript: keptTranscript, partsAt: (kept?.carriedOn ?? []).map(\.at)) {
            if let new = savedNames[id] { after[old, default: []].insert(new) }
        }
        let renames = after.compactMapValues { $0.count == 1 ? $0.first : nil }.filter { $0.key != $0.value && $0.value != "Several people" }
        for id in fromBefore.sorted() where !renames.isEmpty { try moveCallVoiceprints(call: id, renames: renames, me: config.myName, file: voiceprints) }
    }
    if !unchecked, analysis.embeddingModel == voiceprintModel {
        // Voices merged into one person in review give one fingerprint for the call: the one with the
        // most speech, not a stray half-minute of them.
        var kept = Set<String>()
        try addVoiceprints(analysis.speakers.sorted { $0.seconds > $1.seconds }.compactMap { s in
            guard let name = rememberedName(s.id), let embedding = s.embedding, s.seconds >= minVoiceprintSeconds, kept.insert(name).inserted else { return nil }
            return (name, embedding)
        }, call: call, keeping: fromBefore, file: voiceprints)
    }
    // A voice confirmed under the name the invite has for someone gives that person the invite's
    // address for them. Only a name that was checked (as for fingerprints), never you, and compared
    // as attendeeEmails compares them (personKey). None for a name with two addresses, or one that two
    // people on the call were given ("Jane Doe" and "Jane Doe (Acme)"): whose it is can't be told.
    if !unchecked, let invited = rec.attendeeEmails, !invited.isEmpty {
        var byName: [String: Set<String>] = [:]
        for (name, address) in invited {
            if let email = inviteEmail(address), byName[personKey(name)]?.contains(where: { $0.lowercased() == email.lowercased() }) != true {
                byName[personKey(name), default: []].insert(email)
            }
        }
        let confirmed = Dictionary(grouping: Set(analysis.speakers.compactMap { rememberedName($0.id) }), by: personKey)
        var emails: [String: String] = [:]
        for (person, names) in confirmed where person != personKey(myName) && Set(names.map(voiceKey)).count == 1 {
            guard let addresses = byName[person], addresses.count == 1 else { continue }
            for name in names { emails[name] = addresses.first }
        }
        try addVoiceEmails(emails, file: voiceprints)
    }

    // A new meeting, saved with Add my to-dos to Reminders on: its to-dos go there once they're
    // written. Naming its voices later isn't a new meeting, nor is regenerating its transcript. Not being able to note it only means they
    // don't go, which mustn't stop the meeting being saved. The same goes for a script or Shortcut set
    // to run when a meeting is saved.
    if existing == nil, !regenerating {
        try? expectTodosForReminders(recording: rec.id, config: config, file: todoReminders)
        try? expectAfterSave(recording: rec.id, config: config, file: afterSave)
    }
    let info = unchecked ? SavedInfo(meeting: outRel, unchecked: true, names: savedNames) : SavedInfo(meeting: outRel)
    try writeAtomic(rec.dir.appendingPathComponent("saved.json"), try encodeJSON(info) + "\n")
    // An unchecked meeting keeps its clips, to play when its voices are named. A copy made of a
    // meeting's own audio always goes: the meeting has that audio.
    if regenerating || !config.keepAudio { unchecked ? Recordings.deleteTracks(rec.dir) : Recordings.deleteAudio(rec) }
    return outRel
}

/**
 * Puts new names in place of old ones in a summary or to-dos, as whole words only ("Voice 1" isn't
 * the start of "Voice 12"). Done in two passes, so names that swap places don't run into each other.
 * "Several people" is left alone: it may be any of several voices.
 */
func renamePeople(_ text: String, _ renames: [String: String]) -> String {
    let pairs = renames.filter { !$0.key.trimmed.isEmpty && $0.key != $0.value && $0.key != "Several people" && $0.value != "Several people" }
        .sorted { $0.key.count > $1.key.count }
    var out = text
    var placed: [(token: String, name: String)] = []
    for (i, pair) in pairs.enumerated() {
        let token = "\u{E000}\(i)\u{E001}"
        let pattern = #"(?<![\p{L}\p{N}_])"# + NSRegularExpression.escapedPattern(for: pair.key) + #"(?![\p{L}\p{N}_])"#
        out = out.replacingOccurrences(of: pattern, with: token, options: .regularExpression)
        placed.append((token, pair.value))
    }
    for p in placed { out = out.replacingOccurrences(of: p.token, with: p.name) }
    return out
}

/// To-dos without the ones these people own. Every other line stays as it is, ticks included.
func withoutTodos(of owners: Set<String>, in markdown: String) -> String {
    let theirs = Set(parseTodos(markdown).filter { owners.contains($0.owner) }.map(\.line))
    guard !theirs.isEmpty else { return markdown }
    return markdown.components(separatedBy: "\n").enumerated().filter { !theirs.contains($0.offset) }.map(\.element).joined(separator: "\n")
}

/// The recording a meeting folder was saved from: nil when there's no meeting there, "" for a
/// meeting that names none (a Granola import, or a meeting.json that can't say).
private func savedRecording(_ meeting: URL, in root: URL) -> String? {
    do {
        return try readMeetingJSON(meeting, in: root).map { $0.meta.recording ?? "" }
    } catch {
        return ""
    }
}

/**
 * What a meeting's meeting.json says, as far as it can be read: nil when there's none there (or it's
 * a link out of the Meetings folder, which counts as not there). A key whose value isn't as Oatcake
 * writes it (a string where a list goes, say: changed by hand, or by another tool) is left out of
 * `meta` and named in `unreadable`, rather than the whole file counting as empty; a key Oatcake
 * doesn't know can be anything. One that's there and can't be read, or isn't a JSON object, throws
 * meetingJSONUnreadable, as Meetings.changeMeetingJSON does, which writes back every key it reads,
 * whether this can read it or not. Every look at a meeting.json for the recordings it was saved from
 * goes through here.
 */
func readMeetingJSON(_ meeting: URL, in root: URL) throws -> (meta: MeetingMeta, unreadable: [String])? {
    guard let file = fileInside(root, meeting, "meeting.json") else { return nil }
    let data: Data
    do {
        data = try Data(contentsOf: file)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
        return nil
    } catch {
        throw meetingJSONUnreadable
    }
    if let meta = try? JSONDecoder().decode(MeetingMeta.self, from: data) { return (meta, []) }
    guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw meetingJSONUnreadable }
    func decoded(_ keys: [String: Any]) -> MeetingMeta? {
        (try? JSONSerialization.data(withJSONObject: keys)).flatMap { try? JSONDecoder().decode(MeetingMeta.self, from: $0) }
    }
    let unreadable = json.keys.filter { key in decoded([key: json[key]!]) == nil }.sorted()
    return (decoded(json.filter { !unreadable.contains($0.key) }) ?? MeetingMeta(), unreadable)
}

/// Saving into a meeting that's there stops when its meeting.json has a key that can't be read
/// (readMeetingJSON): written again from what could be, it would lose it, and a part carried on
/// could go in the wrong place. Checked before anything is written, and once more just before
/// meeting.json is, in case it was changed meanwhile: by then the transcript has been written, and
/// saving again once the key is put right finishes the rest.
private func requireReadable(_ unreadable: [String]) throws {
    guard !unreadable.isEmpty else { return }
    let them = unreadable.count == 1 ? "it" : "them"
    throw OatcakeError("This meeting’s \(unreadable.map { "“\($0)”" }.joined(separator: ", ")) in meeting.json can’t be read, so nothing was "
        + "saved into it. Put \(them) right, or take \(them) out, and save again.")
}

/// A summary and its to-dos, as the model wrote them.
public struct SummaryDraft: Sendable, Equatable {
    public var summary: String
    public var todo: String
    /// Why there are no to-dos, when it's because the model's reply couldn't be read rather than
    /// because nothing was agreed. nil otherwise.
    public var todoProblem: String?
    /// The call's chapters, checked against its transcript. None for a short call, when they weren't
    /// asked for (Regenerate to-dos), or when the model's reply for them couldn't be read.
    public var chapters: [Chapter] = []
    /// Tags suggested for the meeting, checked as a typed tag is: they take the place of those still
    /// waiting (writeSuggestedTags). nil when they weren't asked for (Settings › Summaries › Tags is
    /// off, Regenerate to-dos, Change Summary…, a part carried on) or couldn't be read, which leaves
    /// those waiting as they are.
    public var suggestedTags: [String]?
    /// Whether your notes go under their own heading at the end of the summary when it's written
    /// (withYourNotes). Not after Change Summary…: its summary ends with the section it had already.
    public var addsYourNotes = true
    /// A later part of a meeting carried on that adds nothing to the summary before it: the model wrote
    /// something, and all of it was there already, or it said there was nothing new (withoutRepeats).
    /// Its summary is empty and that's right, unlike an empty reply, which is one that went wrong.
    public var nothingNew = false
    public init(summary: String, todo: String, todoProblem: String? = nil) {
        self.summary = summary
        self.todo = todo
        self.todoProblem = todoProblem
    }
}

/// What a draft says when the model's reply for the to-dos wasn't the JSON it was asked for.
public let todosUnreadMessage = "The model’s reply for the to-dos wasn’t in the form Oatcake asks for, so none were collected from this call."

/// What a draft says when the request for the to-dos failed after the summary was written: `raw` is
/// the failure as it was thrown, put in plain words (explainModelError). A status that has none is
/// given by its number alone: this notice has no Details to keep the server's own words behind.
func todosFailedMessage(_ raw: String) -> String {
    var why = explainModelError(raw)
    if why == raw, let status = firstMatch(try! NSRegularExpression(pattern: #"^The model at .+? returned (\d{3}): "#), raw).flatMap({ $0[1] }) {
        why = "The model returned an error (\(status))."
    }
    return "The to-dos couldn’t be written. \(why) To ask for them again, choose Regenerate To-dos in the ⋯ menu."
}

/**
 * Writes a saved meeting's summary and to-dos from its transcript, your notes and meeting.json. It
 * runs after every save, and again from Write summary when the model couldn't be reached.
 */
public func writeSummary(_ config: Config, meeting rel: String) async throws {
    try writeSummary(try await draftSummary(config, meeting: rel), config: config, meeting: rel)
}

/// Puts a summary and its to-dos into a meeting, with your notes as they are now under their own
/// heading at the summary's end. To-dos already in todo.md are kept. The meeting is named here
/// rather than when the model was asked, because it can be renamed or moved meanwhile.
public func writeSummary(_ draft: SummaryDraft, config: Config, meeting rel: String) throws {
    let meetings = Meetings(root: config.meetingsRoot)
    // Notes that can't be read stop it: the summary's copy of them would be written as none.
    let notes = draft.addsYourNotes ? try meetings.readIfThere(rel, .notes) : ""
    // And so do to-dos that can't be read, before the summary is written rather than after: written
    // without its to-dos, the summary would be put in a second time when this is tried again.
    if !draft.todo.isEmpty { _ = try meetings.readIfThere(rel, .todo) }
    // Anything typed into the summary while the model was writing stays, with the model's below it.
    try meetings.update(rel, .summary) { now in
        // Your notes go last: a section from a summary written here before gives way to this one's.
        let typed = (draft.addsYourNotes ? withoutYourNotes(now) : now).replacingOccurrences(of: #"\s*$"#, with: "", options: .regularExpression)
        let summary = typed.trimmed.isEmpty ? draft.summary : typed + "\n\n" + draft.summary
        return draft.addsYourNotes ? withYourNotes(summary, notes: notes) : summary
    }
    if !draft.todo.isEmpty {
        // As the file is now: to-dos may have been added or ticked while the model was writing, or be
        // being ticked as these arrive.
        try meetings.update(rel, .todo) { now in
            let existing = now.replacingOccurrences(of: #"\s*$"#, with: "", options: .regularExpression)
            return existing.isEmpty ? draft.todo : existing + "\n" + draft.todo
        }
    }
    writeChapters(draft.chapters, meetings: meetings, meeting: rel)
    writeSuggestedTags(draft.suggestedTags, meetings: meetings, meeting: rel)
}

/// What Regenerate writes again: a meeting's summary, or its to-dos.
public enum SummaryPart: Sendable { case summary, todos }

/// Which instructions a summary is written with.
public enum SummaryTemplateChoice: Hashable, Sendable {
    /// The meeting's own: the template it was last regenerated with, or the summary instructions.
    case meetings
    /// Picked for Regenerate summary: a template, by name, or nil for the summary instructions.
    case picked(String?)
}

/// Regenerate: puts a new draft of one part in place of the old one. `previous` is that part as it was
/// when the model was asked. If it has changed since (edited somewhere else), nothing is written. A
/// summary written with a template picked for it keeps that template for the meeting from then on.
/// A new summary ends with your notes as they are now, whatever was done to that section before.
public func writeRegenerated(_ part: SummaryPart, _ draft: SummaryDraft, config: Config, meeting rel: String, previous: String,
                             template: SummaryTemplateChoice = .meetings) throws {
    let meetings = Meetings(root: config.meetingsRoot)
    // Compared and written in one step (update), so a change made just before it's written (a to-do
    // added over MCP) isn't written over. A file that can't be read stops it, rather than passing for
    // an empty one that's unchanged.
    switch part {
    case .summary:
        let written = try meetings.update(rel, .summary) { now in
            guard now == previous else { return nil }
            guard !draft.summary.trimmed.isEmpty else { throw OatcakeError("The model returned an empty summary.") }
            return draft.addsYourNotes ? withYourNotes(draft.summary, notes: try meetings.readIfThere(rel, .notes)) : draft.summary
        }
        guard written else { throw OatcakeError("The summary was changed while a new one was being written.") }
        // The summary is written by now: a meeting.json that can't be read only means the choice isn't kept.
        if case .picked(let name) = template { try? meetings.setSummaryTemplate(rel, config.summaryTemplate(named: name)?.name) }
        writeChapters(draft.chapters, meetings: meetings, meeting: rel)
        writeSuggestedTags(draft.suggestedTags, meetings: meetings, meeting: rel)
    case .todos:
        let written = try meetings.update(rel, .todo) { now in
            guard now == previous else { return nil }
            if let problem = draft.todoProblem { throw OatcakeError(problem) }
            return draft.todo
        }
        guard written else { throw OatcakeError("The to-dos were changed while they were being regenerated.") }
    }
}

/// Asks the model for a meeting's summary and to-dos, or for just one of them. Nothing is written.
/// `parts`: of a meeting that was carried on, only its first this many parts are summarised. A part
/// carried on after the summary was asked for has a summary of its own (writeCarriedOn), so the one
/// being written isn't of it, however long the model took to download.
public func draftSummary(_ config: Config, meeting rel: String, only part: SummaryPart? = nil,
                         template: SummaryTemplateChoice = .meetings, parts: Int? = nil) async throws -> SummaryDraft {
    let meetings = Meetings(root: config.meetingsRoot)
    var files = try meetings.read(rel)
    if let parts, case let all = transcriptParts(files.transcript), parts < all.count {
        files.transcript = joinedParts(Array(all.prefix(max(1, parts))))
    }
    guard !files.transcript.trimmed.isEmpty else { throw OatcakeError("This meeting has no transcript to summarise.") }
    let notes = notesForSummary(files.notes).map { Note(at: $0.stamp.map(seconds), text: $0.text, added: $0.added) }
    let name: String? = switch template {
    case .meetings: files.meta.template
    case .picked(let name): name
    }
    // With to-dos turned off (Settings › To-dos), only the summary is asked for, so todo.md is left alone.
    // So it is for Write summary on a summary that was written and has been emptied since, with its
    // to-dos still there: asked for again, they'd go under those, said another way. A summary that's
    // never been written has no summary.md (writeSummary makes it), so to-dos added before the first
    // one (by hand, or over MCP) are still followed by the model's.
    let emptied = try files.summary.trimmed.isEmpty && !files.todo.trimmed.isEmpty
        && FileManager.default.exists(resolveInside(meetings.root, rel).appendingPathComponent(MeetingFile.summary.rawValue))
    let part = part ?? (config.todosEnabled && !emptied ? nil : .summary)
    // Tags are suggested with the summary, from the tags in use, unless tags are turned off (Settings ›
    // Summaries). Not with Regenerate to-dos.
    let tagged = keptTags(files.meta.tags)
    let reuse = config.tagsEnabled && part != .todos ? tagsToReuse(meetings.tree(), leaving: tagged) : nil
    return try await summarise(config, title: titleOfMeeting(rel, files.meta), participants: files.meta.participants ?? [config.myName],
                               notes: notes, transcript: files.transcript, only: part, summaryTask: config.summaryTask(template: name),
                               reusingTags: reuse, tagged: tagged)
}

/// Paragraphs as transcript.md has them, "**[12:34] Name:** text" with a blank line between, their
/// times `at` seconds on (for a part of a meeting carried on).
func transcriptText(_ paragraphs: [Line], from at: Double = 0) -> String {
    paragraphs.map { "**[\(clock($0.start + at))] \($0.speaker):** \($0.text)" }.joined(separator: "\n\n")
}

/// A paragraph of the transcript runs for about this long at most before the next pause starts a new one.
private let longestParagraph = 30.0

/**
 * Consecutive lines from one speaker read as one paragraph. A long turn breaks at a pause about every
 * half minute, so each part has its own time to jump to (lines arrive split at pauses already).
 * `pauses` are where the recording was paused, in seconds from its start: a pause takes no time in
 * the recording, so what's either side of one can look like one sentence, but wasn't said together.
 */
func mergeRuns(_ lines: [Line], pauses: [Double] = []) -> [Line] {
    var out: [Line] = []
    for l in lines {
        // A line's ends are where its words are, so a pause between two lines can fall a little inside either.
        let pausedBetween = { (last: Line) in pauses.contains { $0 > last.end - 0.5 && $0 < l.start + 0.5 } }
        if let last = out.last, last.speaker == l.speaker, l.start - last.end < 3, l.end - last.start <= longestParagraph, !pausedBetween(last) {
            out[out.count - 1].text += " " + l.text
            out[out.count - 1].end = l.end
        } else {
            out.append(l)
        }
    }
    return out
}

/// Where a recording was paused, in seconds from its start (each track's pauses moved by where that
/// track starts), in order, to the millisecond, as meeting.json keeps them. None for one that never
/// was, or whose meta.json can't be read.
func recordingPauses(_ dir: URL) -> [Double] {
    guard let meta = tryJSON(RecorderMeta.self, dir.appendingPathComponent(RecorderFile.meta)) else { return [] }
    let pauses = (meta.micPauses ?? []).map { $0 + meta.micOffset } + (meta.systemPauses ?? []).map { $0 + meta.systemOffset }
    return Set(pauses.map { ($0 * 1000).rounded() / 1000 }).sorted()
}

/// "- [12:34] point", "- point" for a prep note written before the call, or "- [added] point" for one
/// added after it.
func notesMarkdown(_ notes: [Note]) -> String {
    notes.map { n in n.at.map { "- [\(clock($0))] \(n.text)" } ?? (n.added ? "- [\(addedNoteMark)] \(n.text)" : "- \(n.text)") }
        .joined(separator: "\n") + "\n"
}

/// Room kept for the model's reasoning and its reply.
let replyTokens = 8_192

/// Room for one request's reasoning and reply with the model that's set: its own, or replyTokens for
/// a server of your own.
func replyRoom(_ llm: LlmConfig) -> Int { LocalModels.find(llm.model)?.replyTokens ?? replyTokens }

/**
 * How much of the model's window a request takes: every text it sends, the system message's too, with
 * room for the reply (replyRoom) and some to spare, for the chat's own markup and the few words of
 * Oatcake's that aren't counted (which part of a call it is, say). For a request that's still to be
 * filled, what's left of the window after its fixed texts is the room for the rest.
 */
func windowTokens(for texts: String..., reply room: Int, spare: Int = 200) -> Int {
    texts.reduce(room + spare) { $0 + LocalModels.tokens(in: $1) }
}

/// The least room for a reply that makes joining a long call's notes worth asking for: about 750
/// words, a summary of middling length in the tests (docs/models.md has them at 415 to 1,134). With
/// less left of the window than that, the reply would be cut off before it was done.
let leastJoinReplyTokens = 1_024

private let notesSystem = "You write meeting notes from a call's transcript. Use only what the transcript and the note-taker's own notes say. Name who said or decided what."

/// What the model is told when it writes a summary, after it has been given the transcript. It can
/// be changed in Settings › Summaries, which is why it says everything about the summary's shape.
/// Every model is told this but Qwen4, which has its own (below).
public let defaultSummaryInstructions = summaryInstructions(
    topics: "Cover every topic that was discussed, each under its own '## ' heading, in the order it came up.",
    points: "Under each heading, two to five short bullet points: what was said, decided or left open, and by whom. Decisions, numbers and dates matter most.")

/// Qwen4's own (LocalModel.summaryInstructions). Asked to cover every topic, it did: 24–26 headings
/// and 2,000–2,700 words for the benchmark's 35-minute call (Benchmark/), small talk included. Asked
/// for the main topics, at most about eight, with one short sentence a bullet, it wrote 8 headings and
/// 939–1,134 words, with no serious mistakes over three summaries (1 before), graded blind. The others
/// keep theirs: these shortened their summaries too.
let qwen4SummaryInstructions = summaryInstructions(
    topics: "Group the discussion into its main topics, at most about eight, each under its own '## ' heading, in the order they came up. Leave out small talk.",
    points: "Under each heading, two to five bullet points of one short sentence each: what was said, decided or left open, and by whom. Decisions, numbers and dates matter most.")

/// Oatcake's summary instructions, given the two lines that differ between models: how the call is
/// split into topics, and what goes under each. The rest is the same for every model.
private func summaryInstructions(topics: String, points: String) -> String {
    """
    Write the summary of this meeting in Markdown.
    - \(topics)
    - \(points)
    - Do not list action items; they are collected separately.
    - Start your reply with the first '## ' heading and write nothing before or after the summary.
    """
}

/// What the model is told counts as a to-do. It can be changed too, in Settings › To-dos. Measured
/// against other wordings on made-up calls and real ones: this one left out the most that wasn't
/// agreed without losing what a task was about (a stricter one that also ruled out decisions did).
public let defaultTodoInstructions = """
    List the action items people agreed to in this meeting: the things someone said they will do after the call. One item for each piece of work.
    - Leave out what was only talked about or suggested, and anything a person was asked to do and didn't take on.
    - Leave out what was done during the call itself, and small talk or personal plans.
    - If you're not sure someone took a thing on, leave it out.
    """

/// The shape of a to-do, which the app reads back: not for changing in Settings.
let todosFormat = """
    For each: task (what to do, starting with a verb, with enough detail to make sense on its own), owner (the person's name as written in the transcript), due (the date or day as it was said in the call, or null if none was said), at (the [mm:ss] time of the line where it was agreed).
    Reply as JSON: {"todos": [{"task": ..., "owner": ..., "due": ..., "at": ...}]}. If nothing was agreed, reply {"todos": []}.
    """

/// For a call done in parts: said before the summary's own instructions.
private let mergeTask = """
    Join these notes into one summary of the whole meeting. A topic that was returned to later is written up once, and every decision, number and date is kept, with who it belongs to.
    """

/**
 * The request that joins a long call's notes on each part into one summary: the system message, and
 * the meeting's head, the notes and the summary's task (`task`, with what it says about times). And
 * the window it needs, sized as each part's requests are (windowTokens), with `room` for the reply.
 */
func joinRequest(head: String, notes: [String], task: String, room: Int) -> (messages: [ChatMessage], tokens: Int) {
    let joined = notes.enumerated().map { "Notes on part \($0 + 1) of \(notes.count):\n\($1)" }.joined(separator: "\n\n")
    let prompt = "\(head)\n\nThe meeting was long, so notes were written on each part of it in turn. Here they are, in order.\n\n\(joined)\n\n\(mergeTask)\n\(task)"
    return ([ChatMessage("system", notesSystem), ChatMessage("user", prompt)],
            windowTokens(for: notesSystem, prompt, reply: room))
}

/// The shape the to-dos come back in. The model's server holds the reply to it.
let todosSchema = #"{"type":"object","properties":{"todos":{"type":"array","items":{"type":"object","properties":{"task":{"type":"string"},"owner":{"type":["string","null"]},"due":{"type":["string","null"]},"at":{"type":["string","null"]}},"required":["task","owner","due","at"]}}},"required":["todos"]}"#

/**
 * Writes summary.md's body and todo.md's to-dos. The summary and the to-dos are asked for one after
 * the other, each a plain task with the transcript in front of it: a small model follows that far
 * better than one long set of instructions, and the second question costs little because the model
 * has just read the same transcript. A call too long for the model to take in at once on this Mac
 * is done in parts, and the parts' notes are joined, or left one after another when they can't be.
 * `earlier`: the transcript is a later part of a meeting that was carried on (draftCarriedOn), and
 * this is the meeting before it. `reusingTags`: tags are suggested too, with these tags in use to
 * reuse (tagsToReuse), and none the meeting is `tagged` with.
 */
func summarise(_ config: Config, title: String, participants: [String], notes: [Note], transcript: String, only: SummaryPart?,
               summaryTask: String, earlier: EarlierParts? = nil, reusingTags: [String]? = nil, tagged: [String] = []) async throws -> SummaryDraft {
    // The notes stay the note-taker's own: Oatcake copies them in under "Your notes" when the summary
    // is written (withYourNotes). Here they only tell the model what mattered.
    // A line added after the call is said to be, so it isn't taken for prep; the key mentions it only when there is one.
    let added = notes.contains(where: \.added) ? "; \"added after the call\" = added later" : ""
    let notesBlock = notes.isEmpty ? "" : ([
        "\(config.myName) took these notes ([mm:ss] = time into the call; \"before the call\" = prep written",
        "beforehand\(added)). They are added to the end of the summary as they are, so don't copy them into it or",
        "write a section for them. Treat them as a signal of what mattered most to the note-taker: cover",
        "those topics fully, with the details from the transcript around each timestamp.",
    ] + notes.map { "[\($0.at.map(clock) ?? ($0.added ? "added after the call" : "before the call"))] \($0.text)" }).joined(separator: "\n")
    // A later part of a meeting: the summary of the meeting before it, for what it carries on from.
    let before = earlier.map { $0.summary.isEmpty ? "" : "\nSummary of the meeting before it carried on, for context only:\n\($0.summary)" } ?? ""
    let head = ["Meeting: \(title)", "Participants: \(participants.joined(separator: ", "))", config.jargonLine, notesBlock, before]
        .filter { !$0.isEmpty }.joined(separator: "\n")
    let system = ChatMessage("system", notesSystem)
    // And the to-dos the meeting has, so they aren't listed again.
    let todosTask = earlierTodosBlock(earlier?.todos ?? []) + config.todosTask
    let reasoning = config.llm.reasoning
    let room = replyRoom(config.llm)
    // Each point's time is asked for whatever the instructions are, and only of a transcript that has times.
    let timed = !parseTranscript(transcript).isEmpty
    let timedTask = timed ? summaryTask + "\n" + summaryTimesFormat : summaryTask
    let asksChapters = only != .todos && config.chaptersEnabled && hasRoomForChapters(parseTranscript(transcript), from: earlier?.from ?? 0)
    let tagsAsked = only != .todos ? reusingTags.map { tagsTask(reusing: $0) } : nil
    let transcriptOf = earlier == nil ? "Transcript" : "Transcript of the meeting after it carried on"
    let lead = "\(head)\n\n\(transcriptOf) ([mm:ss] is the time into the call)"
    // Each request sends the system message, the prompt (`lead`, then the transcript or a part of it)
    // and one task: the summary's, the to-dos', the chapters' or the tags'. So the room a request needs
    // is its prompt's and, as `overhead`, the rest of it with the longest task (windowTokens); and a
    // part of the transcript has what's left of the window after the rest of that.
    let tasks = [only == .todos ? nil : timedTask, only == .summary ? nil : todosTask, asksChapters ? chaptersTask(atMost: maxChapters) : nil,
                 tagsAsked].compactMap { $0 }
    let overhead = tasks.map { windowTokens(for: notesSystem, $0, reply: room) }.max() ?? windowTokens(for: notesSystem, reply: room)
    let parts = splitTranscript(transcript, tokens: max(2_000, largestContext(config.llm) - LocalModels.tokens(in: lead + ":\n\n\n") - overhead))

    var summaries: [String] = []
    var todos: [String] = []
    var todosUnread = false
    // Why a request for the to-dos failed, the first time one did.
    var todosFailed: String?
    // The call's chapters are asked for alongside its summary, as a third task after the same
    // transcript (Chapters.swift), with the summary's reasoning switch, unless Settings › Summaries ›
    // Chapters is off. A call done in parts shares the meeting's chapters between them.
    var topics: [ChapterTopic] = []
    let topicsTask = asksChapters ? chaptersTask(atMost: max(1, maxChapters / parts.count)) : nil
    // Tags to suggest are asked once: of a call done in parts, after its first part (Tags.swift).
    var suggested: [String]?
    for (i, part) in parts.enumerated() {
        let which = parts.count > 1 ? ", part \(i + 1) of \(parts.count)" : ""
        let prompt = "\(lead)\(which):\n\(part)\n\n"
        let (summary, items) = try await withModel(config.llm, tokens: LocalModels.tokens(in: prompt) + overhead) { model, _ in
            // Regenerate asks only for the part being written again.
            var summary = "", items: [String]? = []
            if only != .todos {
                summary = summaryBody(try await model.complete([system, ChatMessage("user", prompt + timedTask)], think: reasoning.summary, maxTokens: room))
            }
            if only != .summary {
                do {
                    items = todoLines(try await model.complete([system, ChatMessage("user", prompt + todosTask)], schema: todosSchema, think: reasoning.todos, maxTokens: room))
                } catch where only != .todos && !isCancellation(error) {
                    // The summary that has just come back, and those of the parts before it, are kept:
                    // to-dos the model couldn't give are to-dos that couldn't be read, and the meeting
                    // says why. Regenerate to-dos has no summary to keep, so it fails as it did.
                    logFailure(.calls, "Asking for a meeting's to-dos", error)
                    items = nil
                    todosFailed = todosFailed ?? error.localizedDescription
                }
            }
            if let topicsTask {
                topics += await askForChapters(model, [system, ChatMessage("user", prompt + topicsTask)], think: reasoning.summary, room: room)
            }
            if let tagsAsked, i == 0 {
                suggested = await askForTags(model, [system, ChatMessage("user", prompt + tagsAsked)], think: reasoning.summary, room: room,
                                             known: reusingTags ?? [], leaving: tagged)
            }
            return (summary, items)
        }
        summaries.append(summary)
        todos += items ?? []
        if items == nil { todosUnread = true }
    }
    var summary = summaries.first ?? ""
    if summaries.count > 1, only != .todos {
        // The parts' notes have their times: there's no transcript here to take others from.
        let join = joinRequest(head: head, notes: summaries, task: timed ? summaryTask + "\n" + mergeTimesFormat : summaryTask, room: room)
        // The parts' notes aren't lost to this one request: until the model has joined them, they're
        // the summary as they are, one part after another. That's longer, and a topic the call came
        // back to is written up twice, but it's all there, with every part's to-dos.
        summary = summaries.joined(separator: "\n\n")
        // Each part was cut to fit the window, but nothing holds the notes on all of them to it: on a
        // very long call with a small window they pass it. While the window has the request and a
        // short reply, it's sent as it always was, in the biggest window there is: a summary seldom
        // needs its whole room, so one that leaves less than that is usually written all the same.
        // A request that leaves no room for even a short reply would be refused or cut off, so it
        // isn't sent. One that's sent and fails, or is cut off, leaves the notes too. Not one that
        // was stopped: then the summary stops, as it does while a part is being written.
        if join.tokens - room + leastJoinReplyTokens <= largestContext(config.llm) {
            do {
                summary = try await withModel(config.llm, tokens: join.tokens) { model, _ in
                    summaryBody(try await model.complete(join.messages, think: reasoning.summary, maxTokens: room))
                }
            } catch where !isCancellation(error) && !Task.isCancelled {
                logFailure(.calls, "Joining the parts of a long call's summary", error)
            }
        }
    }
    // Everyone is they/them: a he or she from the model is a guess from a name (theyThem). A time
    // the model gave stays only if a line of the transcript starts at it, and "Your notes" is a
    // heading for your own words, not the model's.
    summary = checkedTimes(theyThem(withoutNotesSectionOfModels(summary), names: participants), in: transcript)
    // A later part's summary doesn't say again what the summary before it does: with little to go on,
    // a model copies that, with this part's times.
    var nothingNew = false
    if let earlier, only != .todos {
        let written = summary
        summary = withoutRepeats(written, of: earlier.summary)
        nothingNew = !written.trimmed.isEmpty && summary.trimmed.isEmpty
    }
    let neutral = todos.isEmpty ? [] : theyThem(todosWithinCall(todos, transcript).joined(separator: "\n"), names: participants).components(separatedBy: "\n")
    // A later part's to-dos are new ones: a task the meeting has already, word for word, isn't listed again.
    let had = Set((earlier?.todos ?? []).map { $0.text.lowercased() })
    var seen = Set<String>()
    let unique = neutral.filter { line in
        if let task = parseTodos(line).first?.text.lowercased(), had.contains(task) { return false }
        return seen.insert(line.lowercased()).inserted
    }
    var draft = SummaryDraft(summary: summary.trimmed + "\n", todo: unique.isEmpty ? "" : unique.joined(separator: "\n") + "\n",
                             todoProblem: todosFailed.map(todosFailedMessage) ?? (todosUnread ? todosUnreadMessage : nil))
    draft.chapters = chapters(topics, in: transcript)
    draft.suggestedTags = suggested
    draft.nothingNew = nothingNew
    return draft
}

/// A transcript in pieces of at most `tokens` tokens each, cut between speakers' turns. One piece
/// when it's short enough, as nearly every call is.
func splitTranscript(_ transcript: String, tokens: Int) -> [String] {
    var parts: [String] = []
    var current: [String] = []
    var size = 0
    for paragraph in transcript.components(separatedBy: "\n\n") where !paragraph.trimmed.isEmpty {
        let cost = LocalModels.tokens(in: paragraph) + 1
        if size + cost > tokens, !current.isEmpty {
            parts.append(current.joined(separator: "\n\n"))
            current = []
            size = 0
        }
        current.append(paragraph)
        size += cost
    }
    if !current.isEmpty { parts.append(current.joined(separator: "\n\n")) }
    return parts.isEmpty ? [transcript] : parts
}

/// The summary without anything the model put before its first heading, or a code fence around it.
func summaryBody(_ reply: String) -> String {
    var text = reply.trimmed
    if text.hasPrefix("```") { text = text.replacingOccurrences(of: #"^```[a-zA-Z]*\n|\n```\s*$"#, with: "", options: .regularExpression) }
    if let heading = text.range(of: #"(?m)^## "#, options: .regularExpression) { text = String(text[heading.lowerBound...]) }
    return text.trimmed
}

/// todo.md lines from the model's JSON: "- [ ] Task — Owner — due Fri, Oct 30 — [12:34]", with the
/// parts it didn't know left out. nil when the reply isn't that JSON at all (a server of your own
/// that doesn't hold the model to a shape, or a reply cut short), which isn't the same as no to-dos.
func todoLines(_ reply: String) -> [String]? {
    struct Reply: Decodable {
        struct Item: Decodable {
            var task: String?
            var owner: String?
            var due: String?
            var at: String?
        }
        var todos: [Item]
    }
    guard let parsed = try? parseJsonObject(Reply.self, reply) else { return nil }
    /// A small model sometimes writes the word instead of leaving the value empty. A line break it
    /// puts in one is a space: in todo.md it would end the to-do there, without what comes after.
    func known(_ value: String?) -> String? {
        guard let v = value?.trimmed, !v.isEmpty, !wordsForNothing.contains(v.lowercased()) else { return nil }
        return v.replacingOccurrences(of: #"\s*\R\s*"#, with: " ", options: .regularExpression).replacingOccurrences(of: " — ", with: ", ")
    }
    return parsed.todos.compactMap { item in
        guard let task = known(item.task) else { return nil }
        var line = "- [ ] \(task.prefix(1).uppercased() + task.dropFirst())"
        if let owner = known(item.owner) { line += " — \(owner)" }
        if let due = known(item.due) { line += " — due \(due)" }
        if let at = known(item.at)?.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), at.range(of: "^\(stampForm)$", options: .regularExpression) != nil {
            line += " — [\(at)]"
        }
        return line
    }
}
