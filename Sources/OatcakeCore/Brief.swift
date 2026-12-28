// A brief before a call: what was agreed last time and what's still open, written by the model on
// this Mac from the earlier meetings of the call's series, with a link to the meeting each point comes from. A
// call in a category has the latest other meeting in that category read too (Categories.swift). It's
// written when it's asked for on Record a call or Home, and never saved. The model is given each
// meeting's summary and to-dos and nothing else: not the transcript, and not your notes. A summary
// is what you've read and put right, and a brief is no place for what it left out.

import Foundation

/// A brief is written from the latest three meetings that have a summary, looked for among the
/// latest eight: as far back as Record a call looks for open to-dos.
private let briefMeetings = 3
let briefLooksBack = 8

/// How many of the other meetings in the call's category a brief is written from as well: the
/// latest with a summary, looked for as far back among them. Its own series' are still what a brief
/// is about; this is what the subject's other calls last left.
let briefCategoryMeetings = 1

/**
 * A call's earlier meetings, newest first: its own series' and no other's, wherever the call is
 * saved. A meeting recorded from the same recurring calendar event (`series`) is in, whatever it's
 * called and wherever it's kept; one recorded from another series is out, whatever its title or
 * folder, since a title like "1:1" can be several people's series and a folder can hold several.
 * A meeting that doesn't say which series it was (saved before series were kept, imported, or not
 * recorded from a recurring event) is in when it has the call's title, compared as loosely as
 * folder names are, or is in the folder named like the call, which is the series by its name. So
 * is any meeting for a one-off event, which has only its title to go by. With no title either,
 * there are none. (A call with no calendar event goes by its folder: earlierMeetings(in:folder:).)
 */
public func earlierMeetings(in tree: TreeNode, title: String, series: String?) -> [TreeNode] {
    let key = loose(title)
    let named = key.isEmpty ? nil : matchingFolder(title, in: tree)
    return tree.allMeetings.filter { meeting in
        if let series, meeting.series != nil { return sameSeries(meeting.series, series) }
        guard !key.isEmpty else { return false }
        return loose(meetingTitle(meeting)) == key || (meeting.path as NSString).deletingLastPathComponent == named
    }.sorted(by: newestFirst)
}

/**
 * The folder Record a call opens on. The screen suggests one (`suggested`: the calendar event's, or
 * the one selected in the sidebar), and a brief kept for the call was written for the folder chosen
 * then, which may be another one, picked by hand. Coming back to the screen takes that folder again,
 * so the brief is still the call's. Not when the screen suggests another folder than it did then
 * (Record here in a different folder, say): that's a new choice, and it stands. Nor when the brief's
 * folder has gone (`exists`).
 */
public func folderForRecording(suggested: String, brief: (folder: String, suggested: String)?, exists: (String) -> Bool) -> String {
    guard let brief, brief.suggested == suggested, exists(brief.folder) else { return suggested }
    return brief.folder
}

/// Where Record a call suggests putting a calendar call's recording, before anything is chosen.
public enum CallFolder: Equatable, Sendable {
    /// The top level of the Meetings folder.
    case topLevel
    /// A folder that's there, by its path.
    case existing(String)
    /// A new top-level folder, by the name it would be given.
    case new(String)
}

/**
 * The earlier meetings of a call with no calendar event, newest first: the meetings in the folder
 * chosen for it, which is all it has to go by. The top level ("") isn't a series, and a folder can
 * have no meetings in it yet.
 */
public func earlierMeetings(in tree: TreeNode, folder: String) -> [TreeNode] {
    let chosen = folder.isEmpty ? nil : tree.find(folder)
    return (chosen?.kind == .folder ? chosen?.meetings ?? [] : []).sorted(by: newestFirst)
}

/**
 * The folder Record a call opens on for a calendar call, and Home keeps its brief with: the folder
 * named like the event (punctuation ignored), or else where the latest meeting of its series is
 * (latestMeeting). Failing both, a recurring event gets a new folder named after it and a one-off
 * goes at the top level. (Meetings.folderForEvent makes the same choice for a call started from a
 * notification, and makes the new folder.)
 */
public func suggestedFolder(forCall title: String, recurring: Bool, series: String? = nil, in tree: TreeNode?) -> CallFolder {
    if let tree, let match = matchingFolder(title, in: tree) { return .existing(match) }
    if let earlier = tree.flatMap({ latestMeeting(titled: title, series: series, in: $0) }) {
        let parent = (earlier.path as NSString).deletingLastPathComponent
        return parent.isEmpty ? .topLevel : .existing(parent)
    }
    // Not the People folder, which is people's notes' (Meetings.folderForEvent leaves it out too).
    return recurring && !isPeopleFolder(newFolderName(forCall: title)) ? .new(newFolderName(forCall: title)) : .topLevel
}

/// What a call with no title is called.
public let untitledMeeting = "Untitled meeting"

/**
 * The name a new folder for a call is made with: its title without what a folder's name can't have
 * ("John & Jane 1:1" becomes "John & Jane 1-1", and a dot it starts with goes; see safeName), or
 * "Calls" when nothing is left. Record a call's folder pop-up offers it by this name, and
 * Meetings.folderForEvent makes the same folder for a call started from a notification.
 */
public func newFolderName(forCall title: String) -> String {
    let name = safeName(title)
    return name.isEmpty ? "Calls" : name
}

/**
 * The new folder Record a call's folder pop-up offers, by the name it's made with, or nil when it
 * offers none. A calendar event's is named after the event, and editing the call's title doesn't
 * rename it. It's offered only while the event has no folder (`suggested` isn't one that's there):
 * then it's chosen to start with for a recurring event, and a one-off still goes at the top level
 * unless it's chosen. With no event it's named after the title as typed, or "Untitled meeting"
 * while that's blank, so a one-off call can still go in a folder of its own.
 */
public func newFolderChoice(event: (title: String, suggested: CallFolder)?, typedTitle: String) -> String? {
    if case .existing = event?.suggested { return nil }
    let name = newFolderName(forCall: event?.title ?? (typedTitle.trimmed.isEmpty ? untitledMeeting : typedTitle))
    // None named like the People folder, where people's notes are kept.
    return isPeopleFolder(name) ? nil : name
}

/**
 * Whether Record a call's form and its column of to-dos, brief and prep notes go side by side in
 * `width` points, at View › Bigger Text's `textScale`: the form needs 520 points and the column
 * 400, each growing with the text. Otherwise they're one column, the form above the rest.
 */
public func recordCallSideBySide(width: Double, textScale: Double) -> Bool {
    width >= (recordCallNarrowestForm + recordCallSideColumn) * textScale
}

/// The narrowest Record a call's form is beside its other column, and that column's width, at the default text size.
public let recordCallNarrowestForm = 520.0
public let recordCallSideColumn = 400.0

/// A brief's two parts as Home shows them, side by side: the Markdown under its "Agreed last time"
/// heading and under its "Still open" one, without the headings.
public struct BriefParts: Equatable, Sendable {
    public var agreed: String
    public var stillOpen: String
}

/**
 * A brief split at the two headings the model is asked to write it under (callBrief). A heading of
 * any level counts, in any case and with a colon after it or not. nil when the brief doesn't have
 * both, or has something before the first: then it isn't the brief that was asked for, and it's
 * shown whole rather than cut up wrongly.
 */
public func briefParts(_ brief: String) -> BriefParts? {
    let headings = [loose("Agreed last time"): 1, loose("Still open"): 2]
    // Each line by the part it's in: 0 before either heading, 1 agreed last time, 2 still open.
    var lines: [[String]] = [[], [], []]
    var part = 0, seen = Set<Int>()
    for line in brief.components(separatedBy: "\n") {
        let text = line.trimmed
        if text.range(of: #"^#{1,6}\s"#, options: .regularExpression) != nil,
           let heading = headings[loose(text.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression))] {
            part = heading
            seen.insert(heading)
            continue
        }
        lines[part].append(line)
    }
    let parts = lines.map { $0.joined(separator: "\n").trimmed }
    guard seen == [1, 2], parts[0].isEmpty else { return nil }
    return BriefParts(agreed: parts[1], stillOpen: parts[2])
}

/// What a brief takes from a meeting: its summary, to-dos and meeting.json, or nil when it has no
/// summary. Its transcript and notes aren't read, so the summary comes without its "Your notes"
/// section, and without its times in the call, as the to-dos do (briefTodos).
private func briefFiles(_ meetings: Meetings, _ rel: String) -> (summary: String, todo: String, meta: MeetingMeta)? {
    guard !rel.isEmpty, let dir = try? resolveInside(meetings.root, rel) else { return nil }
    let text = { (file: MeetingFile) in fileInside(meetings.root, dir, file.rawValue).map(readText) ?? "" }
    let summary = withoutTimes(withoutYourNotes(forReading(text(.summary)))).trimmed
    guard !summary.isEmpty else { return nil }
    return (summary, text(.todo), fileInside(meetings.root, dir, "meeting.json").flatMap { tryJSON(MeetingMeta.self, $0) } ?? MeetingMeta())
}

/// The latest `count` of the meetings at `paths` (newest first) that have a summary, looked for
/// among the latest eight.
private func summarised(_ meetings: Meetings, _ paths: [String], _ count: Int) -> [String] {
    Array(paths.prefix(briefLooksBack).lazy.filter { briefFiles(meetings, $0) != nil }.prefix(count))
}

/**
 * The meetings a brief is written from: of a call's `earlier` meetings (their paths, newest first),
 * the latest three with a summary; then, of the other meetings in its category (`inCategory`, newest
 * first: categoryMeetings), the latest one with a summary. None means there's nothing to write a
 * brief from.
 */
public func briefSources(_ meetings: Meetings, earlier: [String], inCategory: [String] = []) -> [String] {
    summarised(meetings, earlier, briefMeetings) + summarised(meetings, inCategory, briefCategoryMeetings)
}

let noBriefSourcesMessage = "There’s no earlier meeting with a summary to write a brief from."

/// What marks a meeting given from the call's category (briefSources), after its tag and date. Neither
/// this nor the line about it names the category, or says there is such a thing: the model is never
/// asked about categories.
private let anotherCallNote = " (another call on the same subject)"

/// `another`: a meeting from the call's category is given after its own.
private func briefSystem(_ config: Config, another: Bool = false) -> String {
    let todos = config.todosEnabled
    return [
        "You write \(config.myName) a short brief to read before a call, from the earlier meetings written out below, newest first. Each one starts with a tag like [M1] and its date.",
        another ? "A meeting marked\(anotherCallNote) isn't one of this call's own earlier meetings, and comes after them whatever its date." : "",
        "Write two parts in Markdown, under the headings \"## Agreed last time\" and \"## Still open\", with a few short bullet points under each and nothing before or after them.",
        "\"Agreed last time\" is what the latest meeting, [M1], decided. \"Still open\" is what is left to do or to settle from any of the meetings: \(todos ? "to-dos that aren't done, and " : "")questions and plans left without an answer. Leave out anything a later meeting settled\(todos ? " or a to-do shows as done" : "").",
        "Name who agreed to or owes each thing, and end each point with the tag of the meeting it comes from, like [M1].",
        "Use only what the meetings say. If they say nothing for a part, write \"Nothing noted.\" under its heading rather than guessing.",
        config.jargonLine,
    ].filter { !$0.isEmpty }.joined(separator: " ")
}

/// Over the people's notes a brief is given: whose words they are, what they're for, and how to say a
/// point comes from them.
private func briefNotesHeading(_ config: Config) -> String {
    "Notes \(config.myName) keeps on the people in this call, in their own words rather than said in a meeting. Use them only for what's still open, and end a point taken from them with (your notes) in place of a tag."
}

/// A meeting's to-dos as the model is given them: each with its box, owner and due date, and
/// without its time in the call, which the model might cite as if it had read the transcript.
private func briefTodos(_ todo: String) -> String {
    parseTodos(todo).map { t in
        "- [\(t.done ? "x" : " ")] " + [t.text, t.owner.isEmpty ? nil : t.owner, t.due.isEmpty ? nil : "due \(t.due)"].compactMap { $0 }.joined(separator: " — ")
    }.joined(separator: "\n")
}

/**
 * Writes the brief for a call from its `earlier` meetings (their paths, newest first; see
 * earlierMeetings): what was agreed last time and what's still open, as Markdown that links to the
 * meetings it cites (see citationLinks). The latest three with a summary are given to the model,
 * tagged [M1], [M2]… with their dates, each as its summary and (unless to-dos are turned off) its
 * to-dos, in an equal share of the room (fitted: the to-dos first, the summary cut to what's left).
 * A call in a `category` has the latest of that category's other meetings (`meetings`, newest first;
 * see categoryMeetings) with a summary given after them, marked as another call, and a point that
 * cites it says so after its link: "(another call in “Acme”)". That's added here, where the model
 * cited it, so it doesn't depend on the model saying so.
 * With no such meeting the model isn't asked. Nothing is written to disk.
 */
public func callBrief(_ config: Config, from earlier: [String], category: (name: String, meetings: [String])? = nil, invitees: [String] = [],
                      meetings: Meetings? = nil, now: Date = Date(), locale: Locale = .autoupdatingCurrent) async throws -> String {
    let meetings = meetings ?? Meetings(root: config.meetingsRoot)
    let own = summarised(meetings, earlier, briefMeetings)
    let sources = (own + summarised(meetings, category?.meetings ?? [], briefCategoryMeetings))
        .compactMap { path in briefFiles(meetings, path).map { (path: path, files: $0) } }
    guard !sources.isEmpty else { throw OatcakeError(noBriefSourcesMessage) }
    // The category's come after the call's own, so their tags are the ones past them.
    let others = Set(sources.map(\.path)).subtracting(own)
    let system = ChatMessage("system", briefSystem(config, another: !others.isEmpty))
    let tail = "Today is \(longDate(now)).\nWrite the brief."
    let room = replyRoom(config.llm)
    let fixed = windowTokens(for: system.content + tail, reply: room, spare: 300)
    // The room is shared out between the meetings as Ask shares it between the other meetings it finds.
    let largest = largestContext(config.llm)
    let each = max(1_000, min(otherMeetingsTokens(largest), largest - fixed)) / sources.count
    let given = sources.enumerated().map { index, source in
        let sections: [GivenSection?] = [
            .summary(source.files.summary),
            config.todosEnabled ? .todos("To-dos ([ ] = still open, [x] = done)", briefTodos(source.files.todo)) : nil,
        ]
        let note = others.contains(source.path) ? anotherCallNote : ""
        return fitted(heading(index + 1, source.path, source.files.meta, note: note), sections.compactMap { $0 }, bytes: LocalModels.bytes(forTokens: each))
    }
    // After them, the notes on the people invited and the people in those meetings, in what room is left
    // of their share (peopleNotesTokens).
    let givenTokens = LocalModels.tokens(in: given.joined(separator: "\n\n"))
    let notes = givenNotes(PeopleNotes(root: meetings.root), about: invitees + sources.flatMap { $0.files.meta.participants ?? [] },
                           me: config.myName, heading: briefNotesHeading(config),
                           tokens: max(0, min(peopleNotesTokens(largest), largest - fixed - givenTokens)))
    let prompt = (given + [notes, tail].compactMap { $0 }).joined(separator: "\n\n")
    let reply = try await withModel(config.llm, tokens: givenTokens + LocalModels.tokens(in: notes ?? "") + fixed) { model, _ in
        try await model.complete([system, ChatMessage("user", prompt)], think: config.llm.reasoning.ask, maxTokens: room)
    }
    var brief = theyThem(sharingBody(reply), names: sources.flatMap { $0.files.meta.participants ?? [] })
    for (index, source) in sources.enumerated() where others.contains(source.path) {
        let said = NSRegularExpression.escapedTemplate(for: " (another call in “\(category?.name ?? "")”)")
        brief = brief.replacingOccurrences(of: "\\[M\(index + 1)(?!\\d)[^\\]\\[]*\\](?!\\()", with: "$0\(said)", options: .regularExpression)
    }
    return citationLinks(brief, sources: sources.map(\.path), hasOpenMeeting: false, now: now, locale: locale)
}
